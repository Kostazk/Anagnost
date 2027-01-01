part of 'pdf.dart';

// What a page has on it that is not its running text: notes at the foot of
// its columns, tables, captions, the words in a figure, who wrote it and what
// it may be copied under. Each used to be read where the PDF drew it, which
// in a paper set in two columns is mostly in the middle of a sentence. They
// are taken out here, so that the sentence goes on past them, and come after
// its paragraph, shown and not read.
//
// All of it rests on where the platform says each line sits; a page without
// that is left as it is.

/// How many pages a paper's authors, rights and reference format are looked
/// for on: a first page, or the one after a library's cover sheet.
const _frontPages = 3;

/// A page once that is out of its text.
class _Page {
  const _Page(this.text, {this.apart = const [], this.notes = const []});
  final List<_Line> text;

  /// What stood among the lines of [text], by the line it stood before.
  final List<({int at, _Para para})> apart;
  final List<_Note> notes;
}

/// A note at the foot of a page or of a column. Its last lines may be at the
/// foot of the next one.
class _Note {
  _Note(this.page, this.lines);
  final int page;
  final List<_Line> lines;

  /// The number it opens with ("12. See…" is 12); null for a symbol.
  int? get number {
    final first = lines.first;
    final mark = first.opensRaised ?? _noteMark.firstMatch(first.text)?.group(1);
    final digits = mark == null ? null : RegExp(r'\d+').firstMatch(mark)?.group(0);
    return digits == null ? null : int.parse(digits);
  }

  /// Its words, its mark with a space after it ("2 Data for 2017", drawn
  /// with the 2 raised and none).
  String text(_Joiner join) {
    final said = join([for (final l in lines) l.text]);
    final mark = lines.first.opensRaised ?? _noteMark.firstMatch(said)?.group(1);
    if (mark == null || !said.startsWith(mark) || said.length == mark.length) return said;
    final rest = said.substring(mark.length);
    return lines.first.opensRaised != null && !_space.hasMatch(rest[0]) || _noteWords.hasMatch(rest) ? '$mark $rest' : said;
  }
}

/// What follows a note's mark with nothing between: a word with a capital,
/// or an address. ("1st" is a word.)
final _noteWords = RegExp(r'^(?:\p{Lu}|https?:|www\.)', unicode: true);

typedef _Joiner = String Function(List<String> lines);

/// One row of a page: its lines level with each other, left to right.
class _Row {
  _Row(this.lines, this.y, this.size);
  final List<int> lines;
  final double y;
  final double size;
  bool get cells => lines.length > 1;
}

/// The lines of a page that are read one under another: a column's, those
/// across both, or all of a page set in one.
class _Scope {
  _Scope(this.page, List<int> own, this.body, {double? full, this.paper = false}) {
    for (final i in own) {
      final b = page[i].box!;
      final last = rows.lastOrNull;
      if (last != null && (b.y - last.y).abs() <= math.max(1, math.min(b.size, last.size) * 0.3)) {
        last.lines.add(i);
      } else {
        rows.add(_Row([i], b.y, b.size));
      }
    }
    for (final r in rows) {
      r.lines.sort((a, b) => page[a].box!.x.compareTo(page[b].box!.x));
    }
    this.full = full ??
        [
          for (final r in rows)
            if (!r.cells && _isBody(r.size)) page[r.lines.first].box!.w,
        ].fold(0.0, math.max);
  }

  final List<_Line> page;
  final double body;

  /// Whether the PDF is a paper (see [_isPaper]).
  final bool paper;
  final rows = <_Row>[];

  /// How wide its full lines are.
  late final double full;

  bool _isBody(double size) => size >= body * 0.95 && size < body * 1.08;

  _Line first(int r) => page[rows[r].lines.first];
  double gap(int r) => r <= 0 ? double.infinity : rows[r].y - rows[r - 1].y;

  /// Whether row [r] has a line of the text in it, one as wide as the
  /// column.
  bool _wide(int r) => rows[r].lines.any((i) => _isBody(page[i].box!.size) && page[i].box!.w >= full * 0.8);

  /// Whether row [r] is of the running text, or a heading over it: nothing
  /// of a table or a figure.
  bool prose(int r) {
    if (_wide(r)) return true;
    final row = rows[r];
    if (row.cells) return false;
    if (row.size >= body * 1.08) return true;
    if (!_isBody(row.size)) return false;
    // A paragraph's last line, short, or its first before a full one.
    bool near(int a, int b) => rows[b].y - rows[a].y <= body * 1.7;
    return r > 0 && _wide(r - 1) && near(r - 1, r) || r + 1 < rows.length && _wide(r + 1) && near(r, r + 1);
  }

