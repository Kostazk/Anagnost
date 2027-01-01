// What papers have that books do not (see formats/pdf_paper.dart): a stamp in
// the margin, headings no larger than the text, equations, lines about the
// journal. Every page here is made up.

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

/// One line of a page: where it lies, its size and whether the extractor
/// starts a paragraph at it.
class _L {
  const _L(this.text, this.x, this.y, {this.w = 240, this.size = 9, this.para = false});
  final String text;
  final int x, y, w;
  final double size;
  final bool para;
}

Book _book(List<List<_L>> pages, {String? title = 'A paper'}) => bookFromPdfText(
      id: 'paper',
      title: title,
      pages: [
        for (final p in pages) [for (final (i, l) in p.indexed) '${l.para || i == 0 ? pdfParagraphMark : ''}${l.text}'].join('\n'),
      ],
      layout: [
        for (final p in pages)
          [
            for (final l in p) ...[l.x, l.y, l.w, (l.size * 10).round(), l.text.length],
          ],
      ],
    );

List<Block> _blocks(Book b) => [for (final s in b.sections) ...s.blocks];
List<String> _of(Book b, BlockRole role) => [for (final x in _blocks(b)) if (x.role == role) x.text];

/// The top of a paper's first page: its title, who wrote it, an abstract.
List<_L> _front() => [
      const _L('On the keeping of harbours', 150, 80, w: 300, size: 16, para: true),
      const _L('Ada Example', 250, 100, w: 80, size: 10, para: true),
      const _L('Department of Tides, University of Nowhere', 200, 112, w: 200, size: 10),
      const _L('Abstract', 54, 140, w: 50, size: 9, para: true),
      ..._wide(160, 4, 'abstract'),
    ];

/// Full lines of a page set in one column.
List<_L> _wide(int y, int lines, String word) => [
      for (var i = 0; i < lines; i++)
        _L('${i == 0 ? 'The' : 'and the'} $word of line $i went along the harbour wall and out to the boats with', 54, y + i * 11, w: 500, para: i == 0),
    ];

String _said(Book b) {
  final layout = ReadingLayout.build(b, displayOnly: true);
  return [for (final u in layout.units) spokenText(u.text, u.silent).text].join(' ');
}

