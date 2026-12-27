// What the online voices share: the line to a service (kept open, given up
// when it stalls, and how good it is), and the sentences kept of what was
// said (compressed, with their article, and until it is finished).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/online_speech.dart';

import 'online_fixtures.dart';

void main() {
  group('the line', () {
    final line = OnlineLine.instance;
    final quiet = OnlineLine.quiet;
    late HttpServer server;
    late Future<void> Function(HttpRequest) answer;
    final from = <int>[];

    setUp(() async {
      line.reset();
      from.clear();
      answer = (r) async => r.response.write('said');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        from.add(r.connectionInfo!.remotePort);
        await r.drain<void>();
        try {
          await answer(r);
          await r.response.close();
        } on Object {
          // Given up at the other end.
        }
      });
    });
    tearDown(() async {
      OnlineLine.quiet = quiet;
      line.reset();
      await server.close(force: true);
    });

    Future<({int status, Uint8List body})> ask({Duration limit = const Duration(seconds: 5)}) => line
        .send('POST', Uri.parse('http://127.0.0.1:${server.port}/speech'), body: const [1, 2], chars: 40, limit: limit);

    test('one connection serves sentence after sentence', () async {
      for (var i = 0; i < 4; i++) {
        expect(String.fromCharCodes((await ask()).body), 'said');
      }
      expect(from.toSet(), hasLength(1));
      expect(line.struggling, isFalse);
    });

    test('a request that stalls is given up in time, and its connection with it', () async {
      final never = Completer<void>();
      answer = (_) => never.future;
      final watch = Stopwatch()..start();
      await expectLater(ask(limit: const Duration(milliseconds: 300)), throwsA(isA<TimeoutException>()));
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(line.struggling, isTrue);
      answer = (r) async => r.response.write('said');
      for (var i = 0; i < OnlineLine.steadyAfter; i++) {
        expect(line.struggling, isTrue, reason: 'one good answer does not make it steady');
        await ask();
      }
      expect(line.struggling, isFalse);
      expect(from.skip(1), everyElement(isNot(from.first)));
      never.complete();
    });

    test('and one that stops in the middle of its answer', () async {
      OnlineLine.quiet = const Duration(milliseconds: 200);
      final never = Completer<void>();
      answer = (r) async {
        r.response
          ..contentLength = 100
          ..write('sa');
        await r.response.flush();
        await never.future;
      };
      await expectLater(ask(), throwsA(isA<TimeoutException>()));
      expect(line.struggling, isTrue);
      never.complete();
    });

    test('a service in trouble is a line in trouble; one that says no is not', () async {
      answer = (r) async => r.response.statusCode = 403;
      expect((await ask()).status, 403);
      expect(line.struggling, isFalse);
      answer = (r) async => r.response.statusCode = 503;
      expect((await ask()).status, 503);
      expect(line.struggling, isTrue);
    });
  });

  group('what is kept', () {
    final speech = OnlineSpeech.instance;
    final most = OnlineSpeech.most;
    late Directory home;

    setUp(() {
      home = Directory.systemTemp.createTempSync('tomevoice_kept');
      OnlineSpeech.decode = readOpus;
      speech.open(home);
    });
    tearDown(() async {
      await speech.clear();
      OnlineSpeech.most = most;
      OnlineSpeech.decode = OnlineSpeech.readSound;
      home.deleteSync(recursive: true);
    });

    /// A tenth of a second of sound, or [n] of them.
    Uint8List sound([int n = 1]) => Uint8List.fromList([for (var i = 0; i < 4800 * n; i++) i.isEven ? 10 : 0]);

    Future<void> keep(String name, {String? of, int n = 1}) =>
        speech.keep(name, opusOf(sound(n)), of: of, rate: 24000, about: (pcm) => {'frames': pcm.length ~/ 2});

    test('as it came, with what was noted of it, and read back at the rate asked for', () async {
      await keep('one', of: 'a');
      expect(File('${home.path}/${OnlineSpeech.folder}/a/one.ogg').lengthSync(), 4804, reason: 'the bytes that were sent');
      final back = (await speech.find('one', of: 'a', rate: 24000))!;
      expect(back.pcm, sound());
      expect(back.about, {'frames': 2400});
      expect(speech.has('one', of: 'b'), isFalse);
      expect(await speech.find('two', of: 'a', rate: 24000), isNull);
    });

    test('nothing of what cannot be read', () async {
      await expectLater(
        speech.keep('bad', Uint8List.fromList([1, 2, 3, 4, 5, 6]), of: 'a', rate: 24000, about: (_) => 0),
        throwsA(isA<SoundUnread>()),
      );
      expect(Directory('${home.path}/${OnlineSpeech.folder}/a').listSync(), isEmpty);
    });

    test('until its article is finished', () async {
      await keep('one', of: 'a');
      await keep('two', of: 'b');
      await keep('sample');
      expect(await speech.any, isTrue);
      await speech.keepOnly({'b'});
      expect(speech.has('one', of: 'a'), isFalse);
      expect(speech.has('two', of: 'b'), isTrue);
      expect(speech.has('sample'), isTrue, reason: 'a voice tried out, of no article');
    });

    test('or until room is wanted: what was heard longest ago goes, but not what is held for offline', () async {
      OnlineSpeech.most = 3 * 4804;
      await speech.holdFor('held', const OfflineNote(voice: 'v'));
      for (var i = 0; i < 4; i++) {
        await keep('h$i', of: 'held');
      }
      for (var i = 0; i < 4; i++) {
        await keep('s$i', of: 'a');
        File('${home.path}/${OnlineSpeech.folder}/a/s$i.ogg').setLastModifiedSync(DateTime(2026, 1, 1 + i));
      }
      await keep('s4', of: 'a');
      for (var i = 0; i < 100 && speech.has('s0', of: 'a'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(speech.has('s0', of: 'a'), isFalse);
      expect(speech.has('s4', of: 'a'), isTrue, reason: 'heard just now');
      expect([for (var i = 0; i < 4; i++) speech.has('h$i', of: 'held')], everyElement(isTrue));
    });

    test('what is held is known again when the app is opened again', () async {
      await keep('one', of: 'a');
      await speech.holdFor('a', const OfflineNote(voice: 'v', done: true));
      final other = Directory.systemTemp.createTempSync('tomevoice_kept');
      speech.open(other);
      expect(speech.heldFor('a'), isNull);
      speech.open(home);
      expect(speech.heldFor('a')?.voice, 'v');
      expect(speech.heldFor('a')?.done, isTrue);
      await speech.forget('a');
      expect(speech.heldFor('a'), isNull);
      expect(speech.has('one', of: 'a'), isFalse);
      other.deleteSync(recursive: true);
    });

    test('the raw sound of before goes', () async {
      final again = Directory.systemTemp.createTempSync('tomevoice_kept');
      final old = File('${again.path}/cloud_voices/x.pcm')..createSync(recursive: true);
      speech.open(again);
      for (var i = 0; i < 100 && old.parent.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(old.parent.existsSync(), isFalse);
      speech.open(home);
      again.deleteSync(recursive: true);
    });
  });
}
