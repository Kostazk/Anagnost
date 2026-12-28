// Cloud voices (OpenAI, Google, Azure) on the reader's own key, against one
// stand-in for all three on this machine: no real key, no money spent.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingLayout, ingestString;
import 'package:tomevoice_spike/cloud_voices.dart';
import 'package:tomevoice_spike/find_voice_screen.dart';
import 'package:tomevoice_spike/listen_sheet.dart';
import 'package:tomevoice_spike/neural_voices.dart' show firstNeuralVoices, wavBytes;
import 'package:tomevoice_spike/online_speech.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/secrets.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/voice_offers.dart';
import 'package:tomevoice_spike/voice_settings_screen.dart';
import 'package:tomevoice_spike/voice_sheet.dart';
import 'package:tomevoice_spike/voice_use.dart';
import 'package:tomevoice_spike/voices.dart';

import 'online_fixtures.dart';

/// The sources [made]'s words come out with, as reading aloud reads them.
List<WordTimingSource> _sources(Map<String, Object?> made, String text) {
  final frames = WavCodec.decode(File(made['wavPath']! as String).readAsBytesSync()).frameCount;
  return [for (final t in SpeechService.decodeTimings(made, frames, text.length).timings) t.source];
}

/// The word timings reading aloud uses for [made].
List<WordTiming> _read(Map<String, Object?> made, String text) =>
    SpeechService.wordTimingsFor(made, WavCodec.decode(File(made['wavPath']! as String).readAsBytesSync()), text);

/// A second of tone between a fifth of a second of silence either side.
Uint8List _speech() {
  const r = CloudVoices.rate;
  final pcm = ByteData(r * 14 ~/ 10 * 2);
  for (var i = r ~/ 5; i < r * 6 ~/ 5; i++) {
    pcm.setInt16(i * 2, i % 100 < 50 ? 4000 : -4000, Endian.little);
  }
  return pcm.buffer.asUint8List();
}

Uint8List _wavOf(Uint8List pcm) {
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, CloudVoices.rate, Endian.little)
    ..setUint32(28, CloudVoices.rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...h.buffer.asUint8List(), ...pcm]);
}

class _Fake {
  _Fake(this.server);

  final HttpServer server;
  int speechAsked = 0;
  Map<String, Object?>? lastJson;
  String? lastSsml;
  String? lastFormat;
  String? lastAuth;

  /// Answered to everything, whatever was asked.
  String? instead;

  /// The key is taken for this many sentences, and refused from then on.
  int? takenFor;
  int refusals = 0;

  /// Google voices listed besides its usual three.
  List<String> more = const [];

  static Future<_Fake> start() async {
    final f = _Fake(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    f.server.listen(f._answer);
    return f;
  }

  String get url => 'http://${server.address.address}:${server.port}';

  Future<void> _answer(HttpRequest req) async {
    final res = req.response;
    final path = req.uri.path;
    final body = await utf8.decoder.bind(req).join();
    final key = req.headers.value('authorization')?.replaceFirst('Bearer ', '') ??
        req.headers.value('ocp-apim-subscription-key') ??
        req.uri.queryParameters['key'];
    lastAuth = key;
    if (instead != null) {
      res.write(instead);
      await res.close();
      return;
    }
    final gone = path.contains('synthesize') && speechAsked >= (takenFor ?? speechAsked + 1);
    if (gone) refusals++;
    if (key != 'good-key' || gone) {
      res.statusCode = path.contains('googleapis') || req.uri.queryParameters.containsKey('key') ? 400 : 401;
      res.write(jsonEncode({
        'error': {'code': 'invalid_api_key', 'message': 'API key not valid. Please pass a valid API key.'},
      }));
      await res.close();
      return;
    }
    if (path == '/v1/models/tts-1') {
      res.write(jsonEncode({'id': 'tts-1'}));
    } else if (path == '/v1/audio/speech') {
      speechAsked++;
      lastJson = (jsonDecode(body) as Map).cast<String, Object?>();
      res.add(lastJson!['response_format'] == 'pcm' ? _speech() : opusOf(_speech()));
    } else if (path == '/v1/voices') {
      res.write(jsonEncode({
        'voices': [
          {'name': 'en-GB-Neural2-A', 'languageCodes': ['en-GB'], 'ssmlGender': 'FEMALE'},
          {'name': 'de-DE-Standard-B', 'languageCodes': ['de-DE'], 'ssmlGender': 'MALE'},
          {'name': 'en-US-Chirp3-HD-Aoede', 'languageCodes': ['en-US'], 'ssmlGender': 'FEMALE'},
          for (final name in more) {'name': name, 'languageCodes': [name.substring(0, 5)], 'ssmlGender': 'MALE'},
        ],
      }));
    } else if (path == '/v1beta1/text:synthesize') {
      speechAsked++;
      lastJson = (jsonDecode(body) as Map).cast<String, Object?>();
      // Plain text (a Chirp voice) has no marks, and Google says no times.
      final ssml = (lastJson!['input'] as Map)['ssml'] as String? ?? '';
      final marks = RegExp(r'<mark name="(w\d+)"/>').allMatches(ssml).map((m) => m.group(1)).toList();
      res.write(jsonEncode({
        'audioContent': base64Encode(
            (lastJson!['audioConfig']! as Map)['audioEncoding'] == 'LINEAR16' ? _wavOf(_speech()) : opusOf(_speech())),
        'timepoints': [
          for (var i = 0; i < marks.length; i++) {'markName': marks[i], 'timeSeconds': 0.2 + i * 0.25},
        ],
      }));
    } else if (path == '/cognitiveservices/voices/list') {
      res.write(jsonEncode([
        {'ShortName': 'en-US-AvaMultilingualNeural', 'DisplayName': 'Ava', 'Locale': 'en-US', 'Gender': 'Female', 'VoiceType': 'Neural'},
        {'ShortName': 'fr-FR-DeniseNeural', 'DisplayName': 'Denise', 'Locale': 'fr-FR', 'Gender': 'Female', 'VoiceType': 'Neural'},
        {'ShortName': 'en-US-Old', 'DisplayName': 'Old', 'Locale': 'en-US', 'VoiceType': 'Standard'},
      ]));
    } else if (path == '/cognitiveservices/v1') {
      speechAsked++;
      lastSsml = body;
      lastFormat = req.headers.value('x-microsoft-outputformat');
      res.add(lastFormat!.startsWith('raw') ? _speech() : opusOf(_speech()));
    } else {
      res.statusCode = 404;
      res.write('{}');
    }
    await res.close();
  }
}

/// Reading aloud with the real online voices, as the app asks for them; a
/// voice on the phone is a hum, and the phone's player is a count.
class _Reads extends SpeechService {
  _Reads(this.dir);

