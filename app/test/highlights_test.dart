// Saved quotes drawn in the text: their colours, the voice's washes over
// them, a tap on one, and the page in pages.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/highlights.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/word_range.dart';

const _channel = MethodChannel('tomevoice/tts');

/// Paint calls, in order: a wash's colour (as 8-bit ARGB: a paint keeps
/// its colour in single precision), or 'text' for the words.
class _Recorder implements Canvas {
  final calls = <Object>[];

  /// The washes laid, by colour, and the shapes clipped to.
  final washes = <(int, RRect)>[];
  final clips = <Path>[];
  final layers = <Paint>[];

  @override
  void drawRRect(RRect rrect, Paint paint) {
    calls.add(paint.color.toARGB32());
    washes.add((paint.color.toARGB32(), rrect));
  }

  @override
  void drawParagraph(ui.Paragraph paragraph, Offset offset) => calls.add('text');

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) {
    calls.add('clip');
    clips.add(path);
  }

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    calls.add('layer');
    layers.add(paint);
  }

  @override
  void restore() => calls.add('restore');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Mark _quote(ReadingLayout l, int unit, {int span = 1, MarkColour colour = MarkColour.accent, String id = 'q'}) => Mark(
      id: id,
      bookId: l.book.id,
      bookTitle: l.book.metadata.title,
      kind: MarkKind.quote,
      at: cursorOf(l.units[unit]),
      span: span,
      text: [for (var i = unit; i < unit + span; i++) l.units[i].text].join(' '),
      created: DateTime(2026, 10, 1, 9, unit),
      colour: colour,
    );

