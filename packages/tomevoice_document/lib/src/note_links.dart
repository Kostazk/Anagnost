import 'model.dart';
import 'references.dart';

// A number in the text led to its note only where the file says which note
// that is: a web page, an EPUB. A PDF says nothing of the kind, and nor does
// "[12]" in many a page. Here each is led to what it is the number of, by
// that number: a note at the foot of the page, an entry of the references.

/// What a note, or an entry of a list, begins with: "[12] ", "12. ", "∗ ".
final _own = RegExp(r'^\s*(?:\[\s*(\d{1,3})\s*\]|(\d{1,3})[.)]?(?=\s)|([*∗†‡§¶]{1,3})(?=\s*\S))');

/// The number (or sign) that a note whose words are [text] begins with, if
/// any: "12", "*".
String? noteNumber(String text) {
  final m = _own.firstMatch(text);
  return m == null ? null : m[1] ?? m[2] ?? m[3]!.replaceAll('∗', '*');
}

/// Numbers in brackets, with what else may stand there: "[12]", "[3, 7–9]",
/// "[e.g. 110, 133]", "[12, pp. 4–9]".
final _brackets = RegExp(r'\[[^\[\]]{1,80}\]');
final _number = RegExp(r'(?<![\w.])\d{1,3}(?![\w]|\.\d)');

/// Before a number that is a page's, or a chapter's, and no entry's.
final _pageBefore = RegExp(r'(?:\b(?:pp?|ch|chap|sec|vol|no|fig|σ|σσ|κεφ)\.?|§)\s*(?:\d+\s*[–—-]\s*)?$', caseSensitive: false, unicode: true);

/// How far on a note is looked for from its mark, in blocks, in a book with
/// no pages to go by.
const _near = 80;

/// [book] with the numbers in its text led to their notes, where nothing in
/// the file did. [lists]: where its lists of references are (referencesOf).
Book withNotesLinked(Book book, Map<int, ({int from, int to})> lists) {
  final cited = <String, String>{};
  for (final MapEntry(key: s, value: r) in lists.entries) {
    for (final b in book.sections[s].blocks.getRange(r.from, r.to)) {
      final n = noteNumber(b.text);
      if (n != null) cited.putIfAbsent(n, () => b.id);
    }
  }
  // Two or three numbers are no numbered list.
  final numbered = cited.length >= 4;

  // A PDF's notes, as they come.
  final notes = <({int at, String number, String id, int? page})>[];
  if (book.source == SourceKind.pdf) {
    var at = 0;
    for (final (s, section) in book.sections.indexed) {
      for (final (i, b) in section.blocks.indexed) {
        at++;
        if (b.role != BlockRole.footnote || (lists[s]?.holds(i) ?? false)) continue;
        if (noteNumber(b.text) case final n?) notes.add((at: at, number: n, id: b.id, page: _pageOf(b)));
      }
    }
  }
  if (!numbered && notes.isEmpty) return book;

  var at = 0, from = 0, any = false;
  Block linked(int s, int i, Block b) {
    at++;
    while (from < notes.length && notes[from].at <= at) {
      from++;
    }
    if (b.text.isEmpty || (lists[s]?.holds(i) ?? false)) return b;
    final found = <TextLink>[
      if (numbered) ..._citedIn(b.text, cited),
      if (notes.isNotEmpty) ..._marksIn(b, at, notes, from),
    ]..removeWhere((l) => b.links.any((o) => o.start < l.end && l.start < o.end));
    if (found.isEmpty) return b;
    any = true;
    return b.withLinks([...b.links, ...found]..sort((x, y) => x.start - y.start));
  }

  final out = book.copyWith(sections: [
    for (final (s, section) in book.sections.indexed)
      Section(
        id: section.id,
        index: section.index,
        title: section.title,
        href: section.href,
        blocks: [for (final (i, b) in section.blocks.indexed) linked(s, i, b)],
      ),
  ]);
  return any ? out : book;
}

extension on ({int from, int to}) {
  bool holds(int i) => i >= from && i < to;
}

int? _pageOf(Block b) => switch (b.anchor) { PageAnchor(:final page) => page, _ => null };

/// The numbers in brackets in [text] that are in the list [cited], the
/// bracket itself and what is between them shared out among them, so that a
/// finger anywhere on it finds one.
Iterable<TextLink> _citedIn(String text, Map<String, String> cited) sync* {
  for (final m in _brackets.allMatches(text)) {
    final numbers = [
      for (final n in _number.allMatches(m[0]!))
        if (cited[n[0]!] case final id? when !_pageBefore.hasMatch(m[0]!.substring(0, n.start)))
          (end: m.start + n.end, id: id),
    ];
    var start = m.start;
    for (final (i, n) in numbers.indexed) {
      final end = i == numbers.length - 1 ? m.end : n.end;
      yield (start: start, end: end, href: '#${n.id}');
      start = end;
    }
  }
}

/// The raised numbers of [b], the block [at] in turn, led to the next note of
/// that number among [notes] from [from] on: at the foot of this page, or of
/// the next where the paragraph goes over it.
Iterable<TextLink> _marksIn(
    Block b, int at, List<({int at, String number, String id, int? page})> notes, int from) sync* {
  final page = _pageOf(b);
  for (final sentence in b.sentences) {
    for (final TextStretch r in sentence.silent) {
      if (r.start < 0 || r.end > b.text.length || r.end - r.start > 4) continue;
      final number = b.text.substring(r.start, r.end).trim().replaceAll('∗', '*');
      if (number.isEmpty) continue;
      for (var n = from; n < notes.length; n++) {
        final note = notes[n];
        if (note.at - at > _near) break;
        final (here, there) = (page, note.page);
        if (here != null && there != null && there > here + 1) break;
        if (note.number != number) continue;
        yield (start: r.start, end: r.end, href: '#${note.id}');
        break;
      }
    }
  }
}
