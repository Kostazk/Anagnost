// The cards at the end of To read: what is next on each of the reading lists.
// The lists are put in the library's folder as they are kept, so nothing is
// asked for here.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/from_your_lists.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/reading_lists.dart';
import 'package:tomevoice_spike/reading_lists_screen.dart';
import 'package:tomevoice_spike/shared_text.dart';

const _long = 'It is the clearest account there is of how the wall was built, by one who was there, and it has been argued with '
    'ever since by everyone who came after. Read it for the second chapter above all, where the stones are counted, and for the '
    'last page, which nobody expects. There is nothing like it on harbours, and little on anything else.';

Map<String, Object?> _piece(String id, String section, String title, {Map<String, Object?> more = const {}, String why = _long}) => {
      'id': id,
      'url': 'https://www.$id.example/page',
      'title': title,
      'authors': [
        {'name': 'Ada Reed'},
      ],
      'content_text': why,
      '_anagnost': {'section': section, ...more},
    };

String _feed(String title, Map<String, String> sections, List<Map<String, Object?>> items) => jsonEncode({
      'title': title,
      '_anagnost': {
        'sections': [
          for (final MapEntry(:key, :value) in sections.entries) {'id': key, 'title': key, 'note': value},
        ],
      },
      'items': items,
    });

final _weekly = _feed('The weekly', {
  'Week of 26 December 2026': 'The conversation this week: whether a wall can be counted. $_long',
}, [
  _piece('a', 'Week of 26 December 2026', 'On walls and those who count them', more: {'minutes': 45, 'endorsed': true}),
  _piece('b', 'Week of 26 December 2026', 'On money', more: {'minutes': 12, 'venue': 'The Post', 'paywalled': true}),
]);
final _course = _feed('A course', {
  'Unit 1: Wind': _long,
  'Unit 2: Stone': '',
}, [
  _piece('c', 'Unit 1: Wind', 'On wind', more: {'venue': 'Harbour News', 'label': 'Essay', 'minutes': 20}),
  _piece('d', 'Unit 1: Wind', 'On gulls', why: 'Short.'),
  _piece('e', 'Unit 2: Stone', 'On stone', why: 'Short.'),
]);
final _works = _feed('Works', {
  'Money': '',
  'Nature': '',
}, [
  _piece('f', 'Money', 'The mill', more: {'label': 'Must', 'kind': 'book', 'wayIn': 'The prize citation', 'whyItMatters': _long}),
  _piece('g', 'Nature', 'The river', more: {'label': 'Must'}),
]);