  final String dir;
  final said = <({String voice, String text})>[];
  int frames = 0;
  int head = 0;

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
    final Map<String, Object?> made;
    if (isOnline(voiceName)) {
      made = await CloudVoices.instance.synthesise(voiceName: voiceName!, text: text, speed: rate, outDir: dir, soon: urgent);
    } else {
      final hum = Float32List.fromList([for (var i = 0; i < 24000; i++) 0.2 * math.sin(2 * math.pi * 220 * i / 24000)]);
      final f = File('$dir/hum${said.length}.wav')..writeAsBytesSync(wavBytes(hum, 24000));
      made = {'wavPath': f.path, 'engineId': 'test', 'rangeEvents': <Object?>[]};
    }
    said.add((voice: voiceName ?? '', text: text));
    return made;
  }

  @override
  Future<int> enqueue(Uint8List pcm, int sampleRate) async {
    final start = frames;
    frames += pcm.length ~/ 2;
    return start;
  }

  @override
  Future<int> position({bool raw = false}) async => head = math.min(head + 1, math.max(0, frames - 1));

  @override
  Future<String> requestFocus() async => SpeechService.focusGranted;

  @override
  Future<void> stopPlayback() async => frames = head = 0;

  @override
  Future<void> pausePlayback() async {}

  @override
  Future<void> resumePlayback() async {}

  @override
  Future<void> cancelSynthesis() async {}

