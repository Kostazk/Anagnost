import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

/// A page whose lines are printed at [lines]' places: a hundredth of the page
/// to a letter, and a line two hundredths high.
PageWords _page(List<(int, int, String)> lines) {
  final words = <String>[], boxes = <int>[];
  for (final (x, y, text) in lines) {
    var at = 0;
    for (final w in text.split(' ')) {
      words.add(w);
      boxes.addAll([(x + at) * 100, y * 100, (x + at + w.length) * 100, (y + 2) * 100]);
      at += w.length + 1;
    }
  }
  return PageWords(words, boxes);
}

PagePlaces _find(PageWords page, List<String> sentences, {int carried = 0}) => PagePlaces.find(page, [
      for (final (i, s) in sentences.indexed) (unit: i, text: s, carried: i < carried),
    ]);

/// Boxes as left, top, right and bottom in hundredths of the page.
List<String> _boxes(List<PageBox> boxes) => [
      for (final b in boxes) [b.left, b.top, b.right, b.bottom].map((v) => (v * 100).round()).join(' '),
    ];

void main() {
  test('a sentence over two lines has a box for each, and a word broken between them is whole', () {
    final places = _find(
      _page([
        (10, 10, 'The harbour was quiet. Nobody had'),
        (10, 13, 'seen the light-'),
        (10, 16, 'house since March. It rained.'),
      ]),
      ['The harbour was quiet.', 'Nobody had seen the lighthouse since March.', 'It rained.'],
    );
    expect(_boxes(places.boxes(0)), ['10 10 32 12']);
    expect(_boxes(places.boxes(1)), ['33 10 43 12', '10 13 25 15', '10 16 28 18']);
    expect(_boxes(places.boxes(2)), ['29 16 39 18']);
    // "lighthouse", and the end of it alone.
    const text = 'Nobody had seen the lighthouse since March.';
    final word = text.indexOf('lighthouse');
    expect(_boxes(places.boxes(1, word, word + 10)), ['19 13 25 15', '10 16 15 18']);
    expect(_boxes(places.boxes(1, word + 5, word + 10)), ['10 16 15 18']);
    expect(_boxes(places.boxes(1, word, word + 3)), ['19 13 23 15'], reason: 'three of the five letters there');
  });

  test('columns: a sentence goes on at the head of the next, whatever order the file has them in', () {
    final places = _find(
      _page([
        (50, 10, 'of every ship that came and went.'),
        (50, 13, 'Then he closed the book for good.'),
        (1, 40, 'The keeper wrote down the names'),
        (40, 90, '12'),
      ]),
      ['The keeper wrote down the names of every ship that came and went.', 'Then he closed the book for good.'],
    );
    expect(_boxes(places.boxes(0)), ['1 40 32 42', '50 10 83 12']);
    expect(_boxes(places.boxes(1)), ['50 13 83 15']);
  });

  test('a sentence broken between two pages is on both, each with its part', () {
    const text = 'The ferry left at seven with eleven people and one small brown dog.';
    final first = _find(_page([(5, 80, 'The ferry left at seven with')]), [text]);
    final second = _find(
      _page([(5, 3, 'A JOURNEY BY SEA'), (5, 10, 'eleven people and one small brown dog. Nobody waved.')]),
      [text, 'Nobody waved.'],
      carried: 2,
    );
    expect(_boxes(first.boxes(0)), ['5 80 33 82']);
    expect(_boxes(second.boxes(0)), ['5 10 43 12']);
    expect(second.has(1), isTrue, reason: 'a short one of the same paragraph, after others of it');
    final dog = text.indexOf('dog');
    expect((first.hasAt(0, 0), first.hasAt(0, dog), second.hasAt(0, 0), second.hasAt(0, dog)), (true, false, false, true));
  });

  test('a sentence of the page before that only reads like one here is not taken for it', () {
    final places = _find(
      _page([(5, 10, 'Notes on the keeping of small lamps, and other lists.'), (5, 20, 'A new page began here with other words.')]),
      ['Notes on the keeping of small lamps.', 'This was all said before.', 'And so was this.', 'A new page began here with other words.'],
      carried: 3,
    );
    expect(places.units, [3]);
  });

  test('what stands between its lines is not washed with it, a mark left out of it is', () {
    final places = _find(
      _page([
        (5, 10, 'The bridge was rebuilt in stone,3 wider than'),
        (5, 20, 'Figure 2. The old bridge and its two towers in winter'),
        (5, 30, 'the one it replaced.'),
      ]),
      ['The bridge was rebuilt in stone, wider than the one it replaced.'],
    );
    expect(_boxes(places.boxes(0)), ['5 10 49 12', '5 30 25 32']);
  });

  test('short sentences stand in their order, as words and not within one', () {
    final places = _find(
      _page([(5, 10, 'Note this. No. He said no to all of it. No. He left.')]),
      ['Note this.', 'No.', 'He said no to all of it.', 'No.', 'He left.'],
    );
    expect(_boxes(places.boxes(1)), ['16 10 19 12']);
    expect(_boxes(places.boxes(3)), ['45 10 48 12']);
  });

  test('joined letters, accents written apart and the letters of formulas are the same letters', () {
    final places = _find(
      _page([(5, 10, 'The of\uFB01ce in Orle\u0301ans counted \u{1D436}\u{1D442}2 by hand.')]),
      ['The office in Orléans counted CO₂ by hand.'],
    );
    expect(places.boxes(0), hasLength(1));
  });

  test('a word written from right to left is taken from its right', () {
    final places = _find(_page([(5, 10, 'שלום')]), ['שלום']);
    expect(_boxes(places.boxes(0, 0, 1)), ['8 10 9 12']);
    expect(places.at(0.085, 0.11), (unit: 0, offset: 0));
  });

  test('a raised mark makes its line no taller', () {
    final page = PageWords(['The', 'sea.', '4'], [100, 1000, 400, 1200, 500, 1000, 900, 1200, 900, 950, 1000, 1050]);
    expect(_boxes(_find(page, ['The sea.4']).boxes(0)), ['1 10 10 12']);
  });

  test('a finger on a page finds the sentence and the place in it, and none in the margin', () {
    final places = _find(
      _page([(10, 10, 'The harbour was quiet. Nobody came.'), (10, 20, 'A caption.')]),
      ['The harbour was quiet.', 'Nobody came.'],
    );
    expect(places.at(0.155, 0.11), (unit: 0, offset: 5));
    expect(places.at(0.335, 0.125), (unit: 1, offset: 0), reason: 'just under it');
    expect(places.at(0.9, 0.11), isNull);
    expect(places.at(0.12, 0.21), isNull, reason: 'words of the page that are not read');
  });

  test('a page with no words, or with others, has no places', () {
    expect(_find(PageWords(const [], const []), ['The harbour was quiet.']).units, isEmpty);
    expect(_find(_page([(1, 1, '\u0003\u0004 qqqq xx')]), ['The harbour was quiet.']).units, isEmpty);
  });

  test('what the phone gives is read, and anything else refused', () {
    final page = PageWords.fromPlatform({
      'words': 'The\nsea',
      'boxes': [0, 0, 100, 100, 200, 0, 300, 100],
    });
    expect(page?.words, ['The', 'sea']);
    expect(PageWords.fromPlatform({'words': '', 'boxes': <int>[]})?.words, isEmpty);
    expect(PageWords.fromPlatform({'words': 'The sea', 'boxes': <int>[]}), isNull);
    expect(PageWords.fromPlatform(null), isNull);
  });

  test('the sentences looked for on a page: its own, and those of the paragraph before that may run on', () {
    final layout = ReadingLayout.build(ingestPdfText(
      id: 'x',
      filename: 'x.pdf',
      pages: [
        for (final p in ['amber', 'birch', 'cedar'])
          [
            for (var i = 0; i < 3; i++)
              '\u2029The $p of paragraph $i was the first thing anyone saw there. It stood by the door, and was '
                  'mostly left alone. Nobody knew who had put it there.',
          ].join('\n'),
      ],
    ));
    final asked = sentencesOfPage(layout, 1);
    final own = asked.where((s) => !s.carried), before = asked.where((s) => s.carried);
    expect(own.every((s) => layout.unitPage[s.unit] == 1), isTrue);
    expect(own.map((s) => s.text).join(), allOf(contains('birch of paragraph 0'), contains('birch of paragraph 2')));
    expect(before, isNotEmpty);
    expect(before.every((s) => layout.unitPage[s.unit] == 0), isTrue);
    expect(asked.map((s) => s.unit), orderedEquals([...asked.map((s) => s.unit)]..sort()));
    expect(sentencesOfPage(layout, 0).any((s) => s.carried), isFalse);
  });
}
