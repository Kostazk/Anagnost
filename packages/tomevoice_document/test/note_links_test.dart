import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

const _prose = 'The lamp was lit each evening at dusk, and put out again at dawn, for as long as anyone could say. ';

/// A paper whose text says [words], with a numbered list of [listed] works.
Book _paper(String words, {int listed = 9, SourceKind? source}) => ingestString(
    '# The Lamp\n\n${_prose * 6}\n\n$words\n\n${_prose * 6}\n\n## References\n\n'
    '${[for (var i = 1; i <= listed; i++) '[$i] Quill, A. ${1990 + i}. On lamps, part $i. Strand Press.'].join('\n\n')}\n',
    filename: 'paper.md');

/// What each linked number of [layout] is, and the block it leads to.
List<(String, String)> _led(ReadingLayout layout) {
  final byId = {for (final i in layout.items) if (i.block != null) i.block!.id: i.block!.text};
  return [
    for (final i in layout.items)
      for (final l in i.block?.links ?? const <TextLink>[])
        if (noteOf(l) case final id?) (i.block!.text.substring(l.start, l.end), byId[id] ?? '?'),
  ];
}

void main() {
  test('a number in brackets leads to its entry in the references', () {
    final layout = ReadingLayout.build(_paper('As was said [3], and again [2, 5–7], of lamps.'), displayOnly: true);
    expect(_led(layout), [
      ('[3]', startsWith('[3] Quill')),
      ('[2', startsWith('[2] Quill')),
      (', 5', startsWith('[5] Quill')),
      ('–7]', startsWith('[7] Quill')),
    ].map((e) => isA<(String, String)>().having((l) => l.$1, 'mark', e.$1).having((l) => l.$2, 'note', e.$2)));
  });

  test('a page, a year and a number that is not on the list lead nowhere', () {
    final layout = ReadingLayout.build(
        _paper('So it was [e.g. 4, pp. 5–6], in [1994], and [12] is not there, nor a [sic].'), displayOnly: true);
    expect([for (final (mark, _) in _led(layout)) mark], ['[e.g. 4, pp. 5–6]']);
  });

  test('with no numbered list, numbers in brackets are what they are', () {
    expect(_led(ReadingLayout.build(_paper('As was said [1], of lamps.', listed: 2), displayOnly: true)), isEmpty);
  });

  test('the entries are not read with the notes, where those are', () {
    final layout = ReadingLayout.build(_paper('As was said [3].'), displayOnly: true, spoken: const {BlockRole.footnote});
    expect(layout.units.map((u) => u.text).join(' '), isNot(contains('Strand Press')));
    expect(_led(layout), hasLength(1));
  });

  group('the raised number of a PDF', () {
    Block said(String id, int page, String text, {String? mark}) {
      final at = mark == null ? -1 : text.indexOf(mark);
      return Block(
        id: id,
        role: BlockRole.paragraph,
        text: text,
        anchor: PageAnchor(page),
        sentences: [
          Sentence(startOffset: 0, endOffset: text.length, words: const [], silent: [
            if (mark != null) (start: at, end: at + mark.length),
          ]),
        ],
      );
    }

    Block note(String id, int page, String text) => said(id, page, text).withRole(BlockRole.footnote);

    Book pdf(List<Block> blocks) {
      final book = ingestString('x', filename: 'x.txt');
      return Book(
        id: book.id,
        source: SourceKind.pdf,
        metadata: book.metadata,
        toc: const [],
        sections: [Section(id: 's', index: 0, title: 'One', href: '', blocks: blocks)],
      );
    }

    test('leads to the note at the foot of its page, or of the next', () {
      final layout = ReadingLayout.build(
          pdf([
            said('a', 1, 'The lamp1 was lit.', mark: '1'),
            note('n1', 1, '1 At dusk.'),
            said('b', 2, 'The second2 was not.', mark: '2'),
            note('n2', 3, '2 It had no oil.'),
            said('c', 4, 'Another1 was.', mark: '1'),
            note('n3', 4, '1 With tallow.'),
            said('d', 5, 'The last7 has none.', mark: '7'),
            note('n4', 9, '7 Far from it.'),
          ]),
          displayOnly: true);
      expect(_led(layout), [('1', '1 At dusk.'), ('2', '2 It had no oil.'), ('1', '1 With tallow.')]);
    });
  });
}
