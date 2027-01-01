part of 'pdf.dart';

// What papers have that books do not, each journal and preprint server in its
// own way: a stamp up the margin, lines about the journal, section headings
// set no larger than the text, equations on lines of their own, the labels of
// charts, a list of contents under the abstract, and a list of references
// that nothing heads. Nothing here is for any one publisher: it goes by what
// the lines say and how they lie. All of it is for a PDF whose first pages
// are a paper's (see _isPaper); a book is left as it is.

// ---------------------------------------------------------------- the stamp

/// arXiv's stamp, its spaces taken out.
final _stamp = RegExp(
  r'^arxiv:(?:\d{4}\.\d{4,5}|[a-z-]+(?:\.[a-z]{2})?/\d{7})(?:v\d+)?(?:\[[\w.-]+\])?(?:\d{1,2}[a-z]{3}\d{4})?$',
  caseSensitive: false,
);

/// [page] without the stamp arXiv sets sideways up the margin of a first
/// page. It comes out in scraps of two letters ("ar", "X", "iv"), larger than
/// the title, and was read as headings.
List<_Line> _withoutStamp(List<_Line> page) {
  if (page.any((l) => l.box == null)) return page;
  for (var i = 0; i < page.length; i++) {
    var said = '';
    var end = -1;
    for (var k = i; k < page.length && (page[k].box!.y - page[i].box!.y).abs() <= 1 && said.length < 60; k++) {
      said += page[k].text.replaceAll(_space, '');
      if (_stamp.hasMatch(said)) end = k + 1;
    }
    if (end > 0) return [...page.take(i), ...page.skip(end)];
  }
  return page;
}

// ------------------------------------------------------------- the journal

/// A digital object identifier, however it is given.
final _doi = RegExp(r'\b10\.\d{4,9}/\S+');

/// When a paper came in and came out, or on what terms.
final _history = RegExp(
  r'\b(?:received|accepted|revised|submitted|published)\b.{0,20}\b(?:19|20)\d\d\b|creative commons|open[- ]access|^citation:',
  caseSensitive: false,
);

const _months = 'jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec';

/// A line that is all about the journal, by itself.
final _journalLine = RegExp(
  r'^(?:\(?(?:received|accepted|revised|submitted|published(?: online)?)\s*:?\s+(?:on |in )?'
  '(?:\\d{1,2}(?:st|nd|rd|th)?\\s(?:$_months)|(?:$_months)[a-z]*\\.?\\s\\d|\\d+[/.-]\\d).*|'
  '(?:\\d{1,2}\\s(?:$_months)[a-z]*\\.?|(?:$_months)[a-z]*\\.?(?:\\s\\d{1,2},?)?)\\s(?:19|20)\\d\\d|'
  r'(?:www\.|https?://)\S+|open(?: access(?:, freely available online)?)?|check for updates|amended: addendum|subject categories)$',
  caseSensitive: false,
);

/// A line that is nothing but an identifier, or the dots of a rule: on any
/// page.
final _nothingSaid = RegExp(r'^(?:doi:?\s*10\.\d{4,9}/\S+|https?://(?:dx\.)?doi\.org/\S+|[.\s]*(?:\.\s*){8,})$', caseSensitive: false);

/// What opens a passage of a first page's small print.
final _journalPassage = RegExp(
  r'^[*∗†‡#§]?\s?(?:for correspondence|correspondence(?: and requests|:| to\b)|these authors contributed|equal contribution|'
  r'competing (?:financial )?interests?:|funding:|copyright\b|©|(?:academic |reviewing |handling )?editor:|citation:|'
  r'abbreviations?:|proceedings of|published by|this is an open.access|journal of .*\(\d{4}\)|(?:a )?full (?:author )?list|'
  r'provided proper attribution)',
  caseSensitive: false,
);

/// A line of names: "B. P. Abbott et al.", "Ada Byron1,4, Carl Dunn2".
final _byline = RegExp(
  r"^(?:.{3,60}\bet al\.?[*∗†]?|\(?[\p{Lu}][\p{L} ]*Collaboration.*|"
  r"(?:\p{Lu}[\p{L}.'’-]*[\s\d,*∗†‡§✉]+){2,}(?:(?:and|&)\s+)?(?:\p{Lu}[\p{L}.'’-]*[\s\d,*∗†‡§✉]*)*)$",
  unicode: true,
);

