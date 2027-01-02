// The sentence being read lit on a PDF's real pages: where it is found, how
// it is washed by day and by night, and the pages kept with it as the voice
// reads on.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/highlights.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/page_crop.dart';
import 'package:tomevoice_spike/paged_view.dart' show PageTurn;
import 'package:tomevoice_spike/pages_view.dart';
import 'package:tomevoice_spike/pdf_places.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/scheduler.dart' show WordMark;
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/word_range.dart';
import 'package:tomevoice_spike/work_log.dart';

const _channel = MethodChannel('tomevoice/tts');

/// A made-up paper: each line's place on its page (in hundredths) and its
/// words; ¶ begins a paragraph. The third paragraph runs over a page.
const _paper = [
  [
    (10, 10, '¶The harbour was quiet that morning. Nobody had'),
    (10, 14, 'seen the lighthouse lit since the storm in March.'),
    (10, 50, '¶The keeper wrote the names of every ship in a'),
    (10, 54, 'long green book. He never once looked up from it.'),
    (10, 90, '¶On the last day of the year he went down to the'),
  ],
  [
    (10, 8, '¶water and counted the boats again. There were'),
    (10, 12, 'eleven of them, and one had no name at all.'),
    (10, 60, '¶He closed the book for good after that winter.'),
  ],
  [
    (10, 10, '¶The new light was electric and needed nobody.'),
  ],
];

ReadingLayout _layout() => ReadingLayout.build(ingestPdfText(id: 'p', pages: [
      for (final page in _paper) [for (final (_, _, line) in page) line.replaceAll('¶', '\u2029')].join('\n'),
    ]));

/// What the phone finds on [page]: a letter is 1.6 hundredths wide.
Map<String, Object?> _wordsOn(int page) {
  final words = <String>[], boxes = <int>[];
  for (final (x, y, line) in page < _paper.length ? _paper[page] : const <(int, int, String)>[]) {
    var at = 0;
    for (final w in line.replaceAll('¶', '').split(' ')) {
      words.add(w);
      boxes.addAll([x * 100 + at * 160, y * 100, x * 100 + (at + w.length) * 160, (y + 2) * 100]);
      at += w.length + 1;
    }
  }
  return {'words': words.join('\n'), 'boxes': Int32List.fromList(boxes)};
}

late Directory _tmp;
final _calls = <MethodCall>[];

List<int> _askedFor() => [
      for (final c in _calls)
        if (c.method == 'pdfWords') (c.arguments as Map)['page'] as int,
    ];

Mark _quote(ReadingLayout l, int unit, {int span = 1, MarkColour colour = MarkColour.yellow, bool underline = false}) => Mark(
      id: 'q$unit',
      bookId: 'p',
      bookTitle: 'A paper',
      kind: MarkKind.quote,
      at: cursorOf(l.units[unit]),
      span: span,
      text: l.units[unit].text,
      created: DateTime(2027),
      colour: colour,
      underline: underline,
    );

