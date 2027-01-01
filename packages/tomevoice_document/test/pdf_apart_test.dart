// What a page of a PDF has on it besides its running text, and where it goes:
// notes at the foot of each column, tables, captions, the words in a figure,
// who wrote a paper, headings, and the list of what it cites. Every page here
// is made up; only how its lines lie is as papers set in two columns are.

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

/// One line of a page: where it lies, its size, whether the extractor starts
/// a paragraph at it, and how many of its first characters are set raised.
class _L {
  const _L(this.text, this.x, this.y, {this.w = 240, this.size = 9, this.para = false, this.raised = 0, this.gaps = const []});
  final String text;
  final int x, y, w;
  final double size;
  final bool para;
  final int raised;

  /// Where a word starts after a gap, and the gap's two edges.
  final List<(String, int, int)> gaps;
}

Book _book(List<List<_L>> pages) => bookFromPdfText(
      id: 'paper',
      title: 'A paper',
      pages: [
        for (final p in pages) [for (final (i, l) in p.indexed) '${l.para || i == 0 ? pdfParagraphMark : ''}${l.text}'].join('\n'),
      ],
      layout: [
        for (final p in pages)
          [
            for (final l in p) ...[l.x, l.y, l.w, (l.size * 10).round(), l.text.length],
          ],
      ],
      raised: [
        for (final p in pages)
          [
            for (final (i, l) in p.indexed)
              if (l.raised > 0) ...[i, 0, l.raised],
          ],
      ],
      gaps: [
        for (final p in pages)
          [
            for (final (i, l) in p.indexed)
              for (final (word, end, start) in l.gaps) ...[i, l.text.indexOf(word), end, start],
          ],
      ],
    );

const _left = 54, _right = 318;

/// Full lines of a paragraph, none of which ends a sentence, one under
/// another from [y].
List<_L> _text(int x, int y, int lines, String word, {bool end = false}) => [
      for (var i = 0; i < lines; i++)
        _L(
          end && i == lines - 1
              ? 'and that was the last that was heard of the $word.'
              : '${i == 0 ? 'The' : 'and the'} $word of line $i went along the harbour wall with',
          x,
          y + i * 11,
          para: i == 0,
        ),
    ];

List<Block> _blocks(Book b) => [for (final s in b.sections) ...s.blocks];
List<String> _of(Book b, BlockRole role) => [for (final x in _blocks(b)) if (x.role == role) x.text];

