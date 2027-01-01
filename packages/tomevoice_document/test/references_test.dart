import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

const _prose = 'The lamp was lit each evening at dusk, and put out again at dawn, for as long as anyone could say. ';

String _paper({String title = 'References', String after = ''}) => '# The Lamp\n\n${_prose * 6}\n\n${_prose * 6}\n\n'
    '## $title\n\n'
    'Quill, A. (1991). On the lamps of harbours. Strand Press.\n\n'
    'Reed, B. (1994). A second lamp. Strand Press.\n\n'
    'Marsh, C. A third, from https://example.org/lamps.\n\n$after';

Book _book(String md) => ingestString(md, filename: 'paper.md');

void main() {
  test('what such a list is headed, in the languages it is headed in', () {
    for (final t in ['References', 'REFERENCES', '8. References', 'VII Bibliography', 'Works Cited', 'Βιβλιογραφία', 'Literaturverzeichnis', 'Références bibliographiques']) {
      expect(headsReferences(t), isTrue, reason: t);
    }
    for (final t in ['References to the lamp', 'Notes', 'A bibliography of lamps', 'Referenced']) {
      expect(headsReferences(t), isFalse, reason: t);
    }
  });

  test('a list of references is shown, and neither read nor counted', () {
    final book = _book(_paper());
    final layout = ReadingLayout.build(book, displayOnly: true);
    expect(layout.units.map((u) => u.text).join(' '), isNot(contains('Strand Press')));
    expect([for (final i in layout.items) if (i.displayOnly) i.block!.text], hasLength(3));
    expect(wordCountOf(book), countWords('The Lamp ${_prose * 12}'));
  });

  test('what comes after it is read', () {
    final book = _book(_paper(after: '## Appendix\n\n$_prose\n'));
    final said = ReadingLayout.build(book).units.map((u) => u.text).join(' ');
    expect(said, contains('Appendix'));
    expect(said, isNot(contains('Strand Press')));
  });

  test('a chapter called so that is prose, and a book that is a bibliography, are read', () {
    final prose = _book('# The Lamp\n\n${_prose * 6}\n\n## References\n\n${_prose * 2}\n\n$_prose\n');
    expect(referencesOf(prose), isEmpty);
    final list = _book('# References\n\n${[for (var i = 0; i < 12; i++) 'Quill, A. (${1950 + i}). On the lamps of harbours. Strand Press.'].join('\n\n')}\n');
    expect(referencesOf(list), isEmpty);
    expect(ReadingLayout.build(list).units, isNotEmpty);
  });

  test('a reader who has notes read does not hear the list with them, and it is shown', () {
    final layout = ReadingLayout.build(_book(_paper()), displayOnly: true, spoken: const {BlockRole.footnote});
    expect(layout.units.map((u) => u.text).join(' '), isNot(contains('Strand Press')));
    expect(layout.items.where((i) => i.displayOnly), hasLength(3));
  });
}
