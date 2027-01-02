// The page of the reading lists, and the reason on an article's own page. The lists are put in the library's folder
// as they are kept, so nothing is asked for here.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/reading_lists.dart';
import 'package:tomevoice_spike/reading_lists_screen.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/speech_service.dart' show PickedFile;
import 'package:tomevoice_spike/ui.dart';

const _long = 'It is the clearest account there is of how the wall was built, by one who was there, and it has been argued with '
    'ever since by everyone who came after. Read it for the second chapter above all, where the stones are counted, and for the '
    'last page, which nobody expects. There is nothing like it on harbours, and little on anything else.';

Map<String, Object?> _piece(String id, String section, {String? title, Map<String, Object?> more = const {}, String? why}) => {
      'id': id,
      'url': 'https://www.$id.example/page',
      'title': title ?? 'Piece $id',
      'authors': [
        {'name': 'Ada Reed'},
      ],
      if (why != null) 'content_text': why,
      '_anagnost': {'section': section, ...more},
    };

String _feed(String title, List<String> sections, List<Map<String, Object?>> items) => jsonEncode({
      'title': title,
      'description': 'About $title.',
      '_anagnost': {
        'sections': [
          for (final s in sections) {'id': s, 'title': s},
        ],
      },
      'items': items,
    });

/// What is folded says so at the end of its words.
final _more = find.textContaining(RegExp(r'(^|\s)More$'));
final _less = find.textContaining(RegExp(r'(^|\s)Less$'));