/// [q] on the sentences [units], all of them.
QuotesOn _on(ReadingLayout l, Mark q, List<int> units) => {
      for (final u in units) u: [(mark: q, start: 0, end: l.units[u].text.length)],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MarkStore.instance.reset();
    _tmp = Directory.systemTemp.createTempSync('tv_pdf_light');
    _calls.clear();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      _calls.add(call);
      return switch (call.method) {
        'launchArgs' => <String, Object?>{},
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => [
            {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
          ],
        'outputDir' => _tmp.path,
        'playerPosition' => 0,
        'pdfInfo' => {
            'pages': _paper.length,
            'sizes': [for (final _ in _paper) ...[612, 792]],
          },
        'pdfRender' => '${_tmp.path}/page.jpg',
        'pdfWords' => _wordsOn((call.arguments as Map)['page'] as int),
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      _tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  group('the light itself', () {
    const accent = Color(0xFF3366CC);
    final sentenceWash = accent.withValues(alpha: 0.16), wordWash = accent.withValues(alpha: 0.4);

    /// Page 0, a thousand pixels square with a little print on it, lit:
    /// what colour each place of it is.
    Future<Color Function(int x, int y)> paint({
      int voice = 0,
      WordMark word = WordMark.none,
      QuotesOn quotes = const {},
      double dim = 0,
      bool night = false,
    }) async {
      final layout = _layout();
      final places = PdfPlaces('${_tmp.path}/b.pdf', layout);
      addTearDown(places.dispose);
      await places.want(0);
      final paper = night ? const Color(0xFF15130F) : Colors.white, ink = night ? const Color(0xFFE8DFD0) : Colors.black;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..drawRect(const Rect.fromLTWH(0, 0, 1000, 1000), Paint()..color = paper);
      // A little of the print: "The" and "harbour", and "keeper" further down.
      for (final x in [110.0, 200.0]) {
        canvas.drawRect(Rect.fromLTWH(x, 105, 10, 10), Paint()..color = ink);
      }
      canvas.drawRect(const Rect.fromLTWH(200, 505, 10, 10), Paint()..color = ink);
      PdfLightPainter(
        page: 0,
        shown: const ShownPage(''),
        aspect: null,
        places: places,
        paper: paper,
        night: night,
        light: PdfLight(
          marked: ValueNotifier(voice),
          word: ValueNotifier(word),
          highlights: ValueNotifier(quotes),
          dim: ValueNotifier(dim),
          litInk: const Color(0xFF884400),
          accent: accent,
          sentenceWash: sentenceWash,
          wordWash: wordWash,
        ),
      ).paint(canvas, const Size(1000, 1000));
      final image = await recorder.endRecording().toImage(1000, 1000);
      final bytes = (await image.toByteData())!;
      return (x, y) {
        final at = (y * 1000 + x) * 4;
        return Color.fromARGB(bytes.getUint8(at + 3), bytes.getUint8(at), bytes.getUint8(at + 1), bytes.getUint8(at + 2));
      };
    }

    Matcher like(Color c) => predicate<Color>(
          (o) => [(o.r, c.r), (o.g, c.g), (o.b, c.b)].every((p) => (p.$1 - p.$2).abs() < 0.012),
          'about $c',
        );

    const harbour = WordMark(0, 4, 11);

    test('the sentence and its word are washed, and the print stays black', () async {
      final at = await paint(word: harbour);
      expect(at(130, 110), like(Color.alphaBlend(sentenceWash, Colors.white)));
      expect(at(250, 110), like(Color.alphaBlend(wordWash, Colors.white)), reason: 'on its own wash alone');
      expect(at(115, 110), like(Colors.black));
      expect(at(205, 110), like(Colors.black));
      expect(at(800, 110), like(Colors.white), reason: 'the sentence after it');
      expect(at(400, 300), like(Colors.white));
    });

    test('on a page drawn light on dark the washes are light, and the print the lightest', () async {
      final at = await paint(word: harbour, night: true);
      const paper = Color(0xFF15130F), ink = Color(0xFFE8DFD0);
      expect(at(130, 110).computeLuminance(), greaterThan(paper.computeLuminance()));
      expect(at(250, 110).computeLuminance(), greaterThan(at(130, 110).computeLuminance()));
      expect(at(205, 110).computeLuminance(), greaterThanOrEqualTo(ink.computeLuminance()));
      expect(at(400, 300), like(paper));
    });

    test('a saved quote is washed in its colour across the space between its sentences', () async {
      final l = _layout();
      final quote = _quote(l, 2, span: 2);
      final at = await paint(voice: -1, quotes: _on(l, quote, [2, 3]));
      final wash = at(300, 510);
      expect(wash, isNot(like(Colors.white)));
      expect(at(364, 550), like(wash), reason: 'between the two');
      expect(at(500, 550), like(wash));
      expect(at(205, 510), like(Colors.black));
      expect(at(130, 110), like(Colors.white), reason: 'nothing is being read');
    });

    test('an underlined one has a line under its words, and no wash', () async {
      final l = _layout();
      final at = await paint(voice: -1, quotes: _on(l, _quote(l, 3, underline: true), [3]));
      expect(at(500, 545), like(Colors.white));
      expect(at(500, 559), isNot(like(Colors.white)));
    });

    test('with the words lit, the page pales round the sentence and its word takes the ink', () async {
      final at = await paint(word: harbour, dim: 1);
      expect(at(205, 510).r, closeTo(0.58, 0.02), reason: 'print elsewhere');
      expect(at(115, 110), like(Colors.black));
      expect(at(130, 110), like(Colors.white), reason: 'no wash behind it');
      expect(at(205, 110), like(const Color(0xFF884400)));
      expect(at(250, 110), like(Colors.white));
    });

    test('a page cut to its print is lit where the words are in the cut', () async {
      final layout = _layout();
      final places = PdfPlaces('${_tmp.path}/b.pdf', layout);
      addTearDown(places.dispose);
      await places.want(0);
      expect(places.of(0)!.boxes(0).single.left, closeTo(0.1, 1e-6));
      const shown = ShownPage('', crop: Rect.fromLTRB(0.1, 0.1, 0.9, 0.9));
      expect(shown.toShown(const Offset(0.1, 0.1), const Size(400, 400)), Offset.zero);
    });
  });

  test('a page is looked at once, and none once the file cannot be read, which is noted', () async {
    final work = WorkLog.instance;
    addTearDown(work.reset);
    await work.attach(_tmp);
    final places = PdfPlaces('${_tmp.path}/b.pdf', _layout());
    await Future.wait([places.want(0), places.want(0), places.want(1)]);
    await places.want(0);
    expect(_askedFor()..sort(), [0, 1]);
    expect((places.pageOf(3), places.pageOf(4), places.pageOf(4, offset: 50), places.pageOf(5)), (0, 0, 1, 1));
    expect((places.firstOn(0), places.firstOn(1)), (0, 5));
    places.dispose();
    expect(_calls.last.method, 'pdfWordsClose');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      _calls.add(call);
      throw PlatformException(code: 'PDF_WORDS', message: 'IOException: no list of letters');
    });
    _calls.clear();
    expect(work.events, isEmpty);
    final none = PdfPlaces('${_tmp.path}/c.pdf', _layout());
    await none.want(0);
    await none.want(1);
    expect(_askedFor(), [0]);
    expect(none.of(0)?.units, isEmpty);
    expect([for (final e in work.events) (e.kind, e.s('said').contains('no list of letters'))], [('pdf page', true)]);
    none.dispose();
  });

  group('the pages go with the voice', () {
    late ReadingLayout layout;
    late ValueNotifier<int> cursor, marked;
    late ValueNotifier<WordMark> word;
    late ValueNotifier<bool> detached;
    late ValueNotifier<QuotesOn> quotes;
    final held = <Object>[];

    void read(int unit) {
      word.value = WordMark.none;
      cursor.value = unit;
      marked.value = unit;
    }

    Future<void> open(WidgetTester tester,
        {Size size = const Size(400, 560), PageTurn? turn, int unit = 0, int? look, PdfPagesController? controller, WordDrag? drag}) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      layout = _layout();
      cursor = ValueNotifier(unit);
      marked = ValueNotifier(unit);
      word = ValueNotifier(WordMark.none);
      detached = ValueNotifier(look != null);
      quotes = ValueNotifier(const {});
      held.clear();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PdfPagesView(
            path: '${_tmp.path}/b.pdf',
            layout: layout,
            cursor: cursor,
            detached: detached,
            turn: turn,
            tapToTurn: false,
            startUnit: look,
            controller: controller,
            onTapPage: (_) {},
            onHoldPage: held.add,
            onHoldWord: (unit, word) => held.add((unit, word)),
            drag: drag,
            light: PdfLight(
              marked: marked,
              word: word,
              highlights: quotes,
              accent: Colors.indigo,
              sentenceWash: Colors.indigo.withValues(alpha: 0.16),
              wordWash: Colors.indigo.withValues(alpha: 0.4),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    /// Where sentence [unit] is on the screen; null when no page shown has it.
    Rect? onScreen(WidgetTester tester, int unit, [int start = 0, int? end]) {
      final window = tester.getRect(find.byType(PdfPagesView));
      for (final page in tester.stateList<PdfPageLightState>(find.byType(PdfPageLight))) {
        final at = page.boundsOf(unit, start, end);
        final seen = at == null ? null : page.onScreen(at);
        if (seen != null && seen.overlaps(window)) return seen;
      }
      return null;
    }

    bool inSight(WidgetTester tester, int unit, [int start = 0, int? end]) {
      final at = onScreen(tester, unit, start, end), window = tester.getRect(find.byType(PdfPagesView));
      return at != null && window.inflate(1).contains(at.topLeft) && window.inflate(1).contains(at.bottomRight);
    }

    double zoom(WidgetTester tester) {
      final viewer = find.byType(InteractiveViewer);
      if (viewer.evaluate().isEmpty) return 1;
      return tester.widget<InteractiveViewer>(viewer.first).transformationController!.value.getMaxScaleOnAxis();
    }

    Future<void> twoTaps(WidgetTester tester, Offset at) async {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    for (final turn in [PageTurn.none, PageTurn.slide, PageTurn.curl]) {
      testWidgets('over a page in the middle of a sentence ($turn)', (tester) async {
        await open(tester, turn: turn);
        expect(_askedFor(), containsAll([0, 1]), reason: 'the page being read, and the next before it is');
        read(3);
        await tester.pumpAndSettle();
        read(4);
        await tester.pumpAndSettle();
        expect(inSight(tester, 4, 0, 10), isTrue);
        expect(inSight(tester, 5), isFalse);
        final water = layout.units[4].text.indexOf('water');
        word.value = WordMark(4, water, water + 5);
        await tester.pumpAndSettle();
        expect(inSight(tester, 4, water, water + 5), isTrue);
        expect(inSight(tester, 5), isTrue, reason: 'on the page its paragraph ends on');
        expect(inSight(tester, 3), isFalse);
        await finish(tester);
      });
    }

    testWidgets('opened where it was left: on the page the sentence is on, not its paragraph', (tester) async {
      await open(tester, turn: PageTurn.none, unit: 5);
      expect(inSight(tester, 5), isTrue);
      expect(find.byType(PdfPageLight), findsOneWidget);
      await finish(tester);
    });

    testWidgets('down a page taller than the screen, and back up; not while looking elsewhere', (tester) async {
      await open(tester, size: const Size(400, 260));
      expect(inSight(tester, 0), isTrue);
      expect(onScreen(tester, 3), isNull);
      for (final unit in [2, 3, 4, 5, 6, 0]) {
        read(unit);
        await tester.pumpAndSettle();
        expect(inSight(tester, unit, 0, unit == 4 ? 10 : null), isTrue, reason: 'sentence $unit');
      }
      detached.value = true;
      final before = onScreen(tester, 0);
      read(3);
      await tester.pumpAndSettle();
      expect(onScreen(tester, 0), before);
      detached.value = false;
      await tester.pumpAndSettle();
      expect(inSight(tester, 3), isTrue);
      await finish(tester);
    });

    testWidgets('zoomed in with it, over the page and on to the next as close; not from a place looked at',
        (tester) async {
      await open(tester, turn: PageTurn.none);
      await twoTaps(tester, onScreen(tester, 0)!.centerLeft + const Offset(20, 0));
      final close = zoom(tester);
      expect(close, greaterThan(2));
      read(2);
      await tester.pumpAndSettle();
      expect(zoom(tester), closeTo(close, 0.01));
      expect(onScreen(tester, 2)!.top, inInclusiveRange(0, 400));
      read(3);
      await tester.pumpAndSettle();
      expect(inSight(tester, 3, 0, 8), isTrue);

      // A look at the top of the page: the voice reads on without it.
      final finger = await tester.startGesture(tester.getCenter(find.byType(InteractiveViewer)));
      for (var i = 0; i < 60; i++) {
        await finger.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      final top = onScreen(tester, 0);
      expect(top, isNotNull);
      read(2);
      await tester.pumpAndSettle();
      expect(onScreen(tester, 0), top);

      // Back with it, and over the page.
      await twoTaps(tester, tester.getCenter(find.byType(PdfPagesView)));
      expect(zoom(tester), 1);
      read(4);
      await tester.pumpAndSettle();
      await twoTaps(tester, onScreen(tester, 4, 0, 10)!.center);
      expect(zoom(tester), greaterThan(2));
      read(5);
      await tester.pumpAndSettle();
      expect(inSight(tester, 5, 0, 5), isTrue);
      expect(zoom(tester), closeTo(close, 0.01));

      // Along a line longer than the screen: still from word to word, then on.
      final text = layout.units[5].text, places = <double>{};
      for (final w in ['eleven', 'of', 'them,', 'and', 'one', 'had', 'no', 'name']) {
        final at = text.indexOf(' $w ') + 1;
        word.value = WordMark(5, at, at + w.length);
        await tester.pumpAndSettle();
        expect(inSight(tester, 5, at, at + w.length), isTrue, reason: w);
        places.add(onScreen(tester, 5, 0, 5)?.left.roundToDouble() ?? -1);
      }
      expect(places.length, lessThanOrEqualTo(3));
      await finish(tester);
    });

    testWidgets('held, a sentence and its word; where there is none, the page', (tester) async {
      await open(tester, turn: PageTurn.none);
      final keeper = layout.units[2].text.indexOf('keeper');
      await tester.longPressAt(onScreen(tester, 2, keeper, keeper + 6)!.center);
      await tester.pumpAndSettle();
      expect(held, [(2, 'keeper')]);
      held.clear();
      await tester.longPressAt(tester.getCenter(find.byType(PdfPageLight)) - const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(held, [0]);
      await finish(tester);
    });

    testWidgets('opened at a quote, or shown one: its own words in sight, not its page\'s top', (tester) async {
      // In the lower half of its page; on the page after the one its paragraph began on.
      for (final look in [3, 5]) {
        await open(tester, size: const Size(400, 260), look: look);
        expect(inSight(tester, look), isTrue, reason: 'sentence $look');
        await tester.pumpWidget(const SizedBox());
      }
      final pages = PdfPagesController();
      await open(tester, size: const Size(400, 260), controller: pages);
      for (final look in [5, 7, 3, 6]) {
        detached.value = true;
        pages.show(look);
        await tester.pumpAndSettle();
        expect(inSight(tester, look), isTrue, reason: 'sentence $look');
      }
      // And back to the voice, which has read on.
      read(2);
      await tester.pumpAndSettle();
      expect(inSight(tester, 6), isTrue);
      detached.value = false;
      await tester.pumpAndSettle();
      expect(inSight(tester, 2), isTrue);
      await finish(tester);
    });

    testWidgets('drawn over from where it is held, a few words are taken; held still, the sentence', (tester) async {
      WordRange? picked;
      final shown = <WordRange?>[];
      await open(tester, drag: WordDrag(layout: () => layout, onShow: shown.add, onPicked: (w) => picked = w));
      final text = layout.units[1].text;
      final words = [for (final m in RegExp(r'\S+').allMatches(text)) m];
      Offset on(Match m) => onScreen(tester, 1, m.start, m.end)!.center;
      final finger = await tester.startGesture(on(words[1]));
      await tester.pump(const Duration(milliseconds: 600));
      expect(held, isEmpty, reason: 'not known yet what it is for');
      await finger.moveTo(on(words[2]));
      await finger.up();
      await tester.pumpAndSettle();
      expect(wordsIn(layout, picked!), text.substring(words[1].start, words[2].end));
      expect(shown.last, isNull);
      expect(held, isEmpty);
      picked = null;
      await tester.longPressAt(on(words[1]));
      await tester.pumpAndSettle();
      expect(picked, isNull);
      expect(held, [(1, words[1].group(0))]);
      await finish(tester);
    });

    testWidgets('a quote saved on a page far from the voice has that page looked at', (tester) async {
      await open(tester, turn: PageTurn.none);
      await tester.pumpAndSettle();
      expect(_askedFor(), isNot(contains(2)));
      quotes.value = _on(layout, _quote(layout, 7), [7]);
      detached.value = true;
      await tester.pumpAndSettle();
      expect(_askedFor(), isNot(contains(2)), reason: 'not on screen');
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      pages.jumpToPage(2);
      await tester.pumpAndSettle();
      expect(_askedFor(), contains(2));
      expect(onScreen(tester, 7), isNotNull);
      await finish(tester);
    });
  });

  testWidgets("in the reader, holding a sentence on the page offers what it does on the text", (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    ListeningPrefs.memory
      ..pdfPages = true
      ..pages = true
      ..pageTurn = 'none';
    await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: _layout(), sourcePath: '${_tmp.path}/b.pdf')));
    await tester.pumpAndSettle();
    final page = tester.state<PdfPageLightState>(find.byType(PdfPageLight));
    expect(page.widget.light.marked.value, 0);
    await tester.longPressAt(page.onScreen(page.boundsOf(2)!)!.topLeft + const Offset(40, 4));
    await tester.pumpAndSettle();
    expect(find.text('Read from here'), findsOneWidget);
    expect(find.text('Read from the top of this page'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