void main() {
  test("each column's notes are its own, and one runs on at the foot of the next column", () {
    final book = _book([
      [
        ..._text(_left, 94, 30, 'amber'),
        const _L('1See the harbour master’s book for', _left, 690, size: 7, para: true, raised: 1),
        const _L('the year of the flood.', _left, 698, size: 7, w: 90),
        const _L('2https://example.org/tides/one-of-the-largest-', _left, 706, size: 7, raised: 1),
        const _L('spring-tides/', _left, 714, size: 7, w: 50),
        ..._text(_right, 94, 30, 'birch'),
        const _L('3~26% of the boats were away. Of the rest it is asked whether', _right, 706, size: 7, para: true, raised: 1),
        const _L('12 of them, or more, were ever', _right, 714, size: 7),
      ],
      [
        ..._text(_left, 94, 30, 'cedar'),
        const _L('seen again by anyone who knew them.', _left, 714, size: 7, para: true),
        ..._text(_right, 94, 30, 'dune', end: true),
      ],
    ]);
    expect(_of(book, BlockRole.footnote), [
      '1 See the harbour master’s book for the year of the flood.',
      '2 https://example.org/tides/one-of-the-largest-spring-tides/',
      '3 ~26% of the boats were away. Of the rest it is asked whether 12 of them, or more, were ever seen again by '
          'anyone who knew them.',
    ]);
    // Nothing of them is left in the text.
    expect(_of(book, BlockRole.paragraph).join(' '), isNot(contains('tides')));
    expect(_of(book, BlockRole.paragraph).join(' '), isNot(contains('seen again')));
  });

  test('small print at the foot of a column that carries nothing on stays where it is', () {
    final book = _book([
      [
        ..._text(_left, 94, 30, 'amber', end: true),
        ..._text(_right, 94, 30, 'birch', end: true),
        const _L('Printed by the harbour press, in a small edition.', _right, 714, size: 7, para: true),
      ],
    ]);
    expect(_of(book, BlockRole.footnote), isEmpty);
    expect(_of(book, BlockRole.paragraph).last, startsWith('Printed by the harbour press'));
  });

  group('a table', () {
    List<_L> table(int x, int y) => [
          _L('Year Boat', x + 6, y, w: 48, size: 8, para: true, gaps: [('Boat', x + 22, x + 32)]),
          _L('Length Crew', x + 130, y, w: 100, size: 8, gaps: [('Crew', x + 170, x + 200)]),
          for (final (i, (year, name, length, crew)) in const [
            ('1901', 'Heron (large)', '34.5', '12'),
            ('1902', 'Tern [39]', '21.0', '6'),
            ('1904', 'Gull', '18.25', '–'),
          ].indexed) ...[
            _L('$year $name', x + 6, y + 14 + i * 10, w: 90, size: 8, para: i == 0, gaps: [(name, x + 22, x + 32)]),
            _L(length, x + 140, y + 14 + i * 10, w: 25, size: 8),
            _L(crew, x + 210, y + 14 + i * 10, w: 12, size: 8),
          ],
        ];

    test('keeps its rows and columns, is not read, and leaves the sentence round it whole', () {
      final book = _book([
        [
          ..._text(_left, 94, 40, 'amber'),
          ...table(_right, 94),
          const _L('Table 1: The boats of the harbour', _right + 20, 152, w: 200, para: true),
          const _L('the rest of it was never found again, and nobody looked', _right, 190, para: true),
          ..._text(_right, 201, 20, 'birch', end: true).skip(1),
        ],
      ]);
      final grid = _blocks(book).singleWhere((b) => b.role == BlockRole.grid);
      expect(grid.look.cells, [
        ['Year', 'Boat', 'Length', 'Crew'],
        ['1901', 'Heron (large)', '34.5', '12'],
        ['1902', 'Tern [39]', '21.0', '6'],
        ['1904', 'Gull', '18.25', '–'],
      ]);
      expect(grid.look.heads, 1);
      expect(_of(book, BlockRole.caption), ['Table 1: The boats of the harbour']);
      final said = ReadingLayout.build(book).units.map((u) => u.text).join(' ');
      expect(said, contains('went along the harbour wall with the rest of it was never found again'));
      expect(said, isNot(contains('Heron')));
      expect(said, isNot(contains('The boats of the harbour')));
    });

    test('as wide as the page is read across, not as the two columns', () {
      final book = _book([
        [
          const _L('Table 2. What was landed, by month', 200, 94, w: 210, para: true),
          for (final (i, r) in const [
            ('Month', 'Herring', 'Cod', 'Mackerel'),
            ('January', '120', '14', '3'),
            ('February', '98', '21', '0'),
            ('March', '143', '9', '17'),
          ].indexed) ...[
            _L(r.$1, 90, 110 + i * 11, w: 40, size: 8, para: i == 0),
            _L(r.$2, 220, 110 + i * 11, w: 30, size: 8),
            _L(r.$3, 350, 110 + i * 11, w: 20, size: 8),
            _L(r.$4, 480, 110 + i * 11, w: 30, size: 8),
          ],
          ..._text(_left, 190, 30, 'amber'),
          ..._text(_right, 190, 30, 'birch', end: true),
        ],
      ]);
      expect(_blocks(book).singleWhere((b) => b.role == BlockRole.grid).look.cells, [
        ['Month', 'Herring', 'Cod', 'Mackerel'],
        ['January', '120', '14', '3'],
        ['February', '98', '21', '0'],
        ['March', '143', '9', '17'],
      ]);
      expect(_of(book, BlockRole.paragraph), hasLength(1));
    });

    test('is not made of a numbered list, nor of prose that names one', () {
      final book = _book([
        [
          ..._text(_left, 94, 5, 'amber', end: true),
          for (final (i, t) in const ['Ropes', 'Sails', 'Lamps', 'Oars', 'Anchors'].indexed) ...[
            _L('${i + 1}.', _left, 160 + i * 12, w: 8, para: true),
            _L(t, _left + 40, 160 + i * 12, w: 40),
          ],
          const _L('The keeper counted them all again that night, as he had in', _left, 240, para: true),
          const _L('Table 1. He found that two of the lamps were gone.', _left, 251),
        ],
      ]);
      expect(_blocks(book).map((b) => b.role), isNot(contains(BlockRole.grid)));
      expect(_blocks(book).map((b) => b.role), isNot(contains(BlockRole.caption)));
      expect(_of(book, BlockRole.paragraph).join(' '), contains('Anchors'));
    });
  });

  test('a figure made of text is shown over its caption and not read; the labels of a chart are left out', () {
    final book = _book([
      [
        ..._text(_left, 94, 40, 'amber'),
        const _L('Question: Who keeps the lamp at the end of the wall?', _right, 96, size: 8, para: true),
        const _L('Answer: The harbour master keeps it himself.', _right, 106, size: 8, w: 200),
        const _L('Figure 1: What the harbour master was asked', _right + 10, 124, para: true),
        ..._text(_right, 160, 20, 'birch'),
        const _L('0', _right, 420, size: 7, w: 5, para: true),
        const _L('High water', _right + 80, 420, size: 7, w: 40),
        const _L('100', _right, 440, size: 7, w: 12),
        const _L('Fig. 2. The tides', _right + 60, 460, w: 90, para: true),
      ],
    ]);
    expect(_of(book, BlockRole.figure),
        ['Question: Who keeps the lamp at the end of the wall? Answer: The harbour master keeps it himself.']);
    expect(_of(book, BlockRole.caption), ['Figure 1: What the harbour master was asked', 'Fig. 2. The tides']);
    final said = ReadingLayout.build(book).units.map((u) => u.text).join(' ');
    expect(said, isNot(contains('harbour master')));
    expect(said, isNot(contains('High water')));
    expect(_of(book, BlockRole.paragraph), hasLength(1), reason: 'the sentence goes on past them');
  });

  group('a heading set large', () {
    test('is one, and does not run into the text under it', () {
      final book = _book([
        [
          const _L('4.4 Ropes, Sails & the Reckoning of Lamps', _left, 94, size: 10.9, w: 230, para: true),
          const _L('In sum, the lamps were counted twice that winter and', _left, 108, para: true),
          ..._text(_left, 119, 30, 'amber', end: true).skip(1),
        ],
      ]);
      final blocks = _blocks(book);
      expect(blocks.first.role, BlockRole.heading);
      expect(blocks.first.text, '4.4 Ropes, Sails & the Reckoning of Lamps');
      expect(blocks[1].text, startsWith('In sum, the lamps'));
    });

    test('a letter set large to open a chapter is not', () {
      final book = _book([
        [
          const _L('T', _left, 100, size: 30, w: 20, para: true),
          const _L('he lamps were counted twice that winter, and the boats', _left + 22, 100, w: 218),
          ..._text(_left, 111, 30, 'amber', end: true).skip(1),
        ],
      ]);
      expect(_blocks(book).map((b) => b.role), everyElement(BlockRole.paragraph));
    });
  });

  test('who wrote a paper, and how it is filed, are shown and not read', () {
    final book = _book([
      [
        const _L('The Lamps of Small Harbours', 158, 96, w: 290, size: 17.2, para: true),
        const _L('Ada Quill∗', 140, 143, w: 86, size: 12, para: true),
        const _L('ada@example.edu', 148, 155, w: 71, size: 10),
        const _L('University of the Strand', 131, 167, w: 105, size: 10),
        const _L('Bo Reed', 394, 143, w: 71, size: 12, para: true),
        const _L('bo@example.org', 386, 155, w: 87, size: 10),
        const _L('Cy Marsh', 140, 190, w: 86, size: 12, para: true),
        const _L('Institute of Tides', 148, 202, w: 71, size: 10),
        const _L('ABSTRACT', _left, 226, w: 58, size: 10.9, para: true),
        ..._text(_left, 239, 10, 'amber', end: true).map((l) => _L(l.text, l.x, l.y)),
        const _L('CCS CONCEPTS', _left, 370, w: 81, size: 10.9, para: true),
        const _L('• Harbours → Lamps.', _left, 384, w: 100),
        const _L('ACM Reference Format:', _left, 398, w: 87, size: 8),
        const _L('Ada Quill, Bo Reed and Cy Marsh. 2021. The Lamps.', _left, 409, size: 8),
        const _L('1 INTRODUCTION', _left, 430, w: 103, size: 10.9, para: true),
        ..._text(_left, 444, 15, 'birch').map((l) => _L(l.text, l.x, l.y)),
        const _L('∗Both wrote as much as each other.', _left, 625, w: 90, size: 7, raised: 1),
        const _L('This work is licensed under terms of its own.', _left, 670, size: 7, para: true),
        const _L('ISBN 978-0-0000-0000-0', _left, 678, w: 90, size: 7),
        for (final l in _text(_right, 226, 38, 'cedar')) _L(l.text, l.x, l.y, para: l.y == 226),
      ],
      [..._text(_left, 94, 30, 'dune', end: true)],
    ]);
    final said = ReadingLayout.build(book).units.map((u) => u.text).join(' ');
    for (final left in ['example', 'Strand', 'Institute', 'Harbours →', 'Reference Format', 'licensed', 'ISBN', 'Both wrote']) {
      expect(said, isNot(contains(left)), reason: left);
    }
    expect(said, startsWith('The Lamps of Small Harbours ABSTRACT'));
    expect(_of(book, BlockRole.footnote), containsAllInOrder([
      'Ada Quill∗ · ada@example.edu · University of the Strand',
      'Cy Marsh · Institute of Tides',
      'Bo Reed · bo@example.org',
    ]));
    // The introduction runs on from the foot of the left column.
    expect(said, contains('birch of line 14 went along the harbour wall with The cedar of line 0'));
  });

  test('a list of references is a paragraph an entry, however its lines were marked', () {
    final book = _book([
      [
        ..._text(_left, 94, 40, 'amber', end: true),
        ..._text(_right, 94, 40, 'birch', end: true),
      ],
      [
        const _L('REFERENCES', _left, 94, w: 69, size: 10.9, para: true),
        for (var i = 1; i <= 12; i++) ...[
          _L('[$i] Ada Quill and Bo Reed. ${1990 + i}. On the lamps of', i < 10 ? 60 : 57, 90 + i * 16, size: 7, para: i.isEven),
          _L('harbour number $i. Strand Press, 12–19.', 72, 98 + i * 16, size: 7, para: i % 3 == 0),
        ],
        const _L('A THE QUESTIONS ASKED', _left, 320, w: 130, size: 10.9, para: true),
        ..._text(_left, 334, 10, 'cedar', end: true),
      ],
    ]);
    final texts = [for (final b in _blocks(book)) b.text];
    expect(texts, contains('[3] Ada Quill and Bo Reed. 1993. On the lamps of harbour number 3. Strand Press, 12–19.'));
    expect(texts.where((t) => t.startsWith('[')), hasLength(12));
    final layout = ReadingLayout.build(book, displayOnly: true);
    expect(layout.units.map((u) => u.text).join(' '), isNot(contains('Strand Press')));
    expect(layout.units.last.text, contains('cedar'), reason: 'what follows the list is read');
    expect(layout.items.where((i) => i.displayOnly), hasLength(12), reason: 'and the list is on the page');
  });

  test('a hyphen at a line’s end stays in a compound the book uses the parts of', () {
    final book = _book([
      [
        const _L('The ever more patient keeper saw the increasing swell of ever-', _left, 94, para: true),
        const _L('increasing tides, and had no exam-', _left, 105),
        const _L('ple for it in any book of his, nor in the Self-', _left, 116),
        const _L('Supervised Reckoner that he kept beside the lamp.', _left, 127),
      ],
    ]);
    expect(
      _blocks(book).single.text,
      'The ever more patient keeper saw the increasing swell of ever-increasing tides, and had no example for it in any '
      'book of his, nor in the Self-Supervised Reckoner that he kept beside the lamp.',
    );
  });

  test('the letters of a formula are plain ones', () {
    String math(Iterable<int> runes) => String.fromCharCodes(runes);
    final book = _book([
      [
        _L('The lamp gives off ${math([0x1D436, 0x1D442])}2 each night, and ${math([0x1D6FC, 0x1D7D0])} of it stays', _left, 94, para: true),
        _L('with the keeper, ${math([0x1D5B5, 0x1D4B6, 0x1D6C0])} of ${math([0x1D7FF])} in all.', _left, 105),
      ],
    ]);
    expect(_blocks(book).single.text,
        'The lamp gives off CO2 each night, and α2 of it stays with the keeper, VaΩ of 9 in all.');
  });

  test('a page whose last line ends in a bracket runs on, in lower case', () {
    final book = _book([
      [..._text(_left, 94, 4, 'amber'), const _L('that is both clear and (it is said, seemingly)', _left, 138)],
      [const _L('honest in its own right, to those who ask.', _left, 94, para: true)],
    ]);
    expect(_blocks(book).single.text, endsWith('(it is said, seemingly) honest in its own right, to those who ask.'));
  });
}
