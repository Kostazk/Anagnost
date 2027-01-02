// Two pages side by side set tight: closer lines, margins of their own, the
// title once, the numbers in the corners and the player between them, on the
// text's page in the reader and on a video's; and the choice of it, beside
// Comfortable, in place of the settings it has no use for.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/listen_sheet.dart';
import 'package:tomevoice_spike/look_rows.dart';
import 'package:tomevoice_spike/page_style.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/player_controls.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_player_bar.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        (call) async => switch (call.method) {
              'launchArgs' => <String, Object?>{},
              'listEngines' || 'listVoices' => <Object?>[],
              _ => null,
            });
  });
  tearDown(() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

  /// The inside screen of a folding phone, as much of it as is under the camera.
  void unfolded(WidgetTester tester, {double height = 780, double width = 723}) {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  ReadingLayout book({int chapters = 2}) {
    final para = List.generate(40, (i) => 'Sentence number $i of the paragraph runs on a little.').join(' ');
    return ReadingLayout.build(ingestString(
      [for (var c = 1; c <= chapters; c++) '# Part $c\n\n${List.filled(20, para).join('\n\n')}'].join('\n\n'),
      filename: 'book.md',
    ));
  }

  PageLook look({required bool tight, bool indent = false}) => PageLook(
        text: TextStyle(fontSize: 19, height: tight ? tightLineHeight : 1.6, color: Colors.black),
        heading: const TextStyle(fontSize: 22, color: Colors.black),
        chapterHeading: const TextStyle(fontSize: 30, color: Colors.brown),
        title: const TextStyle(fontSize: 30, color: Colors.brown),
        label: const TextStyle(fontSize: 11, color: Colors.brown),
        status: const TextStyle(fontSize: 10, color: Colors.grey),
        accent: Colors.brown,
        sentenceWash: Colors.yellow,
        wordWash: Colors.orange,
        textScaler: TextScaler.noScaling,
        justify: false,
        indent: indent || tight,
        margin: 22,
        tight: tight,
      );

  /// The slices of text on the pages shown, and where each is.
  List<(String, Rect)> slices(WidgetTester tester) => [
        for (final e in find
            .descendant(
                of: find.byType(PagedBook),
                matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').isNotEmpty))
            .evaluate())
          ((e.widget as Semantics).properties.label!, tester.getRect(find.byWidget(e.widget))),
      ];

  group('the pages', () {
    late PagedController controller;
    final marked = ValueNotifier<int>(-1);
    final word = ValueNotifier<WordMark>(WordMark.none);
    setUp(() => controller = PagedController());

    Future<void> pump(WidgetTester tester, PageLook look,
        {TextDirection direction = TextDirection.ltr, bool spread = true, double gutter = 0, Size? corner}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PagedBook(
            layout: book(),
            look: look,
            controller: controller,
            startUnit: 0,
            marked: marked,
            word: word,
            chapterName: (c) => 'Part ${c + 1}',
            onPage: (unit, {required byHand}) {},
            onTapMiddle: () {},
            onHold: (item, offset) {},
            pictureOf: (block, size) => SizedBox.fromSize(size: size),
            spread: spread,
            gutter: gutter,
            turn: PageTurn.none,
            textDirection: direction,
            corner: corner,
            bottomInset: look.tight && spread ? tightFoot : 92,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      controller.turn(1);
      await tester.pumpAndSettle();
      // The chapters either side are cut a little later.
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('27 lines a column, in columns of one width beside the fold', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: true));
      final shown = slices(tester);
      final left = shown.where((s) => s.$2.left < 361).toList(), right = shown.where((s) => s.$2.left > 361).toList();
      expect(left.map((s) => s.$2.left).toSet(), {22.0});
      expect(left.map((s) => s.$2.right).toSet(), {359.0});
      expect(right.map((s) => s.$2.left).toSet(), {380.0});
      expect(right.map((s) => s.$2.right).toSet(), {717.0});
      for (final column in [left, right]) {
        expect(column.first.$2.top, 22);
        expect(column.fold(0.0, (h, s) => h + s.$2.height), 27 * 26, reason: 'whole lines, and no gap between paragraphs');
        expect(column.last.$2.bottom, 22 + 27 * 26);
      }
      // The title once, the numbers in the corners.
      expect(find.text('PART 1'), findsOneWidget);
      expect(tester.getTopLeft(find.text('PART 1')).dx, 22);
      final count = tester.widget<Text>(find.textContaining(' / ')).data!;
      expect(count, startsWith('4 / '));
      expect(tester.getRect(find.text('3')).left, 22);
      expect(tester.getRect(find.text(count)).right, 723 - 14);
      for (final number in [find.text('3'), find.text(count)]) {
        expect(tester.getCenter(number).dy, closeTo(780 - tightFoot / 2, 0.5));
      }
      expect(find.textContaining('MIN LEFT'), findsNothing, reason: 'the player says it');
    });

    testWidgets('Comfortable is as it was, with fewer lines', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: false, indent: true));
      final shown = slices(tester);
      expect(shown.map((s) => s.$2.left).toSet(), {22.0, 361.5 + 22});
      expect(shown.map((s) => s.$2.right).toSet(), {361.5 - 22, 723.0 - 22});
      expect(shown.first.$2.top, 30);
      expect(find.text('PART 1'), findsNWidgets(2));
      expect(find.textContaining('MIN LEFT'), findsNWidgets(2));
      for (final (_, at) in shown) {
        expect(at.bottom, lessThanOrEqualTo(780 - 92 - 30));
      }
    });

    testWidgets('one page alone keeps its margins and its foot', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: true), spread: false);
      expect(slices(tester).map((s) => (s.$2.left, s.$2.right)).toSet(), {(22.0, 701.0)});
      expect(find.textContaining('MIN LEFT'), findsOneWidget);
    });

    testWidgets('a hinge has its room, and a wide screen the rest round the two', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: true), gutter: 20);
      Iterable<Rect> on(bool first) => slices(tester).map((s) => s.$2).where((r) => (r.left < tester.view.physicalSize.width / 2) == first);
      expect(on(true).first.right, lessThanOrEqualTo(361.5 - 20));
      expect(on(false).first.left, greaterThanOrEqualTo(361.5 + 20));
      expect(on(true).first.width, on(false).first.width);
      await tester.pumpWidget(const SizedBox());
      controller = PagedController();
      unfolded(tester, width: 1800);
      await pump(tester, look(tight: true));
      expect(on(true).first.width, 720, reason: 'the longest line of these pages');
      expect(on(false).first.left - on(true).first.right, 21);
    });

    testWidgets('a right to left book is their mirror', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: true), direction: TextDirection.rtl);
      expect(slices(tester).map((s) => (s.$2.left, s.$2.right)).toSet(), {(364.0, 701.0), (6.0, 343.0)});
    });

    testWidgets('its text goes round a video in the corner', (tester) async {
      unfolded(tester);
      await pump(tester, look(tight: true), corner: const Size(154, 206));
      final right = slices(tester).where((s) => s.$2.left > 361).toList();
      expect(right.first.$2.top, 22, reason: 'beside it');
      expect(right.first.$2.right, 723 - 154);
      for (final (_, at) in right) {
        expect(at.overlaps(const Rect.fromLTWH(723 - 154, 0, 154, 206)), isFalse);
      }
      expect(right.last.$2.right, 717, reason: 'and under it to the margin');
    });
  });

  testWidgets('their paper is one sheet with the ground round it: no edge down the middle, nor at the top', (tester) async {
    unfolded(tester);
    const paper = BoxDecoration(
      gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFFFFFF), Color(0xFF000000)]),
    );
    const around = EdgeInsets.only(top: 60, bottom: 30);
    final sheet = GlobalKey();
    Future<List<Color>> at(List<Offset> places, {required bool one}) async {
      await tester.pumpWidget(MaterialApp(
        home: RepaintBoundary(
          key: sheet,
          child: DecoratedBox(
            decoration: paper,
            child: Padding(
              padding: around,
              child: PagedBook(
                layout: book(chapters: 1),
                look: look(tight: true),
                controller: PagedController(),
                startUnit: 0,
                marked: ValueNotifier(-1),
                word: ValueNotifier(WordMark.none),
                chapterName: (c) => 'Part ${c + 1}',
                onPage: (unit, {required byHand}) {},
                onTapMiddle: () {},
                onHold: (item, offset) {},
                pictureOf: (block, size) => SizedBox.fromSize(size: size),
                spread: true,
                paper: paper,
                // A scene's wash, which the reader gives with or without one.
                sceneWash: const Color(0xCCFFFFFF),
                oneSheet: one ? around : null,
                bottomInset: tightFoot,
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return (await tester.runAsync(() async {
        final image = await (sheet.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = (await image.toByteData())!;
        image.dispose();
        return [
          for (final p in places)
            Color(0xFF000000 | bytes.getUint32((p.dy.toInt() * 723 + p.dx.toInt()) * 4) >> 8),
        ];
      }))!;
    }

    // Either side of the fold, between the columns; and over the first line and
    // outside the book.
    const places = [Offset(360, 400), Offset(363, 400), Offset(300, 58), Offset(300, 61)];
    int apart(Color a, Color b) => ((a.r - b.r).abs() * 255).round();
    final one = await at(places, one: true);
    expect(apart(one[0], one[1]), lessThan(3));
    expect(apart(one[2], one[3]), lessThan(3));
    final each = await at(places, one: false);
    expect(apart(each[0], each[1]), greaterThan(40), reason: 'as it is seen here with a sheet to each');
  });

  group('in the reader', () {
    Future<void> open(WidgetTester tester) async {
      unfolded(tester);
      ListeningPrefs.memory
        ..pages = true
        ..pageTurn = 'none'
        ..pageLayout = PageLayout.two;
      await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: book())));
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    final capsule = find.byKey(const ValueKey('player-capsule'));

    testWidgets('the player stands between the numbers, clear of the text, and opens', (tester) async {
      ListeningPrefs.memory.tightPages = true;
      await open(tester);
      final at = tester.getRect(capsule);
      expect(at.bottom, 780);
      expect(at.height, tightFoot);
      expect(at.center.dx, closeTo(361.5, 1));
      expect(find.descendant(of: capsule, matching: find.textContaining(' min left')), findsOneWidget);
      for (final (text, where) in slices(tester)) {
        expect(where.bottom, lessThanOrEqualTo(at.top), reason: text);
      }
      expect(tester.getCenter(find.textContaining(' / ')).dy, closeTo(at.center.dy, 0.5));
      // The small disc is a finger's to touch.
      final play = find.descendant(of: capsule, matching: find.byType(PlayButton));
      expect(tester.widget<PlayButton>(play).disc, 32);
      expect(tester.getSize(find.ancestor(of: play, matching: find.byType(GestureDetector)).first), const Size(56, tightFoot));
      await tester.tap(find.byTooltip('Expand player'));
      await tester.pumpAndSettle();
      expect(capsule, findsNothing);
      expect(find.byTooltip('Next sentence'), findsOneWidget);
      // And away again with a tap on the page.
      await tester.tapAt(const Offset(361, 300));
      await tester.pumpAndSettle();
      expect(capsule, findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('the way back beside it leaves it in the middle', (tester) async {
      final away = ValueNotifier(false);
      addTearDown(away.dispose);
      var back = 0;
      unfolded(tester);
      ListeningPrefs.memory.tightPages = true;
      await open(tester);
      final mid = tester.getCenter(capsule);
      // The reader's own, with the page moved away from the voice.
      final bar = tester.widget<ReaderPlayerBar>(find.byType(ReaderPlayerBar));
      await tester.pumpWidget(MaterialApp(
        home: Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            child: ReaderPlayerBar(
              layout: bar.layout,
              cursor: ValueNotifier(0),
              player: bar.player,
              speed: 1,
              voiceLabel: '',
              onPlay: () {},
              onPrevSentence: () {},
              onNextSentence: () {},
              onPrevChapter: () {},
              onNextChapter: () {},
              onSeekInChapter: (_) {},
              onSpeed: () {},
              onVoice: () {},
              onExpand: () {},
              capsule: true,
              expanded: ValueNotifier(false),
              away: away,
              onBack: () => back++,
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getCenter(capsule).dx, closeTo(mid.dx, 1));
      expect(find.byTooltip('Back to reading'), findsNothing);
      away.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getCenter(capsule).dx, closeTo(mid.dx, 1));
      expect(tester.getRect(find.byTooltip('Back to reading')).left, greaterThanOrEqualTo(tester.getRect(capsule).right));
      await tester.tap(find.byTooltip('Back to reading'));
      expect(back, 1);
      await close(tester);
    });

    testWidgets('Comfortable keeps its card, and one page is never tight', (tester) async {
      await open(tester);
      expect(capsule, findsNothing);
      expect(find.byKey(const ValueKey('compact-player-card')), findsOneWidget);
      await close(tester);
      ListeningPrefs.memory.tightPages = true;
      await open(tester);
      expect(capsule, findsOneWidget);
      ListeningPrefs.memory.pageLayout = PageLayout.one;
      ListeningPrefs.memory.save();
      await tester.pumpAndSettle();
      expect(capsule, findsNothing);
      expect(find.byKey(const ValueKey('compact-player-card')), findsOneWidget);
      expect(tester.widget<PagedBook>(find.byType(PagedBook)).look.text.height, ListeningPrefs.memory.lineHeight);
      await close(tester);
    });
  });

  group('the choice', () {
    Future<void> settings(WidgetTester tester, {double width = 723, Widget Function(ListeningPrefs, VoidCallback)? of}) async {
      tester.view.physicalSize = Size(width, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final prefs = ListeningPrefs.memory;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => SingleChildScrollView(
              child: of?.call(prefs, () => set(() {})) ?? ReadingControls(prefs: prefs, onChanged: () => set(() {})),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('is there for two pages, and puts away what tight pages do not use', (tester) async {
      final prefs = ListeningPrefs.memory;
      await settings(tester);
      expect(find.text('Tight').evaluate().length, 1, reason: 'the letter spacing’s');
      await tester.tap(find.text('Two columns'));
      await tester.pumpAndSettle();
      expect(find.text('Line spacing'), findsOneWidget);
      expect(find.text('Paragraphs'), findsOneWidget);
      await tester.tap(find.text('Tight').first);
      await tester.pumpAndSettle();
      expect(prefs.tightPages, isTrue);
      expect(prefs.letterSpacing, 0);
      for (final gone in ['Line spacing', 'Line width', 'Margins', 'Paragraphs']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.text('Letter spacing'), findsOneWidget);
      await tester.tap(find.text('Comfortable').first);
      await tester.pumpAndSettle();
      expect(prefs.tightPages, isFalse);
      expect(find.text('Line spacing'), findsOneWidget);
      // Folded shut there are no two pages to set.
      prefs.tightPages = true;
      await settings(tester, width: 385);
      expect(find.text('Comfortable'), findsNothing);
      expect(find.text('Line spacing'), findsOneWidget);
    });

    testWidgets('and in the first of the reader’s settings', (tester) async {
      ListeningPrefs.memory
        ..pageLayout = PageLayout.two
        ..tightPages = true;
      Widget rows(ListeningPrefs prefs, VoidCallback changed) =>
          LookRows(prefs: prefs, onChanged: changed, onHeld: (_) {});
      await settings(tester, of: rows);
      expect(find.text('Text size'), findsOneWidget);
      expect(find.text('Line spacing'), findsNothing);
      expect(find.text('Margins'), findsNothing);
      ListeningPrefs.memory.tightPages = false;
      await settings(tester, of: rows);
      expect(find.text('Line spacing'), findsOneWidget);
      expect(find.text('Margins'), findsOneWidget);
    });

    test('is kept, and each screen has its own', () {
      final prefs = ListeningPrefs()..useScreen(ScreenKind.large);
      expect(prefs.tightPages, isFalse);
      prefs.tightPages = true;
      expect(ListeningPrefs.fromJson(prefs.toJson()).tightPages, isTrue);
      prefs.useScreen(ScreenKind.small);
      prefs.tightPages = false;
      prefs.useScreen(ScreenKind.large);
      expect(prefs.tightPages, isTrue);
    });

    testWidgets('leaves the text’s size and font, and takes its own lines and paragraphs', (tester) async {
      unfolded(tester);
      final prefs = ListeningPrefs.memory
        ..pageLayout = PageLayout.two
        ..textSize = 20
        ..lineHeight = 1.8;
      late PageStyle style;
      Future<void> set() => tester.pumpWidget(Builder(
            key: UniqueKey(),
            builder: (context) => MaterialApp(home: Builder(builder: (context) {
              style = PageStyle.of(context, prefs);
              return const SizedBox();
            })),
          ));
      await set();
      final (size, font) = (style.look.text.fontSize, style.look.text.fontFamily);
      expect(style.look.text.height, 1.8);
      expect(style.look.indent, isFalse);
      prefs.tightPages = true;
      await set();
      expect((style.look.text.fontSize, style.look.text.fontFamily), (size, font));
      expect(style.look.text.height, tightLineHeight);
      expect(style.look.indent, isTrue);
      expect(prefs.indent, isFalse, reason: 'the reader’s own is as it was');
    });
  });
}
