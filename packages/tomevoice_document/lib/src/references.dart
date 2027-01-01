import 'model.dart';

// The list of what a text cites, at its end. It is looked things up in, not
// read through: a paper's was a fifth of it, counted in how long the paper
// takes and in how far through it the reader was, and read out entry by
// entry. It stays on the page, in small type, and is no part of the reading.

/// What such a list is headed, its number before it or not.
final _title = RegExp(
  r'^(?:(?:\d{1,2}|[ivx]{1,5}|[a-z])[.)]?\s+)?'
  r'(?:references(?: cited| and notes)?|(?:list of |works )references|reference list|'
  r'(?:select(?:ed)? |general )?bibliography|works cited|literature cited|cited literature|sources cited|'
  r'βιβλιογραφία|βιβλιογραφικές (?:αναφορές|παραπομπές)|αναφορές|'
  r'literatur(?:verzeichnis|angaben)?|quellenverzeichnis|bibliographie|références(?: bibliographiques)?|'
  r'referencias(?: bibliográficas)?|bibliografía|bibliografia|riferimenti(?: bibliografici)?|'
  r'referências(?: bibliográficas)?)\s*[.:]?$',
  caseSensitive: false,
  unicode: true,
);

/// Whether [text] is what a list of references is headed.
bool headsReferences(String text) => text.length <= 60 && _title.hasMatch(text.trim());

/// Nearly everything cited has the year it came out, or where it is kept.
final _dated = RegExp(r'(?<!\d)(?:1[4-9]|20)\d\d(?!\d)|https?:|\bdoi\b|\b(?:forthcoming|in press|n\.d\.)', caseSensitive: false);

/// A section the PDF reader cut by pages, not by what is in it.
final _byPages = RegExp(r'^Pages? \d');

/// The blocks of [book] that are its lists of references, by section index:
/// from the heading up to, not with, the block that ends the list. Empty for
/// most books.
Map<int, ({int from, int to})> referencesOf(Book book) {
  final out = <int, ({int from, int to})>{};
  final sections = book.sections;
  for (var s = 0; s < sections.length; s++) {
    final blocks = sections[s].blocks;
    var head = -1;
    for (var i = 0; i < blocks.length && head < 0; i++) {
      // A heading, or a line by itself that says as much.
      if (headsReferences(blocks[i].text)) head = i;
    }
    // A section called so that does not print it.
    if (head < 0 && blocks.isNotEmpty && headsReferences(sections[s].title ?? '')) head = -2;
    if (head == -1) continue;
    final first = head < 0 ? 0 : head + 1;
    final end = _endOf(blocks, first);
    if (end <= first || !_isList(blocks, first, end)) continue;
    out[s] = (from: head < 0 ? 0 : head, to: end);
    // It may run on over sections that are no more than pages.
    if (end < blocks.length) continue;
    for (var n = s + 1; n < sections.length && _byPages.hasMatch(sections[n].title ?? ''); n++) {
      final more = _endOf(sections[n].blocks, 0);
      if (more == 0 || !_isList(sections[n].blocks, 0, more)) break;
      out[n] = (from: 0, to: more);
      s = n;
      if (more < sections[n].blocks.length) break;
    }
  }
  // A book that is nothing else (a bibliography) is read.
  var listed = 0, all = 0;
  for (var s = 0; s < sections.length; s++) {
    for (var i = 0; i < sections[s].blocks.length; i++) {
      final length = sections[s].blocks[i].text.length;
      all += length;
      if (out[s] case final r? when i >= r.from && i < r.to) listed += length;
    }
  }
  return listed * 3 > all * 2 ? const {} : out;
}

/// Where the list that begins at [from] ends: at a heading with text after it
/// that is no list, or at the end of [blocks]. One that has headings of its
/// own ("Primary sources") goes on past them.
int _endOf(List<Block> blocks, int from) {
  for (var i = from; i < blocks.length; i++) {
    if (blocks[i].role != BlockRole.heading) continue;
    var next = i + 1;
    while (next < blocks.length && blocks[next].role == BlockRole.heading) {
      next++;
    }
    if (next >= blocks.length || !_dated.hasMatch(blocks[next].text)) return i;
  }
  // Or, with no heading after it, where what is left cites next to nothing:
  // the authors of a paper by a hundred people, an appendix.
  for (var i = from + 1; i < blocks.length; i++) {
    if (_dated.hasMatch(blocks[i].text) || blocks[i].text.length < 20) continue;
    final rest = [for (final b in blocks.skip(i)) if (b.text.length >= 20) b];
    if (rest.length < 5 || rest.take(5).any((b) => _dated.hasMatch(b.text))) continue;
    if (rest.where((b) => _dated.hasMatch(b.text)).length * 10 < rest.length * 3) return i;
  }
  return blocks.length;
}

bool _isList(List<Block> blocks, int from, int to) {
  var said = 0, dated = 0;
  for (final b in blocks.getRange(from, to)) {
    if (b.text.length < 20 || b.role == BlockRole.heading) continue;
    said++;
    if (_dated.hasMatch(b.text)) dated++;
  }
  return said > 0 && dated * 5 >= said * 3;
}

/// [book] with its lists of references shown and not read: each entry a note,
/// and the first block of each list, which keeps its place among the
/// chapters, passed over by the voice. [lists]: where they are, when that is known;
/// [as]: what an entry is, for a reader who has the notes read aloud, and not
/// these with them.
Book withReferencesApart(Book book, {Map<int, ({int from, int to})>? lists, BlockRole as = BlockRole.footnote}) {
  lists ??= referencesOf(book);
  if (lists.isEmpty) return book;
  return book.copyWith(sections: [
    for (final (s, section) in book.sections.indexed)
      if (lists[s] case final r?)
        Section(
          id: section.id,
          index: section.index,
          title: section.title,
          href: section.href,
          blocks: [
            for (final (i, b) in section.blocks.indexed)
              if (i < r.from || i >= r.to || b.isImage || b.text.isEmpty)
                b
              else if (i == r.from)
                b.unsaid()
              else
                b.withRole(as),
          ],
        )
      else
        section,
  ]);
}