  /// What row [r] begins, when it is a caption's first line.
  _Caption? caption(int r) {
    final l = first(r);
    final said = _caption.firstMatch(l.text);
    if (said == null || rows[r].cells || _dotted.hasMatch(l.text)) return null;
    final small = rows[r].size < body * 0.95;
    final named = said.group(2)!.isNotEmpty || said.end == l.text.length;
    if (!named && !small) return null;
    // "…as in / Figure 3. The…" is the text going on.
    final apart = r == 0 ||
        gap(r) > math.max(rows[r].size, rows[r - 1].size) * 1.5 ||
        rows[r - 1].cells ||
        (rows[r - 1].size - rows[r].size).abs() > rows[r].size * 0.05;
    if (!apart) return null;
    var end = r + 1;
    while (end < rows.length &&
        end - r < 14 &&
        !rows[end].cells &&
        (rows[end].size - rows[r].size).abs() <= rows[r].size * 0.03 &&
        gap(end) <= rows[r].size * 1.45 &&
        !_caption.hasMatch(first(end).text)) {
      end++;
    }
    return (from: r, to: end, table: _tableWord.hasMatch(said.group(1)!));
  }

  /// The rows of the table that the caption [c] names, over or under it, and
  /// any small print under the table; null when neither side has one.
  ({int from, int to, int notes})? tableBy(_Caption c, [bool Function(int from, int to)? free]) {
    // One over it that no caption before has taken is its own: where captions
    // stand under their tables, the table under this one is the next one's.
    if (!paper) return _tableAt(c.to, 1) ?? _tableAt(c.from - 1, -1);
    final over = _tableAt(c.from - 1, -1);
    if (over != null && (free?.call(over.from, over.to) ?? false)) return over;
    return _tableAt(c.to, 1) ?? over;
  }

  ({int from, int to, int notes})? _tableAt(int start, int step) {
    var multi = 0, far = start, near = -1;
    for (var r = start; r >= 0 && r < rows.length; r += step) {
      final between = step > 0 ? gap(r) : rows[r - step].y - rows[r].y;
      if (between > body * (r == start ? 4 : 3.2) || prose(r) || caption(r) != null) break;
      // One or two lines of a heading over the cells, or of a cell that runs on.
      if (!rows[r].cells && (r - far).abs() > 2) break;
      if (rows[r].cells) {
        multi++;
        far = r;
        if (near < 0) near = r;
      }
    }
    if (multi < 2) return null;
    // Columns of text side by side are not a table's.
    final cells = [
      for (final r in step > 0 ? rows.getRange(start, far + 1) : rows.getRange(far, start + 1))
        if (r.cells) ...r.lines,
    ];
    if (paper && cells.where((i) => _wordsIn.allMatches(page[i].text).length >= 5).length * 2 > cells.length) return null;
    final from = step > 0 ? near : far, to = (step > 0 ? far : near) + 1;
    return (from: from, to: to, notes: _under(to, rows[from].size));
  }

  /// The end of the small print right under a table that ends before row [r].
  int _under(int r, double size) {
    var end = r;
    while (end < rows.length &&
        !rows[end].cells &&
        rows[end].size < body * 0.95 &&
        gap(end) <= rows[end].size * (end == r ? 2 : 1.45) &&
        caption(end) == null) {
      end++;
    }
    return end;
  }

  /// The first row of the words in the figure that the caption beginning at
  /// row [r] stands under.
  int figureOver(int r) {
    var from = r;
    while (from > 0) {
      final up = from - 1;
      final between = rows[from].y - rows[up].y;
      if (rows[up].cells ? prose(up) : rows[up].size >= body * 0.95) break;
      // A quotation in smaller type, with the picture between.
      final wide = !rows[up].cells && first(up).box!.w >= full * 0.6;
      if (between > body * (wide ? 3 : rows[up].cells && paper ? 24 : 12)) break;
      if (caption(up) != null) break;
      from = up;
    }
    return from;
  }
}

typedef _Caption = ({int from, int to, bool table});

/// "Table 1: Overview of…", "FIGURE 2.3", "Fig. 4 | The…", "Πίνακας 2.": what
/// it is of, and what ends its number, if anything does.
final _caption = RegExp(
  r'^(Table|TABLE|Tab\.|Figure|FIGURE|Fig\.?|FIG\.?|Chart|Exhibit|Scheme|Πίνακας|ΠΙΝΑΚΑΣ|Εικόνα|ΕΙΚΟΝΑ|Σχήμα|ΣΧΗΜΑ|'
  r'Γράφημα|Διάγραμμα|Tabelle|Abbildung|Abb\.|Tableau|Tabla|Figura|Tabella)\s+'
  r'(?:\d{1,3}(?:[.\-–]\d{1,3})?[a-z]?|[IVXLC]{1,6}|[A-Z]\.?\d{1,2})(?!\p{L}|\p{N})\s*([.:—–|]|-\s|)',
  unicode: true,
);
final _tableWord = RegExp(r'^(?:Tab|TAB|Πίνακ|ΠΙΝΑΚ|Exhibit)');

