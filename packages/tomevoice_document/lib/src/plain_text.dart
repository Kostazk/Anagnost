/// An article as plain text, to be pasted somewhere else.
library;

import 'lines.dart';
import 'model.dart';

/// The article [book] as plain text: what it is called ([title], or its own
/// title), who wrote it, where it is [from] and its [address], a line each,
/// and then its words.
///
/// Its own words alone. The names written for the parts of one with no
/// headings are its sections' titles, and are not looked at. Its pictures are
/// left out, and with them their captions, which say nothing alone; a video is
/// left with its address. A list keeps its marks, a table its rows (their
/// cells parted by tabs, as a spreadsheet takes them), a quotation a ">", and
/// the number of a note is put in brackets: raised on the page, "1984" with
/// note 12 would be 198412 here.
///
/// The heading an article opens with is not said twice when it is the title,
/// or one of the names in [alsoCalled], such as the one it had before.
String articleAsText(
  Book book, {
  String? title,
  Iterable<String> alsoCalled = const [],
  String? from,
  String? address,
}) {
  final name = _onOneLine(title ?? book.metadata.title);
  final names = {for (final n in [name, book.metadata.title, ...alsoCalled]) _onOneLine(n).toLowerCase()};
  final blocks = [
    for (final s in book.sections)
      for (final b in s.blocks)
        if (b.text.trim().isNotEmpty || b.look.cells.isNotEmpty || b.links.isNotEmpty) b,
  ];
  final out = StringBuffer(
    [name, book.metadata.authorLine, from ?? '', address ?? ''].map(_onOneLine).where((l) => l.isNotEmpty).join('\n'),
  );
  Block? before;
  for (final (i, b) in blocks.indexed) {
    final text = switch (b.role) {
      BlockRole.pageNumber || BlockRole.runningHeader => '',
      BlockRole.figure => b.links.isEmpty ? '' : [b.text.trim(), b.links.first.href].where((l) => l.isNotEmpty).join('\n'),
      // A table's says what it holds.
      BlockRole.caption => (i > 0 && _isTable(blocks[i - 1])) || (i + 1 < blocks.length && _isTable(blocks[i + 1]))
          ? _words(b)
          : '',
      BlockRole.heading when before == null && names.contains(_onOneLine(b.text).toLowerCase()) => '',
      _ => _words(b),
    };
    if (text.isEmpty) continue;
    if (out.isNotEmpty) out.write(before != null && _runsOn(before, b) ? '\n' : '\n\n');
    out.write(_isQuoted(b) ? text.split('\n').map((l) => '> $l').join('\n') : text);
    before = b;
  }
  return out.toString();
}

/// Whether [b] stands right under [a]: two items of a list, two rows of a
/// table. All else has an empty line before it.
bool _runsOn(Block a, Block b) =>
    _isQuoted(a) == _isQuoted(b) &&
    (_inList(a) && _inList(b) || a.role == BlockRole.table && b.role == BlockRole.table);

bool _isQuoted(Block b) => b.role == BlockRole.quote || b.look.quoted;

bool _inList(Block b) => b.look.depth > 0 || b.role == BlockRole.listItem;

bool _isTable(Block b) => b.role == BlockRole.grid || b.role == BlockRole.table;

/// What [b] says, set as its place in a list or a table has it.
String _words(Block b) {
  if (b.look.cells.isNotEmpty) {
    return [for (final row in b.look.cells) row.map(_onOneLine).join('\t').trimRight()].join('\n');
  }
  final text = _withNoteNumbers(b).trim();
  if (!_inList(b)) return text;
  final mark = b.look.mark;
  final indent = '  ' * (b.look.depth > 1 ? b.look.depth - 1 : 0);
  return '$indent${mark == null ? '' : '$mark '}${text.replaceAll('\n', '\n$indent')}';
}

/// [b]'s text with the numbers of its notes in brackets. Those written with
/// some already, and marks that are no number (*), are as they were.
String _withNoteNumbers(Block b) {
  var text = linedText(b);
  for (final r in b.sentences.expand((s) => s.silent).toList().reversed) {
    final said = text.substring(r.start, r.end);
    if (_noteNumber.hasMatch(said)) text = text.replaceRange(r.start, r.end, '[$said]');
  }
  return text;
}

final _noteNumber = RegExp(r'^\d{1,3}(\s*[,–-]\s*\d{1,3})*$');

String _onOneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