/// A name by itself, one of many set in columns.
final _name = RegExp(r"^(?:\p{Lu}[\p{L}.'’-]*[\s\d,*∗†‡§]*){2,5}$", unicode: true);

/// Takes a first page's lines about the journal: all that stands over the
/// title when [over] (its y) is known, and the passages named above.
void _journalMatter(List<_Line> page, {required double? over, required void Function(List<int> lines, String between) take}) {
  final taken = <int>{};
  if (over != null) {
    for (var i = 0; i < page.length; i++) {
      if (page[i].box!.y < over - 1) {
        taken.add(i);
        take([i], '');
      }
    }
  }
  for (var i = 0; i < page.length; i++) {
    if (taken.contains(i)) continue;
    final head = page[i];
    if (_journalLine.hasMatch(head.text)) {
      take([i], '');
      continue;
    }
    // At the start of a paragraph: any line of the text may begin with
    // "published by".
    final before = i == 0 ? null : page[i - 1];
    final starts = before == null || before.para != head.para || before.side != head.side || head.box!.y - before.box!.y > head.box!.size * 1.5;
    if (!starts || _lowerFirst.hasMatch(head.text) || !_journalPassage.hasMatch(head.text)) continue;
    var end = i + 1;
    while (end < page.length && !taken.contains(end)) {
      final a = page[end - 1].box!, b = page[end].box!;
      if (page[end].side != head.side || b.y <= a.y || b.y - a.y > a.size * 1.5) break;
      if ((a.size - b.size).abs() > a.size * 0.04 || page[end].para != head.para) break;
      end++;
    }
    take([for (var k = i; k < end; k++) k], '');
    i = end - 1;
  }
}

/// A title no one gave the paper: a file's name, a number, "untitled".
final _madeUpTitle = RegExp(
  r'^untitled\b|\.(?:indd|qxd|qxp|dvi|tex|fm|ps|eps|p65)\b|^arxiv:|^microsoft word\b|^(?:doi:?\s*)?10\.\d{4,}/|^pii:|'
  r'^[\w-]+\.\d{4,}(?:\s+\d+\s?\.\.\s?\d+)?$|^[\d\W_]+$',
  caseSensitive: false,
);

/// The title as the first page prints it: its largest lines. Null when they
/// are no larger than the text, or do not read as a title.
String? _printedTitle(List<List<_Line>> pages, double body, _Joiner join) {
  if (pages.isEmpty || body <= 0 || pages.first.any((l) => l.box == null)) return null;
  final page = pages.first;
  final at = _titleLines(page);
  if (at.isEmpty || page[at.first].box!.size < body * 1.15) return null;
  final said = join([for (final i in at) page[i].text]).replaceFirst(RegExp(r'[*∗†‡]+$'), '').trim();
  return said.length < 10 || said.length > 250 || !said.contains(' ') ? null : said;
}

/// The lines of [page]'s title, top to bottom: the largest that are words (a
/// letter set large to open the text is not), one under another.
List<int> _titleLines(List<_Line> page) {
  final words = [
    for (final i in _topToBottom(page))
      if (_letters.allMatches(page[i].text).length >= 8) i,
  ];
  if (words.isEmpty) return const [];
  final largest = words.map((i) => page[i].box!.size).reduce(math.max);
  final out = <int>[];
  for (final i in words) {
    if (page[i].box!.size < largest * 0.95) continue;
    if (out.isNotEmpty && page[i].box!.y - page[out.last].box!.y > largest * 2) break;
    out.add(i);
  }
  return out;
}

// -------------------------------------------------------------- headings

/// A line that heads a section, and the one it may run on to. [top]: a
/// section of the paper, not a part of one.
typedef _Head = ({bool starts, bool top});

final _numberedHead = RegExp(r'^(\d{1,2}(?:\.\d{1,2}){0,3}|[IVX]{1,5}(?=\.)|[A-Z](?:\.\d{1,2}){0,2})\.?\s+(?=\p{Lu}|\p{Ll}-\p{Lu})', unicode: true);

