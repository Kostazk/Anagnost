// A video's own page: heard in its own voice from there, or told what that
// needs first.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/relayout.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/translated_text.dart';
import 'package:tomevoice_spike/video.dart';
import 'package:tomevoice_spike/youtube_voice.dart';

const _channel = MethodChannel('tomevoice/tts');
const _listen = 'Listen in the video’s voice';
const _wider = 'The video’s voice needs a wider screen';
const _again = 'Get its words again for the video’s voice';
const _original = 'Show the original for the video’s voice';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;

  setUp(() {
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    tmp = Directory.systemTemp.createTempSync('tv_video_page');
    messenger.setMockMethodCallHandler(_channel, (call) async => switch (call.method) {
          'listEngines' => [
              {'name': 'com.google.android.tts', 'label': 'Google TTS'},
            ],
          'listVoices' => const <Object?>[],
          'outputDir' => tmp.path,
          _ => null,
        });
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      final data = call.arguments;
      if (call.method == 'create') {
        messenger.setMockMethodCallHandler(MethodChannel('anagnost/youtube/${(data as Map)['id']}'), (_) async => null);
        return 0;
      }
      if (call.method == 'resize') return {'width': (data as Map)['width'], 'height': data['height']};
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  /// The page of a video, as wide as [width], its words with their [times] or
  /// without; [translated], shown in Greek.
  Future<void> open(WidgetTester tester, {double width = 800, bool times = true, bool translated = false}) async {
    tester.view.physicalSize = Size(width, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LibraryStore store;
    late LibraryEntry entry;
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      entry = await store.importMade(
        id: '0123456789abcdef',
        name: 'Talk.html',
        bytes: Uint8List.fromList(utf8.encode('<html lang="en"><body><h1>By the water</h1>'
            '<p${times ? ' data-at="0:2 5:6"' : ''}>The river still flows. It never stops.</p></body></html>')),
        video: SavedVideo(url: youtubeAddress('abcdefghijk'), seconds: 60, words: true, captions: true),
        details: const BookMetadata(
          title: 'By the water',
          identifier: 'https://www.youtube.com/watch?v=abcdefghijk',
          publisher: 'YouTube',
          language: 'en',
          description: 'From YouTube',
        ),
      );
      await store.attached;
      if (!translated) return;
      await store.keepTranslation(
        entry.id,
        const ArticleTranslation(
          from: 'en',
          to: 'el',
          said: {'The river still flows. It never stops.': 'Το ποτάμι κυλά ακόμη. Δεν σταματά ποτέ.'},
          done: true,
        ),
      );
      await readTranslated(store, entry.id, true);
      entry = (await store.list()).single;
    });
    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: entry)));
    for (var i = 0; i < 100 && find.byIcon(Icons.headphones_rounded).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('it is heard in its own voice from there, and its page is gone back to', (tester) async {
    await open(tester);
    await tester.tap(find.text(_listen));
    for (var i = 0; i < 100 && find.byType(YoutubeVoicePage).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(YoutubeVoicePage), findsOneWidget);
    await tester.tap(find.byTooltip('Back to the article'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(YoutubeVoicePage), findsNothing);
    expect(find.byType(ReaderScreen), findsNothing, reason: 'the text it was read over is closed with it');
    expect(find.text(_listen), findsOneWidget);
    await close(tester);
  });

  testWidgets('on a narrow screen it says what it needs, and has it once the screen is wide', (tester) async {
    await open(tester, width: 420);
    expect(find.text(_wider), findsOneWidget);
    expect(find.text(_listen), findsNothing);
    tester.view.physicalSize = const Size(800, 1400);
    await tester.pump();
    expect(find.text(_listen), findsOneWidget);
    await close(tester);
  });

  testWidgets('read in translation, the button brings the original back first', (tester) async {
    await open(tester, translated: true);
    expect(find.text(_listen), findsNothing);
    await tester.tap(find.text(_original));
    for (var i = 0; i < 100 && find.text(_listen).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text(_listen), findsOneWidget);
    expect(find.text(_original), findsNothing);
    await close(tester);
  });

  testWidgets('saved before the times of its words were kept, it offers to get them', (tester) async {
    await open(tester, times: false);
    expect(find.text(_again), findsOneWidget);
    expect(find.text(_listen), findsNothing);
    await close(tester);
  });
}
