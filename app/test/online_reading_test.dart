// A voice read over the internet, as reading aloud uses it: how much is
// fetched and when, what reads on when the connection goes, and how the
// voice comes back. The voice, its line and the phone's player are stand-ins.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart' show PipelineSettings;
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/cloud_voices.dart' show CloudError;
import 'package:tomevoice_spike/neural_voices.dart' show wavBytes;
import 'package:tomevoice_spike/online_speech.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _online = 'cloud:google:en-GB-Neural2-A';
const _standby = 'neural:am_puck';
const _second = 'cloud:openai:marin';
const _third = 'neural:bm_fable';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding has every HttpClient answer 400.
  HttpOverrides.global = null;
  late Directory dir;
  late _Voices voices;
  final waits = PlaybackScheduler.askAgainAfter;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tomevoice_online');
    voices = _Voices(dir);
    PlaybackScheduler.beforePlay = null;
    PlaybackScheduler.askAgainAfter = const (Duration(milliseconds: 60), Duration(milliseconds: 60));
    OnlineLine.instance.reset();
  });
  tearDown(() {
    PlaybackScheduler.askAgainAfter = waits;
    OnlineLine.instance.reset();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  PlaybackScheduler reading(List<String> sentences,
      {bool standby = true, String voice = _online, List<String> favourites = const []}) {
    final layout = ReadingLayout.build(ingestString(sentences.join('\n\n'), filename: 'online.md'));
    expect([for (final u in layout.units) u.text], sentences);
    final player = PlaybackScheduler(
      service: voices,
      units: layout.units,
      settingsFor: (text) => const PipelineSettings().copyWith(text: text),
      engineIdOf: () => 'test',
      voiceNameOf: () => voice,
      pauseAfter: (_) => 0,
      fallbackVoiceOf: () => 'phone',
      standbyVoiceOf: standby ? () => _standby : null,
      standInsOf: () => favourites,
    );
    addTearDown(player.dispose);
    return player;
  }

  Future<void> until(bool Function() f, String what) async {
    for (var i = 0; i < 1500 && !f(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(f(), isTrue, reason: what);
  }

  /// As [until], with all that is made heard nearly as soon as it is.
  Future<void> heard(bool Function() f, String what) => until(() {
        voices.head = math.max(voices.head, voices.frames - 24000 * 6);
        return f();
      }, what);

  /// Nothing more is made for a while.
  Future<void> still() async {
    for (var had = -1, quiet = 0; quiet < 12;) {
      quiet = had == voices.said.length ? quiet + 1 : 0;
      had = voices.said.length;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  List<String> lines(int n) => [for (var i = 1; i <= n; i++) 'Sentence $i says something short.'];

  test('a minute is ready ahead of the voice, and no more', () async {
    final player = reading(lines(40));
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute ahead');
    await still();
    expect(voices.ahead, lessThan(60 + 2 * _Voices.seconds));
    // Heard on, it is filled up again.
    final had = voices.said.length;
    voices.head += 24000 * 3 * _Voices.seconds;
    await until(() => voices.said.length > had && voices.ahead >= 60, 'filled again');
  });

  test('skipped past what is ready, only where it lands and the minute after it are asked for', () async {
    final player = reading(lines(60));
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute ahead');
    await still();
    voices.network.clear();
    await player.play(40, reuse: true);
    await until(() => voices.ahead >= 60, 'a minute from there');
    await still();
    expect(voices.network.first, 'Sentence 41 says something short.');
    expect(voices.network, isNot(contains('Sentence 40 says something short.')));
    expect(voices.network.length, inInclusiveRange(60 ~/ _Voices.seconds, 60 ~/ _Voices.seconds + 3));
  });

  test('while the connection struggles, three minutes', () async {
    // A request that got nowhere.
    final nobody = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = nobody.port;
    await nobody.close();
    await expectLater(OnlineLine.instance.send('POST', Uri.parse('http://127.0.0.1:$port/'), chars: 10), throwsA(isA<IOException>()));
    expect(OnlineLine.instance.struggling, isTrue);
    final player = reading(lines(60));
    await player.play(0);
    await until(() => voices.ahead >= 180, 'three minutes ahead');
    await still();
    expect(voices.ahead, lessThan(180 + 2 * _Voices.seconds));
  });

  test('as an article is opened, its first sentence or two are fetched, and Play waits for nothing', () async {
    final some = [
      'The first sentence is of a middling length, as they go.',
      'So is the second one, which follows it here.',
      'The third is a good deal longer than either of those, and with it there would be a good deal more than is asked for before Play is pressed.',
      'The fourth.',
    ];
    final player = reading(some);
    await player.makeAhead(0);
    expect(voices.network, some.take(2));
    expect(some.take(2).join().length, lessThan(PlaybackScheduler.openingChars));
    expect(voices.said, isEmpty, reason: 'fetched, and not yet read');
    await player.makeAhead(0);
    expect(voices.network, hasLength(2), reason: 'the page seen again');
    voices.down = true;
    await player.play(0);
    await until(() => voices.said.length >= 2, 'read from what was fetched');
    expect(voices.said.take(2), [(voice: _online, text: some[0]), (voice: _online, text: some[1])]);
  });

  test('of a long first sentence, its first clause is fetched, as Play asks for it', () async {
    const long = 'When the first sentence of an article goes on and on like this one, a reader who has just pressed Play '
        'would wait for the whole of it to be made, which can take a second or two on a slow line, or longer on a train.';
    expect(long.length, greaterThan(PlaybackScheduler.openingChars));
    final player = reading([long, 'And another.']);
    await player.makeAhead(0);
    expect(voices.network, hasLength(1));
    final clause = voices.network.single;
    expect(clause, long.substring(0, firstClauseEnd(long)).trimRight());
    await player.play(0);
    await until(() => voices.said.length >= 3, 'read');
    expect(voices.said.map((s) => s.text).take(2).join(), long);
    expect(voices.network.where((t) => t == clause), hasLength(1), reason: 'not asked for again');
  });

  test('out of reach: what is ready is read, then the natural voice on the phone, and the online one comes back', () async {
    final player = reading(lines(60));
    final notices = <String>[];
    player.notice.addListener(() => notices.add(player.notice.value ?? ''));
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute ahead');
    await still();
    final last = voices.said.length;

    voices.down = true;
    // Half a minute heard: the voice is missed, but not yet by the ear.
    voices.head += 24000 * 30;
    await until(() => voices.refused >= 4, 'asked again, and again');
    await still();
    expect(voices.said, hasLength(last), reason: 'with half a minute in hand nobody else reads');
    expect(notices, isEmpty);

    // Nearly all of it heard.
    voices.head = voices.frames - 24000 * 6;
    await until(() => voices.said.length > last, 'somebody reads on');
    expect(voices.said[last], (voice: _standby, text: 'Sentence ${last + 1} says something short.'));
    await until(() => notices.isNotEmpty, 'said so');
    expect(notices.single, contains('reads on until the voice is back'));

    voices.down = false;
    await until(() => voices.said.last.voice == _online, 'the voice is back');
    await until(() => voices.ahead >= 60, 'a minute ahead of it again');
    // Every sentence once, in order, whoever read it.
    expect(voices.said.map((s) => s.text), lines(60).take(voices.said.length));
  });

  test('back before what is ready runs out, nobody else is heard and nothing is said', () async {
    final player = reading(lines(60));
    final notices = <String>[];
    player.notice.addListener(() => notices.add(player.notice.value ?? ''));
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute ahead');
    await still();
    voices.down = true;
    voices.head += 24000 * 30;
    await until(() => voices.refused >= 4, 'missed');
    voices.down = false;
    await until(() => voices.ahead >= 60, 'a minute ahead again');
    expect(voices.said.map((s) => s.voice).toSet(), {_online});
    expect(notices, isEmpty);
  });

  test("with no natural voice on the phone, the phone's own reads on", () async {
    final player = reading(lines(4), standby: false);
    voices.down = true;
    await player.play(0);
    await until(() => voices.said.isNotEmpty, 'read');
    expect(voices.said.first.voice, 'phone');
  });

  test('what is kept of it is read in it, the connection gone or not', () async {
    final all = lines(12);
    voices.kept.addAll(all.skip(1));
    voices.down = true;
    final player = reading(all);
    await player.play(0);
    await heard(() => voices.said.length == 12, 'all read');
    expect(voices.said.first.voice, _standby);
    expect(voices.said.skip(1).map((s) => s.voice).toSet(), {_online});
  });

  test('a key refused is not asked again: the reading goes on in the other voice', () async {
    voices.refuses = const CloudError('Google did not accept the key.', status: 403, passing: false);
    final player = reading(lines(5));
    await player.play(0);
    await heard(() => voices.said.length == 5, 'all read');
    expect(voices.said.map((s) => s.voice).toSet(), {_standby});
    expect(voices.refused, 1);
    expect(player.notice.value, startsWith('Google did not accept the key.'));
    expect(player.notice.value, endsWith('reads on.'));
  });

  test('the reader\'s next favourite reads on, online or not, when a voice will not', () async {
    voices.out[_online] = const CloudError('Google did not accept the key.', status: 403, passing: false);
    final player = reading(lines(20), favourites: [_online, _second, _third]);
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute of the second is fetched, as of any online one');
    expect(voices.said.map((s) => s.voice).toSet(), {_second});
    expect(voices.said.first.text, lines(1).single, reason: 'nothing left out');

    // That one goes too: the third.
    voices.out[_second] = const CloudError('OpenAI: no credit left.', status: 402, passing: false);
    await heard(() => voices.said.length == 20, 'all read');
    expect(voices.said.last.voice, _third);
    expect(voices.said.map((s) => s.text), lines(20));
  });

  test('with no connection, the next favourite that is on the phone; then the first again', () async {
    final player = reading(lines(60), favourites: [_second, _third]);
    voices.down = true;
    await player.play(0);
    await until(() => voices.said.isNotEmpty, 'somebody reads');
    expect(voices.said.first.voice, _third);
    expect(voices.asked, isNot(contains(_second)), reason: 'not waited for in vain');
    voices.down = false;
    await heard(() => voices.said.last.voice == _online, 'the voice is back');
    expect(voices.said.map((s) => s.text), lines(60).take(voices.said.length));
  });

  test('a stand-in online that is out of reach for a while comes back too', () async {
    voices.out[_online] = const CloudError('Google did not accept the key.', status: 403, passing: false);
    final player = reading(lines(90), favourites: [_second, _third]);
    await player.play(0);
    await until(() => voices.ahead >= 60, 'a minute ahead');
    voices.down = true;
    await heard(() => voices.said.last.voice == _third, 'the one on the phone');
    voices.down = false;
    await heard(() => voices.said.last.voice == _second, 'and back');
    expect(voices.said.map((s) => s.text), lines(90).take(voices.said.length));
  });

  test('a natural voice that cannot speak gives way to the next favourite, not to the phone\'s', () async {
    voices.out[_standby] = StateError('no memory for it');
    final player = reading(lines(3), voice: _standby, favourites: [_standby, _third]);
    await player.play(0);
    await heard(() => voices.said.length == 3, 'all read');
    expect(voices.said.map((s) => s.voice).toSet(), {_third});
  });

  test('a speech engine that does not answer gives way, and its other voices are not tried', () async {
    voices.out['daniel'] = PlatformException(code: 'TTS_TIMEOUT');
    final player = reading(lines(3), voice: 'daniel', favourites: ['daniel', 'lewis', _third]);
    await player.play(0);
    await heard(() => voices.said.length == 3, 'all read');
    expect(voices.said.map((s) => s.voice).toSet(), {_third});
    expect(player.notice.value, contains('did not answer'));
    expect(player.error.value, isNull);

    // Started afresh, it is asked itself.
    voices.out.clear();
    await player.stop();
    await player.play(0);
    await until(() => voices.said.length > 3, 'read again');
    expect(voices.said[3].voice, 'daniel');
  });

  test('with nobody to take over from it, the reading stops and says why', () async {
    voices.out['daniel'] = PlatformException(code: 'TTS_TIMEOUT');
    final player = reading(lines(3), voice: 'daniel', standby: false, favourites: ['daniel', 'lewis']);
    await player.play(0);
    await until(() => player.error.value != null, 'said so');
    expect(player.error.value, PlaybackScheduler.timeoutHint);
    expect(voices.said, isEmpty);
  });
}

/// The voices: each sentence is [seconds] of a quiet hum, at once. The online
/// one keeps what it has said, and says nothing new while the line is [down].
class _Voices extends SpeechService {
  _Voices(this.dir);

  static const seconds = 5;

  final Directory dir;

  /// What was read, in which voice; what the online one was asked for over
  /// the network; and what is kept of it.
  final said = <({String voice, String text})>[];
  final network = <String>[];
  final kept = <String>{};

  bool down = false;
  CloudError? refuses;
  int refused = 0;

  /// What a voice says in place of speaking, and those asked at all.
  final out = <String, Object>{};
  final asked = <String>{};
  final _keptByOthers = <String, Set<String>>{};
  Set<String> _keptBy(String voice) => voice == _online ? kept : _keptByOthers.putIfAbsent(voice, () => {});

  int frames = 0;
  int head = 0;
  int _n = 0;

  /// How many seconds are queued ahead of what is heard.
  double get ahead => (frames - head) / 24000;

  void _ask(String voice, String text) {
    asked.add(voice);
    if (out[voice] case final why?) throw why;
    if (_keptBy(voice).contains(text)) return;
    if (down || refuses != null) {
      refused++;
      throw refuses ?? const CloudError('Could not reach Google Cloud. Check the internet connection.');
    }
    network.add(text);
    _keptBy(voice).add(text);
  }

  @override
  bool keeps(String voiceName, String text) => _keptBy(voiceName).contains(text);

  @override
  Future<void> fetch(String voiceName, String text, {String? previousText, String? nextText}) async => _ask(voiceName, text);

  @override
  Future<Map<String, Object?>> synthesise({
    required String text,
    String? engineId,
    String? voiceName,
    double rate = 1.0,
    double pitch = 1.0,
    bool urgent = true,
    String? previousText,
    String? nextText,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 2));
    if (isOnline(voiceName)) {
      _ask(voiceName!, text);
    } else if (out[voiceName] case final why?) {
      throw why;
    }
    said.add((voice: voiceName ?? '', text: text));
    const n = 24000 * seconds;
    final hum = Float32List(n);
    for (var i = 0; i < n; i++) {
      hum[i] = 0.2 * math.sin(2 * math.pi * 220 * i / 24000);
    }
    final f = File('${dir.path}/s${_n++}.wav')..writeAsBytesSync(wavBytes(hum, 24000));
    return {'wavPath': f.path, 'engineId': 'test', 'rangeEvents': <Object?>[]};
  }

  @override
  Future<int> enqueue(Uint8List pcm, int sampleRate) async {
    final start = frames;
    frames += pcm.length ~/ 2;
    return start;
  }

  /// Creeps on, so as never to seem stuck.
  @override
  Future<int> position({bool raw = false}) async => head = math.min(head + 1, math.max(0, frames - 1));

  @override
  Future<String> requestFocus() async => SpeechService.focusGranted;

  @override
  Future<void> stopPlayback() async {
    frames = 0;
    head = 0;
  }

  @override
  Future<void> pausePlayback() async {}

  @override
  Future<void> resumePlayback() async {}

  @override
  Future<void> cancelSynthesis() async {}

  @override
  Future<void> setVolume(double volume) async {}
}