void main() {
  late Directory tmp;
  late LibraryStore store;
  late ReadingLists lists;

  // The letters of the app itself: what fits in a card is as on a phone.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final family in ['Newsreader', 'Figtree', 'BodoniModa', 'Literata']) {
      final file = File('assets/fonts/$family-Variable.ttf');
      await (FontLoader(family)..addFont(file.readAsBytes().then((b) => ByteData.view(b.buffer)))).load();
    }
  });
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_from_lists');
    store = LibraryStore(tmp);
    lists = ReadingLists.forTests();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void keep(Map<String, String> feeds, {Map<String, List<String>> fresh = const {}, List<String> shut = const []}) =>
      File('${tmp.path}/reading_lists.json').writeAsStringSync(jsonEncode({
        'address': 'https://lists.example/all.opml',
        'checked': '2026-12-20T10:00:00',
        'names': const <Object>[],
        'shut': {for (final s in shut) s: DateTime.now().toIso8601String()},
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

  Future<void> show(
    WidgetTester tester, {
    Set<String> has = const {},
    double width = 393,
    double letters = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view
      ..physicalSize = Size(width, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => lists.open(store));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(brightness: brightness),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
      home: Scaffold(body: ListView(children: [FromYourLists(store: store, has: has, lists: lists)])),
    ));
    await settle(tester);
  }

  Finder words(String s) => find.textContaining(s, findRichText: true);
  double left(WidgetTester tester, String s) => tester.getTopLeft(words(s).first).dx;

  testWidgets('with no lists there is nothing, and a list with nothing left has no card', (tester) async {
    await show(tester);
    expect(find.text('From your lists'), findsNothing);
    keep({'course': _course});
    lists = ReadingLists.forTests();
    final all = {for (final n in 'cde'.split('')) articleIdOf(Uri.parse('https://www.$n.example/page'))};
    await tester.pumpWidget(const SizedBox());
    await show(tester, has: all);
    expect(find.text('From your lists'), findsNothing);
  });

  testWidgets('a card for each list, the new week first, each with where it is and what it fits in', (tester) async {
    keep({'course': _course, 'weekly': _weekly}, fresh: {'weekly': ['b']});
    await show(tester);
    expect(find.text('From your lists'), findsOneWidget);
    expect(left(tester, 'On money'), lessThan(left(tester, 'On wind')));
    expect(find.text('Piece 1 of 2'), findsNWidgets(2));
    for (final said in ['The weekly', 'Week of 26 Dec', 'A course', 'Unit 1 of 2:', 'Wind']) {
      expect(find.text(said), findsOneWidget, reason: said);
    }
    expect(words('New · The Post · 12 min · paywalled'), findsOneWidget);
    expect(words('This week: Whether a wall can be counted.'), findsOneWidget);
    expect(words('The unit: It is the clearest'), findsOneWidget);
    // The one that is paid for is for the browser.
    expect(find.byTooltip('Open b.example'), findsOneWidget);
    expect(find.byTooltip('Add'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a week that has been gone through is after a course', (tester) async {
    keep({'weekly': _weekly, 'course': _course});
    await show(tester, has: {articleIdOf(Uri.parse('https://www.b.example/page')), articleIdOf(Uri.parse('https://www.a.example/page'))});
    expect(words('On wind'), findsOneWidget);
    expect(words('On walls'), findsNothing);
  });

  testWidgets('a work with a way in says what is added', (tester) async {
    keep({'works': _works});
    await show(tester);
    expect(words('Why it matters: It is the clearest'), findsOneWidget);
    expect(words('+ adds a way in: The prize citation'), findsOneWidget);
    expect(find.byTooltip('Add'), findsOneWidget);
    expect(words('Ada Reed · book · must-read'), findsOneWidget);
  });

  testWidgets('a tap opens the list there, and See all the list that is shown', (tester) async {
    keep({'weekly': _weekly, 'course': _course});
    await show(tester);
    await tester.tap(words('On money'));
    await settle(tester);
    ReadingListsScreen page() => tester.widget(find.byType(ReadingListsScreen));
    expect((page().at, page().piece), (Uri.parse('https://lists.example/weekly.json'), 'b'));
    Navigator.of(tester.element(find.byType(ReadingListsScreen))).pop();
    await settle(tester);

    // The next card comes to rest at the left.
    await tester.fling(words('On money'), const Offset(-120, 0), 800);
    await settle(tester);
    final at = tester.getTopLeft(find.text('A course')).dx;
    expect(at, lessThan(120));
    await tester.tap(find.text('See all'));
    await settle(tester);
    expect(page().at, Uri.parse('https://lists.example/course.json'));
  });

  testWidgets('where all the cards fit, See all opens the first', (tester) async {
    keep({'weekly': _weekly, 'course': _course});
    await show(tester, width: 900);
    await tester.tap(find.text('See all'));
    await settle(tester);
    expect(tester.widget<ReadingListsScreen>(find.byType(ReadingListsScreen)).at, Uri.parse('https://lists.example/weekly.json'));
  });

  testWidgets('one that is paid for opens in the browser, and the card goes on', (tester) async {
    keep({'weekly': _weekly});
    await show(tester);
    await tester.tap(find.byTooltip('Open b.example'));
    await settle(tester);
    expect(words('On money'), findsNothing);
    expect(words('On walls'), findsOneWidget);
    expect(find.text('Piece 2 of 2'), findsOneWidget);
  });

  testWidgets('one that could not be added says why, and is tried again', (tester) async {
    keep({'course': _course});
    await show(tester);
    // No address is read in a test.
    await tester.tap(find.byTooltip('Add'));
    await settle(tester);
    expect(find.byTooltip('Try again'), findsOneWidget);
    expect(words('The unit:'), findsNothing);
    expect(find.byType(ReadingListsScreen), findsNothing);
  });

  testWidgets('a site that lets only a browser in has its page opened here', (tester) async {
    keep({'course': _course}, shut: ['c.example']);
    await show(tester);
    expect(find.byTooltip('Open the page'), findsOneWidget);
    expect(words('Opens its page here:'), findsOneWidget);
    expect(words('The unit:'), findsOneWidget);
  });

  for (final (letters, width) in [(1.0, 393.0), (1.6, 393.0), (2.0, 340.0), (1.0, 820.0), (0.85, 1300.0)]) {
    testWidgets('all fits, with letters $letters times as large on $width', (tester) async {
      keep({'weekly': _weekly, 'course': _course, 'works': _works}, shut: ['c.example']);
      await show(tester, letters: letters, width: width, brightness: letters == 1 ? Brightness.dark : Brightness.light);
      expect(tester.takeException(), isNull);
      // Nothing of a card is under its foot.
      final card = tester.getRect(find.ancestor(of: find.text('The weekly'), matching: find.byType(InkWell)).first);
      for (final t in tester.renderObjectList<RenderBox>(find.descendant(
          of: find.ancestor(of: find.text('The weekly'), matching: find.byType(InkWell)).first, matching: find.byType(RichText)))) {
        expect(t.localToGlobal(Offset(0, t.size.height)).dy, lessThanOrEqualTo(card.bottom));
      }
    });
  }
}