void main() {
  late Directory tmp;
  late LibraryStore store;
  late ReadingLists lists;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_lists_screen');
    store = LibraryStore(tmp);
    lists = ReadingLists.forTests();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void keep(Map<String, String> feeds, {Map<String, List<String>> fresh = const {}, List<String> shut = const []}) =>
      File('${tmp.path}/reading_lists.json').writeAsStringSync(jsonEncode({
        'address': 'https://lists.example/all.opml',
        'checked': '2026-12-20T10:00:00',
        'shut': {for (final s in shut) s: DateTime.now().toIso8601String()},
        'names': [
          for (final n in feeds.keys) {'address': 'https://lists.example/$n.json', 'title': n},
        ],
        'lists': [
          for (final MapEntry(key: n, value: body) in feeds.entries)
            {'address': 'https://lists.example/$n.json', 'body': body, 'fresh': fresh[n] ?? const <String>[]},
        ],
      }));

  /// What is read from the disk, or written to it, between frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  /// [screen], once it has read what it shows.
  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await lists.open(store);
      await store.index();
    });
    await tester.pumpWidget(MaterialApp(home: screen));
    await settle(tester);
  }

  testWidgets('with none, it says what they are and asks for an address', (tester) async {
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('No lists yet'), findsOneWidget);
    await tester.tap(find.text('Put in an address'));
    await settle(tester);
    await tester.enterText(find.byKey(const Key('lists-address')), 'nothing');
    await tester.tap(find.text('Read it'));
    await settle(tester);
    expect(find.textContaining('does not look like an address'), findsOneWidget);
  });

  testWidgets('what is read is counted, also when it was read as another copy', (tester) async {
    keep({
      'weekly': _feed('The weekly', ['Second week'], [
        _piece('a', 'Second week', title: 'On the building of walls'),
        _piece('b', 'Second week', title: 'On money and harbours'),
        _piece('c', 'Second week', title: 'On tides in the north'),
      ]),
    });
    late String id;
    await tester.runAsync(() async {
      final f = File('${tmp.path}/in/walls.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync([for (var i = 0; i < 20; i++) 'Paragraph $i has a few plain words to read.'].join('\n\n'));
      id = (await store.importFile(PickedFile(path: f.path, name: 'On the building of walls.txt'))).id;
    });
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('In your library'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);

    await tester.runAsync(() => store.saveCursor(id, const ReadingCursor(), 1));
    await settle(tester);
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('1 of 3 read'), findsOneWidget);
  });

  testWidgets('a list by its sections, the first open, and what each piece is', (tester) async {
    keep({
      'weekly': _feed('The weekly', ['Second week', 'First week'], [
        _piece('a', 'Second week', title: 'On walls', why: _long, more: {
          'venue': 'Harbour News',
          'published': 'Fall 2026',
          'minutes': 45,
          'label': 'Essay',
          'endorsed': true,
          'endorsedBy': 'Taught, on two courses: Walls at Uni. It won a prize as well.',
          'evidence': [
            {'title': 'The course at Uni', 'url': 'https://uni.example/course'},
          ],
        }),
        _piece('b', 'Second week', title: 'On money', more: {'paywalled': true, 'optional': true}),
        _piece('c', 'Second week', title: 'On tides', more: {'endorsed': true}),
        _piece('d', 'First week', title: 'On gulls'),
      ]),
    });
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('The weekly'), findsOneWidget);
    expect(find.text('About The weekly.'), findsOneWidget);
    expect(find.text('On walls'), findsOneWidget);
    expect(find.text('Harbour News · Fall 2026 · 45 min'), findsOneWidget);
    expect(find.text('Endorsed elsewhere.'), findsOneWidget);
    expect(find.text('ESSAY'), findsOneWidget);
    expect(find.text('NEW'), findsNothing);
    // The one that is paid for is for the browser.
    expect(find.text('PAYWALLED'), findsOneWidget);
    expect(find.text('Open b.example'), findsOneWidget);
    expect(find.text('Add'), findsNWidgets(2));
    expect(find.text('Add all 2'), findsOneWidget);
    expect(find.text('a.example'), findsOneWidget);

    // Who else says so in a few words; which courses, a tap away.
    expect(find.text('Taught, on two courses'), findsOneWidget);
    expect(find.text('The course at Uni'), findsNothing);
    await tester.tap(_more);
    await settle(tester);
    expect(find.text('Taught, on two courses'), findsNothing);
    expect(find.text('Taught, on two courses: Walls at Uni. It won a prize as well.'), findsOneWidget);
    expect(find.text('The course at Uni'), findsOneWidget);

    expect(find.text('On gulls'), findsNothing);
    await tester.tap(find.text('First week'));
    await settle(tester);
    expect(find.text('On gulls'), findsOneWidget);
    await tester.tap(find.text('Second week'));
    await settle(tester);
    expect(find.text('On walls'), findsNothing);
  });

  testWidgets('its name held, a list is called something else', (tester) async {
    keep({
      'weekly': _feed('The weekly', ['Second week'], [_piece('a', 'Second week', title: 'On walls')]),
      'course': _feed('A course', ['Unit 1'], [_piece('b', 'Unit 1', title: 'On tides')]),
    });
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    await tester.longPress(find.text('A course'));
    await settle(tester);
    expect(find.text('Rename the list'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Harbours, a syllabus');
    await tester.tap(find.text('Rename'));
    await settle(tester);
    expect(find.text('Harbours, a syllabus'), findsOneWidget);
    expect(find.text('A course'), findsNothing);
    // Its own name is said, for who wants it back.
    await tester.longPress(find.text('Harbours, a syllabus'));
    await settle(tester);
    expect(find.textContaining('“A course”'), findsOneWidget);
  });

  testWidgets('it comes to what is new, which is marked', (tester) async {
    keep(
      {
        'weekly': _feed('The weekly', ['First week'], [_piece('a', 'First week')]),
        'course': _feed('A course', ['Unit 1', 'Unit 2'], [
          _piece('b', 'Unit 1', title: 'An old one'),
          _piece('c', 'Unit 2', title: 'A new one'),
          _piece('e', 'Unit 2', title: 'Beside it'),
        ]),
      },
      fresh: {
        'course': ['c'],
      },
    );
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('A new one'), findsOneWidget);
    expect(find.text('An old one'), findsNothing);
    // Its part of the list is marked, and it is, among others that are not.
    expect(find.text('NEW'), findsNWidgets(2));
    expect(lists.lists.last.fresh, isEmpty, reason: 'it has been looked at');
    // The other list, a tap away.
    await tester.tap(find.text('The weekly'));
    await settle(tester);
    expect(find.text('Piece a'), findsOneWidget);
  });

  testWidgets('it opens at the piece that was asked for', (tester) async {
    keep({
      'course': _feed('A course', ['Unit 1', 'Unit 2'], [
        for (var i = 0; i < 12; i++) _piece('a$i', 'Unit 1', why: _long),
        for (var i = 0; i < 12; i++) _piece('b$i', 'Unit 2', why: _long),
      ]),
      'weekly': _feed('The weekly', ['First week'], [_piece('w', 'First week')]),
    });
    await show(
      tester,
      ReadingListsScreen(store: store, lists: lists, at: Uri.parse('https://lists.example/course.json'), piece: 'b7'),
    );
    final top = tester.getTopLeft(find.text('Piece b7')).dy;
    expect(top, inInclusiveRange(100, 500), reason: 'near the top, with a little of what is over it');
  });

  testWidgets('when they cannot be read again, what there was stays, with its date', (tester) async {
    keep({
      'weekly': _feed('The weekly', ['First week'], [_piece('a', 'First week')]),
    });
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.textContaining('What is here'), findsNothing);
    // Every address answers a widget's test with an error.
    await tester.tap(find.byTooltip('Look for new ones'));
    // They are kept before it is said, a file's few steps later.
    for (var i = 0; i < 8 && find.textContaining('What is here').evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(find.textContaining('What is here was read on'), findsOneWidget);
    expect(find.textContaining('Dec 20'), findsOneWidget);
    expect(find.text('Piece a'), findsOneWidget);
  });

  testWidgets('of a site that lets only a browser in, the page is offered in place of adding it', (tester) async {
    keep({
      'weekly': _feed('The weekly', ['First week'], [
        _piece('a', 'First week'),
        _piece('b', 'First week'),
        _piece('c', 'First week'),
      ]),
    }, shut: ['b.example']);
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('Add'), findsNWidgets(2));
    expect(find.text('Add all 2'), findsOneWidget);
    expect(find.text('Open the page'), findsOneWidget);
    expect(find.textContaining('b.example lets only a browser in'), findsOneWidget);
    // The phone's own browser is still a tap away.
    expect(find.text('b.example'), findsOneWidget);
  });

  testWidgets('what is in the library is marked, and its page says why it is on the list', (tester) async {
    late LibraryEntry entry;
    await tester.runAsync(() async {
      entry = await store.importMade(
        id: articleIdOf(Uri.parse('https://a.example/page')),
        name: 'On walls.html',
        bytes: utf8.encode('<h1>On walls</h1><p>${'The wall took longer than anyone had thought. ' * 60}</p>'),
      );
    });
    keep({
      'weekly': _feed('The weekly', ['First week'], [
        _piece('a', 'First week', title: 'On walls', why: _long),
        _piece('c', 'First week', title: 'On tides'),
      ]),
    });
    await show(tester, ReadingListsScreen(store: store, lists: lists));
    expect(find.text('In your library'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
    expect(find.textContaining('Add all'), findsNothing);

    await show(tester, Scaffold(body: ListView(children: [WhyReadSection(store: store, entry: entry, lists: lists)])));
    expect(find.text('Why read it'), findsOneWidget);
    expect(find.textContaining('the clearest account'), findsOneWidget);
    expect(find.text('From “The weekly”'), findsOneWidget);
  });

  testWidgets('long words fold, short ones do not', (tester) async {
    await show(
      tester,
      Scaffold(
        body: ListView(children: const [
          FoldedText(_long, key: Key('long'), lines: 2, style: TextStyle(fontSize: 14)),
          FoldedText('Short.', lines: 2, style: TextStyle(fontSize: 14)),
        ]),
      ),
    );
    expect(_more, findsOneWidget);
    final before = tester.getSize(find.byKey(const Key('long'))).height;
    await tester.tap(_more);
    await settle(tester);
    expect(_less, findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('long'))).height, greaterThan(before));
    expect(find.byType(SectionTitle), findsNothing);
  });
}