/// A line of a list of figures: dots that lead to its page.
final _dotted = RegExp(r'\.{4,}|(?:\. ){4,}');

/// Each scope of [page]: what runs across both columns, the left, the right;
/// or the whole of a page set in one.
List<_Scope> _scopes(List<_Line> page, double body, {bool paper = false}) {
  final down = _topToBottom(page);
  return [
    for (final side in const [null, 0, 1])
      if ([
        for (final i in down)
          if (page[i].side == side) i,
      ]
          case final own when own.isNotEmpty)
        _Scope(page, own, body, paper: paper),
  ];
}

/// The lines of [lines], set in two columns [width] wide, that belong to a
/// table or a figure as wide as the page, by the caption across it: read from
/// one side of it to the other, not as the two columns' text.
Set<int> _acrossBoth(List<_Line> lines, double body, double width, {required bool paper}) {
  final out = <int>{};
  if (body <= 0) return out;
  final all = _Scope(lines, _topToBottom(lines), body, full: width, paper: paper);
  for (var r = 0; r < all.rows.length; r++) {
    if (all.first(r).side != null) continue;
    final c = all.caption(r);
    if (c == null) continue;
    final t = c.table ? all.tableBy(c) : null;
    final from = c.table ? t?.from ?? r : all.figureOver(r);
    final to = math.max(c.to, t?.to ?? 0);
    for (final row in all.rows.getRange(math.min(from, r), to)) {
      out.addAll(row.lines);
    }
    r = c.to - 1;
  }
  return out;
}

/// The y at which [page]'s text begins, under its title and who wrote it:
/// three full lines of it one under another, or the heading over them. Null
/// when there are none.
double? _textTop(List<_Line> page, double body) {
  double? top;
  for (final s in _scopes(page, body)) {
    for (var r = 0; r + 2 < s.rows.length; r++) {
      if (!s._wide(r) || !s._wide(r + 1) || !s._wide(r + 2)) continue;
      if (s.gap(r + 1) > body * 1.7 || s.gap(r + 2) > body * 1.7) continue;
      final headed = r > 0 && !s.rows[r - 1].cells && s.gap(r) <= body * 2.2 && _overText(s, r - 1);
      top = math.min(top ?? double.infinity, s.rows[headed ? r - 1 : r].y);
      break;
    }
  }
  return top;
}

bool _overText(_Scope s, int r) =>
    _abstract.hasMatch(s.first(r).text) ||
    s.rows[r].size >= s.body * 1.08 && s.rows[r].size < s.body * 1.5 && !_affiliation.hasMatch(s.first(r).text);

final _abstract = RegExp(r'^(?:a\s?b\s?s\s?t\s?r\s?a\s?c\s?t|summary|περίληψη|zusammenfassung|résumé|resumen)\b', caseSensitive: false);

/// Where an author works, or is written to.
final _affiliation = RegExp(
  r'\S@\S|\b(?:universit|universidad|università|institut|department|dept\.|laborator|college\b|school of|faculty|'
  r'centre (?:for|of|de)|center (?:for|of)|academy|polytechni)|πανεπιστ[ηή]μ|ινστιτο[υύ]τ|τμήμα|σχολή',
  caseSensitive: false,
);

