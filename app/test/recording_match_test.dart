// An article's words laid over a recording of it (recording_match.dart):
// where each sentence begins, what the recording leaves out or says beside
// the text, where the reader is first, and a recording of something else.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/recording_match.dart';

import 'recording_fixture.dart';

void main() {
  RecordingMatch matchOf(List<String> sentences, MadeReading read, {Heard? heard}) => RecordingMatch(
        text: SpokenText(sentences),
        heard: heard ?? Heard(read.seconds),
        sound: read.sound,
        hear: read.ear,
      );

  void expectPlaced(Following f, MadeReading read) {
    for (var i = 0; i < read.starts.length; i++) {
      final at = read.starts[i], got = f.stretches[i];
      if (at == null) {
        expect(got, isNull, reason: 'sentence $i is not read out');
      } else if (i > 0) {
        expect(got, isNotNull, reason: 'sentence $i was not found');
        // Never after its first word, nor before the last of the one before.
        expect(got!.from / 1000, inInclusiveRange(at - .6, at + .02), reason: 'sentence $i');
      }
    }
  }

  test('each sentence is found where it is said, with its words', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    final f = m.following;
    expect((f.follows, f.all), (true, true));
    expect(f.found, greaterThan(.95));
    expect(f.known, everyElement(isTrue));
    expectPlaced(f, read);
    // One ends where the next begins: nothing of the recording is lost.
    for (var i = 0; i + 1 < sentences.length; i++) {
      expect(f.stretches[i]!.to, f.stretches[i + 1]!.from);
    }
    final words = f.words[20]!;
    expect(words.length, sentences[20].split(' ').length * 3);
    expect(sentences[20].substring(words[3], words[4]), sentences[20].split(' ')[1]);
    expect(words[5] / 1000, closeTo(read.starts[20]! + .35, .25));
  });

  test('what it leaves out is passed over', () async {
    final sentences = madeSentences(50);
    final read = MadeReading(sentences, leftOut: {12, 13, 30}, before: madeSentences(1, other: true).single);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    expectPlaced(m.following, read);
    expect(m.following.stretches[0]!.from / 1000, closeTo(read.starts[0]!, .6), reason: 'after what it says first');
    expect(m.following.known[12], isTrue);
  });

  test('what it says before the text is heard with a title it does not read', () async {
    final sentences = madeSentences(40);
    final read = MadeReading(sentences, leftOut: {0}, before: madeSentences(1, other: true).single);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    expect(m.following.stretches[0], (from: 0, to: m.following.stretches[1]!.from));
    expect(m.following.stretches[1]!.from / 1000, closeTo(read.starts[1]!, .6));
  });

  group("a site's own music", () {
    Future<(RecordingMatch, MadeReading, Following?)> heardOf(List<String> sentences,
        {Set<int> leftOut = const {}, String before = '', bool drawnBack = true}) async {
      final read = MadeReading(sentences,
          leftOut: leftOut, before: before, music: (before: 3.3, after: 6), drawnBack: drawnBack);
      final m = matchOf(sentences, read);
      Following? first;
      while (await m.step(early: (now) => first ??= now)) {}
      return (m, read, first);
    }

    test('before the first word and after the last is not played', () async {
      final sentences = madeSentences(50);
      final (m, read, first) = await heardOf(sentences);
      final f = m.following;
      expect(f.known, everyElement(isTrue));
      expectPlaced(f, read);
      expect(f.stretches.first!.from / 1000, inInclusiveRange(read.starts[0]! - .2, read.starts[0]! + .01));
      // All of the last word, and little after it.
      final over = read.words.last.end;
      expect(f.stretches.last!.to / 1000, inInclusiveRange(over, over + .5));
      // Whoever waits for the first sentence has it without them too.
      expect(first!.stretches[0]!.from, f.stretches[0]!.from);

      // And so it is when it is opened again, with nothing listened to.
      final kept = Heard.fromJson(jsonDecode(jsonEncode(m.heard.toJson())), read.seconds)!;
      final again = matchOf(sentences, read, heard: kept);
      expect(again.following.stretches, f.stretches);
    });

    test('is passed over before what it says ahead of the text', () async {
      final sentences = madeSentences(40);
      for (final back in [true, false]) {
        final (m, read, _) = await heardOf(sentences,
            leftOut: {0}, before: madeSentences(1, other: true).single, drawnBack: back);
        final said = read.words.first.start;
        expect(m.following.stretches[0]!.from / 1000, inInclusiveRange(said - .2, said + .01), reason: '$back');
        expect(m.following.stretches[1]!.from / 1000, closeTo(read.starts[1]!, .6));
      }
    });

    test('takes no last word with it that is short and comes after a pause', () async {
      final sentences = [...madeSentences(40), 'Derish.'];
      final (m, read, _) = await heardOf(sentences);
      final over = read.words.last.end;
      expect(m.following.stretches.last!.to / 1000, inInclusiveRange(over, over + .5));
    });
  });

  test('a recording that only ends with a long silence, or begins after one, is played whole', () async {
    final sentences = madeSentences(30);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    expect(m.following.stretches.last!.to, (read.seconds * 1000).round());
    expect(m.heard.toJson().keys, isNot(anyOf(contains('opens'), contains('closes'))));
  });

  for (final drawn in [false, true]) {
    group(drawn ? 'the same, heard late and drawn out:' : 'what it says beside the text:', () {
      const asks = [
        'The Gate Post is a reader-supported publication.',
        'To receive new posts and support my work, consider becoming a free or paid subscriber.',
      ];
      const thanks = ['Thanks for reading The Gate Post!', 'This post is public so feel free to share it.'];

      Future<(Following, MadeReading)> heardWith(Map<int, List<String>> beside, {Set<int> leftOut = const {}}) async {
        final sentences = madeSentences(50);
        final read = MadeReading(sentences, beside: beside, leftOut: leftOut, drawn: drawn);
        final m = matchOf(sentences, read);
        while (await m.step()) {}
        expectPlaced(m.following, read);
        return (m.following, read);
      }

      test('the site asking for something is passed over, in the middle and at the end', () async {
        final (f, read) = await heardWith({10: asks, 25: asks, 49: thanks});
        for (final i in [10, 25, 49]) {
          // All of the sentence, and some of the pause after it.
          expect(f.stretches[i]!.to / 1000, inInclusiveRange(read.besideAt[i]! - .5, read.besideAt[i]! - .1), reason: '$i');
        }
        expect(f.stretches[11]!.from / 1000, closeTo(read.starts[11]!, .6));
        expect(f.stretches[9]!.to, f.stretches[10]!.from);
      });

      test('so is a line of it that was not made out', () async {
        for (final line in ['The Gate Post is a red-supported publication.', 'The Gate Post is a reed are sported pub.']) {
          final (f, read) = await heardWith({10: [line, asks.last], 49: ['Tanks four reeding.', thanks.last]});
          for (final i in [10, 49]) {
            expect(f.stretches[i]!.to / 1000, inInclusiveRange(read.besideAt[i]! - .5, read.besideAt[i]! - .1), reason: line);
          }
        }
      });

      test('but not the end of the sentence before it, unclear and after a pause', () async {
        final sentences = madeSentences(50);
        final words = sentences[10].split(' ');
        final cut = words.length - 2, lost = 'zehjop xiquo';
        final read = MadeReading([...sentences]..[10] = words.take(cut).join(' '), beside: {10: [lost, ...asks]}, drawn: drawn);
        final m = matchOf(sentences, read);
        while (await m.step()) {}
        final to = m.following.stretches[10]!.to / 1000;
        expect(to, inInclusiveRange(read.besideAt[10]! + .7, read.besideAt[10]! + 1.3));
      });

      test('nor more than a line: it may be a part of the article', () async {
        final (f, read) = await heardWith({10: [...madeSentences(4, other: true), ...asks]});
        expect(f.stretches[10]!.to / 1000, greaterThan(read.besideAt[10]! + 5));
        expect(f.stretches[10]!.to, lessThan(f.stretches[11]!.from));
      });

      test('a few letters alike further on do not pass over all between', () async {
        // "With Th" of the site's own line is also in "with the old kettle".
        const sentences = [
          'The Bees on the Bakery Roof.',
          'By Tomas Verrel.',
          'My grandmother kept bees on the roof of a bakery.',
          'Every morning she carried a kettle of warm water up the ladder, because she believed that bees disliked '
              'the cold as much as she did.',
          'The baker never complained.',
          'He said that the smell of bread kept the bees in a good mood, and that the honey tasted faintly of raisins.',
          'Nobody else in the street could taste them.',
          'When the bakery closed, the hives were moved to an allotment near the canal.',
          'Half of them settled at once.',
          'The other half flew back to the empty roof and waited there for three days.',
          'I went up to look for them with the old kettle.',
          'It was raining a little, and the door to the roof was stuck.',
          'They were gone by the time I got it open.',
          'I still think about the raisins.',
        ];
        final read = MadeReading(
          sentences,
          beside: {
            3: ["Small Hours with Thomas's reader supported publication.", ...asks.skip(1), 'Subscribe.'],
          },
          drawn: drawn,
        );
        final m = matchOf(sentences, read);
        while (await m.step(early: (f) => expect(f.stretches[m.wanted], isNotNull))) {
          final f = m.following;
          for (var i = 0; i < sentences.length; i++) {
            if (f.known[i]) expect(f.stretches[i], isNotNull, reason: 'sentence $i');
          }
        }
        expectPlaced(m.following, read);
        expect(m.following.stretches[3]!.to / 1000, lessThan(read.besideAt[3]!));
      });

      test('anything else is heard', () async {
        final other = madeSentences(3, other: true);
        final (f, _) = await heardWith({10: other});
        expect(f.stretches[10]!.to, f.stretches[11]!.from);
      });

      test('so is what may be a part of the article, with the asking before it', () async {
        final (f, _) = await heardWith({10: [...asks, ...madeSentences(4, other: true)]});
        expect(f.stretches[10]!.to, f.stretches[11]!.from);
      });

      test('a sentence of the article that says such a thing is the article', () async {
        final sentences = [...madeSentences(20), ...asks, ...madeSentences(20, seed: 9)];
        final read = MadeReading(sentences, drawn: drawn);
        final m = matchOf(sentences, read);
        while (await m.step()) {}
        for (var i = 0; i + 1 < sentences.length; i++) {
          expect(m.following.stretches[i]!.to, m.following.stretches[i + 1]!.from);
        }
      });

      test('told of early, the sentence before it ends there, and the next begins after it', () async {
        final sentences = madeSentences(50);
        final read = MadeReading(sentences, beside: {3: asks}, drawn: drawn);
        final m = matchOf(sentences, read)..wanted = 3;
        final early = <Following>[];
        while (await m.step(early: early.add)) {}
        expect(early, isNotEmpty);
        final told = early.first.stretches[3]!;
        expect(told.to / 1000, lessThan(read.besideAt[3]!));
        expect(m.following.stretches[3], told);
        expect(m.following.stretches[4]!.from / 1000, closeTo(read.starts[4]!, .6));
      });
    });
  }

  test('it listens first where the reader is', () async {
    final sentences = madeSentences(150);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read)..wanted = 90;
    var turns = 0;
    while (!m.following.known[90]) {
      await m.step();
      turns++;
    }
    expect(turns, lessThan(5), reason: 'of ${m.heard.turns.length}');
    expect(m.following.all, isFalse);
    expect(m.following.stretches[90]!.from / 1000, closeTo(read.starts[90]!, .6));
  });

  test('the sentence waited for is told of first, and keeps the end it was given', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    var hearings = 0;
    // At first it gives up in the middle of a stretch, as the listener does at times.
    final m = RecordingMatch(
      text: SpokenText(sentences),
      heard: Heard(read.seconds),
      sound: read.sound,
      hear: (pcm) => [
        for (final w in read.ear(pcm))
          if (hearings > 0 || w.start < 8 || w.start > 14) w,
      ],
    );
    final early = <Following>[];
    int? heardBy;
    while (await m.step(early: (now) {
      heardBy ??= hearings;
      early.add(now);
      hearings++;
    })) {}
    expect(early, hasLength(1));
    expect(heardBy, 0, reason: 'before anything is listened to again');
    final first = early.single;
    expect((first.all, first.known.where((k) => k).length, first.known[0]), (false, 1, true));
    final now = m.following;
    expect(now.stretches[0]!.to, first.stretches[0]!.to);
    // What follows it goes on where it ended.
    final next = now.stretches.skip(1).firstWhere((s) => s != null)!;
    expect(next.from, first.stretches[0]!.to);
    expect(now.all, isTrue);
  });

  test('the sentence waited for is told of as soon as a second listening makes it out', () async {
    final sentences = madeSentences(60);
    final read = MadeReading(sentences);
    var hearings = 0;
    int? toldAfter;
    // Next to nothing of the opening is made out at first, as under music.
    final m = RecordingMatch(
      text: SpokenText(sentences),
      heard: Heard(read.seconds),
      sound: read.sound,
      hear: (pcm) {
        final all = read.ear(pcm);
        return hearings++ == 0 ? [for (final w in all) if (w.start > 12 && w.start < 13) w] : all;
      },
    );
    Following? first;
    await m.step(early: (now) {
      first = now;
      toldAfter = hearings;
    });
    expect(toldAfter, 2);
    expect(hearings, greaterThanOrEqualTo(2));
    expect(first!.known[0], isTrue);
    expect(m.following.stretches[0]!.to, first!.stretches[0]!.to);
    expect(first!.stretches[0]!.to / 1000, closeTo(read.starts[1]!, .6));
  });

  test('what was heard is kept: nothing is listened to again, another cut of the text among it', () async {
    final sentences = madeSentences(40);
    final read = MadeReading(sentences);
    final m = matchOf(sentences, read);
    while (await m.step()) {}
    read.asked.clear();
    final kept = Heard.fromJson(jsonDecode(jsonEncode(m.heard.toJson())), read.seconds)!;
    final again = matchOf(sentences, read, heard: kept);
    expect(again.done, isTrue);
    expect(again.following.stretches, m.following.stretches);
    final joined = ['${sentences[0]} ${sentences[1]}', ...sentences.skip(2)];
    expect(matchOf(joined, read, heard: kept).following.stretches[1], m.following.stretches[2]);
    expect(read.asked, isEmpty);
    expect(Heard.fromJson(jsonDecode(jsonEncode(m.heard.toJson())), read.seconds + 60), isNull,
        reason: 'another recording');
  });

  test("a recording of something else plays, spread over the text", () async {
    final sentences = madeSentences(120);
    final read = MadeReading(madeSentences(120, other: true));
    final m = matchOf(sentences, read);
    var turns = 0;
    while (await m.step()) {
      turns++;
    }
    expect(turns, lessThan(m.heard.turns.length), reason: 'given up on early');
    final f = m.following;
    expect(f.follows, isFalse);
    expect(f.known, everyElement(isTrue));
    expect(f.stretches.first!.from, 0);
    expect(f.stretches.last!.to / 1000, closeTo(read.seconds, .1));
  });

  test('letters sound alike without their accents, in Greek by their sound', () {
    expect(soundOf('Café, déjà-vu!'), 'cafedejavu');
    expect(soundOf('Οι άνθρωποι'), soundOf('ι ανθροπι'));
    expect(soundOf('…'), '');
  });
}