/// What papers call their sections when they do not number them.
final _namedHead = RegExp(
  r'^(?:(?:abstract|summary)\s*[.:]?|(?:introduction|background|related work|literature review|methods?|methodology|materials? and methods|'
  r'(?:patients|data) and methods|experiments?|experimental (?:setup|procedures)|results?|results and discussion|discussion|'
  r'conclusions?|concluding remarks|discussion and conclusions?|limitations|future work|acknowledge?ments?|references|bibliography|'
  r'author contributions|data availability|code availability|supporting information|appendix(?: [a-z])?|εισαγωγή|μεθοδολογία|'
  r'αποτελέσματα|συζήτηση|συμπεράσματα|ευχαριστίες)\s*:?)$',
  caseSensitive: false,
);

/// The headings of a paper, which few journals set larger than the text and
/// the platform cannot say are bold: lines by themselves that are numbered
/// one after another, or are called what papers call their sections.
/// [listed] and [contents] hold lines that are neither.
Map<_Line, _Head> _headLines(List<List<_Line>> pages, double body, {required Set<_Line> listed, required Set<_Line> contents}) {
  final out = Map<_Line, _Head>.identity();
  if (body <= 0) return out;
  final found = <({List<_Line> lines, List<int> path, String kind})>[];
  final named = <_Line>[];
  for (final page in pages) {
    if (page.any((l) => l.box == null) || _isContentsPage(page)) continue;
    final usual = _leading(page, body);
    for (var i = 0; i < page.length; i++) {
      final l = page[i];
      // Small capitals are counted as the size most of them are.
      final capitals = l.text == l.text.toUpperCase();
      if (contents.contains(l) || l.text.length > 110 || l.box!.size < body * (capitals ? 0.75 : 0.95)) continue;
      final number = _numberedHead.firstMatch(l.text);
      final name = _namedHead.hasMatch(l.text);
      // An appendix may follow the references with nothing larger over it.
      final after = capitals && number != null && !_entryKey.hasMatch(l.text) && !l.text.substring(number.end).contains('.') && !_year.hasMatch(l.text);
      if (number == null && !name || listed.contains(l) && !after) continue;
      double gap(int a, int b) => a < 0 || b >= page.length || page[a].side != page[b].side || page[b].box!.y <= page[a].box!.y
          ? double.infinity
          : page[b].box!.y - page[a].box!.y;
      if (gap(i - 1, i) < usual * 1.2 && l.box!.size < body * 1.08) continue;
      final column = [for (final k in page) if (k.side == l.side && (k.box!.size - body).abs() <= body * 0.05) k.box!.w].fold(0.0, math.max);
      if (name) {
        if (l.box!.w < column * 0.8) named.add(l);
        continue;
      }
      // One too long for its line runs on to the next, as close as lines of
      // the text, with more space after that.
      final lines = [l];
      if (l.box!.w > column * 0.7 && gap(i, i + 1) <= l.box!.size * 1.35 && i + 1 < page.length && page[i + 1].box!.w < column * 0.9 &&
          (page[i + 1].box!.size - l.box!.size).abs() <= l.box!.size * 0.03 &&
          (gap(i + 1, i + 2) >= usual * 1.2 || i + 2 < page.length && page[i + 2].box!.size < l.box!.size * 0.92)) {
        lines.add(page[i + 1]);
      } else if (l.box!.w > column * 0.92 && l.box!.size < body * 1.08 && gap(i, i + 1) < usual * 1.2) {
        continue;
      }
      // "1.2. Proposition. Suppose that" is a numbered paragraph.
      if (_headSaysOn.hasMatch(lines.last.text) || l.text.contains('=') || RegExp(r'\p{L}{3}\.\s+\p{Lu}', unicode: true).hasMatch(l.text.substring(number!.end))) continue;
      final label = number.group(1)!;
      final parts = label.split('.');
      final roman = RegExp(r'^[IVX]+$').hasMatch(label) ? _romanValue(label) : null;
      final letter = RegExp('^[A-Z]').hasMatch(label);
      if (roman != null) found.add((lines: lines, path: [roman], kind: 'roman'));
      if (letter) found.add((lines: lines, path: [parts.first.codeUnitAt(0) - 64, for (final d in parts.skip(1)) int.parse(d)], kind: 'letter'));
      if (!letter) found.add((lines: lines, path: [for (final d in parts) int.parse(d)], kind: 'number'));
    }
  }

  void mark(List<_Line> lines, {required bool top}) {
    for (final (k, l) in lines.indexed) {
      out.putIfAbsent(l, () => (starts: k == 0, top: top));
    }
  }

  // The longest run that counts up from 1: the items of a list start over.
  double? size;
  for (final kind in const ['number', 'roman', 'letter']) {
    final of = [for (final f in found) if (f.kind == kind) f];
    var best = <int>[];
    for (var s = 0; s < of.length; s++) {
      if (of[s].path.length != 1 || of[s].path.first != 1) continue;
      final run = [s];
      for (var k = s + 1; k < of.length; k++) {
        if (_follows(of[run.last].path, of[k].path)) run.add(k);
      }
      if (run.length > best.length) best = run;
    }
    if (best.length < (kind == 'letter' ? 2 : 3)) continue;
    // "A" opens many a line: appendices come after numbered sections.
    if (kind == 'letter' && size == null) continue;
    size ??= of[best.first].lines.first.box!.size;
    for (final k in best) {
      mark(of[k].lines, top: of[k].path.length == 1);
    }
    if (kind == 'number') found.removeWhere((f) => f.kind == 'roman');
  }
  for (final l in named) {
    mark([l], top: size == null || l.box!.size >= size * 0.95);
  }
  return out;
}

