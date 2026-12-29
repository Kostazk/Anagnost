// "Copy the text" in the menu of an article's page: all of it on the
// clipboard, under what it is called and where it is from; one too long for
// that goes to the phone's other apps as a file.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/copy_text.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  final copied = <String>[];
  final shared = <Map<Object?, Object?>>[];

  setUp(() {
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    copied.clear();
    shared.clear();
    tmp = Directory.systemTemp.createTempSync('tv_copy');
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'listEngines':
          return [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ];
        case 'listVoices':
          return const <Object?>[];
        case 'outputDir' || 'shareDir':
          return tmp.path;
        case 'shareFile' || 'shareText':
          shared.add(call.arguments as Map);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<(LibraryStore, LibraryEntry)> article(String body) async {
    final store = LibraryStore(tmp);
    final entry = await store.importMade(
      id: '0123456789abcdef',
      name: 'Rice.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body><h1>On rice</h1>$body</body></html>')),
      details: const BookMetadata(
        title: 'On rice',
        authors: ['A. Writer'],
        identifier: 'https://site.test/rice',
        publisher: 'Site',
        description: 'From Site · 9 February 2023',
      ),
    );
    await store.attached;
    return (store, entry);
  }

  testWidgets('all of it is copied from its page', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    late LibraryStore store;
    late LibraryEntry entry;
    await tester.runAsync(() async => (store, entry) = await article(
        '<p>The first words of it are here.</p><h2>Water</h2><p>There is a second part to it.</p>'));
    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: entry)));
    for (var i = 0; i < 100 && find.text('Contents').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byTooltip('Article options'));
    // One frame for the menu to come, the next for it to be all there.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // The menu is long: each of its lines has an icon to find it by.
    final lines = find.byType(PopupMenuItem<String>);
    expect(lines, findsWidgets);
    expect(find.descendant(of: lines, matching: find.byType(Icon)), findsNWidgets(lines.evaluate().length));
    await tester.tap(find.text('Copy the text'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(copied, [
      'On rice\nA. Writer\nSite · 9 February 2023\nhttps://site.test/rice\n\n'
          'The first words of it are here.\n\nWater\n\nThere is a second part to it.',
    ]);
    expect(find.text('The text is copied.'), findsOneWidget);
    expect(shared, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('its name and link are shared from its page, and one with no link has no button for it', (tester) async {
    Future<void> open(LibraryStore store, LibraryEntry entry) async {
      await tester.pumpWidget(MaterialApp(home: BookScreen(key: ValueKey(entry.id), store: store, entry: entry)));
      // The button comes with the text, as Contents does.
      for (var i = 0; i < 100 && find.text('Contents').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Contents'), findsOneWidget);
    }

    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    const body = '<p>The first words of it are here.</p><h2>Water</h2><p>There is a second part to it.</p>';
    late LibraryStore store;
    late LibraryEntry linked, pasted;
    await tester.runAsync(() async {
      (store, linked) = await article(body);
      pasted = await store.importMade(
        id: 'fedcba9876543210',
        name: 'Notes.html',
        bytes: Uint8List.fromList(utf8.encode('<html><body><h1>Notes</h1>$body</body></html>')),
        details: const BookMetadata(title: 'Notes'),
      );
      File('${store.bookDir(pasted.id)}/pasted').writeAsStringSync('');
    });
    await open(store, linked);
    await tester.tap(find.byTooltip('Share'));
    await tester.pump();
    expect(shared, [
      {'text': 'On rice\nhttps://site.test/rice', 'subject': 'On rice'},
    ]);
    await open(store, pasted);
    expect(find.byTooltip('Share'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('one too long for the clipboard is shared as a file', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (c) {
          context = c;
          return const SizedBox();
        }),
      ),
    ));
    await tester.runAsync(() async {
      final (store, entry) = await article('<p>Words.</p>');
      final book = (await store.loadLayout(entry.id)).book;
      final long = book.copyWith(sections: [
        Section(id: 's', index: 0, blocks: [
          for (var i = 0; i < copiedAtMost ~/ 100 + 1; i++) makeBlock(role: BlockRole.paragraph, text: 'word ' * 20),
        ]),
      ]);
      if (context.mounted) await copyArticle(context, entry, long);
    });
    expect(copied, isEmpty);
    expect(shared.single['mime'], 'text/plain');
    final file = File(shared.single['path'] as String);
    expect(file.path, endsWith('On rice - article.txt'));
    expect(file.readAsStringSync(), startsWith('On rice\nA. Writer\n'));
    expect(file.lengthSync(), greaterThan(copiedAtMost));
  });
}
