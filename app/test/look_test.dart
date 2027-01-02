// ignore_for_file: unused_import, avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/ai/ai_keys.dart';
import 'package:tomevoice_spike/article_models_screen.dart';
import 'package:tomevoice_spike/goal_card.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/duplicates.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/merge_sheet.dart';
import 'package:tomevoice_spike/organise_sheets.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/problem_notes.dart';
import 'package:tomevoice_spike/problem_notes_screen.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/tap_log.dart';
import 'package:tomevoice_spike/theme.dart';

const key = ValueKey('shot');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('tomevoice/tts');
  late Directory tmp;
  late LibraryStore store;

  Future<void> begin(WidgetTester tester, Size size) async {
    await tester.runAsync(() async {
      for (final (family, file) in [('Newsreader', 'Newsreader-Variable'), ('Figtree', 'Figtree-Variable'), ('BodoniModa', 'BodoniModa-Variable'), ('Literata', 'Literata-Variable'), ('Doto', 'Doto-Variable'), ('Caveat', 'Caveat-Variable'), ('PirataOne', 'PirataOne-Regular'), ('UncialAntiqua', 'UncialAntiqua-Regular'), ('Almendra', 'Almendra-Regular'), ('Cinzel', 'Cinzel-SemiBold'), ('CormorantGaramond', 'CormorantGaramond-SemiBold'), ('MarcellusSC', 'MarcellusSC-Regular'), ('IMFellEnglish', 'IMFellEnglish-Regular'), ('Unbounded', 'Unbounded-Variable')]) {
        await (FontLoader(family)..addFont(File('assets/fonts/$file.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)))).load();
      }
      final fonts = '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/hostedtoolcache/flutter'}/bin/cache/artifacts/material_fonts';
      final icons = File('$fonts/MaterialIcons-Regular.otf');
      // What a phone falls back on, for the Greek the app's own sans lacks.
      final plain = FontLoader('Roboto');
      for (final w in ['Regular', 'Medium', 'Bold']) {
        plain.addFont(File('$fonts/Roboto-$w.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await plain.load();
      if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(icons.readAsBytes().then((b) => ByteData.view(b.buffer)))).load();
    });
    tmp = Directory.systemTemp.createTempSync('tv_look');
    File('${tmp.path}/libtomevoice_llama_server.so').writeAsStringSync('');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'listEngines' => [{'name': 'com.google.android.tts', 'label': 'Google TTS'}],
          'listVoices' => [
            {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
            {'name': 'el-gr-x-vfz-local', 'locale': 'el-GR', 'quality': 300, 'networkRequired': false, 'installed': true},
          ],
          'outputDir' => tmp.path,
          'localArticlePaths' => <String, String>{'native': tmp.path, 'model': '${tmp.path}/models'},
          _ => null,
        });
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = size * 3;
    debugDisableShadows = false;
  }

  Future<void> settle(WidgetTester tester, [int turns = 40]) async {
    for (var i = 0; i < turns; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    print('shot $name');
    await tester.runAsync(() async {
      final image = await b.toImage(pixelRatio: 2);
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      Directory('look').createSync();
      File('look/$name.png').writeAsBytesSync(data.buffer.asUint8List());
    });
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
    tester.view.reset();
    debugDisableShadows = true;
  }


  const soon = Timeout(Duration(minutes: 2));

  List<String> say(String of, int n) => [for (var i = 0; i < n; i++) 'The $of of harbour number $i was measured twice in year ${1800 + i} by its keeper.'];

  /// A made-up photograph, and a made-up first page of a paper.
  Future<String> drawn(String name, {required bool page}) async {
    final r = ui.PictureRecorder(), c = Canvas(r);
    const w = 600.0, h = 400.0;
    if (page) {
      c.drawRect(const Rect.fromLTWH(0, 0, 400, 560), Paint()..color = Colors.white);
      for (var i = 0; i < 30; i++) {
        c.drawRect(Rect.fromLTWH(40, 60.0 + i * 15, i == 0 ? 260 : 320, i == 0 ? 12 : 4), Paint()..color = const Color(0xFF777777));
      }
    } else {
      c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, h), const [Color(0xFF8FB8D0), Color(0xFFE9C9A0)]));
      c.drawRect(const Rect.fromLTWH(0, 290, w, 110), Paint()..color = const Color(0xFF2F5A6B));
      c.drawRect(const Rect.fromLTWH(150, 80, 24, 220), Paint()..color = const Color(0xFF6B2F2A));
      c.drawRect(const Rect.fromLTWH(90, 80, 300, 18), Paint()..color = const Color(0xFF6B2F2A));
    }
    final image = await r.endRecording().toImage(page ? 400 : 600, page ? 560 : 400);
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final f = File('${tmp.path}/$name.png')..writeAsBytesSync(data.buffer.asUint8List());
    return f.path;
  }

  Future<void> merge(WidgetTester tester, String name, Size size, {bool dark = false}) async {
    await begin(tester, size);
    late List<LibraryEntry> copies;
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      await ListeningPrefs.load(tmp.path);
      Future<LibraryEntry> save(String at, String title, List<String> text, String? site, List<String> by) => store.importMade(
          id: articleIdOf(Uri.parse(at)), name: '$title.html',
          bytes: utf8.encode('<html><body><h1>$title</h1>${[for (final s in text) '<p>$s</p>'].join()}</body></html>'),
          details: BookMetadata(title: title, authors: by, identifier: at, publisher: site, description: 'From ${site ?? 'files'} · 9 February 2023\n$at', dois: const ['10.5555/1.2']));
      final a = await save('https://dl.example.org/doi/abs/10.5555/1.2', 'Tall Harbours: Can a Crane Be Too High?', say('wall', 9), 'Example Library', const ['Ada Reed', 'Ben Hill', 'Cy Moss']);
      final b = await save('https://files.example.net/tall', '3442188.3445922', [...say('wall', 9), ...say('crane', 900)], null, const ['reed']);
      final photo = await drawn('photo', page: false), first = await drawn('first', page: true);
      LibraryEntry with_(LibraryEntry e, Map<String, Object?> more) => LibraryEntry.fromJson({...Map<String, Object?>.from(jsonDecode(jsonEncode(e.toJson())) as Map), ...more});
      copies = [with_(a, {'cover': photo}), with_(b, {'cover': first, 'source': 'pdf', 'site': null})];
    });
    await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        theme: Skin.theme(dark ? Brightness.dark : Brightness.light),
        home: Scaffold(body: Builder(builder: (c) => Column(children: [
          const SizedBox(height: 60),
          TextButton(onPressed: () => askMerge(c, store, copies, why: 'The same DOI'), child: const Text('one')),
        ]))))));
    await settle(tester, 5);
    await tester.tap(find.text('one'));
    await settle(tester);
    await shoot(tester, '$name-window');
    final scroll = find.byType(Scrollable).last;
    await tester.drag(scroll, const Offset(0, -900));
    await settle(tester, 20);
    await shoot(tester, '$name-foot');
    await tester.drag(scroll, const Offset(0, 1200));
    await settle(tester, 10);
    final short = find.textContaining('Example Library');
    if (short.evaluate().isNotEmpty) {
      await tester.tap(short.first);
      await settle(tester, 20);
      await tester.drag(scroll, const Offset(0, -900));
      await settle(tester, 20);
      await shoot(tester, '$name-wrong');
    }
    await end(tester);
  }

  Future<void> foot(WidgetTester tester, String name, Size size, {bool dark = false}) async {
    await begin(tester, size);
    final book = ingestString('# Tall Harbours\n\n${[for (var p = 0; p < 9; p++) say('crane', 4).join(' ')].join('\n\n')}', filename: 'tall.md');
    final layout = ReadingLayout.build(book);
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      await ListeningPrefs.load(tmp.path);
      await store.markListened(layout.book.id);
    });
    await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        theme: Skin.theme(dark ? Brightness.dark : Brightness.light),
        home: ReaderScreen(layout: layout, store: store))));
    await settle(tester);
    final mid = Offset(size.width / 2, size.height / 2);
    final button = find.text('Mark as finished');
    for (var i = 0; i < 12; i++) {
      await tester.dragFrom(mid, const Offset(0, -500));
      await settle(tester, 6);
    }
    await settle(tester, 20);
    await shoot(tester, '$name-foot');
    await tester.tap(button);
    await settle(tester, 60);
    await shoot(tester, '$name-done');
    final star = find.text('Anthology');
    if (star.evaluate().isNotEmpty) await tester.tap(star, warnIfMissed: false);
    await settle(tester, 90);
    await shoot(tester, '$name-star');
    await end(tester);
  }

  Future<void> reader(WidgetTester tester, String name, Size size, {bool dark = false}) async {
    await begin(tester, size);
    final layout = ReadingLayout.build(ingestString('# Tall Harbours\n\n${[for (var p = 0; p < 60; p++) say('crane', 4).join(' ')].join('\n\n')}', filename: 'tall.md'));
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      await ListeningPrefs.load(tmp.path);
      await store.markListened(layout.book.id);
    });
    await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        theme: Skin.theme(dark ? Brightness.dark : Brightness.light),
        home: ReaderScreen(layout: layout, store: store))));
    await settle(tester);
    final mid = Offset(size.width / 2, size.height / 2);
    await tester.dragFrom(mid, const Offset(0, -900));
    await settle(tester, 20);
    await shoot(tester, '$name-bars');
    await tester.tapAt(mid);
    await settle(tester, 20);
    await shoot(tester, '$name-small');
    await tester.dragFrom(mid, const Offset(0, 120));
    await settle(tester, 20);
    await shoot(tester, '$name-full');
    await end(tester);
  }

  Future<void> paper(WidgetTester tester, String name, Size size, {bool dark = false, bool tight = false}) async {
    await begin(tester, size);
    final parts = ['Abstract', '1 What a Harbour Is', '2 Cranes and Their Keepers', '2.1 By Day', '2.2 By Night', '3 What About the Walls?', '4 Conclusion', 'Acknowledgements'];
    final book = ingestString([for (final h in parts) '# $h\n\n${[for (var p = 0; p < 6; p++) say('crane', 4).join(' ')].join('\n\n')}'].join('\n\n'), filename: 'tall.md');
    final layout = ReadingLayout.build(book);
    print('chapters ${layout.chapters.length}');
    await tester.runAsync(() async {
      store = LibraryStore(tmp);
      await ListeningPrefs.load(tmp.path);
    });
    if (tight) ListeningPrefs.memory..pages = true..tightPages = true;
    final start = layout.chapterFirstUnit[layout.chapters.length > 5 ? 5 : 0] + 3;
    await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(debugShowCheckedModeBanner: false,
        theme: Skin.theme(dark ? Brightness.dark : Brightness.light),
        home: ReaderScreen(layout: layout, store: store, initialCursor: cursorOf(layout.units[start])))));
    await settle(tester);
    await shoot(tester, '$name-bars');
    final mid = Offset(size.width / 2, size.height / 2);
    await tester.tapAt(mid);
    await settle(tester, 20);
    await shoot(tester, '$name-small');
    if (!tight) {
      await tester.dragFrom(mid, const Offset(0, -500));
      await settle(tester, 20);
      await shoot(tester, '$name-away');
    }
    await tester.tapAt(mid);
    await settle(tester, 20);
    print([for (final w in tester.widgetList<Text>(find.byType(Text))) if (w.data case final d? when d.length < 60) d]);
    final contents = find.textContaining('WHAT ABOUT THE WALLS?');
    if (contents.evaluate().isNotEmpty) {
      await tester.tap(contents.first, warnIfMissed: false);
      await settle(tester, 30);
      await shoot(tester, '$name-contents');
    }
    await end(tester);
  }

  testWidgets('p1', (t) => paper(t, 'day', const Size(360, 780)), timeout: soon);
  testWidgets('p2', (t) => paper(t, 'night', const Size(411, 900), dark: true), timeout: soon);
  testWidgets('p3', (t) => paper(t, 'wide', const Size(733, 825), tight: true), timeout: soon);
}
