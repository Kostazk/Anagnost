import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

Book _article(String body, {String title = 'On rice', List<String> authors = const ['A. Writer', 'B. Writer']}) => Book(
      id: 'a',
      metadata: BookMetadata(title: title, authors: authors),
      sections: [Section(id: 's', index: 0, title: 'A name a model gave it', blocks: blocksFromHtml('<html><body>$body</body></html>'))],
      toc: const [],
      source: SourceKind.html,
    );

void main() {
  group('an article as text', () {
    test('opens with what it is, and says its title once', () {
      final book = _article('<h1>On rice</h1><p>The first words.</p><h2>Water</h2><p>The next.</p>');
      expect(
        articleAsText(book, from: 'Site · 9 February 2023', address: 'https://site.test/rice'),
        'On rice\nA. Writer, B. Writer\nSite · 9 February 2023\nhttps://site.test/rice\n\n'
        'The first words.\n\nWater\n\nThe next.',
      );
    });

    test('with a name of its reader’s, the one it had is not said again', () {
      final book = _article('<h1>On  Rice</h1><p>Words.</p>', authors: const []);
      expect(articleAsText(book, title: 'Rice and water'), 'Rice and water\n\nWords.');
      final named = _article('<h1>An older name</h1><p>Words.</p>', authors: const []);
      expect(articleAsText(named, alsoCalled: ['An older name']), 'On rice\n\nWords.');
      // Another heading it opens with is a part of it.
      expect(articleAsText(named), 'On rice\n\nAn older name\n\nWords.');
    });

    test('a heading further down that is called as it is stays', () {
      final book = _article('<p>Words.</p><h2>On rice</h2><p>More.</p>', authors: const []);
      expect(articleAsText(book), 'On rice\n\nWords.\n\nOn rice\n\nMore.');
    });

    test('lists and quotations keep their look', () {
      final book = _article(
        '<p>Two things:</p><ul><li>Rice<ul><li>Brown</li></ul></li><li>Water</li></ul>'
        '<ol><li>Sow</li><li>Wait</li></ol><blockquote><p>One said.</p><p>Another did.</p></blockquote><p>So it is.</p>',
        authors: const [],
      );
      expect(
        articleAsText(book),
        'On rice\n\nTwo things:\n\n• Rice\n  • Brown\n• Water\n1. Sow\n2. Wait\n\n> One said.\n\n> Another did.\n\nSo it is.',
      );
    });

    test('a table is its rows, with its caption', () {
      final book = Book(
        id: 'a',
        metadata: const BookMetadata(title: 'On rice'),
        sections: [
          Section(id: 's', index: 0, blocks: [
            makeBlock(role: BlockRole.caption, text: 'Fields by year'),
            makeBlock(role: BlockRole.grid, text: 'Year Fields 1984 12')
                .withLook(const BlockLook(cells: [['Year', 'Fields'], ['1984', '12']], heads: 1)),
            makeBlock(role: BlockRole.table, text: 'Row one'),
            makeBlock(role: BlockRole.table, text: 'Row two'),
          ]),
        ],
        toc: const [],
        source: SourceKind.html,
      );
      expect(articleAsText(book), 'On rice\n\nFields by year\n\nYear\tFields\n1984\t12\n\nRow one\nRow two');
    });

    test('pictures go with their captions, and a video leaves its address', () {
      final book = _article(
        '<p>Before.</p><figure><img src="a.jpg" alt="A field"/><figcaption>A field in May</figcaption></figure>'
        '<p>Between.</p><img src="b.jpg" alt="A film of a field" data-href="https://video.test/1"/><p>After.</p>',
        authors: const [],
      );
      expect(articleAsText(book), 'On rice\n\nBefore.\n\nBetween.\n\nA film of a field\nhttps://video.test/1\n\nAfter.');
    });

    test('the number of a note is not run into a year', () {
      final book = Book(
        id: 'a',
        metadata: const BookMetadata(title: 'On rice'),
        sections: [
          Section(id: 's', index: 0, blocks: [
            makeBlock(
              role: BlockRole.paragraph,
              text: 'It was 1984${silentMark('12')}. Then it was not${silentMark('[13]')}, or so${silentMark('*')}.',
            ),
            makeBlock(role: BlockRole.footnote, text: '${silentMark('12')} A year.'),
          ]),
        ],
        toc: const [],
        source: SourceKind.html,
      );
      expect(articleAsText(book), 'On rice\n\nIt was 1984[12]. Then it was not[13], or so*.\n\n[12] A year.');
    });

    test('one with no words is what it is called', () {
      expect(articleAsText(_article('', authors: const [])), 'On rice');
    });
  });
}
