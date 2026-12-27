// Cloud voices (OpenAI, Google, Azure) on the reader's own key, against one
// stand-in for all three on this machine: no real key, no money spent.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_spike/cloud_voices.dart';
import 'package:tomevoice_spike/listen_sheet.dart';
import 'package:tomevoice_spike/online_speech.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/secrets.dart';
import 'package:tomevoice_spike/speech_service.dart';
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
    if (key != 'good-key') {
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

  group("Google's voices in the list of voices", () {
    setUp(() async {
      fake.more = [
        for (final place in ['de-DE', 'en-AU', 'en-US', 'fr-FR'])
          for (final letter in ['A', 'B', 'C', 'D']) '$place-Wavenet-$letter',
        for (var i = 0; i < 50; i++) 'it-IT-Made-Up-$i',
      ];
      await cloud.setKey(CloudService.google, 'good-key');
    });

    List<String> found(String words) =>
        [for (final v in findKeyVoices(words, language: 'en')) v.voiceName.replaceFirst('cloud:google:', '')];

    test('are found by name, letter, country, accent and service, the language of the article first', () {
      expect(found('wavenet d us'), ['en-US-Wavenet-D']);
      expect(found('Wavenet D'), ['en-AU-Wavenet-D', 'en-US-Wavenet-D', 'de-DE-Wavenet-D', 'fr-FR-Wavenet-D']);
      expect(found('wavenet a').first, 'en-AU-Wavenet-A', reason: 'not every one, for "a million characters"');
      expect(found('wavenet a'), hasLength(4));
      expect(found('american wavenet'), hasLength(4));
      expect(found('neural female'), ['en-GB-Neural2-A']);
      expect(found('wavenet male'), hasLength(16));
      expect(found('google'), hasLength(69));
      // Half typed.
      expect(found('waven'), hasLength(16));
      expect(found('klingon'), isEmpty);
      expect(found('  '), isEmpty);
    });

    testWidgets('are picked where they are found', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      ListeningPrefs.reset();
      addTearDown(ListeningPrefs.reset);
      VoiceCatalog.instance
        ..voices = const []
        ..loaded = true;
      final controller = ListenController(
          prefs: ListeningPrefs.memory, language: 'en', onChanged: ({required bool restart}) {});
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => TextButton(
            onPressed: () => showVoicePicker(context, controller),
            child: const Text('Open the picker'),
          ))));
      await tester.tap(find.text('Open the picker'));
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      await tester.enterText(field, 'italian');
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(find.textContaining('And 10 more.'), find.byType(ListView).last, const Offset(0, -400));
      await tester.enterText(field, 'klingon');
      await tester.pumpAndSettle();
      expect(find.textContaining('No voice or language goes by'), findsOneWidget);
      await tester.enterText(field, 'wavenet d us');
      await tester.pumpAndSettle();
      expect(find.text('Wavenet D'), findsOneWidget);
      expect(find.byType(ListView), findsOneWidget, reason: 'no empty row of languages over it');
      await tester.tap(find.text('Wavenet D'));
      await tester.pumpAndSettle();
      expect(controller.voiceName, 'cloud:google:en-US-Wavenet-D');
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