/// What no heading ends with.
final _headSaysOn = RegExp(r'[.,;:=<>+−(]$');

/// Whether a section numbered [b] may be the one after [a]: 2 after 1.3, 2.1
/// after 2. One may be missing: a heading run into its text.
bool _follows(List<int> a, List<int> b) {
  if (b.length > a.length + 1) return false;
  final same = b.length - 1;
  for (var i = 0; i < same; i++) {
    if (a[i] != b[i]) return false;
  }
  if (b.length == a.length + 1) return b.last <= 2;
  return b.last > a[same] && b.last <= a[same] + 2;
}

/// The space between the lines of [page]'s text, baseline to baseline: the
/// commonest.
double _leading(List<_Line> page, double body) {
  final counts = <int, int>{};
  for (var i = 1; i < page.length; i++) {
    final a = page[i - 1], b = page[i];
    final d = b.box!.y - a.box!.y;
    if (a.side != b.side || d < body * 0.8 || d > body * 2.2) continue;
    counts[d.round()] = (counts[d.round()] ?? 0) + 1;
  }
  if (counts.isEmpty) return body * 1.2;
  return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key.toDouble();
}

// -------------------------------------------------------------- equations

/// What sums are written with. A hyphen and a full stop are not enough.
final _mathSign = RegExp(r'[=<>≤≥≈≃∼∝→←↦∈∑∏∫√∂∇±×÷·∙⊙⊕∥∞+−]|¼|\^');

/// A word of a sentence, which a sum has hardly any of.
final _plainWord = RegExp(r'(?<![\p{L}])\p{L}?\p{Ll}{3,}(?![\p{L}])', unicode: true);

/// Words that are part of sums.
const _sumWords = {
  'softmax', 'argmax', 'argmin', 'sign', 'sinh', 'cosh', 'tanh', 'concat', 'relu', 'sigmoid', 'diag', 'rank', 'trace', //
  'where', 'with', 'otherwise', 'subject',
};

int _wordsSaid(String text) => _plainWord.allMatches(text).where((m) => !_sumWords.contains(m.group(0)!.toLowerCase())).length;

