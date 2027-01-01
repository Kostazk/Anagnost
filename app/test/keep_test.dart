// Find and keep: search, pronunciation rules, and saved places that survive
// a book's text being re-parsed.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/book_search.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/reader_screen.dart' show wordAt;
import 'package:tomevoice_spike/reading_rules.dart';

void main() {
  group('search', () {
    final texts = [
      'The café opened at dawn.',
      'Nobody came to the Cafe that day.',
      'They talked about concatenation.',
      'A cat sat. Another cat watched.',
    ];

    test('ignores case and accents', () {
      final hits = searchTexts(texts, 'CAFÉ');
      expect([for (final h in hits) h.unit], [0, 1]);
      expect(texts[0].substring(hits[0].start, hits[0].end), 'café');
    });

    test('finds every match in a sentence, and whole words when asked', () {
      expect(searchTexts(texts, 'cat').length, 3);
      expect([for (final h in searchTexts(texts, 'cat', wholeWords: true)) h.unit], [3, 3]);
    });

    test('a chapter is a range of sentences', () {
      expect(searchTexts(texts, 'cat', from: 3, to: 4).length, 2);
      expect(searchTexts(texts, 'café', from: 1, to: 3).single.unit, 1);
    });

    test('folding keeps every position', () {
      const s = 'Ærøskøbing — naïve façade';
      expect(foldForSearch(s).length, s.length);
    });
  });

  group('pronunciation', () {
    const rules = [
      SayRule(from: 'Zorian', to: 'Zor-ee-an'),
      SayRule(from: 'Kael', to: 'Kale'),
      SayRule(from: 'Kael Ardent', to: 'Kale Ar-dent'),
    ];

    test('whole words in any case, the longest first, and positions come back to the page', () {
      const page = 'Zorian looked at Kael. kael Ardent? zoriana';
      final said = respell(page, rules);
      expect(said.text, 'Zor-ee-an looked at Kale. Kale Ar-dent? zoriana');
      final looked = said.text.indexOf('looked');
      expect(said.toOriginal(looked), page.indexOf('looked'));
      final name = said.text.indexOf('Kale Ar-dent');
      expect(said.toOriginal(name), page.indexOf('kael Ardent'));
      expect(said.toOriginal(name + 'Kale Ar-dent'.length, end: true), page.indexOf('?'));
    });

    test('a book rule comes before the same word for every book', () {
      ReadingRules.instance.say = const [
        SayRule(from: 'Sunny', to: 'Sun-nee'),
        SayRule(from: 'Sunny', to: 'Sonny', book: 'shadow'),
      ];
      expect(respell('Sunny ran.', ReadingRules.instance.sayFor('shadow')).text, 'Sonny ran.');
      expect(respell('Sunny ran.', ReadingRules.instance.sayFor('other')).text, 'Sun-nee ran.');
    });

    test('the word under a finger', () {
      const t = "He said, “Zorian’s idea—no.”";
      expect(wordAt(t, t.indexOf('Zorian') + 2), 'Zorian’s');
      expect(wordAt(t, t.indexOf(',')), 'said');
      expect(wordAt('one two', 3), 'one', reason: 'a space means the word beside it');
      expect(wordAt('—   —', 2), '');
      expect(wordAt(t, t.indexOf('idea') + 4), 'idea');
    });
  });

  test('a saved place is found again by its words after the book is re-parsed', () {
    Book book(List<String> paras) => ingestString(paras.join(String.fromCharCodes([10, 10])), title: 'B');
    final before = ReadingLayout.build(book(['First paragraph here.', 'The line I loved most of all.']));
    final u = before.units.indexWhere((x) => x.text.startsWith('The line'));
    final mark = Mark(
      id: 'm',
      bookId: 'b',
      bookTitle: 'B',
      kind: MarkKind.quote,
      at: cursorOf(before.units[u]),
      text: before.units[u].text,
      created: DateTime(2026),
    );
    // A paragraph found in front of it on re-parsing.
    final after = ReadingLayout.build(
        book(['A preface that was missed before.', 'First paragraph here.', 'The line I loved most of all.']));
    expect(after.units[unitOfMark(after, mark)].text, startsWith('The line I loved'));
  });

  test('a quote is found by its words wherever the sentences around it are cut now', () {
    ReadingLayout laid(List<String> paras) =>
        ReadingLayout.build(ingestString(paras.join(String.fromCharCodes([10, 10])), title: 'B'));
    Mark quote(String text, {int span = 1}) => Mark(
        id: 'm', bookId: 'b', bookTitle: 'B', kind: MarkKind.quote, at: const ReadingCursor(blockIndex: 9), span: span,
        text: text, created: DateTime(2026));
    // It was a sentence of its own, its words cut from the ones before by
    // the reading of the time; now they go on from them, and over two.
    final now = laid([
      'The ferry was late that day.',
      'Whatever the timetable says, a ferry is a promise made by people who have seen the tide. It is kept with care.',
      'Nobody minded the wait very much.',
    ]);
    final m = quote('a ferry is a promise made by people who have seen the tide It is kept with care.');
    final found = wordsOfMark(now, m, 0)!;
    expect(now.units[found.unit].text, startsWith('Whatever the timetable'));
    expect(found.span, 2);
    expect(unitOfMark(now, m), found.unit);
    // Begun at the end of one sentence and gone on with in the next.
    final over = wordsOfMark(now, quote('that day. Whatever the timetable says, a ferry is a promise'), 3)!;
    expect(now.units[over.unit].text, startsWith('The ferry was late'));
    expect(over.span, 2);
    // Words that are not there are not found, nor one in many a sentence.
    expect(wordsOfMark(now, quote('The bridge is a promise made by engineers'), 0), isNull);
    expect(wordsOfMark(now, quote('the tide'), 0), isNull);
  });
}
