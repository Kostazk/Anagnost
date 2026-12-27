// "Keep for offline": the rest of an article fetched in its online voice, by
// a made-up voice service on this machine.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/cloud_voices.dart';
import 'package:tomevoice_spike/keep_offline.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/online_speech.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/secrets.dart';

import 'online_fixtures.dart';

const _voice = 'cloud:google:en-GB-Neural2-A';

/// Google, as far as it is asked here: one voice, and each sentence asked for
/// said in a tenth of a second.
class _Google {
  _Google(this.server) {
    server.listen(_answer);
  }

  final HttpServer server;
  final asked = <String>[];

  /// Answered so many sentences, it is out of reach.
  int? failAfter;

  Future<void> _answer(HttpRequest r) async {
    final body = await utf8.decoder.bind(r).join();
    if (r.uri.path == '/v1/voices') {
      r.response.write(jsonEncode({
        'voices': [
          {'name': 'en-GB-Neural2-A', 'languageCodes': ['en-GB'], 'ssmlGender': 'FEMALE'},
        ],
      }));
    } else if (failAfter != null && asked.length >= failAfter!) {
      r.response.statusCode = 503;
    } else {
      final ssml = ((jsonDecode(body) as Map)['input'] as Map)['ssml'] as String;
      asked.add(ssml.replaceAll(RegExp('<[^>]*>'), ''));
      r.response.write(jsonEncode({'audioContent': base64Encode(opusOf(Uint8List(4800)))}));
    }
    await r.response.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding has every HttpClient answer 400.
  HttpOverrides.global = null;
  final real = CloudVoices.googleApi;
  final waits = KeepOffline.waits;
  final jobs = KeepOffline.instance;
  final speech = OnlineSpeech.instance;
  late Directory tmp;
  late _Google google;
  late LibraryStore store;
  late LibraryEntry entry;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tomevoice_offline');
    Secrets.home = tmp;
    google = _Google(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    CloudVoices.googleApi = 'http://127.0.0.1:${google.server.port}';
    OnlineSpeech.decode = readOpus;
    OnlineLine.instance.reset();
    KeepOffline.waits = const [Duration(milliseconds: 5), Duration(milliseconds: 5)];
    await CloudVoices.instance.open(tmp);
    await CloudVoices.instance.setKey(CloudService.google, 'made-up');
    ListeningPrefs.reset();
    ListeningPrefs.memory.voiceByLanguage['en'] = _voice;
    store = LibraryStore(Directory('${tmp.path}/library')..createSync());
    entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Mill.html',
      bytes: Uint8List.fromList(utf8.encode(
          '<html lang="en"><body>${[for (var i = 1; i <= 30; i++) '<p>The mill by the river turned $i times.</p>'].join()}</body></html>')),
      details: const BookMetadata(title: 'The mill', language: 'en', identifier: 'https://site.test/mill', publisher: 'Site'),
    );
    await store.attached;
  });

  tearDown(() async {
    await CloudVoices.instance.setKey(CloudService.google, null);
    await speech.clear();
    CloudVoices.googleApi = real;
    KeepOffline.waits = waits;
    OnlineSpeech.decode = OnlineSpeech.readSound;
    OnlineLine.instance.reset();
    await google.server.close(force: true);
    Secrets.home = null;
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  test('from the reading place to the end, once; it goes when the article is finished', () async {
    final layout = await store.loadLayout(entry.id);
    final at = layout.units.indexWhere((u) => u.text.contains('turned 11 times'));
    await store.saveCursor(entry.id, cursorOf(layout.units[at]), at / layout.units.length);
    await jobs.keep(store, entry.id, language: 'en');
    expect(jobs.problemOf(entry.id), isNull);
    expect(jobs.isFetching(entry.id), isFalse);
    expect(google.asked.toSet(), {for (var i = 11; i <= 30; i++) 'The mill by the river turned $i times.'});
    expect(google.asked, hasLength(20));
    expect(speech.heldFor(entry.id)?.done, isTrue);
    expect(speech.heldFor(entry.id)?.voice, _voice);
    expect((await speech.kept(of: entry.id)).sentences, 20);

    await store.clearSpeech();
    expect((await speech.kept(of: entry.id)).sentences, 20, reason: 'it is still to be heard');
    await store.markFinished({entry.id});
    await store.clearSpeech();
    expect((await speech.kept(of: entry.id)).sentences, 0);
    expect(speech.heldFor(entry.id), isNull);
  });

  test('out of reach before the end: it says why, keeps what came, and goes on from there', () async {
    google.failAfter = 12;
    await jobs.keep(store, entry.id, language: 'en');
    expect(jobs.problemOf(entry.id), contains('Google Cloud had trouble'));
    final note = speech.heldFor(entry.id)!;
    expect(note.done, isFalse);
    expect((await speech.kept(of: entry.id)).sentences, 12);
    google.failAfter = null;
    await jobs.keep(store, entry.id, language: 'en');
    expect(jobs.problemOf(entry.id), isNull);
    expect(speech.heldFor(entry.id)!.done, isTrue);
    expect(google.asked.toSet(), hasLength(google.asked.length), reason: 'nothing asked for twice');
  });

  test('while the service does not answer, it says it is waiting, and goes on by itself', () async {
    google.failAfter = 12;
    KeepOffline.waits = List.filled(200, const Duration(milliseconds: 5));
    final job = jobs.keep(store, entry.id, language: 'en');
    for (var i = 0; i < 500 && !jobs.phaseOf(entry.id).startsWith('Waiting'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(jobs.phaseOf(entry.id), matches(r'^Waiting for Google Cloud: \d+%$'));
    google.failAfter = null;
    for (var i = 0; i < 500 && jobs.phaseOf(entry.id).startsWith('Waiting'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(jobs.phaseOf(entry.id), startsWith('Fetching for offline'));
    await job;
    expect(jobs.problemOf(entry.id), isNull);
    expect(speech.heldFor(entry.id)!.done, isTrue);
  });

  test('stopped, what came is kept; let go of, it goes', () async {
    final job = jobs.keep(store, entry.id, language: 'en');
    for (var i = 0; i < 500 && google.asked.length < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    jobs.stop(entry.id);
    await job;
    final came = (await speech.kept(of: entry.id)).sentences;
    expect(came, inInclusiveRange(1, 29));
    expect(speech.heldFor(entry.id)!.done, isFalse);
    await jobs.letGo(entry.id);
    expect(speech.heldFor(entry.id), isNull);
    expect((await speech.kept(of: entry.id)).sentences, 0);
  });

  testWidgets("its page says how it stands, in the voice the article is read in", (tester) async {
    Future<void> show(String voice) => tester.pumpWidget(MaterialApp(
          home: Scaffold(body: KeepOfflineRow(store: store, id: entry.id, language: 'en', voice: voice)),
        ));
    await show(_voice);
    expect(find.byType(Text), findsNothing, reason: 'nobody asked for it');
    await tester.runAsync(() => speech.holdFor(entry.id, const OfflineNote(voice: _voice)));
    await tester.pump();
    expect(find.text('Partly kept for offline · go on'), findsOneWidget);
    await tester.runAsync(() => speech.holdFor(entry.id, const OfflineNote(voice: _voice, done: true)));
    await tester.pump();
    expect(find.text('Kept for offline'), findsOneWidget);
    await show('cloud:google:en-GB-Neural2-B');
    expect(find.byType(Text), findsNothing);
  });
}