  @override
  Future<void> setVolume(double volume) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding has every HttpClient answer 400.
  HttpOverrides.global = null;
  late Directory tmp;
  late _Fake fake;
  final cloud = CloudVoices.instance;
  final real = (CloudVoices.openAiApi, CloudVoices.googleApi, CloudVoices.azureApi);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tomevoice_cloud');
    Secrets.home = tmp;
    fake = await _Fake.start();
    CloudVoices.openAiApi = fake.url;
    CloudVoices.googleApi = fake.url;
    CloudVoices.azureApi = (_) => fake.url;
    OnlineSpeech.decode = readOpus;
    OnlineLine.instance.reset();
    await cloud.open(tmp);
  });

  tearDown(() async {
    for (final s in CloudService.values) {
      await cloud.setKey(s, null);
    }
    await OnlineSpeech.instance.clear();
    OnlineSpeech.decode = OnlineSpeech.readSound;
    CloudVoices.openAiApi = real.$1;
    CloudVoices.googleApi = real.$2;
    CloudVoices.azureApi = real.$3;
    await fake.server.close(force: true);
    Secrets.home = null;
    tmp.deleteSync(recursive: true);
  });

  test('a key is kept only once the service takes it', () async {
    await expectLater(cloud.setKey(CloudService.openai, 'wrong'), throwsA(isA<CloudError>()));
    expect(cloud.hasKey(CloudService.openai), isFalse);
    await cloud.setKey(CloudService.openai, 'good-key');
    expect(cloud.hasKey(CloudService.openai), isTrue);
    expect(cloud.keyHint(CloudService.openai), '…-key');
    expect(cloud.voicesOf(CloudService.openai).map((v) => v.id), contains('nova'));
    expect(isCloud('cloud:openai:nova'), isTrue);
    expect(cloud.byVoiceName('cloud:openai:nova')?.name, 'Nova');
  });

  test('a key it refuses says so, and does not pass by itself', () async {
    try {
      await cloud.setKey(CloudService.google, 'wrong');
      fail('taken');
    } on CloudError catch (e) {
      expect(e.message, contains('Google did not accept the key'));
      expect(e.passing, isFalse);
    }
    expect(CloudVoices.said(CloudService.openai, 429, '{"error":{"code":"insufficient_quota"}}').passing, isFalse,
        reason: 'no money left is not busy');
    expect(CloudVoices.said(CloudService.openai, 429, '{"error":{"code":"rate_limit_exceeded"}}').passing, isTrue);
  });

  test('OpenAI: a sentence made once, told how to read, its words measured from the speech', () async {
    await cloud.setKey(CloudService.openai, 'good-key');
    final out = Directory('${tmp.path}/out')..createSync();
    const text = 'The quick, brown fox.';
    final made = await cloud.synthesise(voiceName: 'cloud:openai:nova', text: text, speed: 1, outDir: out.path);
    expect(fake.lastJson!['model'], 'gpt-4o-mini-tts');
    expect(fake.lastJson!['response_format'], 'opus', reason: 'compressed: a twelfth of it to fetch and to keep');
    expect(fake.lastJson!['instructions'], CloudVoices.defaultStyle);
    final audio = WavCodec.decode(File(made['wavPath']! as String).readAsBytesSync());
    expect(audio.sampleRate, CloudVoices.rate);
    final words = (made['rangeEvents']! as List).cast<Map>();
    expect(words.map((w) => w['start']), [0, 4, 11, 17]);
    // The first word starts where the sound does, and they keep in order
    // within the second of speech.
    expect(words.first['frame'], closeTo(CloudVoices.rate / 5, 300));
    final frames = [for (final w in words) w['frame'] as int];
    expect(frames, orderedEquals([...frames]..sort()));
    expect(frames.last, lessThan(CloudVoices.rate * 6 ~/ 5));
    // Only shared out, so guesses, never lit as said: reading aloud works
    // them out from the pauses in the speech instead, as for a voice that
    // says no word times.
    expect(made['timingsEstimated'], isTrue);
    expect(_sources(made, text), everyElement(WordTimingSource.estimated));
    final read = _read(made, text);
    expect(read, hasLength(4));
    expect(read.map((t) => t.source), everyElement(isIn([WordTimingSource.anchored, WordTimingSource.estimated])));
    expect(read.any((t) => t.source.reliable), isFalse, reason: 'no splice mid-sound on a guess');

    final again = await cloud.synthesise(voiceName: 'cloud:openai:nova', text: text, speed: 1.5, outDir: out.path);
    expect(fake.speechAsked, 1, reason: 'never paid for twice');
    expect(_sources(again, text), everyElement(WordTimingSource.estimated), reason: 'still guesses when kept');

    // Another narration style is another reading.
    await cloud.setOpenAiStyle('Whisper.');
    await cloud.synthesise(voiceName: 'cloud:openai:nova', text: text, speed: 1, outDir: out.path);
    expect(fake.speechAsked, 2);
    expect(fake.lastJson!['instructions'], 'Whisper.');
  });

  test("Google: its voices by language, and each word where Google's marks say", () async {
    await cloud.setKey(CloudService.google, 'good-key');
    final voices = cloud.voicesOf(CloudService.google);
    expect(voices.map((v) => v.id), ['de-DE-Standard-B', 'en-GB-Neural2-A', 'en-US-Chirp3-HD-Aoede']);
    expect(voices[1].name, 'Neural2 A');
    final out = Directory('${tmp.path}/out')..createSync();
    final made = await cloud.synthesise(voiceName: 'cloud:google:en-GB-Neural2-A', text: 'Fish & chips <now>', speed: 1, outDir: out.path);
    final ssml = (fake.lastJson!['input'] as Map)['ssml'] as String;
    expect(ssml, '<speak><mark name="w0"/>Fish <mark name="w1"/>&amp; <mark name="w2"/>chips <mark name="w3"/>&lt;now&gt;</speak>');
    expect((fake.lastJson!['voice'] as Map)['languageCode'], 'en-GB');
    expect((fake.lastJson!['audioConfig'] as Map)['audioEncoding'], 'OGG_OPUS');
    final words = (made['rangeEvents']! as List).cast<Map>();
    expect([for (final w in words) w['frame']], [4800, 10800, 16800, 22800]);
    // Said by Google, so lit word by word.
    expect(made.containsKey('timingsEstimated'), isFalse);
    expect(_sources(made, 'Fish & chips <now>'), everyElement(WordTimingSource.engineReported));
    expect(_read(made, 'Fish & chips <now>').map((t) => t.frameStart), [4800, 10800, 16800, 22800],
        reason: "Google's own times, used as they are");
    final audio = WavCodec.decode(File(made['wavPath']! as String).readAsBytesSync());
    expect(audio.frameCount, CloudVoices.rate * 14 ~/ 10);
  });

  group("Google's voices in Find a voice", () {
    setUp(() async {
      VoiceCatalog.instance
        ..voices = const []
        ..loaded = true;
      fake.more = [
        for (final place in ['de-DE', 'en-AU', 'en-US', 'fr-FR'])
          for (final letter in ['A', 'B', 'C', 'D']) '$place-Wavenet-$letter',
        'en-GB-Chirp3-HD-Algenib', 'en-GB-Standard-B', 'Algenib', 'cmn-CN-Wavenet-A',
        for (var i = 0; i < 9; i++) 'en-GB-Wavenet-${String.fromCharCode(70 + i)}',
      ];
      await cloud.setKey(CloudService.google, 'good-key');
    });

    List<String?> found(String words, {String language = 'en'}) =>
        [for (final v in voicesFor(language, downloads: false)) if (v.matches(words)) v.cloudId];

    test('are found by name, letter, country, accent and how they sound', () {
      expect(found('wavenet d us'), ['en-US-Wavenet-D']);
      expect(found('Wavenet D'), ['en-AU-Wavenet-D', 'en-US-Wavenet-D']);
      expect(found('wavenet d', language: 'fr'), ['fr-FR-Wavenet-D']);
      expect(found('american wavenet'), hasLength(4));
      expect(found('neural woman'), ['en-GB-Neural2-A']);
      expect(found('gravelly british man'), ['en-GB-Chirp3-HD-Algenib']);
      expect(found('klingon'), isEmpty);
      expect(found('wavenet', language: 'zh'), ['cmn-CN-Wavenet-A'], reason: 'Chinese, by another code');
      final all = voiceLanguages();
      expect(all, allOf(contains('zh'), isNot(contains('cmn')), isNot(contains('nb'))));
      expect([for (final l in all) if (languageName(l) == l.toUpperCase()) l], isEmpty, reason: 'said by name');
      expect(voicesFor('en', downloads: false).map((v) => v.cloudId), isNot(contains('Algenib')),
          reason: 'one with no language in its name costs otherwise, and none of it is free');
    });

    test('are grouped by what they cost, and named as people would', () {
      VoiceOffer of(String id) => offerOf('cloud:google:$id')!;
      final algenib = of('en-GB-Chirp3-HD-Algenib');
      expect((algenib.name, algenib.word, algenib.region, algenib.woman), ('Algenib', 'Gravelly', 'GB', false));
      expect(algenib.kind, VoiceKind.newest);
      expect(algenib.sample, 'https://docs.cloud.google.com/static/text-to-speech/docs/audio/en-GB-Chirp3-HD-Algenib.wav');
      expect((of('en-US-Wavenet-D').name, of('en-US-Wavenet-D').kind), ('WaveNet D', VoiceKind.wavenet));
      expect(of('en-GB-Neural2-A').kind, VoiceKind.older);
      expect(of('en-GB-Standard-B').pot, VoicePot.googleWavenet, reason: 'one free amount for both');
    });

    test('the starred ones of a language stand in for the voice in use, in their order', () {
      const us = 'cloud:google:en-US-Wavenet-D';
      const gb = 'cloud:google:en-GB-Wavenet-G';
      const older = 'cloud:google:en-GB-Neural2-A';
      const french = 'cloud:google:fr-FR-Wavenet-D';
      final prefs = ListeningPrefs(starredVoices: {us, french, gb, 'cloud:openai:marin', older});
      expect(standInsFor(prefs, 'en'), [us, gb, older], reason: "none another language's, nor one with no key");
      expect(standInsFor(prefs, 'fr'), [french]);
      orderFavourites(prefs, [older, us]);
      expect(prefs.starredVoices, [older, french, gb, 'cloud:openai:marin', us], reason: 'the others stay where they are');

      // One chosen that is there no more: the next is the voice.
      final c = usualVoiceOf('en', prefs);
      prefs.voiceByLanguage['en'] = 'a-voice-long-gone';
      expect(c.voiceName, older);
      prefs.voiceByLanguage['en'] = us;
      expect(c.voiceName, us);
    });

    testWidgets('those starred are listed in the order they read on in, and dragged into another', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      final prefs = ListeningPrefs.memory;
      const usual = 'cloud:google:en-GB-Chirp3-HD-Algenib';
      const f = 'cloud:google:en-GB-Wavenet-F';
      const g = 'cloud:google:en-GB-Wavenet-G';
      const h = 'cloud:google:en-GB-Wavenet-H';
      prefs.voiceByLanguage['en'] = usual;
      final c = usualVoiceOf('en', prefs);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(onPressed: () => showVoiceSheet(context, c), child: const Text('Voices')),
        ),
      ));
      await tester.tap(find.text('Voices'));
      await tester.pumpAndSettle();
      expect(find.text('Voices you star are kept here, and read on if this one fails.'), findsOneWidget);
      Navigator.of(tester.element(find.text('Find a voice'))).pop();
      await tester.pumpAndSettle();

      // One that would not read on until it is downloaded.
      final away = firstNeuralVoices.firstWhere((v) => v.language == 'en');
      expect(offerOf(away.voiceName)?.here, isFalse);
      prefs.starredVoices.add(away.voiceName);
      await tester.tap(find.text('Voices'));
      await tester.pumpAndSettle();
      expect(find.text('If it fails'), findsNothing);
      expect(find.text('Starred, but still to download: ${away.name}.'), findsOneWidget);
      Navigator.of(tester.element(find.text('Find a voice'))).pop();
      await tester.pumpAndSettle();

      prefs.starredVoices
        ..clear()
        ..addAll([f, usual, g, h]);
      await tester.tap(find.text('Voices'));
      await tester.pumpAndSettle();
      expect(find.text('If it fails, in this order'), findsOneWidget);
      expect(find.textContaining('still to download'), findsNothing);
      double at(String name) => tester.getCenter(find.text(name)).dy;
      final tops = [at('Algenib'), at('WaveNet F'), at('WaveNet G'), at('WaveNet H')];
      expect(tops, [...tops]..sort());
      expect(find.byIcon(Icons.drag_indicator_rounded), findsNWidgets(3), reason: 'not the one in use');

      // The last is dragged above the first.
      final drag = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator_rounded).last));
      final up = at('WaveNet F') - at('WaveNet H') - 20;
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(Offset(0, up / 10));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(prefs.starredVoices, [h, usual, f, g]);
      expect(at('WaveNet H'), lessThan(at('WaveNet F')));

      // Another used: the last one takes its own place among them.
      await tester.tap(find.text('WaveNet F'));
      await tester.pumpAndSettle();
      expect(c.voiceName, f);
      expect(at('WaveNet F'), lessThan(at('WaveNet H')));
      expect(at('Algenib'), inExclusiveRange(at('WaveNet H'), at('WaveNet G')));
      expect(prefs.starredVoices, [h, usual, f, g]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('are heard without being chosen, chosen, and taken back', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      final calls = <MethodCall>[];
      const tts = MethodChannel('tomevoice/tts');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(tts, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
      final prefs = ListeningPrefs.memory;
      const usual = 'cloud:google:en-GB-Chirp3-HD-Algenib';
      prefs.voiceByLanguage['en'] = usual;
      var restarts = 0;
      // An article: what is chosen on one is for them all.
      final controller = ListenController(
        prefs: prefs,
        language: 'en',
        bookId: 'ferry',
        article: true,
        onChanged: ({required bool restart}) => restarts += restart ? 1 : 0,
      );
      await tester.pumpWidget(MaterialApp(home: FindVoiceScreen(controller: controller)));
      await tester.pumpAndSettle();
      // On the accent and the sex of the voice in use, and it first.
      expect(find.text('British'), findsOneWidget);
      expect(find.text('Men'), findsOneWidget);
      expect(find.text('Gravelly, in use'), findsOneWidget);
      expect(find.text('18 free hours left.'), findsOneWidget);
      expect(find.text('WaveNet F'), findsNothing, reason: 'of another pack');
      await tester.tap(find.text('WaveNet'));
      await tester.pumpAndSettle();
      expect(find.text('British'), findsOneWidget, reason: 'the accent goes along');
      expect(find.text('Algenib'), findsNothing);

      await tester.tap(find.byTooltip('Hear WaveNet F'));
      await tester.pump();
      await tester.pump();
      final played = calls.lastWhere((c) => c.method == 'playUrl').arguments as Map;
      expect(played['url'], endsWith('/en-GB-Wavenet-F.wav'), reason: "Google's own recording: nothing is sent for it");
      expect(controller.voiceName, usual);
      expect(find.byTooltip('Hear the next voice'), findsOneWidget);
      await tester.tap(find.byTooltip('Hear the next voice'));
      await tester.pump();
      await tester.pump();
      expect((calls.lastWhere((c) => c.method == 'playUrl').arguments as Map)['url'], endsWith('/en-GB-Wavenet-G.wav'));
      await tester.tap(find.byTooltip('Stop'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Hear the next voice'), findsNothing);

      await tester.tap(find.byTooltip('Star WaveNet G'));
      await tester.pumpAndSettle();
      expect(prefs.starredVoices, {'cloud:google:en-GB-Wavenet-G'});
      expect(controller.voiceName, usual);

      await tester.tap(find.text('WaveNet G'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this voice'));
      await tester.pumpAndSettle();
      expect(controller.voiceName, 'cloud:google:en-GB-Wavenet-G');
      expect(prefs.voiceByLanguage['en'], 'cloud:google:en-GB-Wavenet-G');
      expect(prefs.voiceByBook['ferry'], '', reason: 'it keeps none of its own');
      expect(find.text('WaveNet G is now your English voice'), findsOneWidget);
      expect(restarts, 1);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(controller.voiceName, usual);
      expect(prefs.voiceByBook.containsKey('ferry'), isFalse);

      await tester.enterText(find.byType(TextField), 'klingon');
      await tester.pumpAndSettle();
      expect(find.text('No English voice matches that.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'american d');
      await tester.pumpAndSettle();
      expect(find.text('WaveNet D'), findsOneWidget, reason: 'wherever the choices lead');
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();

      // Whose they are is asked before what they need.
      await tester.tap(find.text('OpenAI'));
      await tester.pumpAndSettle();
      expect(find.text('OpenAI’s voices need a key of your own.'), findsOneWidget);
      expect(find.text('Add a key'), findsOneWidget);
      expect(find.text('Pack'), findsNothing);
      await tester.tap(find.text('Speech engine'));
      await tester.pumpAndSettle();
      expect(find.text('Provider'), findsNothing);
      expect(find.text('No English voice in this speech engine.'), findsOneWidget);
      expect(controller.voiceName, usual, reason: 'looking about chooses nothing');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a voice of another speech engine brings that engine, and Undo takes it back', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      Map<String, Object?> voice(String name) =>
          {'name': name, 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true};
      const tts = MethodChannel('tomevoice/tts');
      final messenger = tester.binding.defaultBinaryMessenger;
      const engines = [
        {'name': 'com.labsii.voices', 'label': 'SC Kokoro'},
        {'name': 'com.other', 'label': 'Other'},
      ];
      messenger.setMockMethodCallHandler(tts, (call) async => switch (call.method) {
            // Asked again when the page is the first to want them.
            'listEngines' => engines,
            'listVoices' => [voice((call.arguments as Map)['engineId'] == 'com.other' ? 'Martha' : 'bm_daniel')],
            _ => null,
          });
      addTearDown(() => messenger.setMockMethodCallHandler(tts, null));
      final catalog = VoiceCatalog.instance;
      addTearDown(() => catalog
        ..engines = const []
        ..engineId = null
        ..voices = const []);
      catalog
        ..engines = engines
        ..engineId = 'com.labsii.voices'
        ..voices = [VoiceInfo.fromMap(voice('bm_daniel'))];
      final prefs = ListeningPrefs.memory..voiceByLanguage['en'] = 'bm_daniel';
      final controller = usualVoiceOf('en', prefs);
      await tester.pumpWidget(MaterialApp(home: FindVoiceScreen(controller: controller)));
      await tester.pumpAndSettle();
      expect(find.text('Speech Central'), findsOneWidget, reason: 'it opens where the voice in use is');
      expect(find.text('Daniel'), findsOneWidget);
      expect(find.text('Where'), findsNothing, reason: 'asked only of the voices of this app');

      await tester.tap(find.text('Other'));
      await tester.pumpAndSettle();
      expect(find.text('Martha'), findsOneWidget);
      expect(find.text('Daniel'), findsNothing);
      expect(catalog.engineId, 'com.labsii.voices', reason: 'only looked at');
      await tester.tap(find.text('Martha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use this voice'));
      await tester.pumpAndSettle();
      expect((catalog.engineId, prefs.engineId, controller.voiceName), ('com.other', 'com.other', 'Martha'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((catalog.engineId, prefs.engineId, controller.voiceName), ('com.labsii.voices', null, 'bm_daniel'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });

    test('articles each kept the voice they were started in: they follow the usual one now', () {
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      final prefs = ListeningPrefs.memory
        ..voiceByLanguage['en'] = 'cloud:google:en-GB-Chirp3-HD-Algenib'
        ..voiceByBook.addAll({
          'old': 'cloud:google:en-US-Wavenet-D',
          'french': 'cloud:google:fr-FR-Wavenet-A',
          'greek': 'cloud:google:en-US-Wavenet-D',
          'book': 'cloud:google:en-US-Wavenet-D',
        });
      followUsualVoice(prefs, {'old': 'en-GB', 'french': 'en', 'greek': 'el', 'new': 'en'});
      expect(prefs.voiceByBook, {
        'old': '',
        'french': 'cloud:google:fr-FR-Wavenet-A',
        'greek': 'cloud:google:en-US-Wavenet-D',
        'book': 'cloud:google:en-US-Wavenet-D',
      });
      expect(
          ListenController(prefs: prefs, language: 'en', bookId: 'old', onChanged: ({required bool restart}) {}).voiceName,
          'cloud:google:en-GB-Chirp3-HD-Algenib');
    });
  });

  group('what is sent is counted, and stops before it costs', () {
    const newest = 'cloud:google:en-US-Chirp3-HD-Aoede';
    const neural = 'cloud:google:en-GB-Neural2-A';
    final use = VoiceUse.instance;
    late String out;

    Future<void> counted(int chirp, {double? limit, bool any = false, String? month}) async {
      File('${tmp.path}/${VoiceUse.file}').writeAsStringSync(jsonEncode({
        'month': month ?? VoiceUse.billedIn(DateTime.now()),
        'sent': {'google.chirp': chirp},
        'spent': <String, Object?>{},
        'limits': {if (any || limit != null) 'google': limit},
      }));
      await use.open(tmp);
    }

    Future<void> say(String voice, String text) => cloud.synthesise(voiceName: voice, text: text, speed: 1, outDir: out);

    setUp(() async {
      out = (Directory('${tmp.path}/out')..createSync()).path;
      await cloud.setKey(CloudService.google, 'good-key');
    });
    tearDown(() => VoiceUse.now = DateTime.now);

    test('by the character, each kind by itself, and once', () async {
      await say(newest, 'Fish and chips.');
      expect(use.sent(VoicePot.googleNewest), 15);
      await say(newest, 'Fish and chips.');
      expect(use.sent(VoicePot.googleNewest), 15, reason: 'kept on the phone, and not sent again');
      await say(neural, 'Fish & chips');
      expect(use.sent(VoicePot.googleNeural), '<speak>Fish &amp; chips</speak>'.length,
          reason: 'Google counts every tag but its marks');
      expect(use.spent(CloudService.google), 0);
      await use.settle();
      await use.open(tmp);
      expect(use.sent(VoicePot.googleNewest), 15, reason: 'kept when the app closes');
      expect(use.since, isNotNull);
    });

    test('one Google never had is not counted', () async {
      final google = CloudVoices.googleApi;
      final shut = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      CloudVoices.googleApi = 'http://127.0.0.1:${shut.port}';
      await shut.close();
      await expectLater(say(newest, 'Nobody home.'), throwsA(isA<CloudError>()));
      CloudVoices.googleApi = google;
      expect(use.sent(VoicePot.googleNewest), 0);
    });

    test("nothing goes past the month's free characters, unless its reader says how much may", () async {
      await counted(979990);
      final before = fake.speechAsked;
      await expectLater(
        say(newest, 'A sentence too many.'),
        throwsA(isA<CloudError>()
            .having((e) => e.passing, 'passing', isFalse)
            .having((e) => e.message, 'message', "This month's free hours of Google's newest voices are used up.")),
      );
      expect(fake.speechAsked, before, reason: 'it was never sent');
      expect(use.stopped(VoicePot.googleNewest, 30), isTrue);
      expect(use.leftLine(VoicePot.googleNewest, 30), 'free hours used up');
      await say(neural, 'The others still read.');

      use.setLimit(CloudService.google, 5);
      await say(newest, 'A sentence too many.');
      expect(use.spent(CloudService.google), closeTo(10 * 30 / 1e6, 1e-9), reason: 'the ten past the free ones');
      expect(use.leftLine(VoicePot.googleNewest, 30), r'about $1.68 an hour');

      // A new month begins with all of it.
      VoiceUse.now = () => DateTime.now().add(const Duration(days: 40));
      expect(use.sent(VoicePot.googleNewest), 0);
      expect(use.spent(CloudService.google), 0);
      expect(use.limitOf(CloudService.google), 5);
      expect(use.since, isNull, reason: 'counted from its first day');
    });

    // All the way, from what Google answers (or the count, before it is
    // asked) to the line on the screen and who reads on.
    for (final (why, line) in [
      ('its key is refused', 'Google did not accept the key. Check it in the Google Cloud console. Kristin reads on.'),
      ('its free hours run out', "This month's free hours of Google's newest voices are used up. Kristin reads on."),
    ]) {
      test('$why in the middle of an article: another voice reads the rest, and nothing is missed', () async {
        final key = why.contains('key');
        final lines = [for (var i = 1; i <= 40; i++) 'Sentence $i says something short.'];
        await counted(key ? 0 : 980000 - 350);
        if (key) fake.takenFor = 10;
        final before = PlaybackScheduler.beforePlay;
        PlaybackScheduler.beforePlay = null;
        addTearDown(() => PlaybackScheduler.beforePlay = before);
        final voices = _Reads(out);
        final player = PlaybackScheduler(
          service: voices,
          units: ReadingLayout.build(ingestString(lines.join('\n\n'), filename: 'hours.md')).units,
          settingsFor: (text) => const PipelineSettings().copyWith(text: text),
          engineIdOf: () => 'test',
          voiceNameOf: () => newest,
          pauseAfter: (_) => 0,
          fallbackVoiceOf: () => 'phone',
          standbyVoiceOf: () => 'neural:en_US-kristin-medium',
        );
        addTearDown(player.dispose);
        await player.play(0);
        for (var i = 0; i < 1500 && voices.said.length < lines.length; i++) {
          voices.head = math.max(voices.head, voices.frames - 24000 * 6);
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(voices.said.map((s) => s.text), lines);
        final google = voices.said.takeWhile((s) => s.voice == newest).length;
        expect(google, 10, reason: 'all that was had of it is read');
        expect(voices.said.skip(google).map((s) => s.voice).toSet(), {'neural:en_US-kristin-medium'});
        expect(player.notice.value, line);
        expect(player.error.value, isNull);
        expect(use.sent(VoicePot.googleNewest), lessThanOrEqualTo(980000));
        expect(use.spent(CloudService.google), 0);
        expect(fake.refusals, key ? inInclusiveRange(1, 3) : 0, reason: 'not asked again and again');
      });
    }

    test("a month is Google's own: it turns at midnight in California", () {
      expect(VoiceUse.billedIn(DateTime.utc(2027, 1, 1, 7, 59)), '2026-12');
      expect(VoiceUse.billedIn(DateTime.utc(2027, 1, 1, 8)), '2027-01');
      expect(VoiceUse.billedIn(DateTime.utc(2027, 7, 1, 6, 59)), '2027-06');
      expect(VoiceUse.billedIn(DateTime.utc(2027, 7, 1, 7)), '2027-07');
    });

    testWidgets('Settings shows it, and where it stops', (tester) async {
      tester.view.physicalSize = const Size(1080, 3400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      await tester.runAsync(() => counted(435556));
      await tester.pumpWidget(const MaterialApp(home: VoiceSettingsScreen()));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('10 free hours left'), findsOneWidget);
      expect(find.text('70 free hours left'), findsOneWidget);
      expect(find.text('Another voice reads on from there. What the same key is used for elsewhere is not counted.'),
          findsOneWidget);
      await tester.tap(find.text(r'Up to $10'));
      await tester.pumpAndSettle();
      expect(use.limitOf(CloudService.google), 10);
      use.setLimit(CloudService.google, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  test('a phone that cannot read compressed speech is sent it raw, header and all, and keeps none of it', () async {
    await cloud.setKey(CloudService.google, 'good-key');
    OnlineSpeech.decode = (_) async => throw StateError('no such decoder');
    final out = Directory('${tmp.path}/out')..createSync();
    const voice = 'cloud:google:en-GB-Neural2-A';
    // (A service of its own in each test: what one phone cannot read is
    // remembered while the app is open.)
    final made = await cloud.synthesise(voiceName: voice, text: 'Fish and chips.', speed: 1, outDir: out.path);
    expect((fake.lastJson!['audioConfig'] as Map)['audioEncoding'], 'LINEAR16');
    expect(WavCodec.decode(File(made['wavPath']! as String).readAsBytesSync()).frameCount, CloudVoices.rate * 14 ~/ 10,
        reason: "the WAV's header not read as sound");
    expect(cloud.keeps(voice, 'Fish and chips.'), isFalse);
    expect((await OnlineSpeech.instance.kept()).sentences, 0);
    await cloud.synthesise(voiceName: voice, text: 'And peas.', speed: 1, outDir: out.path);
    expect(fake.speechAsked, 3, reason: 'not asked for compressed again');
    // Fetched for later it would be paid for, and lost.
    await expectLater(
      cloud.fetch(voiceName: voice, text: 'And vinegar.'),
      throwsA(isA<CloudError>().having((e) => e.passing, 'passing', isFalse)),
    );
    expect(fake.speechAsked, 3);
    cloud.forgetRawOnly();
  });

  test('a sentence wanted twice at once is asked for once', () async {
    await cloud.setKey(CloudService.google, 'good-key');
    final out = Directory('${tmp.path}/out')..createSync();
    const voice = 'cloud:google:en-GB-Neural2-A';
    await Future.wait([
      cloud.fetch(voiceName: voice, text: 'Only once.', of: 'a'),
      cloud.synthesise(voiceName: voice, text: 'Only once.', speed: 1.5, outDir: out.path, of: 'a'),
    ]);
    expect(fake.speechAsked, 1);
    expect(cloud.keeps(voice, 'Only once.', of: 'a'), isTrue);
    expect(cloud.keeps(voice, 'Only once.', of: 'b'), isFalse, reason: 'kept with the article it is in');
  });

  test("a sign-in page in the service's place is the connection's fault, and passes", () async {
    await cloud.setKey(CloudService.google, 'good-key');
    fake.instead = '<html>Welcome to the hotel</html>';
    await expectLater(
      cloud.fetch(voiceName: 'cloud:google:en-GB-Neural2-A', text: 'Hello.'),
      throwsA(isA<CloudError>().having((e) => e.passing, 'passing', isTrue)),
    );
    expect(CloudVoices.said(CloudService.google, 302, '').passing, isTrue);
  });

  test('Azure: the key with its region, neural voices only, the text sent as SSML', () async {
    await expectLater(cloud.setKey(CloudService.azure, 'good-key'), throwsA(isA<CloudError>()), reason: 'no region');
    await cloud.setKey(CloudService.azure, 'good-key', region: 'West Europe');
    expect(cloud.azureRegion, 'westeurope');
    expect(cloud.voicesOf(CloudService.azure).map((v) => v.name), ['Ava', 'Denise']);
    final out = Directory('${tmp.path}/out')..createSync();
    await cloud.synthesise(voiceName: 'cloud:azure:en-US-AvaMultilingualNeural', text: "Tom's <b> line", speed: 1, outDir: out.path);
    expect(fake.lastSsml, "<speak version='1.0' xml:lang='en-US'><voice name='en-US-AvaMultilingualNeural'>Tom&apos;s &lt;b&gt; line</voice></speak>");
  });

  test("Azure's words are guesses: its SSML has no marks", () async {
    await cloud.setKey(CloudService.azure, 'good-key', region: 'westeurope');
    final out = Directory('${tmp.path}/out')..createSync();
    const text = 'One more line.';
    final made = await cloud.synthesise(voiceName: 'cloud:azure:en-US-AvaMultilingualNeural', text: text, speed: 1, outDir: out.path);
    expect(made['timingsEstimated'], isTrue);
    expect(_sources(made, text), everyElement(WordTimingSource.estimated));
  });

  test('Google Chirp: plain text, no marks, so its words are guesses, even kept from before', () async {
    await cloud.setKey(CloudService.google, 'good-key');
    final out = Directory('${tmp.path}/out')..createSync();
    const text = 'A Chirp voice reads.';
    const voice = 'cloud:google:en-US-Chirp3-HD-Aoede';
    final made = await cloud.synthesise(voiceName: voice, text: text, speed: 1, outDir: out.path);
    expect((fake.lastJson!['input'] as Map)['text'], text);
    expect(fake.lastJson!.containsKey('enableTimePointing'), isFalse);
    expect(made['timingsEstimated'], isTrue);
    expect(_sources(made, text), everyElement(WordTimingSource.estimated));

    // Kept by an older version, as the words alone: still guesses.
    final kept = Directory('${tmp.path}/${OnlineSpeech.folder}')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(kept, hasLength(1));
    final words = (jsonDecode(kept.single.readAsStringSync()) as Map)['words'];
    kept.single.writeAsStringSync(jsonEncode(words));
    final old = await cloud.synthesise(voiceName: voice, text: text, speed: 1, outDir: out.path);
    expect(fake.speechAsked, 1, reason: 'read from what was kept');
    expect(_sources(old, text), everyElement(WordTimingSource.estimated));
    expect((old['rangeEvents']! as List).length, 4);
  });

  test('prices: a tenth of ElevenLabs or less', () {
    expect(cloudDollarsPerMillion(CloudService.google, 'en-US-Standard-A'), 4);
    expect(cloudDollarsPerMillion(CloudService.google, 'el-GR-Wavenet-B'), 4);
    expect(cloudDollarsPerMillion(CloudService.google, 'en-GB-Neural2-A'), 16);
    expect(cloudDollarsPerMillion(CloudService.google, 'en-US-Chirp3-HD-Aoede'), 30);
    expect(cloudDollarsPerMillion(CloudService.openai, 'nova', model: OpenAiModel.hd), 30);
    expect(cloudDollarsPerMillion(CloudService.azure, 'en-US-AvaNeural'), 15);
  });
}