void main() {
  test('a stamp set sideways up the margin is no part of the paper, and the title is found under it', () {
    final book = _book([
      [
        ..._front(),
        ..._wide(230, 6, 'amber'),
        for (final (i, s) in ['ar', 'X', 'iv', ':2', '61', '1.', '01', '23', '4v', '1 ', '[', 'cs', '.L', 'O', '] ', '6', 'N', 'ov', '2', '02', '6'].indexed)
          _L(s, 250 + i * 15, 38, w: 15, size: 20, para: true),
      ],
    ], title: 'untitled');
    expect(book.metadata.title, 'On the keeping of harbours');
    expect(_of(book, BlockRole.heading), ['On the keeping of harbours', 'Abstract']);
    expect(_said(book), isNot(contains('cs')));
  });

  test('numbered lines by themselves are headings and chapters; a numbered list and a numbered paragraph are not', () {
    final book = _book([
      [
        ..._front(),
        const _L('1 Introduction', 54, 220, w: 70, para: true),
        ..._wide(240, 4, 'amber'),
        const _L('1. Mend the nets', 64, 284, w: 90),
        const _L('2. Mend the boats', 64, 295, w: 90),
        ..._wide(306, 3, 'birch'),
        const _L('2 How it was done', 54, 360, w: 90, para: true),
        ..._wide(380, 3, 'cedar'),
        const _L('2.1 The boats', 54, 434, w: 70),
        ..._wide(450, 3, 'dune'),
        const _L('3 What came of it', 54, 504, w: 90),
        ..._wide(520, 3, 'elm'),
      ],
    ]);
    expect(_of(book, BlockRole.heading), ['On the keeping of harbours', 'Abstract', '1 Introduction', '2 How it was done', '2.1 The boats', '3 What came of it']);
    expect([for (final s in book.sections) s.title], ['Opening pages', 'Abstract', '1 Introduction', '2 How it was done', '3 What came of it']);
  });

  test('an equation on a line of its own stands in its place and is not read; one in a sentence is', () {
    final book = _book([
      [
        ..._front(),
        ..._wide(230, 4, 'amber'),
        const _L('h(t) = a + b', 240, 290, w: 80, para: true),
        const _L('c', 300, 300, w: 6, size: 7),
        const _L('(1)', 540, 290, w: 14),
        const _L('where the height is given by h = 3 for all of the boats in the harbour and by', 54, 320, w: 500, para: true),
        ..._wide(331, 3, 'birch'),
      ],
    ]);
    expect(_of(book, BlockRole.math), ['h(t) = a + b (1) c']);
    final blocks = _blocks(book);
    final at = blocks.indexWhere((b) => b.role == BlockRole.math);
    expect(blocks[at + 1].text, startsWith('where the height is given by h = 3'));
    expect(_said(book), allOf(contains('h = 3 for all'), isNot(contains('a + b'))));
  });

  test('a list of references that nothing heads is found by its numbers', () {
    final book = _book([
      [..._front(), ..._wide(230, 30, 'amber')],
      [
        ..._wide(60, 20, 'birch'),
        for (var n = 1; n <= 9; n++) ...[
          _L('[$n] A. Nobody and B. Noone, A made-up work on harbours and', 54, 300 + n * 22, w: 480, size: 7, para: true),
          _L('their walls, J. Nowhere $n, 12 (19${n}0).', 64, 309 + n * 22, w: 200, size: 7),
        ],
      ],
    ]);
    expect(referencesOf(book), hasLength(1));
    expect(_said(book), isNot(contains('Nobody')));
  });

  test('lines about the journal are shown and not read, and a sentence with a date in it is', () {
    final book = _book([
      [
        const _L('Journal of Nowhere 12, 34', 54, 40, w: 120, para: true),
        ..._front(),
        const _L('Received 3 March 2020; accepted 4 May 2020', 54, 215, w: 200, para: true),
        ..._wide(230, 3, 'amber'),
        const _L('received 12 boats in 2007, and the harbour master was content with all of them, as', 54, 263, w: 500),
        ..._wide(274, 3, 'birch'),
        const _L('doi:10.1234/nowhere.5678', 54, 330, w: 120, para: true),
      ],
    ]);
    expect(_said(book), allOf(contains('received 12 boats in 2007'), isNot(contains('3 March')), isNot(contains('Journal of Nowhere')), isNot(contains('10.1234'))));
  });

  test('names set in columns under the title are not read, nor a line of the text taken for the journal by its first words', () {
    final book = _book([
      [
        _front().first,
        for (final (i, n) in ['Ada Example', 'Ben Nobody', 'Cleo Noone', 'Dan Nowhere', 'Nowhere Labs'].indexed) _L(n, 60 + i * 90, 110, w: 60, para: true),
        ..._front().skip(3),
        ..._wide(230, 3, 'amber'),
        const _L('published by the harbour master in the year of the flood, and read by all of them on', 54, 263, w: 500),
        ..._wide(274, 3, 'birch'),
        const _L('doi:10.1234/nowhere.5678', 54, 330, w: 120, para: true),
      ],
    ]);
    expect(_said(book), allOf(contains('published by the harbour master'), isNot(contains('Ben Nobody')), isNot(contains('Nowhere Labs'))));
  });

  test('small capitals head a section, and an appendix ends the references before it', () {
    final book = _book([
      [
        ..._front(),
        const _L('1 INTRODUCTION', 54, 220, w: 90, size: 7.5, para: true),
        ..._wide(240, 4, 'amber'),
        const _L('2 TRIALS', 54, 304, w: 60, size: 7.5, para: true),
        ..._wide(324, 4, 'birch'),
        const _L('REFERENCES', 54, 390, w: 60, size: 7.5, para: true),
        for (var n = 0; n < 5; n++) _L('A. Nobody and B. Noone. A made-up work on harbours, number $n. Nowhere, 199$n.', 54, 410 + n * 14, w: 400, para: true),
        const _L('3 APPENDIX', 54, 505, w: 60, size: 7.5, para: true),
        ..._wide(525, 6, 'cedar'),
      ],
    ]);
    expect([for (final s in book.sections) s.title!.toLowerCase()], containsAllInOrder(['1 introduction', '2 trials', 'references', '3 appendix']));
    expect(_said(book), allOf(contains('The cedar of line 0'), isNot(contains('Nobody'))));
  });

  test('small print that is all of a page under its heading is read', () {
    final book = _book([
      [..._front(), ..._wide(230, 30, 'amber')],
      [
        const _L('Questions', 54, 60, w: 50, para: true),
        for (var i = 0; i < 12; i++) _L('${i + 1}. Ask the harbour master whether boat number $i came home that year.', 54, 80 + i * 9, w: 300, size: 6, para: true),
      ],
    ]);
    expect(_said(book), contains('whether boat number 11 came home'));
  });

  test('a book that is no paper keeps its numbered lines and sums as they were', () {
    final book = _book([
      [
        ..._wide(60, 6, 'amber'),
        const _L('1 Introduction', 54, 150, w: 70, para: true),
        ..._wide(170, 6, 'birch'),
        const _L('a = b + c', 240, 260, w: 80, para: true),
        ..._wide(290, 6, 'cedar'),
      ],
    ]);
    expect(_of(book, BlockRole.math), isEmpty);
    expect(_said(book), contains('a = b + c'));
  });
}