/// [q] on sentence [unit], all of it.
List<QuoteOn> _on(ReadingLayout l, int unit, Mark q) => [(mark: q, start: 0, end: l.units[unit].text.length)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    tmp = Directory.systemTemp.createTempSync('tomevoice_marks');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'launchArgs' => <String, Object?>{},
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => [
            {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
          ],
        'outputDir' => tmp.path,
        'playerPosition' => 0,
        'playerEnqueue' => 0,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  group('a quote', () {
    test('keeps its colour, and marks saved before colours are the accent', () {
      final old = Mark.fromJson({
        'id': 'a',
        'book': 'b',
        'kind': 'quote',
        'at': {'sectionIndex': 0, 'blockIndex': 1, 'sentenceIndex': 2},
        'text': 'Words.',
        'created': '2026-01-02T03:04:05.000',
      })!;
      expect(old.colour, MarkColour.accent);
      expect(old.edited, isNull);
      expect(old.toJson().containsKey('colour'), isFalse);

      final green = old.withColour(MarkColour.green);
      expect(green.edited, isNotNull);
      expect(green.changed.isAfter(old.changed), isTrue);
      final back = Mark.fromJson(green.toJson())!;
      expect(back.colour, MarkColour.green);
      expect(back.edited, green.edited);
      // A note kept with a new colour, and a colour with a new note.
      expect(back.withNote('Why').withColour(MarkColour.blue).note, 'Why');
      expect(back.withNote('Why').colour, MarkColour.green);
      expect(Mark.fromJson({...green.toJson(), 'colour': 'mauve'})!.colour, MarkColour.accent);
    });

    test('keeps the red and violet colours and an underline; washed unless it says', () {
      final old = Mark.fromJson({
        'id': 'a',
        'book': 'b',
        'kind': 'quote',
        'at': {'sectionIndex': 0, 'blockIndex': 1, 'sentenceIndex': 2},
        'text': 'Words.',
        'created': '2026-01-02T03:04:05.000',
      })!;
      expect(old.underline, isFalse);
      expect(old.toJson().containsKey('underline'), isFalse);
      for (final c in [MarkColour.red, MarkColour.violet]) {
        expect(Mark.fromJson(old.withColour(c).toJson())!.colour, c);
      }
      final under = old.withColour(MarkColour.violet).withUnderline(true);
      expect(under.edited, isNotNull);
      final back = Mark.fromJson(under.toJson())!;
      expect(back.underline, isTrue);
      expect(back.colour, MarkColour.violet);
      // Kept through a new note, and turned off again.
      expect(back.withNote('Why').underline, isTrue);
      expect(back.withUnderline(false).toJson().containsKey('underline'), isFalse);
    });

    test('is found by halves exactly where a saved place is found', () {
      final l = ReadingLayout.build(specimenBook());
      for (var u = 0; u < l.units.length; u++) {
        final c = cursorOf(l.units[u]);
        expect(unitAtCursor(l.units, c), l.unitForCursor(c, saved: true));
      }
      for (final c in [
        const ReadingCursor(sectionIndex: 0, blockIndex: 0, sentenceIndex: 9),
        const ReadingCursor(sectionIndex: 0, blockIndex: 7, sentenceIndex: 0),
        const ReadingCursor(sectionIndex: 4, blockIndex: 0, sentenceIndex: 0),
      ]) {
        expect(unitAtCursor(l.units, c), l.unitForCursor(c, saved: true));
      }
    });

    test('washes its sentences, newest on top; bookmarks and missing chapters do not', () {
      final l = ReadingLayout.build(specimenBook());
      final older = _quote(l, 1, span: 2, colour: MarkColour.yellow, id: 'old');
      final newer = _quote(l, 2, colour: MarkColour.blue, id: 'new');
      final bookmark = Mark(
        id: 'bm',
        bookId: l.book.id,
        bookTitle: '',
        kind: MarkKind.bookmark,
        at: cursorOf(l.units[0]),
        text: l.units[0].text,
        created: DateTime(2026),
      );
      final elsewhere = _quote(l, 0, id: 'gone').movedTo(const ReadingCursor(sectionIndex: 40, blockIndex: 0, sentenceIndex: 0));
      // Saved newest first, as the store keeps them.
      final map = highlightUnits(l, [newer, older, bookmark, elsewhere]);
      expect(map.keys.toSet(), {1, 2});
      expect(map[1]!.single.mark.id, 'old');
      expect([for (final q in map[2]!) q.mark.id], ['old', 'new'], reason: 'the last is on top');
    });

    test('of a few words holds those alone, and they are found again', () {
      final l = ReadingLayout.build(ingestString(
          'The gate by the wall was green. The gate by the wall fell.\n\nNobody had opened it for years. It fell in June.',
          filename: 'a.txt'));
      Mark kept(WordRange r, {bool from = true}) => Mark.fromJson(Mark(
            id: 'q',
            bookId: l.book.id,
            bookTitle: '',
            kind: MarkKind.quote,
            at: cursorOf(l.units[r.first]),
            span: r.last - r.first + 1,
            from: from ? r.start : null,
            text: wordsIn(l, r),
            created: DateTime(2026),
          ).toJson())!;
      final words = wordsBetween(l, (unit: 0, offset: 13), (unit: 0, offset: 5));
      expect(wordsIn(l, words), 'gate by the');
      expect(rangeOfMark(l, kept(words)), words);
      // The same words are in it twice; the one they were taken from.
      final the = wordsBetween(l, (unit: 1, offset: 12), (unit: 1, offset: 13));
      expect((wordsIn(l, the), the.start), ('the', 12));
      expect(rangeOfMark(l, kept(the)), the);
      // Over two sentences, from the middle of one to the middle of the next.
      final over = wordsBetween(l, (unit: 2, offset: 14), (unit: 3, offset: 4));
      expect(wordsIn(l, over), 'opened it for years. It fell');
      expect(rangeOfMark(l, kept(over)), over);
      // Another app's, that does not say where in the sentence they are.
      expect(rangeOfMark(l, kept(words, from: false)), words);
      // Not there as they are written: its sentence.
      final astray = Mark(
          id: 'q', bookId: l.book.id, bookTitle: '', kind: MarkKind.quote, at: cursorOf(l.units[0]), text: 'a red gate', created: DateTime(2026));
      expect(rangeOfMark(l, astray), wholeSentences(l, 0, 0));
      // All its words are the sentence, with the stop that ends it.
      expect(wordsBetween(l, (unit: 1, offset: 0), (unit: 1, offset: 22)), wholeSentences(l, 1, 1));
    });

    test('a word is found under the finger, its marks not with it; a sign alone where no space parts words', () {
      const text = "It was 'well-known', she said.";
      String at(int i) => text.substring(wordBounds(text, i).start, wordBounds(text, i).end);
      expect([at(1), at(12), at(18), at(19)], ['It', 'well-known', 'well-known', 'well-known']);
      expect(wordBounds('— — —', 2), (start: 2, end: 2));
      final l = ReadingLayout.build(ingestString('昔々、山の中に庭があった。', filename: 'a.txt'));
      expect(wordsIn(l, wordsBetween(l, (unit: 0, offset: 3), (unit: 0, offset: 5))), '山の中');
    });
  });

  group('washes', () {
    final l = ReadingLayout.build(specimenBook());
    final item = l.items[l.unitItem[0]];
    const sentence = Color(0x40FF0000);
    const word = Color(0x80FF0000);
    const hl = Color(0x5500FF00);

    test("the voice's sentence lies over a quote; its word on its own wash alone", () {
      // Changed on purpose: the word lay over the quote too, and by night no
      // ink read on the two (see contrast.dart).
      final quotes = {0: _on(l, 0, _quote(l, 0)), 1: _on(l, 1, _quote(l, 1, id: 'two'))};
      final runs = washRuns(
        layout: l,
        item: item,
        quotes: quotes,
        quoteWash: (_) => hl,
        spoken: 0,
        sentenceWash: sentence,
        wordWash: word,
        wordStart: 4,
        wordEnd: 9,
      );
      final text = item.block!.text;
      String of(Color c) => [for (final r in runs) if (r.wash == c) text.substring(r.start, r.end)].join('|');
      expect(of(word), 'quick');
      expect([for (final r in runs) if (r.word) text.substring(r.start, r.end)], ['quick']);
      expect(of(Color.alphaBlend(sentence, hl)), 'The | brown fox jumps over the lazy dog.');
      expect(of(hl), 'Pack my box with five dozen liquor jugs.');
      // Every character once, in order.
      expect(runs.first.start, 0);
      for (var i = 1; i < runs.length; i++) {
        expect(runs[i].start, runs[i - 1].end);
      }
      expect(runs.last.end, text.length);
    });

    test('a quote of two sentences is one wash, across the gap', () {
      final both = _quote(l, 0, span: 2);
      final runs = washRuns(
        layout: l,
        item: item,
        quotes: {0: _on(l, 0, both), 1: _on(l, 1, both)},
        quoteWash: (_) => hl,
        spoken: -1,
        sentenceWash: sentence,
        wordWash: word,
      );
      expect([for (final r in runs) if (r.wash == hl) item.block!.text.substring(r.start, r.end)],
          ['The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs.']);
    });

    test('an underlined quote has a line and no wash, under the words alone', () {
      const line = Color(0xFF0000FF);
      final runs = washRuns(
        layout: l,
        item: item,
        quotes: {0: _on(l, 0, _quote(l, 0).withUnderline(true)), 1: _on(l, 1, _quote(l, 1, id: 'two'))},
        quoteWash: (_) => hl,
        quoteLine: (_) => line,
        spoken: 0,
        sentenceWash: sentence,
        wordWash: word,
      );
      final text = item.block!.text;
      String lined() => [for (final r in runs) if (r.line == line) text.substring(r.start, r.end)].join();
      // To the end of its last word: not across the space after it.
      expect(lined(), 'The quick brown fox jumps over the lazy dog.');
      // The voice's sentence over it is its own wash alone, not mixed.
      expect({for (final r in runs) if (r.line == line) r.wash}, {sentence});
      expect({for (final r in runs) if (r.wash == hl) text.substring(r.start, r.end)},
          {'Pack my box with five dozen liquor jugs.'});
    });

    test('a few words alone, two such in one sentence', () {
      final runs = washRuns(
        layout: l,
        item: item,
        quotes: {
          0: [(mark: _quote(l, 0), start: 4, end: 15), (mark: _quote(l, 0, id: 'two'), start: 35, end: 43)],
        },
        quoteWash: (_) => hl,
        spoken: -1,
        sentenceWash: sentence,
        wordWash: word,
      );
      expect([for (final r in runs) if (r.wash == hl) item.block!.text.substring(r.start, r.end)], ['quick brown', 'lazy dog']);
    });

    test('nothing saved and nothing read: one plain run', () {
      final runs = washRuns(
        layout: l,
        item: item,
        quotes: const {},
        quoteWash: (_) => hl,
        spoken: -1,
        sentenceWash: sentence,
        wordWash: word,
      );
      expect(runs, hasLength(1));
      expect(runs.single.wash, isNull);
    });
  });

  group('on the scrolling page', () {
    Future<ReadingLayout> pump(WidgetTester tester, {Mark Function(ReadingLayout l)? saved}) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final l = ReadingLayout.build(specimenBook());
      if (saved != null) await MarkStore.instance.restore(saved(l));
      await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: l)));
      await tester.pumpAndSettle();
      return l;
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    /// Background of each washed span, by its text.
    Map<String, Color> washes(WidgetTester tester) {
      final out = <String, Color>{};
      for (final t in tester.widgetList<Text>(find.byType(Text))) {
        t.textSpan?.visitChildren((span) {
          final bg = span is TextSpan ? span.style?.backgroundColor : null;
          if (bg != null) out[(span as TextSpan).text ?? ''] = bg;
          return true;
        });
      }
      return out;
    }

    Future<void> tapOn(WidgetTester tester, String words) async {
      final finder = find.textContaining(words).first;
      final para = tester.renderObject<RenderParagraph>(finder);
      final start = para.text.toPlainText().indexOf(words);
      final box = para.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + 4)).first;
      await tester.tapAt(para.localToGlobal(box.toRect().center));
      await tester.pumpAndSettle();
    }

    testWidgets('a saved quote is washed in its colour, and the read sentence over it', (tester) async {
      final l = await pump(tester, saved: (l) => _quote(l, 1, colour: MarkColour.yellow));
      const quote = 'Pack my box with five dozen liquor jugs.';
      final before = washes(tester);
      // The place (the first sentence) has the voice's wash; the quote its own.
      final sentence = before['The quick brown fox jumps over the lazy dog.']!;
      final yellow = before[quote]!;
      expect(yellow, isNot(sentence));
      expect(yellow.a, lessThan(1));

      // The voice moves onto the quote: its wash lies over the yellow.
      await tester.tap(find.byTooltip('Next sentence'));
      await tester.pumpAndSettle();
      expect(washes(tester)[quote], Color.alphaBlend(sentence, yellow));
      expect(l.units[1].text, quote);
      await finish(tester);
    });

    testWidgets('a tap on a quote opens its note and actions; elsewhere it does not', (tester) async {
      await pump(tester, saved: (l) => _quote(l, 1).withNote('Every letter'));
      await tapOn(tester, 'Anagnost reads a document');
      expect(find.text('Remove the quote'), findsNothing, reason: 'that paragraph holds no quote');
      // The bars went away with that tap, moving the page: a tap that soon
      // after would only stop a scroll.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));

      await tapOn(tester, 'Pack my box');
      expect(find.text('Every letter'), findsOneWidget);
      expect(find.text('Change the note'), findsOneWidget);
      expect(find.text('Read from here'), findsOneWidget);
      await tester.tap(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Green highlight'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.all.single.colour, MarkColour.green);
      await tester.tap(find.text('Remove the quote'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.all, isEmpty);
      expect(washes(tester).keys, isNot(contains('Pack my box with five dozen liquor jugs.')));
      await finish(tester);
    });
  });

  group('a few words', () {
    /// Where [words] are on the scrolling page.
    Rect at(WidgetTester tester, String words) {
      final para = tester.renderObject<RenderParagraph>(find.textContaining(words).first);
      final start = para.text.toPlainText().indexOf(words);
      final box = para.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + words.length)).first.toRect();
      return para.localToGlobal(box.topLeft) & box.size;
    }

    Future<ReadingLayout> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final l = ReadingLayout.build(specimenBook());
      await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: l)));
      await tester.pumpAndSettle();
      return l;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    /// A finger held on [from] and drawn to [to].
    Future<void> draw(WidgetTester tester, String from, String to, {VoidCallback? meanwhile}) async {
      final finger = await tester.startGesture(at(tester, from).center);
      await tester.pump(const Duration(milliseconds: 600));
      await finger.moveTo(at(tester, to).center);
      await tester.pump();
      meanwhile?.call();
      await finger.up();
      await tester.pumpAndSettle();
    }

    test('two runs of words have some in common, or only touch', () {
      const a = (first: 1, start: 4, last: 2, end: 9);
      expect(overlap(a, (first: 2, start: 8, last: 2, end: 20)), isTrue);
      expect(overlap(a, (first: 2, start: 9, last: 2, end: 20)), isFalse);
      expect(overlap((first: 0, start: 0, last: 1, end: 4), a), isFalse);
      expect(overlap((first: 0, start: 0, last: 5, end: 1), a), isTrue);
      expect(joined(a, (first: 2, start: 8, last: 2, end: 20)), (first: 1, start: 4, last: 2, end: 20));
      expect(joined((first: 1, start: 6, last: 1, end: 8), a), a);
    });

    testWidgets('held and drawn over, they are washed meanwhile, and highlighted at once, no quote', (tester) async {
      await open(tester);
      final lit = <String>[];
      await draw(tester, 'box', 'five', meanwhile: () {
        for (final t in tester.widgetList<Text>(find.byType(Text))) {
          t.textSpan?.visitChildren((s) {
            if (s is TextSpan && s.style?.backgroundColor != null) lit.add(s.text ?? '');
            return true;
          });
        }
      });
      expect(lit, contains('box with five'));
      expect(find.text('Save a quote'), findsNothing);
      expect(find.textContaining('Hold it to change its colour'), findsOneWidget);
      final m = MarkStore.instance.all.single;
      expect((m.kind, m.text, m.from, m.span, m.colour), (MarkKind.highlight, 'box with five', 8, 1, MarkColour.yellow));
      expect(Mark.fromJson(m.toJson())!.kind, MarkKind.highlight);
      await close(tester);
    });

    testWidgets('drawn on from a highlight, it is one; held, it is changed, or saved as a quote', (tester) async {
      await open(tester);
      final store = MarkStore.instance;
      await draw(tester, 'box', 'five');
      await store.update(store.all.single.withColour(MarkColour.green).withNote('Mine.'));
      await tester.pumpAndSettle();
      await draw(tester, 'five', 'liquor');
      Mark m = store.all.single;
      expect((m.text, m.colour, m.note), ('box with five dozen liquor', MarkColour.green, 'Mine.'));
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(store.all.single.text, 'box with five');

      // Elsewhere, a new one, in the colour of the last.
      await draw(tester, 'quick', 'fox');
      expect([for (final m in store.all) m.text], ['quick brown fox', 'box with five']);
      expect(store.all.first.colour, MarkColour.green);
      await store.remove(store.all.first.id);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();

      Future<void> hold(String word) async {
        await tester.longPressAt(at(tester, word).center);
        await tester.pumpAndSettle();
      }

      await hold('dozen');
      expect(find.text('Change the highlight'), findsNothing, reason: 'not on it');
      expect(find.text('Highlight'), findsOneWidget);
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();
      await hold('with five');
      expect(find.text('Highlight'), findsNothing);
      await tester.tap(find.text('Change the highlight'));
      await tester.pumpAndSettle();
      expect(find.text('Mine.'), findsOneWidget);
      expect(find.text('Remove the highlight'), findsOneWidget);
      await tester.tap(find.text('Save as a quote'));
      await tester.pumpAndSettle();
      m = store.all.single;
      expect((m.kind, m.text, m.colour, m.note), (MarkKind.quote, 'box with five', MarkColour.green, 'Mine.'));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await hold('with five');
      await tester.tap(find.text('Change the quote'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove the quote'));
      await tester.pumpAndSettle();
      expect(store.all, isEmpty);
      await close(tester);
    });

    testWidgets('held still, the whole sentence can be highlighted', (tester) async {
      await open(tester);
      await tester.longPressAt(at(tester, 'box').center);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Highlight'));
      await tester.pumpAndSettle();
      final m = MarkStore.instance.all.single;
      expect((m.kind, m.text, m.from), (MarkKind.highlight, 'Pack my box with five dozen liquor jugs.', null));
      await close(tester);
    });

    testWidgets('held still, it is the sentence as ever; its words are chosen on the sheet too', (tester) async {
      await open(tester);
      // As still as a finger is: at the word's edge, it trembles onto the next.
      final held = await tester.startGesture(at(tester, 'box').centerRight - const Offset(2, 0));
      await tester.pump(const Duration(milliseconds: 600));
      await held.moveBy(const Offset(14, 0));
      await tester.pump();
      await held.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save as a quote'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      Rect on(String words) {
        final para = tester.renderObject<RenderParagraph>(
            find.descendant(of: sheet, matching: find.textContaining('Pack my', findRichText: true)).first);
        final start = para.text.toPlainText().indexOf(words);
        final box = para.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + words.length)).first.toRect();
        return para.localToGlobal(box.topLeft) & box.size;
      }

      // Drawn across "my box with".
      final finger = await tester.startGesture(on('my').center);
      for (final to in ['box', 'with']) {
        await finger.moveTo(on(to).center);
        await tester.pump();
      }
      await finger.up();
      await tester.pumpAndSettle();
      // Its end alone moved on by a word.
      final end = on('with').centerRight;
      final drag = await tester.startGesture(end);
      await drag.moveTo(on('five').center);
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.all.single.text, 'my box with five');
      await close(tester);
    });
  });

  group('in pages', () {
    final para = List.generate(40, (i) => 'Sentence number $i of the paragraph runs on a little.').join(' ');
    final layout = ReadingLayout.build(ingestString('# One\n\n${List.filled(6, para).join('\n\n')}', filename: 'b.md'));
    const look = PageLook(
      text: TextStyle(fontSize: 19, height: 1.5, color: Colors.black),
      heading: TextStyle(fontSize: 22, color: Colors.black),
      chapterHeading: TextStyle(fontSize: 28, color: Colors.brown),
      title: TextStyle(fontSize: 28, color: Colors.brown),
      label: TextStyle(fontSize: 11, color: Colors.brown),
      status: TextStyle(fontSize: 10, color: Colors.grey),
      accent: Colors.brown,
      sentenceWash: Color(0x44FFEB3B),
      wordWash: Color(0x88FF9800),
      textScaler: TextScaler.noScaling,
      justify: false,
      indent: false,
      margin: 24,
    );

    testWidgets('quotes are painted under the voice, and the pages are not cut again', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final first = layout.items.indexWhere((i) => i.unitCount > 1);
      final unit = layout.items[first].firstUnit;
      final marked = ValueNotifier<int>(unit);
      final word = ValueNotifier<WordMark>(WordMark(unit, 0, 8));
      final controller = PagedController();
      Widget book(ValueListenable<QuotesOn> highlights) => MaterialApp(
            home: Scaffold(
              body: PagedBook(
                layout: layout,
                look: look,
                controller: controller,
                startUnit: 0,
                marked: marked,
                word: word,
                chapterName: (c) => 'One',
                onPage: (unit, {required byHand}) {},
                onTapMiddle: () {},
                onHold: (item, offset) {},
                pictureOf: (block, size) => SizedBox.fromSize(size: size),
                turn: PageTurn.none,
                highlights: highlights,
              ),
            ),
          );
      final none = ValueNotifier<QuotesOn>(const {});
      await tester.pumpWidget(book(none));
      await tester.pumpAndSettle();

      List<CustomPainter> slices() => [
            for (final c in tester.widgetList<CustomPaint>(find.byType(CustomPaint)))
              if (c.painter?.runtimeType.toString() == '_SlicePainter') c.painter!,
          ];
      final laidBefore = [for (final p in slices()) (p as dynamic).laid];
      final range = controller.range;

      // A quote saved (a new map, as the reader's Highlights gives), and the
      // page built again with it.
      final q = _quote(layout, unit, span: 2, colour: MarkColour.blue);
      await tester.pumpWidget(book(ValueNotifier({unit: _on(layout, unit, q), unit + 1: _on(layout, unit + 1, q)})));
      await tester.pump();

      final blue = highlightWash(MarkColour.blue, accent: look.accent, dark: false).toARGB32();
      final painted = slices().map((p) {
        final r = _Recorder();
        p.paint(r, const Size(400, 4000));
        return r.calls;
      }).firstWhere((calls) => calls.contains(blue));
      final lastBlue = painted.lastIndexOf(blue);
      final firstSentence = painted.indexOf(look.sentenceWash.toARGB32());
      final firstWord = painted.indexOf(look.wordWash.toARGB32());
      expect(firstSentence, greaterThan(lastBlue), reason: "the voice's sentence over the quote");
      expect(firstWord, greaterThan(firstSentence), reason: 'and its word over that');
      expect(painted.lastWhere((c) => c != 'restore'), 'text');

      // Painted only: the same laid-out paragraphs and the same page.
      final laidAfter = [for (final p in slices()) (p as dynamic).laid];
      expect(laidAfter, isNotEmpty);
      for (final laid in laidAfter) {
        expect(laidBefore.any((b) => identical(b, laid)), isTrue);
      }
      expect(controller.range, range);
    });

    testWidgets("the voice's word lies on its own wash, nothing under it, in the ink that reads there",
        (tester) async {
      // Laid over the sentence's wash (and a quote's), the word being read
      // was 3.9:1 in Lavender by night, as the scroll never drew it.
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final first = layout.items.indexWhere((i) => i.unitCount > 1);
      final unit = layout.items[first].firstUnit;
      final q = _quote(layout, unit, colour: MarkColour.blue);
      Future<_Recorder> paint(PageLook look) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: PagedBook(
              layout: layout,
              look: look,
              controller: PagedController(),
              startUnit: 0,
              marked: ValueNotifier<int>(unit),
              word: ValueNotifier<WordMark>(WordMark(unit, 0, 8)),
              chapterName: (c) => 'One',
              onPage: (unit, {required byHand}) {},
              onTapMiddle: () {},
              onHold: (item, offset) {},
              pictureOf: (block, size) => SizedBox.fromSize(size: size),
              turn: PageTurn.none,
              highlights: ValueNotifier({unit: _on(layout, unit, q)}),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        final blue = highlightWash(MarkColour.blue, accent: look.accent, dark: false).toARGB32();
        for (final c in tester.widgetList<CustomPaint>(find.byType(CustomPaint))) {
          if (c.painter?.runtimeType.toString() != '_SlicePainter') continue;
          final r = _Recorder();
          c.painter!.paint(r, const Size(400, 4000));
          if (r.calls.contains(blue)) return r;
        }
        throw StateError('no page with the quote');
      }

      final r = await paint(look);
      final word = r.washes.where((w) => w.$1 == look.wordWash.toARGB32()).single.$2;
      final sentence = [for (final w in r.washes) if (w.$1 == look.sentenceWash.toARGB32()) w.$2];
      final around = r.clips.single;
      expect(around.contains(word.center), isFalse, reason: 'no wash under the word');
      expect(sentence.any((s) => around.contains(s.center)), isTrue, reason: 'the rest of the sentence washed');
      final blue = highlightWash(MarkColour.blue, accent: look.accent, dark: false).toARGB32();
      final c = r.calls;
      expect(c.indexOf('clip'), lessThan(c.indexOf(blue)), reason: "the quote's wash left out of it too");
      expect(c.indexOf('restore', c.lastIndexOf(look.sentenceWash.toARGB32())),
          lessThan(c.indexOf(look.wordWash.toARGB32())));
      expect(r.layers, isEmpty, reason: 'the text in its own ink: nothing to set apart');

      // Where the page's ink would not read on the word's wash, the word is
      // drawn in one that does.
      final inked = PageLook(
        text: look.text,
        heading: look.heading,
        chapterHeading: look.chapterHeading,
        title: look.title,
        label: look.label,
        status: look.status,
        accent: look.accent,
        sentenceWash: look.sentenceWash,
        wordWash: look.wordWash,
        textScaler: look.textScaler,
        justify: look.justify,
        indent: look.indent,
        margin: look.margin,
        wordInk: Colors.red,
      );
      final ri = await paint(inked);
      expect(ri.layers.single.colorFilter, const ColorFilter.mode(Colors.red, BlendMode.srcIn));
      expect(ri.calls.where((c) => c == 'text'), hasLength(2), reason: 'the paragraph but the word, then the word');
    });
  });
}