/// What opens the small print of a paper's first page: how it is filed, how
/// to cite it and what it may be copied under.
final _filing = RegExp(
  r'^(?:ccs concepts|categories (?:and|&) subject descriptors|acm (?:reference format|classification keywords)|'
  r'general terms|(?:author |additional )?key\s?-?words(?: and phrases)?|index terms|jel (?:classification|codes?)|'
  r'permission to make|how to cite|to cite this (?:article|version)|cite (?:this article )?as|article history|'
  r'λέξεις[ -]κλειδιά)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

/// What only a page's small print says.
final _rights = RegExp(
  r'\bISBN\b|\bISSN\b|doi\.org|\bdoi:|©|licen[sc]ed under|creative commons|permission to make|all rights reserved|'
  r'\bcopyright\b|arxiv:\d|corresponding author',
  caseSensitive: false,
);

/// Whether the [pages] at the front of a PDF are a paper's: an abstract, and
/// something only a paper's first page has.
bool _isPaper(Iterable<List<_Line>> front, {required int pages}) {
  for (final page in front) {
    // Or the paper's identifier, with when it came in or on what terms, in
    // something no longer than a paper.
    if (pages <= 100 && page.any((l) => _doi.hasMatch(l.text)) && page.any((l) => _history.hasMatch(l.text))) return true;
    if (page.any((l) => _abstract.hasMatch(l.text)) &&
        page.any((l) => _filing.hasMatch(l.text) || _rights.hasMatch(l.text) || _affiliation.hasMatch(l.text))) {
      return true;
    }
  }
  return false;
}

/// [lines] of page [p] with what is not its running text taken out. [body] is
/// the text's font size, [listed] the lines of the lists of references, which
/// are left as they are, [paper] whether the PDF's first pages are a paper's,
/// and [before] the last note of the page before, which may go on here.
_Page _setApart(
  List<_Line> lines,
  int p,
  double body, {
  required Set<_Line> listed,
  required Map<_Line, _Head> heads,
  required Set<_Line> contents,
  required bool paper,
  required bool ending,
  required _Note? before,
  required _Joiner join,
}) {
  if (body <= 0 || lines.length < 2 || lines.any((l) => l.box == null)) return _Page(lines);
  final gone = <int>{};
  final out = <({int line, _Para para})>[];
  void take(Iterable<int> which, _Para? para) {
    gone.addAll(which);
    if (para != null) out.add((line: which.reduce(math.min), para: para));
  }

  String said(Iterable<int> which, [String between = '']) =>
      between.isEmpty ? join([for (final i in which) lines[i].marked]) : [for (final i in which) lines[i].text].join(between);

  if (paper && p < _frontPages) {
    _frontMatter(lines, body, first: p == 0, (which, between) {
      final left = [for (final i in which) if (!gone.contains(i) && !heads.containsKey(lines[i]) && !contents.contains(lines[i])) i];
      if (left.isNotEmpty) take(left, _Para(p, said(left, between), role: BlockRole.footnote));
    });
  }
  // Some journals print when a paper came in, and its terms, at its end.
  if (paper && p >= _frontPages && ending) {
    _journalMatter(lines, over: null, take: (which, between) {
      if (which.every((i) => !listed.contains(lines[i]) && !heads.containsKey(lines[i]))) take(which, _Para(p, said(which, between), role: BlockRole.footnote));
    });
  }
  if (paper) {
    gone.addAll([for (var i = 0; i < lines.length; i++) if (_nothingSaid.hasMatch(lines[i].text)) i]);
  }

  if (!_isContentsPage(lines)) {
    for (final s in _scopes(lines, body, paper: paper)) {
      bool free(int from, int to) => s.rows.getRange(from, to).every((r) => r.lines.every((i) => !gone.contains(i) && !listed.contains(lines[i]) && !heads.containsKey(lines[i]) && !contents.contains(lines[i])));
      Iterable<int> within(int from, int to) => s.rows.getRange(from, to).expand((r) => r.lines);
      void grid(int from, int to) {
        final t = _gridOf(lines, s.rows.sublist(from, to));
        take(within(from, to), t == null ? null : _Para(p, '', role: BlockRole.grid, cells: t.cells, heads: t.heads));
      }

      for (var r = 0; r < s.rows.length; r++) {
        final c = s.caption(r);
        if (c == null || !free(c.from, c.to)) continue;
        if (c.table) {
          final t = s.tableBy(c, free);
          if (t != null && free(t.from, t.to)) {
            grid(t.from, t.to);
            if (t.notes > t.to && !(t.to <= c.from && t.notes > c.from) && free(t.to, t.notes)) {
              take(within(t.to, t.notes), _Para(p, said(within(t.to, t.notes)), role: BlockRole.caption));
            }
          }
        } else if (s.figureOver(r) case final from when from < r && free(from, r)) {
          // The words of a picture of text are shown; the labels of a chart,
          // out of it, say nothing.
          final words = [for (final i in within(from, r)) lines[i]];
          final sentences = words.where((l) => _spaces.allMatches(l.text).length >= 3).length;
          if (sentences * 10 < words.length * 3) {
            gone.addAll(within(from, r));
          } else {
            var part = <int>[];
            for (final i in within(from, r)) {
              if (part.isNotEmpty && lines[i].para != lines[part.last].para) {
                take(part, _Para(p, said(part), role: BlockRole.figure));
                part = [];
              }
              part.add(i);
            }
            take(part, _Para(p, said(part), role: BlockRole.figure));
          }
        }
        take(within(c.from, c.to), _Para(p, said(within(c.from, c.to)), role: BlockRole.caption));
        r = c.to - 1;
      }

      // Figures in rows and columns that nothing names.
      for (var r = 0; r < s.rows.length; r++) {
        var end = r;
        while (end < s.rows.length && s.rows[end].cells && !s.prose(end) && free(end, end + 1) && (end == r || s.gap(end) <= s.rows[end].size * 2.5)) {
          end++;
        }
        if (end - r < 4) continue;
        final t = _gridOf(lines, s.rows.sublist(r, end));
        if (t != null && t.cells.first.length >= 3 && _mostlyNumbers(t.cells)) grid(r, end);
        r = end - 1;
      }

      if (paper) {
        for (final e in _equations(s, free)) {
          final rows = s.rows.sublist(e.from, e.to);
          take(
            within(e.from, e.to),
            _Para(p, [for (final r in rows) for (final i in r.lines) lines[i].text].join(' '), role: BlockRole.math, unsaid: true),
          );
        }
      }
    }
  }

  final notes = _footnotes(p, lines, body, gone: gone, listed: listed, before: before, front: paper && p < _frontPages);
  for (final n in notes.notes) {
    for (final l in n.lines) {
      gone.add(lines.indexOf(l));
    }
  }
  gone.addAll(notes.carried);
  if (paper) gone.addAll(_labels(lines, body, gone: gone, listed: listed));

  // Where each stood, counted in the lines that are left.
  final left = <int>[];
  for (var i = 0, n = 0; i < lines.length; i++) {
    left.add(n);
    if (!gone.contains(i)) n++;
  }
  out.sort((a, b) => a.line.compareTo(b.line));
  return _Page(
    [
      for (var i = 0; i < lines.length; i++)
        if (!gone.contains(i)) lines[i],
    ],
    apart: [for (final o in out) (at: left[o.line], para: o.para)],
    notes: notes.notes,
  );
}

final _spaces = RegExp(r'\s+');

/// Takes, off a paper's first page, who wrote it and where they work (known
/// to the library already, and read out it was e-mail addresses), and the
/// small print on how it is filed and cited.
void _frontMatter(List<_Line> page, double body, void Function(List<int> lines, String between) take, {required bool first}) {
  final top = _textTop(page, body);
  final down = _topToBottom(page);
  final titled = _titleLines(page);
  final largest = titled.isEmpty ? 0.0 : page[titled.first].box!.size;
  if (top != null && largest >= body * 1.15) {
    final title = down.lastWhere((i) => page[i].box!.size >= largest * 0.95 && page[i].box!.y < top, orElse: () => -1);
    if (title >= 0) {
      final under = [
        for (var i = 0; i < page.length; i++)
          if (page[i].box!.y > page[title].box!.y + 1 && page[i].box!.y < top - 1) i,
      ];
      final stop = [for (final i in under) if (_abstract.hasMatch(page[i].text)) page[i].box!.y].fold(top, math.min);
      under.removeWhere((i) => page[i].box!.y >= stop - 1);
      if (under.any((i) => _affiliation.hasMatch(page[i].text))) {
        var one = <int>[];
        for (final i in under) {
          final a = one.isEmpty ? null : page[one.last];
          final b = page[i];
          if (a != null && (a.side != b.side || b.box!.y < a.box!.y - 1 || b.box!.y - a.box!.y > a.box!.size * 1.7)) {
            take(one, ' · ');
            one = [];
          }
          one.add(i);
        }
        take(one, ' · ');
      } else {
        // Names one after another: what stands with them is where they work.
        final many = under.where((i) => _name.hasMatch(page[i].text)).length >= 4;
        for (final i in under) {
          if (page[i].box!.size < largest * 0.95 && (many || _byline.hasMatch(page[i].text))) take([i], '');
        }
      }
    }
  }
  final over = first && top != null && largest >= body * 1.15 && page[titled.first].box!.y < top ? page[titled.first].box!.y : null;
  _journalMatter(page, over: over, take: take);

  for (var i = 0; i < page.length; i++) {
    final head = page[i];
    if (!_filing.hasMatch(head.text)) continue;
    final alone = head.text.length <= 45 && (head.box!.size >= body * 1.08 || head.text.endsWith(':') || _filing.firstMatch(head.text)!.end == head.text.length);
    var end = i + 1;
    while (end < page.length && !_filing.hasMatch(page[end].text)) {
      final a = page[end - 1].box!, b = page[end].box!;
      if (page[end].side != head.side || b.y <= a.y) break;
      final over = alone && end == i + 1;
      if (b.y - a.y > math.max(a.size, b.size) * (over ? 2.2 : 1.5)) break;
      if (!over && (a.size - b.size).abs() > a.size * 0.04) break;
      end++;
    }
    take([for (var k = i; k < end; k++) k], '');
    i = end - 1;
  }
}

/// Notes at the foot of a page, or of each of its columns: the lowest lines,
/// set smaller than the text, from the first that starts with a mark ("1 See
/// the minutes…"). They leave the flow, so a sentence that runs on past them
/// is not broken ("had come to an 1 See the minutes…"), and become footnote
/// blocks. Lines over the first mark that carry on [before], the last note of
/// the column or page before, are the rest of it ([carried], given to it).
/// Small print with no mark stays where it is, but for a paper's rights at
/// the foot of its first page ([front]).
({List<_Note> notes, Set<int> carried}) _footnotes(
  int p,
  List<_Line> page,
  double body, {
  required Set<int> gone,
  required Set<_Line> listed,
  required _Note? before,
  required bool front,
}) {
  final notes = <_Note>[];
  final carried = <int>{};
  final down = [
    for (final i in _topToBottom(page))
      if (!gone.contains(i)) i,
  ];
  final two = page.any((l) => l.side != null);
  double y(int i) => page[i].box!.y;
  var last = before;
  for (final side in two ? const [0, 1, null] : const [null]) {
    final own = [
      for (final i in down)
        if (page[i].side == side) i,
    ];
    final foot = <int>[];
    for (final i in own.reversed) {
      final size = page[i].box!.size;
      if (size <= 0 || size >= body * 0.92 || listed.contains(page[i])) break;
      foot.insert(0, i);
    }
    if (two && side == null) {
      // Across both columns: only what lies under them.
      final lowest = [for (final i in down) if (page[i].side != null) y(i)].fold(0.0, math.max);
      foot.removeWhere((i) => y(i) < lowest);
    }
    if (foot.isEmpty) continue;
    if (foot.length == own.length) {
      // All of a page small is its text. So is all of a column, unless it
      // lies low beside one that is not.
      final others = [for (final i in down) if (page[i].side != side) i];
      if (others.isEmpty || others.where((i) => y(i) < y(foot.first)).length * 2 < others.length) continue;
    }

    // Small print that is most of the page, under a line or two of the text,
    // is an appendix with a numbered list in it, not notes: no mark is raised.
    if (foot.length >= 8 && own.length - foot.length <= 2 && !foot.any((i) => page[i].opensRaised != null)) continue;

    final from = foot.indexWhere((i) => page[i].opensNote);
    final lead = from < 0 ? foot : foot.sublist(0, from);
    if (lead.isNotEmpty) {
      if (last != null && last.page >= p - 1 && _runsOn(last.lines.last.text, page[lead.first].text)) {
        last.lines.addAll([for (final i in lead) page[i]]);
        carried.addAll(lead);
      } else if (front && lead.any((i) => _rights.hasMatch(page[i].text))) {
        notes.addAll(_notesIn(p, page, lead, marked: false));
      } else if (from < 0 || y(foot[from]) - y(lead.last) <= page[lead.last].box!.size * 1.8) {
        continue;
      }
    }
    if (from >= 0) {
      notes.addAll(_notesIn(p, page, foot.sublist(from), marked: true));
    }
    if (notes.isNotEmpty) last = notes.last;
  }
  return (notes: notes, carried: carried);
}

/// The lines [foot] of [page] as the notes they are: one from each mark, and
/// from each space wider than between the lines of one.
List<_Note> _notesIn(int p, List<_Line> page, List<int> foot, {required bool marked}) {
  // Where the first mark is raised, they all are, and a line that starts
  // with a number ("14 pages.") is not one.
  final raised = page[foot.first].opensRaised != null;
  final notes = <_Note>[];
  for (final (k, i) in foot.indexed) {
    final l = page[i];
    final mark = marked && (raised ? l.opensRaised != null : l.opensNote);
    final apart = k > 0 && l.box!.y - page[foot[k - 1]].box!.y > l.box!.size * 1.8;
    if (notes.isEmpty || mark || apart) {
      notes.add(_Note(p, [l]));
    } else {
      notes.last.lines.add(l);
    }
  }
  return notes;
}

/// Whether the note that ends with the line [last] goes on at [next]: it
/// stopped in the middle of a sentence, and not at an address.
bool _runsOn(String last, String next) =>
    _lowerFirst.hasMatch(next) && !RegExp('[.!?…:;]["”’\')\\]]*\$').hasMatch(last) && !_addressLast.hasMatch(last);

/// An address at a line's end.
final _addressLast = RegExp(r'(?:https?://|www\.|doi\.org/)\S*$');

/// [rows] as a table: their cells in the columns they stand in, and how many
/// of the rows are its heading. Null when they stand in none.
({List<List<String>> cells, int heads})? _gridOf(List<_Line> page, List<_Row> rows) {
  final split = [
    for (final r in rows) [for (final i in r.lines) ..._cellsOf(page[i])]..sort((a, b) => a.from.compareTo(b.from)),
  ];
  // As many columns as most rows have cells, each as wide as those cells.
  final counts = <int, int>{};
  for (final r in split) {
    if (r.length > 1) counts[r.length] = (counts[r.length] ?? 0) + 1;
  }
  if (counts.isEmpty) return null;
  final n = counts.entries.reduce((a, b) => b.value > a.value || b.value == a.value && b.key > a.key ? b : a).key;
  final columns = [
    for (var c = 0; c < n; c++)
      (
        from: [for (final r in split) if (r.length == n) r[c].from].reduce(math.min),
        to: [for (final r in split) if (r.length == n) r[c].to].reduce(math.max),
      ),
  ];
  final cells = <List<String>>[];
  for (final (k, r) in split.indexed) {
    final row = List.filled(n, '');
    for (final (c, cell) in r.indexed) {
      var at = c;
      if (r.length != n) {
        double shared(int i) => math.min(cell.to, columns[i].to) - math.max(cell.from, columns[i].from);
        at = [for (var i = 0; i < n; i++) i].reduce((a, b) => shared(b) > shared(a) ? b : a);
      }
      row[at] = row[at].isEmpty ? cell.text : '${row[at]} ${cell.text}';
    }
    // A cell that runs on under itself: nothing in the first column, and no
    // more space over it than between the lines of a paragraph.
    if (k > 0 && row.first.isEmpty && rows[k].y - rows[k - 1].y <= rows[k].size * 1.3) {
      for (var i = 0; i < n; i++) {
        if (row[i].isNotEmpty) cells.last[i] = joinWrappedLines([cells.last[i], row[i]]);
      }
      continue;
    }
    cells.add(row);
  }
  final heads = cells.length > 1 && !cells.first.any(_isNumber) ? 1 : 0;
  return (cells: cells, heads: heads);
}

/// [line] cut at the gaps in it: two cells closer than the platform ends a
/// line at ("2019   BERT").
List<({String text, double from, double to})> _cellsOf(_Line line) {
  final box = line.box!;
  final out = <({String text, double from, double to})>[];
  var at = 0;
  var x = box.x;
  void add(int end, double to) {
    final text = collapseWhitespace(_readable(line.raw.substring(at, end)));
    if (text.isNotEmpty) out.add((text: text, from: x, to: to));
  }

  for (final g in line.gaps) {
    if (g.at <= at || g.at >= line.raw.length) continue;
    add(g.at, g.end);
    at = g.at;
    x = g.start;
  }
  add(line.raw.length, box.x + box.w);
  return out;
}

/// "3.4E+08", "16GB", "£2 4s", "98%": more figures than words.
bool _isNumber(String cell) {
  final digits = _digit.allMatches(cell).length;
  return digits > 0 && digits >= _letter.allMatches(cell).length;
}

/// Whether two in five of the [cells] past the first column are numbers.
bool _mostlyNumbers(List<List<String>> cells) {
  var all = 0, numbers = 0;
  for (final row in cells) {
    for (final c in row.skip(1)) {
      if (c.isEmpty) continue;
      all++;
      if (_isNumber(c)) numbers++;
    }
  }
  return all > 0 && numbers * 5 >= all * 2;
}

/// The lines of [pages] that are in a list of references: from its heading
/// to the next one set as large.
Set<_Line> _referenceLines(List<List<_Line>> pages, double body) {
  final out = Set<_Line>.identity();
  if (body <= 0) return out;
  // The size the entries are set in, while in a list.
  double? size;
  for (var p = 0; p < pages.length; p++) {
    final page = pages[p];
    if (page.any((l) => l.box == null) || _isContentsPage(page)) continue;
    for (var i = 0; i < page.length; i++) {
      final l = page[i];
      if (headsReferences(l.text)) {
        final next = [...page.skip(i + 1), if (p + 1 < pages.length) ...pages[p + 1]].take(4).toList();
        if (next.isEmpty || next.any((n) => n.box == null)) continue;
        final larger = l.box!.size >= next.first.box!.size * 1.08;
        if (larger || _entryMark.hasMatch(next.first.text) || next.any((n) => _year.hasMatch(n.text))) {
          size = next.first.box!.size;
          continue;
        }
      }
      if (size == null) continue;
      if (l.box!.size >= size * 1.1 && l.text.length <= 90 && _letters.hasMatch(l.text)) {
        size = null;
        continue;
      }
      out.add(l);
    }
  }
  return out;
}

final _entryMark = RegExp(r'^\[\d{1,3}\]\s?\S');

/// "[12]", "[Ch-Co]", "12."
final _entryKey = RegExp(r'^(?:\[[^\]]{1,12}\]\s?\S|\d{1,3}\.\s+\p{Lu})', unicode: true);
final _year = RegExp(r'(?<!\d)(?:1[5-9]|20)\d\d(?!\d)');

/// Which of [lines], all in a list of references, start an entry, by how the
/// list is set: each entry's first line out at the edge and the rest of it
/// set in, or each with its number. Null when it is set in neither way.
Map<_Line, bool>? _entriesOf(List<_Line> lines) {
  if (lines.length < 2) return null;
  // Each entry's first line set in, and the rest of it at the edge, known by
  // its mark.
  final keyed = lines.where((l) => _entryKey.hasMatch(l.text)).length;
  if (keyed >= 3 && keyed * 8 >= lines.length) {
    return Map.identity()..addAll({for (final l in lines) l: _entryKey.hasMatch(l.text)});
  }
  final margin = lines.map((l) => l.box!.x).reduce(math.min);
  final em = lines.first.box!.size;
  final places = <int, int>{};
  for (final l in lines) {
    final x = l.box!.x;
    if (x > margin + em * 0.8 && x < margin + em * 8) places[x.round()] = (places[x.round()] ?? 0) + 1;
  }
  if (places.isNotEmpty) {
    final most = places.entries.reduce((a, b) => b.value > a.value ? b : a);
    if (most.value >= 2 && most.value * 4 >= lines.length) {
      final edge = (margin + most.key) / 2;
      return Map.identity()..addAll({for (final l in lines) l: l.box!.x < edge});
    }
  }
  if (lines.where((l) => _entryMark.hasMatch(l.text)).length >= 2) {
    return Map.identity()..addAll({for (final l in lines) l: _entryMark.hasMatch(l.text)});
  }
  return null;
}

/// How [pages]' lines are joined into paragraphs: as any text's (see
/// [joinWrappedLines]), but a hyphen at a line's end stays where it is part
/// of the word. One in a web address is. One between two words the book uses
/// by themselves is too ("ever-" over "increasing"), when it never uses them
/// as one.
_Joiner _joinerFor(List<List<_Line>> pages) {
  final known = <String>{};
  var broken = false;
  for (final page in pages) {
    for (final l in page) {
      final words = [for (final m in _wordsIn.allMatches(l.text)) m.group(0)!.toLowerCase()];
      // The halves of a word broken over two lines are no words.
      if (broken && words.isNotEmpty) words.removeAt(0);
      broken = l.text.endsWith('-');
      if (broken && words.isNotEmpty) words.removeLast();
      known.addAll(words);
    }
  }
  bool compound(String before, String after) {
    final a = _lastWord.firstMatch(before)?.group(1)?.toLowerCase();
    final b = _firstWord.firstMatch(after)?.group(0)?.toLowerCase();
    if (a == null || b == null) return false;
    if (known.contains('$a-$b')) return true;
    return a.length >= 4 && b.length >= 4 && !_halves.contains(a) && known.contains(a) && known.contains(b) && !known.contains('$a$b');
  }

  String? mend(String before, String after) {
    if (_addressLast.hasMatch(before)) {
      final next = after.substring(0, _space.firstMatch(after)?.start ?? after.length);
      final end = before[before.length - 1];
      final more = RegExp(r'[-/_=&?%]|\w\.\w|\d').hasMatch(next) && !RegExp(r'^[\p{Lu}(\[]', unicode: true).hasMatch(next);
      if (end == '-' || end == '_' || end == '=' || end == '%' || more && end != ',' && end != ';') return before + after;
      return null;
    }
    // "Self-" over "Supervised" is one word, in a title.
    if (_capitalFirst.hasMatch(after) ? _lastWord.hasMatch(before) : before.endsWith('-') && compound(before, after)) {
      return before + after;
    }
    return null;
  }

  return (lines) => joinWrappedLines(lines, mend: mend);
}

final _wordsIn = RegExp(r"\p{L}[\p{L}\p{M}]*(?:-\p{L}[\p{L}\p{M}]*)*", unicode: true);
final _lastWord = RegExp(r'(?<![\p{L}\p{M}-])(\p{L}[\p{L}\p{M}]*)-$', unicode: true);
final _capitalFirst = RegExp(r'^\p{Lu}\p{Ll}', unicode: true);
final _firstWord = RegExp(r'^\p{L}[\p{L}\p{M}]*', unicode: true);

/// The first halves of words written as one.
const _halves = {
  'over', 'under', 'some', 'every', 'with', 'after', 'fore', 'back', 'down', 'into', 'when', 'where', 'there', //
  'here', 'hand', 'head', 'house', 'home', 'work', 'book', 'life', 'time', 'land', 'news', 'rail', 'road', 'foot',
  'heart', 'water', 'sheep', 'short', 'straight', 'through', 'more', 'like', 'data', 'note', 'team',
};
