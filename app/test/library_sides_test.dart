// The library's two sides, Ideas and Literature: each with its own pages, one
// tap apart; and what goes from one to the other.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/book_card.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/main.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

/// The phone's cover screen, and the same phone unfolded.
const _cover = Size(1080, 2340), _unfolded = Size(2200, 2480);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late List<Map<String, Object?>> picked;

  setUp(() {
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    LibraryStore.secretOpen.value = false;
    picked = [];
    tmp = Directory.systemTemp.createTempSync('tv_sides');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'launchArgs' => <String, Object?>{},
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => const [],
        'pickDocuments' => picked,
        'outputDir' => tmp.path,
        _ => null,
      };
    });
  });

  tearDown(() {
    ListeningPrefs.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  var n = 0;
  Map<String, Object?> book(
    String title, {
    double progress = 0,
    String source = 'html',
    int words = 4000,
    String? site = 'Aeon',
    bool literature = false,
    bool video = false,
    List<String> tags = const [],
  }) =>
      {
        'id': 'b${(++n).toString().padLeft(15, '0')}',
        'title': title,
        'authors': const <String>[],
        'source': source,
        'wordCount': words,
        if (site != null) 'site': site,
        'sourcePath': '',
        'addedAt': DateTime(2026, 1, 1, 0, n).toIso8601String(),
        if (progress > 0) 'openedAt': DateTime(2026, 2, 1, 0, n).toIso8601String(),
        'cursor': {'sectionIndex': 0, 'blockIndex': 0, 'sentenceIndex': 0},
        'progress': progress,
        'language': 'en',
        'category': 'reading',
        'series': '',
        if (literature) 'literature': true,
        if (video) 'video': {'url': 'https://www.youtube.com/watch?v=abcdefghijk', 'seconds': 60, 'words': true},
        if (tags.isNotEmpty) 'tags': tags,
      };

  Future<void> io(WidgetTester tester, bool Function() until) async {
    final waited = Stopwatch()..start();
    while (!until() && waited.elapsed < const Duration(seconds: 20)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpLibrary(WidgetTester tester, List<Map<String, Object?>> books,
      {Size size = _unfolded, String prefs = ''}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    File('${tmp.path}/prefs.json').writeAsStringSync('{"gridView": false$prefs}');
    File('${tmp.path}/library.json').writeAsStringSync(jsonEncode({
      'categories': [
        {'id': 'reading', 'name': 'Reading'},
      ],
      'defaultCategory': 'reading',
      'books': books,
    }));
    await tester.pumpWidget(const SpikeApp());
    await io(tester, () => find.byType(BookRow).evaluate().isNotEmpty);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  List<String> shelf(WidgetTester tester) =>
      [for (final r in tester.widgetList<BookRow>(find.byType(BookRow))) r.entry.title];

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<List<LibraryEntry>> kept(WidgetTester tester) async =>
      (await tester.runAsync(() => LibraryStore(tmp).list(all: true)))!;

  Finder menuOf(String title) =>
      find.descendant(of: find.widgetWithText(BookRow, title), matching: find.byIcon(Icons.more_vert_rounded));

  /// The number on the page called [name].
  Finder count(String name, String n) =>
      find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(Row)).first, matching: find.text(n));

  List<Map<String, Object?>> library() => [
        book('An Essay'),
        book('A Thread', site: 'X', words: 300),
        book('An Essay Begun', progress: 0.3),
        book('A Talk', site: 'YouTube', video: true),
        book('A Reading of Poe', site: 'YouTube', video: true, literature: true),
        book('A Long Story', words: 9000, literature: true),
        book('A Novel', source: 'epub', site: null, words: 90000, literature: true),
        book('A Poem Read', words: 300, literature: true, progress: 1),
      ];

  testWidgets('both names at the top, each side with its own pages, groups and numbers', (tester) async {
    await pumpLibrary(tester, library());
    expect(find.text('Library'), findsNothing);
    expect(find.text('Ideas'), findsOneWidget);
    expect(find.text('Literature'), findsOneWidget);
    expect(shelf(tester), ['An Essay Begun'], reason: 'opens on Ideas, on what is started');
    await tap(tester, find.text('To read'));
    expect(shelf(tester), ['A Thread', 'An Essay', 'A Talk']);
    expect([for (final g in ['Short', 'Essays', 'Videos']) find.text(g).evaluate().length], [1, 1, 1]);

    await tap(tester, find.text('Literature'));
    expect(shelf(tester), ['A Reading of Poe', 'A Long Story', 'A Novel'], reason: 'nothing is started here');
    expect([for (final g in ['Recordings', 'Poems and stories', 'Books']) find.text(g).evaluate().length], [1, 1, 1]);
    expect(find.text('Essays'), findsNothing);
    for (final (name, n) in [('To read', '3'), ('Started', '0'), ('Finished', '1')]) {
      expect(count(name, n), findsOneWidget, reason: name);
    }
    await tap(tester, find.text('Finished'));
    expect(shelf(tester), ['A Poem Read']);

    await tap(tester, find.text('Ideas'));
    expect(shelf(tester), ['A Thread', 'An Essay', 'A Talk'], reason: 'on the page it was left on');
    await tap(tester, find.text('Literature'));
    expect(shelf(tester), ['A Poem Read']);
    await finish(tester);
  });

  testWidgets('it opens on the side it was left on', (tester) async {
    await pumpLibrary(tester, library(), prefs: ', "inLiterature": true');
    expect(shelf(tester), contains('A Novel'));
    await tap(tester, find.text('Ideas'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await finish(tester);
    expect(ListeningPrefs.loaded!.inLiterature, isFalse);
  });

  testWidgets('but on Ideas while there is nothing in Literature', (tester) async {
    await pumpLibrary(tester, [book('An Essay')], prefs: ', "inLiterature": true');
    expect(shelf(tester), ['An Essay']);
    await finish(tester);
  });

  testWidgets('on the cover screen the one name, and both behind its arrow', (tester) async {
    await pumpLibrary(tester, library(), size: _cover);
    expect(find.text('Ideas'), findsOneWidget);
    expect(find.text('Literature'), findsNothing);
    await tap(tester, find.text('Ideas'));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tap(tester, find.text('Literature'));
    expect(find.text('Ideas'), findsNothing);
    expect(find.text('Literature'), findsOneWidget);
    expect(shelf(tester), contains('A Long Story'));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('one is moved from its menu, with an Undo; and several held, in one go', (tester) async {
    await pumpLibrary(tester, library());
    await tap(tester, find.text('To read'));
    await tester.tap(menuOf('A Talk'));
    await io(tester, () => find.text('Move to Literature').evaluate().isNotEmpty);
    await tester.tap(find.text('Move to Literature'));
    await io(tester, () => !shelf(tester).contains('A Talk'));
    expect(find.text('Moved to Literature.'), findsOneWidget);
    expect((await kept(tester)).singleWhere((e) => e.title == 'A Talk').literature, isTrue);
    await tester.tap(find.text('Undo'));
    await io(tester, () => shelf(tester).contains('A Talk'));

    await tester.longPress(find.widgetWithText(BookRow, 'A Thread'));
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(BookRow, 'A Talk'));
    await tester.tap(find.byTooltip('Move to Literature'));
    await io(tester, () => shelf(tester).length == 1);
    expect(find.text('2 moved to Literature.'), findsOneWidget);
    await tap(tester, find.text('Literature'));
    expect(shelf(tester), containsAll(['A Talk', 'A Thread']));

    // Its groups are this side's.
    await tester.tap(menuOf('A Thread'));
    await io(tester, () => find.text('Change its group…').evaluate().isNotEmpty);
    expect(find.text('In Poems and stories'), findsOneWidget);
    expect(find.text('Move to Ideas'), findsOneWidget);
    await tap(tester, find.text('Change its group…'));
    expect(find.text('Essays'), findsNothing);
    await tester.tap(find.text('Books').last);
    await io(tester, () => find.text('Moved to Books.').evaluate().isNotEmpty);
    await finish(tester);
  });

  testWidgets('on the cover screen the bar over what is held has room for it all', (tester) async {
    await pumpLibrary(tester, library(), size: const Size(990, 2340));
    await tester.longPress(find.byType(BookRow).first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Move to Literature'), findsOneWidget);
    expect(find.byTooltip('Remove').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('empty, it offers what may be literature, none of it ticked', (tester) async {
    await pumpLibrary(tester, [
      book('An Essay'),
      book('A Sonnet for the River', words: 200),
      book('A Talk', site: 'YouTube', video: true),
      book('A Novel', source: 'epub', site: null, words: 90000),
    ]);
    await tap(tester, find.text('Literature'));
    expect(find.text('Nothing in Literature yet'), findsOneWidget);
    await tap(tester, find.text('Pick from Ideas'));
    expect([
      for (final t in tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile))) ((t.title! as Text).data, t.value),
    ], [
      ('A Talk', false),
      ('A Sonnet for the River', false),
      ('A Novel', false),
    ]);
    await tap(tester, find.text('A Novel'));
    await tap(tester, find.text('A Sonnet for the River'));
    await tester.tap(find.text('Move 2 to Literature'));
    await io(tester, () => find.byType(BookRow).evaluate().isNotEmpty);
    expect(shelf(tester), ['A Sonnet for the River', 'A Novel'], reason: 'on show, where they went');
    expect({for (final e in await kept(tester)) if (e.literature) e.title}, {'A Novel', 'A Sonnet for the River'});
    await finish(tester);
  });

  testWidgets('what is added from Literature goes there, and from Ideas to Ideas', (tester) async {
    await pumpLibrary(tester, library());
    Future<void> add(String name) async {
      final f = File('${tmp.path}/incoming/$name.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('The story called $name has words to read. Another sentence comes after it.');
      picked = [
        {'path': f.path, 'name': '$name.txt'},
      ];
      await tester.tap(find.byTooltip('Add books'));
      await io(tester, () => find.text('Books on this phone').evaluate().isNotEmpty);
      await tester.tap(find.text('Books on this phone'));
      await io(tester, () => find.byTooltip('Add books').hitTestable().evaluate().isEmpty && find.text('Read').evaluate().isNotEmpty);
      await tester.binding.handlePopRoute();
      await io(tester, () => find.byTooltip('Add books').hitTestable().evaluate().isNotEmpty);
    }

    await add('Harbour');
    await tap(tester, find.text('Literature'));
    await add('Lighthouse');
    final now = await kept(tester);
    LibraryEntry called(String name) => now.singleWhere((e) => e.title.contains(name));
    expect(called('Harbour').literature, isFalse);
    expect(called('Lighthouse').literature, isTrue);
    await finish(tester);
  });

  testWidgets('a search looks through both', (tester) async {
    await pumpLibrary(tester, library());
    await tap(tester, find.byTooltip('Search'));
    for (final (words, found) in [('thread', 'A Thread'), ('long story', 'A Long Story')]) {
      await tester.enterText(find.byType(TextField), words);
      await tester.pumpAndSettle();
      expect(shelf(tester), [found]);
    }
    await finish(tester);
  });

  testWidgets('one’s own shelves have no sides', (tester) async {
    await pumpLibrary(tester, [book('An Essay'), book('A Story', literature: true)],
        prefs: ', "byProgress": false, "inLiterature": true');
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Literature'), findsNothing);
    expect(find.text('Reading'), findsOneWidget);
    expect(shelf(tester), ['A Story', 'An Essay']);
    await finish(tester);
  });
}
