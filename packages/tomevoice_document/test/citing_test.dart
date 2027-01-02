// A number in brackets that its sentence cannot do without is said as what it stands for.

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

void main() {
  String? who(String entry) => citedWork(entry)?.who;
  String? title(String entry) => citedWork(entry)?.title;

  group('an entry of the references', () {
    test('is told by whom it is, however the list is set', () {
      for (final entry in [
        '[3] A. Brook, L. Mill, and O. N. Stone (2021) On the keeping of gates. J. Gates 4, 1–9.',
        '[3] Ada Brook, Lena Mill, and Otto N. Stone. 2021. On the keeping of gates. In Proceedings of GATE.',
        '3. Brook, A., Mill, L., & Stone, O. N. (2021). On the keeping of gates. Journal of Gates, 4, 1–9.',
        '3 Brook A, Mill L, Stone ON. On the keeping of gates. J Gates. 2021;4:1–9.',
        '[3] Ada Brook, Lena Mill, and Otto N. Stone. On the keeping of gates. arXiv preprint, 2021.',
        '[3] A. Brook, L. Mill, and O. Stone, “On the keeping of gates,” J. Gates, vol. 4, 2021.',
        '3. Brook, A., Mill, L., Stone, O.: On the keeping of gates. In: Gates 2021, pp. 1–9 (2021)',
        'Brook, Ada, Lena Mill, and Otto Stone. “On the keeping of gates.” Journal of Gates 4 (2021).',
        '[3] A. Brook et al. On the keeping of gates. J. Gates, 2021.',
      ]) {
        expect(who(entry), 'Brook and others', reason: entry);
        expect(title(entry), 'On the keeping of gates', reason: entry);
      }
    });

    test('by one, by two, and by names of more than one word', () {
      expect(who('[1] Ada Brook. 2020. A gate.'), 'Brook');
      expect(who('[1] Ofir Mill and Lior Wolf. Using the gate to keep the garden. 2016.'), 'Mill and Wolf');
      expect(who('[1] Quentin de Marsh and Ada van der Brook (2019) The gate.'), 'de Marsh and van der Brook');
      expect(who('[1] T. Li, J. Wu (2022) The gate.'), 'Li and Wu');
    });

    test('a long title is said as far as its colon, or not at all', () {
      expect(title('[1] A. Brook (2020) The gate that stood open: a study of thirty gardens in four towns. J.'),
          'The gate that stood open');
      expect(title('[1] A. Brook (2020) Gates: a short history. J.'), 'Gates: a short history');
      expect(title('[1] A. Brook (2020) What does a gate keep in, and what does a gate keep out, when nobody at all is there. J.'),
          isNull);
    });

    test('what is no reference has no name', () {
      for (final note in [
        '3 This was later put right by the council, which had the gate taken down.',
        '[3] https://example.org/gates',
        '[3] See the discussion above.',
        '[3] Ibid.',
      ]) {
        expect(citedWork(note), isNull, reason: note);
      }
    });
  });

  test('which numbers a sentence leans on', () {
    for (final (before, after) in [
      ('As shown in ', ', the gate stays shut.'),
      ('Another way, similar to ', '.'),
      ('', ' shows that the gate stays shut.'),
      ('The data are those gathered by ', ' over ten years.'),
      ('Unlike ', ', we kept the gate.'),
      ('It does better than in ', ', and sooner.'),
    ]) {
      expect(leansOn(before, after), isTrue, reason: '$before[3]$after');
    }
    for (final (before, after) in [
      ('The gate stays shut ', '.'),
      ('A recent study ', ' found the gate shut.'),
      ('Brook et al. ', ' found the gate shut.'),
      ('It changes the garden they live in ', '.'),
      ('It is what the whole of it depends on ', ', as we saw.'),
      ('There are many kinds of use ', '.'),
    ]) {
      expect(leansOn(before, after), isFalse, reason: '$before[3]$after');
    }
  });

  group('in a paper', () {
    Book paper(String text) => ReadingLayout.build(parseTextString(
          '<html><body><h1>On gates</h1>$text${'<p>Nobody in the town had seen the garden for thirty years. </p>' * 12}<h2>References</h2>'
          '<p>[1] Ada Brook and Lena Mill. 2019. The open gate. Journal of Gates.</p>'
          '<p>[2] Otto Stone. 2020. Hinges: a short history. Journal of Gates.</p>'
          '<p>[3] J. Reed, K. Marsh, and P. Fenn. 2018. The garden wall. Journal of Walls.</p>'
          '<p>[4] T. Vale, K. Marsh, and P. Fenn. 2017. The ditch. Journal of Walls.</p>'
          '<p>[5] https://example.org/hedges, 2021.</p></body></html>',
          id: 'p',
          filename: 'p.html',
          kind: SourceKind.html,
        )).book;

    /// The paragraphs as they would be said, whatever else is left out.
    List<String> said(Book book) {
      final all = citationsSaid(book);
      return [
        for (final s in book.sections)
          for (final b in s.blocks)
            if (b.role == BlockRole.paragraph && b.text.contains(RegExp('gate')))
              (all[b.id] ?? const <SaidStretch>[])
                  .reversed
                  .fold(b.text, (t, r) => t.replaceRange(r.start, r.end, r.say)),
      ];
    }

    test('writer and title first, then the writer; what only bears a claim out is left', () {
      expect(said(paper('<p>As shown in [1], a gate may stand open. Many gates do [2, 3].</p><p>The gate of [1] was green.</p>')), [
        'As shown in Brook and Mill, “The open gate”, a gate may stand open. Many gates do [2, 3].',
        'The gate of Brook and Mill was green.',
      ]);
    });

    test('the title alone, where the writer is named', () {
      expect(said(paper('<p>This gate was drawn by Stone in [2] and by others.</p>')),
          ['This gate was drawn by Stone in “Hinges: a short history”, and by others.']);
    });

    test('several at once, and one after another', () {
      expect(said(paper('<p>A gate such as those of [1, 3] is best.</p>')),
          ['A gate such as those of Brook and Mill, and Reed and others is best.']);
      expect(said(paper('<p>We follow gates such as [2] and [3].</p>')),
          ['We follow gates such as Stone, “Hinges: a short history”, and Reed and others, “The garden wall”.']);
      expect(said(paper('<p>The gates in [1–4] are older.</p>')),
          ['The gates in Brook and Mill, Vale and others, and 2 more are older.']);
    });

    test('a number is not said in a bracket of its own, nor is an entry with no writer', () {
      expect(said(paper('<p>The gate is shut (see [1]), and green.</p>')), ['The gate is shut, and green.']);
      expect(said(paper('<p>The gate in [5] is green.</p>')), ['The gate in [5] is green.']);
    });

    test('in English only', () {
      final book = paper('<p>As shown in [1], the gate is open.</p>');
      expect(citationsSaid(book, language: 'de'), isEmpty);
      expect(citationsSaid(book, language: 'en-GB'), hasLength(1));
    });
  });

  test('"et al." does not end a sentence before its number', () {
    List<String> cut(String text) => [
          for (final b in parseTextString(text, id: 'a', filename: 'a.txt').sections.single.blocks)
            for (final s in b.sentences) s.of(b.text).trim(),
        ];
    expect(cut('Brook et al. [28] saw the gate shut. It was green.'), ['Brook et al. [28] saw the gate shut.', 'It was green.']);
    expect(cut('This was seen by Brook et al. [28] The gate was green.').length, 2);
  });
}
