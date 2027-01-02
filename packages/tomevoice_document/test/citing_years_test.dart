// "(Brook et al., 2018)" is a source, and is passed over; "(Paris, 1968)" is a part of what is said.

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

void main() {
  Block block(String id, String text, [BlockRole role = BlockRole.paragraph]) =>
      Block(id: id, role: role, text: text, sentences: const [], anchor: const OffsetAnchor(0, 0));

  /// The first of [paragraphs] as the voice has it, with [references] at the end.
  String said(List<String> paragraphs, {List<String> references = const []}) {
    final blocks = [
      for (final (i, p) in paragraphs.indexed) block('p$i', p),
      if (references.isNotEmpty) block('h', 'References', BlockRole.heading),
      for (final (i, r) in references.indexed) block('r$i', r),
    ];
    final book = Book(
      id: 'b',
      metadata: const BookMetadata(title: 'Gates'),
      sections: [Section(id: 's', index: 0, blocks: blocks)],
      toc: const [],
      source: SourceKind.html,
    );
    final out = StringBuffer();
    var at = 0;
    for (final s in yearsPassed(book)['p0'] ?? const <SaidStretch>[]) {
      out
        ..write(paragraphs.first.substring(at, s.start))
        ..write(s.say);
      at = s.end;
    }
    return '$out${paragraphs.first.substring(at)}';
  }

  test('what gives a claim its source is passed over', () {
    for (final (text, heard) in [
      ('Gates are kept shut (Brook et al., 2018).', 'Gates are kept shut.'),
      ('Gates (Brook et al., 2018; Mill and Stone, 2021a, b) are kept shut.', 'Gates are kept shut.'),
      ('Gates are shut (see, e.g., Brook et al. 2018, pp. 4–9), and so on.', 'Gates are shut, and so on.'),
      ('Gates are shut [Brook et al., 2018], and so on.', 'Gates are shut, and so on.'),
      ('Gates are shut (Mill 1946, 123–26).', 'Gates are shut.'),
      ('Gates are shut (Mill, 2006: 466-470).', 'Gates are shut.'),
      ('Gates are shut (van der Mill & O’Stone, 2007, Ch. 10).', 'Gates are shut.'),
      ('Gates are shut (Brook et al., 2018, Ch. 3, especially section 3.6).', 'Gates are shut.'),
      ('Gates are shut (see de Mill 1975, p. 3 and Brook 1997).', 'Gates are shut.'),
      ('“Gates are shut” (Mill 1991, 12; my italics).', '“Gates are shut”.'),
      ('Brook et al. (2018) kept them shut.', 'Brook et al. kept them shut.'),
      ('As Mill (2014, p. 28) has it, gates are shut.', 'As Mill has it, gates are shut.'),
    ]) {
      expect(said([text]), heard, reason: text);
    }
  });

  test('what the sentence says is not', () {
    for (final text in [
      'The gates were torn down (Paris, 1968) and never put back.',
      'Her novel The Open Gate (1941) is about a garden.',
      'Ada Brook (1812–1870) kept the gate.',
      'The gates stood open (May 1977).',
      'The gates stood open (in 1968 they were shut).',
      'The Open Gate (London: Harbour Press, 2003) is long.',
      'They walked through (the gate was open until 1990).',
    ]) {
      expect(said([text, 'Gates are kept shut (Brook et al., 2018).']), text, reason: text);
    }
  });

  test('the list of references settles it', () {
    const text = 'Gates are shut (Brook, 1953), as Mill (2002) saw in his Gardens (2002).';
    expect(said([text]), text);
    expect(
      said([text], references: ['A. Brook. Gates: a history. Harbour Press, 1953.', 'Mill, L. (2002). Gardens. Harbour Press.']),
      'Gates are shut, as Mill saw in his Gardens (2002).',
    );
  });

  test('a text that cites so throughout is taken at its word', () {
    final others = ['Shut (Mill, 2001) and open (Stone, 2003).', 'Open (Marsh, 2004) or shut (Brook et al., 2018).'];
    expect(said(['Gates are shut (Hill, 2002).', ...others]), 'Gates are shut.');
    expect(said(['Gates are shut (Hill, 2002).', others.first]), 'Gates are shut (Hill, 2002).');
  });

  test('a sentence that leans on one says whose it is', () {
    for (final (text, heard) in [
      ('A gate like that of (Brook et al., 2018) stays shut.', 'A gate like that of Brook and others stays shut.'),
      ('This was shown by (Mill & Stone, 2021, p. 4).', 'This was shown by Mill and Stone.'),
      ('It stays shut. (Brook et al., 2018) shows why.', 'It stays shut. Brook and others shows why.'),
      ('It is the garden they live in (Brook et al., 2018).', 'It is the garden they live in.'),
    ]) {
      expect(said([text]), heard, reason: text);
    }
  });

  test('only the source goes where a bracket says more', () {
    expect(said(['Gates (a kind of door; Brook et al., 2018) are shut.']), 'Gates (a kind of door) are shut.');
    expect(said(['Gates (Mill 1973, 314; I have left out the hinges) are shut.']), 'Gates (I have left out the hinges) are shut.');
  });

  test('a long bracket of names takes no time', () {
    final names = List.filled(70, 'Abcdef').join(' ');
    final clock = Stopwatch()..start();
    said(['($names 1990!)', '(${'A.B.' * 100} 1990!)', '(${'Ab, ' * 120} 1990!)']);
    expect(clock.elapsedMilliseconds, lessThan(1500));
  });
}