/// The rows of [s] that are equations on lines of their own: set in from the
/// column's edge, with the signs of a sum and next to no words; and the scraps
/// over and under them that a fraction or a sum's limits come out as.
List<({int from, int to})> _equations(_Scope s, bool Function(int from, int to) free) {
  final edges = [for (var r = 0; r < s.rows.length; r++) if (s._wide(r)) s.first(r).box!.x];
  if (edges.isEmpty) return const [];
  final edge = (edges..sort())[edges.length ~/ 4];
  // A page of three columns or more is read as it was drawn, and its rows
  // are bits of each.
  final body = [
    for (final r in s.rows)
      for (final i in r.lines)
        if (s._isBody(s.page[i].box!.size) && s.page[i].text.length > 20) s.page[i].box!.x,
  ];
  if (body.where((x) => x > edge + s.full * 0.9).length >= 8 && body.length > 30) return const [];
  String text(int r) => [for (final i in s.rows[r].lines) s.page[i].text].join(' ');
  // A raised or lowered part of a line of the text, and no line of its own.
  bool inText(int r) =>
      r > 0 && s.gap(r) < s.body * 0.95 && _wordsSaid(text(r - 1)) >= 3 ||
      r + 1 < s.rows.length && s.gap(r + 1) < s.body * 0.95 && _wordsSaid(text(r + 1)) >= 3;
  bool inset(int r) => s.first(r).box!.x >= edge + s.body * 0.9;
  bool open(int r) => free(r, r + 1) && !inText(r) && !s._wide(r) && s.rows[r].size < s.body * 1.15 && s.caption(r) == null;
  bool sum(int r) => open(r) && inset(r) && s.rows[r].size >= s.body * 0.6 && _mathSign.hasMatch(text(r)) && _wordsSaid(text(r)) <= 2 && !_bullet.hasMatch(text(r));
  bool scrap(int r) => open(r) && inset(r) && text(r).length <= 60 && _wordsSaid(text(r)) <= (_mathSign.hasMatch(text(r)) ? 2 : 0) && !_bullet.hasMatch(text(r));
  final out = <({int from, int to})>[];
  for (var r = 0; r < s.rows.length; r++) {
    if (!sum(r)) continue;
    var from = r, to = r + 1;
    while (from > (out.lastOrNull?.to ?? 0) && scrap(from - 1) && s.gap(from) <= s.body * 1.9) {
      from--;
    }
    while (to < s.rows.length && (scrap(to) || sum(to)) && s.gap(to) <= s.body * 2.6) {
      to++;
    }
    out.add((from: from, to: to));
    r = to - 1;
  }
  return out;
}

final _bullet = RegExp(r'^(?:[•▪◦‣»–—]|\(?[a-z\d]{1,2}[.)]\s+\p{L}{2})', unicode: true);

/// The labels of a chart or a diagram that no caption took with it: lines in
/// small type of a few words each, one after another, none of which is the
/// end of a sentence.
Set<int> _labels(List<_Line> page, double body, {required Set<int> gone, required Set<_Line> listed}) {
  final out = <int>{};
  for (final side in const [null, 0, 1]) {
    var run = <int>[];
    void end() {
      final short = run.where((i) => _spaces.allMatches(page[i].text).length <= 4 && !RegExp(r'\p{L}[.;]$', unicode: true).hasMatch(page[i].text)).toList();
      if (run.length >= 3 && short.length * 5 >= run.length * 4) out.addAll(short);
      run = [];
    }

    for (final i in _topToBottom(page)) {
      final l = page[i];
      if (l.side != side || gone.contains(i)) continue;
      if (l.box!.size < body * 0.55 && l.text.length <= 30) {
        out.add(i);
      } else if (l.box!.size < body * 0.87 && !listed.contains(l) && l.opensRaised == null && !_rights.hasMatch(l.text)) {
        run.add(i);
      } else {
        end();
      }
    }
    end();
  }
  return out;
}

/// Whether line [b] is the same line of text as [a], which ended there only
/// because what follows is raised, lowered or from another font (a root, a
/// sum's sign): it begins where [a] ends, and no lower than half a line off.
bool _sameLine(_Line a, _Line b) {
  final p = a.box, q = b.box;
  if (p == null || q == null || a.side != b.side) return false;
  final em = math.max(p.size, q.size);
  final gap = q.x - p.x - p.w;
  return (q.y - p.y).abs() < em * 0.95 && gap > -em * 0.5 && gap < em * 1.5 && (p.w > em * 3 || (q.y - p.y).abs() > 1 || gap < em * 0.5);
}

// ------------------------------------------------------ contents and lists

/// Whether [text] is a list of people or of where they work, as a paper by
/// many prints after its references: mostly names, with commas between them
/// and the numbers that lead from one list to the other. Thanks to a list of
/// people have no numbers, and are read.
bool _isCredits(String text) {
  final words = text.split(_spaces);
  if (words.length < 25) return false;
  final names = words.where((w) => RegExp(r'^[\d,*∗†‡§(]*\p{Lu}', unicode: true).hasMatch(w)).length;
  final numbered = words.where(_digit.hasMatch).length;
  if (numbered * 12 < words.length) return false;
  final commas = ','.allMatches(text).length;
  return names * 20 >= words.length * 11 && commas * 100 >= words.length * 15 && !RegExp(r'\((?:19|20)\d\d[a-z]?\)').hasMatch(text);
}

/// The lines of a paper's contents, set under its abstract and not on a page
/// of their own: from their heading to the last that leads to a page.
Set<_Line> _contentsLines(List<List<_Line>> pages) {
  final out = Set<_Line>.identity();
  final all = [for (final p in pages.take(6)) if (!p.any((l) => l.box == null)) ...p];
  final head = all.indexWhere((l) => l.text.length < 30 && _contentsHeading.hasMatch(collapseWhitespace(l.text.toLowerCase().replaceAll(_notLetters, ' '))));
  if (head < 0) return out;
  var waiting = <_Line>[];
  var entries = 0, last = 0;
  final size = head + 1 < all.length ? all[head + 1].box!.size : 0.0;
  for (final l in all.skip(head + 1)) {
    // A note at the page's foot, with the contents going on over the page.
    if (l.box!.size < size * 0.92) continue;
    waiting.add(l);
    final ref = _pageRef.firstMatch(' ${l.text}');
    final to = ref == null ? null : _digitsValue(ref.group(2)!);
    if (to != null && to >= last) {
      last = to;
      entries++;
      out.addAll(waiting);
      waiting = [];
    } else if (waiting.length > 3) {
      break;
    }
  }
  return entries >= 5 ? out : Set<_Line>.identity();
}

/// The dots that lead to a page's number.
final _leaders = RegExp(r'\s*(?:\.\s*){4,}');

/// A list of references that nothing heads, by its numbers: eight entries or
/// more that count up from 1 (or from the last of the list before), nearly
/// all with a year. Each list's lines, in order.
List<List<_Line>> _unheadedLists(List<List<_Line>> pages) {
  final all = [for (final p in pages) if (!p.any((l) => l.box == null)) ...p];
  int? number(_Line l) {
    final m = _listNumber.firstMatch(l.text);
    return m == null ? null : int.parse(m.group(1) ?? m.group(2)!);
  }

  final out = <List<_Line>>[];
  var next = 1;
  for (var i = all.length ~/ 4; i < all.length; i++) {
    if (number(all[i]) != next) continue;
    if (i > 0 && RegExp(r'^(?:end\s?)?notes\W*$', caseSensitive: false).hasMatch(all[i - 1].text)) continue;
    final size = all[i].box!.size;
    bool alike(_Line l) => (l.box!.size - size).abs() <= size * 0.06;
    final starts = [i];
    for (var k = i + 1; k < all.length && k - starts.last <= 14; k++) {
      if (alike(all[k]) && number(all[k]) == next + starts.length) starts.add(k);
    }
    if (starts.length < 8) continue;
    // The last entry's other lines.
    var end = starts.last + 1;
    while (end < all.length && end - starts.last < 7 && alike(all[end]) && all[end].side == all[end - 1].side) {
      final down = all[end].box!.y - all[end - 1].box!.y;
      if (down <= 0 || down > size * 1.6 || _dateEnds.hasMatch(all[end - 1].text)) break;
      end++;
    }
    var dated = 0;
    for (var e = 0; e < starts.length; e++) {
      final to = e + 1 < starts.length ? starts[e + 1] : end;
      if (all.getRange(starts[e], to).any((l) => _year.hasMatch(l.text))) dated++;
    }
    if (dated * 10 < starts.length * 7) continue;
    out.add([for (final l in all.getRange(i, end)) if (alike(l)) l]);
    next += starts.length;
    i = end - 1;
  }
  return out;
}

final _listNumber = RegExp(r'^(?:\[(\d{1,3})\]\s?\S|(\d{1,3})\.\s+\S)');
final _dateEnds = RegExp(r'(?:\((?:19|20)\d\d[a-z]?\)|\b(?:19|20)\d\d)\.?$');
