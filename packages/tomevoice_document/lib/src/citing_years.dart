import 'citing.dart';
import 'model.dart';

// "(Brook et al., 2018; Mill and Stone, 2021)": the other way a claim is given
// its source. Passed over by the voice as "[12]" is, but what only looks like
// it, "(Paris, 1968)", is a part of the sentence and is read. So it has to be
// shown to be one: by its "et al.", by a page after the year, by the list of
// references having that name with that year, or by the text citing in this way
// all along.

const _particle = r"(?:de|la|le|du|des|da|dos|di|del|della|van|von|der|den|ter|ten|el|al|bin|ibn|las|zu|af)";
const _name = '(?:(?:$_particle\\s+){0,3}(?:\\p{Lu}\\.[-\\s]?\\s*){0,4}(?:[dlDL][’\']|Mc|Mac|O[’\'])?\\p{Lu}[\\p{L}\\p{M}’\'\\-–]*'
    '(?:\\s+(?:$_particle\\s+){0,3}\\p{Lu}[\\p{L}\\p{M}’\'\\-–]*){0,3})';
const _and = r'(?:,?\s*(?:&|\band\b|\bund\b|\by\b|\bet\b|και))';
const _others = r'(?:,?\s*(?:\bet\s+al\b\.?|\band\s+(?:others|colleagues)\b|κ\.\s?ά\.|κ\.\s?συν\.))';
const _year = r'(?:\[(?:1[4-9]|20)\d\d\]\s*)?(?:(?:c\.|ca\.)\s?)?(?:1[4-9]|20)\d\d[a-z]?(?:\s?/\s?(?:(?:1[4-9]|20)\d\d|\d\d)[a-z]?)?'
    r'|in press|forthcoming|in preparation|n\.\s?d\.|χ\.\s?χ\.';
const _place = r'(?:(?:\s*[,:]\s*|\s+(?=pp?\.|§))(?:(?:[Pp]p?|[Cc]hs?|[Cc]hap|[Cc]hapters?|[Ss]ec|[Ss]ections?|§+|[Vv]ol|[Ff]igs?|[Ff]igure|[Tt]able|[Aa]ppendix|[Pp]ara|σελ?|κεφ)\.?\s*)?'
    r'[\divxlc]+[a-z]?(?:\s*[-–−,]\s*\d+[a-z]?)*(?:\s?ff?\.)?)';
const _lead = r'(?:but\s+)?(?:(?:[Ss]ee|[Ss]ee also|see e\.\s?g\.|[Cc]f|[Cc]ompare|e\.\s?g|i\.\s?e|for example|for instance|also|as in|following|after|'
    r'(?:as\s+)?(?:cited|quoted|reviewed|discussed)\s+(?:in|by)|qtd\.? in|adapted from|from|βλ|πρβλ)\.?,?\s+){0,2}';

/// "…, especially section 3", "…, and the references there".
const _tail = r'(?:,\s*(?:especially|esp\.|particularly|in particular|among (?:many )?others|for an? (?:\w+ )?(?:review|overview|survey)|'
    r'and (?:the )?(?:references|works|literature) (?:therein|there|cited there(?:in)?))[^;()]{0,60})';

/// One work, or several of the same people: "see Brook & Mill, 2018a, 2020, p. 4".
final _work = RegExp(
  '^\\s*$_lead(?<who>(?<first>$_name)(?:,\\s*$_name){0,8}(?:$_and\\s*$_name)?(?<others>$_others)?)(?:[’\']s)?'
  ',?\\s*(?:(?<year>$_year)(?<place>$_place)?(?:(?:\\s*,|,?\\s+(?:and|&))\\s*(?:$_year|[a-z]\\b)$_place?)*$_tail?)?\\s*\$',
  unicode: true,
  caseSensitive: true,
);

/// "my italics", "emphasis added": goes with the source it is said of.
final _aside = RegExp(
  r'^\s*(?:(?:my|our|original|added)\s+(?:italics|emphas[ei]s|translation)|(?:italics|emphas[ei]s|translation)\s+'
  r'(?:added|mine|ours|(?:is |in )?(?:the )?original)|(?:trans(?:lation|lated)?|tr)\.?\s+(?:modified|mine|amended))\s*$',
  caseSensitive: false,
);

/// What parts one work from the next: "Brook, 2018; Mill, 2020", "Brook 2018
/// and Mill 2020", "Brook, 2018, Mill, 2020".
final _between = RegExp(r';|(?<=\d[a-z]?),?\s+(?:and|&)\s+(?=\p{L}{2})|(?<=\d[a-z]?),\s+(?!(?:Ch|Sec|Vol|Fig|Table|App|Par))(?=\p{Lu}\p{Ll})',
    unicode: true);
final _round = RegExp(r'\(([^()]{4,600})\)|\[([^\[\]]{4,600})\]');
final _anyYear = RegExp(r'(?<!\d)(?:1[4-9]|20)\d\d(?!\d)');

/// "Brook et al. (2018) show", "Mill's (2020, p. 3)": the year after the name.
final _after = RegExp(
  '(?<who>(?<first>$_name)(?:$_and\\s*$_name)?(?<others>$_others)?)(?:[’\']s?)?(?<at>\\s*\\((?<year>$_year)(?:\\s*,\\s*(?:$_year))*(?<place>$_place)?\\))',
  unicode: true,
);

/// Words with a capital and a year that are a date, and no one's name.
final _date = RegExp(
  r'^(?:January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept?|Oct|Nov|'
  r'Dec|Spring|Summer|Autumn|Fall|Winter|Since|In|Circa|Until|From|By|Early|Late|Mid|Edition|Figure|Table|Chapter|Section|Act|Law|Season|'
  r'Ιανου\p{L}*|Φεβρου\p{L}*|Μ[αά]ρτ\p{L}*|Απρ[ιί]λ\p{L}*|Μ[αά][ιΐ]\p{L}*|Ιο[υύ]ν\p{L}*|Ιο[υύ]λ\p{L}*|Α[υύ]γο[υύ]στ\p{L}*|'
  r'Σεπτ[εέ]μβρ\p{L}*|Οκτ[ωώ]βρ\p{L}*|Νο[εέ]μβρ\p{L}*|Δεκ[εέ]μβρ\p{L}*)\b',
  unicode: true,
);

final _listed = RegExp(
  r'^\W*(?:\d+\.?\s*)?(?:references|bibliography|works cited|literature(?: cited)?|notes and references|βιβλιογραφ[ιί]α|αναφορ[εέ]ς)\W*$',
  caseSensitive: false,
  unicode: true,
);

/// How often a text has to cite so, once at least for certain, for the others
/// to be taken for it too.
const _often = 5;

/// What the voice is to leave out of [book] for being a source in this form,
/// by block id, in order; or to say otherwise, where the sentence leans on it
/// ("Following (Brook et al., 2018), we …"): the names without their year.
Map<String, List<SaidStretch>> yearsPassed(Book book) {
  final texts = <Block>[];
  final works = <String>{};
  var list = false;
  for (final s in book.sections) {
    if (s.title != null && _listed.hasMatch(s.title!)) list = true;
    for (final b in s.blocks) {
      if (b.role == BlockRole.heading) list = _listed.hasMatch(b.text);
      final entry = b.role == BlockRole.footnote || (list && b.role != BlockRole.heading);
      if (entry) {
        works.addAll(_pairsOf(b.text));
      } else if (b.role != BlockRole.heading && _anyYear.hasMatch(b.text)) {
        texts.add(b);
      }
    }
  }
  if (texts.isEmpty) return const {};
  bool proven(RegExpMatch m) =>
      m.namedGroup('others') != null ||
      m.namedGroup('place') != null ||
      works.contains('${_last(m.namedGroup('first')!)}|${_yearOf(m.namedGroup('year'))}');
  final sure = <String>{};
  var like = 0;
  for (final b in texts) {
    for (final w in _worksIn(b.text)) {
      final m = w.m;
      if (m == null || m.namedGroup('year') == null || _date.hasMatch(m.namedGroup('who')!)) continue;
      like++;
      if (proven(m)) sure.add('${_last(m.namedGroup('first')!)}|${_yearOf(m.namedGroup('year'))}');
    }
  }
  final often = like >= _often && sure.isNotEmpty;
  // Shown to be one in one place, it is one in the next.
  works.addAll(sure);
  bool cites(RegExpMatch? m) {
    if (m == null || _date.hasMatch(m.namedGroup('who')!)) return false;
    return m.namedGroup('year') != null ? proven(m) || often : proven(m) && often;
  }

  final out = <String, List<SaidStretch>>{};
  for (final b in texts) {
    final said = <SaidStretch>[];
    for (final m in _round.allMatches(b.text)) {
      said.addAll(_ofBracket(b.text, m, cites));
    }
    for (final m in _after.allMatches(b.text)) {
      // "The Gate (1941)" is what a book is called and when it came out.
      if (!proven(m) || !cites(m) || _titled(b.text.substring(0, m.start), m[0]!)) continue;
      final end = m.end, start = end - m.namedGroup('at')!.length;
      if (!said.any((s) => s.start < end && s.end > start)) said.add((start: start, end: end, say: ''));
    }
    if (said.isNotEmpty) out[b.id] = said..sort((a, b) => a.start.compareTo(b.start));
  }
  return out;
}

/// "his The Gate (1941)", "Brook’s Confessions (1854)": a work, by its title.
bool _titled(String before, String name) =>
    RegExp(r'^(?:The|An?|On|Of)\s').hasMatch(name) ||
    RegExp(r'(?:\b(?:his|her|their|its|my|our|novel|book|film|essay)|[’\x27]s)\s+$', caseSensitive: false).hasMatch(before);

/// The works a bracket holds: each with where it begins and ends, and where
/// the mark between it and the one before it does.
Iterable<({RegExpMatch? m, int mark, int start, int end})> _partsOf(String text, RegExpMatch bracket) sync* {
  final from = bracket.start + 1, inner = bracket[1] ?? bracket[2]!;
  var mark = 0, at = 0;
  for (final cut in [
    for (final m in _between.allMatches(inner)) (m.start, m.end),
    (inner.length, inner.length),
  ]) {
    yield (m: _work.firstMatch(inner.substring(at, cut.$1)), mark: from + mark, start: from + at, end: from + cut.$1);
    (mark, at) = cut;
  }
}

Iterable<({RegExpMatch? m, int mark, int start, int end})> _worksIn(String text) =>
    _round.allMatches(text).where((m) => _anyYear.hasMatch(m[0]!)).expand((m) => _partsOf(text, m));

List<SaidStretch> _ofBracket(String text, RegExpMatch bracket, bool Function(RegExpMatch?) cites) {
  if (!_anyYear.hasMatch(bracket[0]!)) return const [];
  final all = [for (final p in _partsOf(text, bracket)) (p, cites(p.m))];
  if (!all.any((p) => p.$2)) return const [];
  // One that is a source, and the others beside it are too.
  final parts = [
    for (final (p, source) in all)
      (p, source || p.m?.namedGroup('year') != null || _aside.hasMatch(text.substring(p.start, p.end))),
  ];
  final sources = parts.where((p) => p.$2).length;
  if (sources < parts.length) {
    // "(a gate, for one; Brook, 2018)": the source alone goes.
    return [
      for (final (i, (p, source)) in parts.indexed)
        if (source) (start: p.mark, end: i == 0 ? parts[1].$1.start + (text[parts[1].$1.start] == ' ' ? 1 : 0) : p.end, say: ''),
    ];
  }
  final before = text.substring(0, bracket.start), after = text.substring(bracket.end);
  if (leansOn(before.substring(before.lastIndexOf(_stop) + 1).trimLeft(), after)) {
    final who = [
      for (final (p, _) in parts)
        if (p.m case final m?)
          m.namedGroup('others') == null ? m.namedGroup('who')!.replaceAll('&', 'and') : '${m.namedGroup('first')} and others',
    ];
    return [(start: bracket.start, end: bracket.end, say: who.length < 3 ? who.join(' and ') : '${who.first} and others')];
  }
  final space = before.isNotEmpty && RegExp(r'[ \u00A0]$').hasMatch(before) ? 1 : 0;
  return [(start: bracket.start - space, end: bracket.end, say: '')];
}

/// Where the sentence before ends.
final _stop = RegExp(r'(?<!\bal|\b\p{Lu}|\b(?:cf|eg|vs))[.!?][”"’)]*(?=\s)', unicode: true);

String _last(String name) => name.split(RegExp(r'\s+')).last.replaceFirst(RegExp(r'[’\x27]s?$'), '').toLowerCase();

String _yearOf(String? year) => _anyYear.allMatches(year ?? '').map((m) => m[0]!).firstOrNull ?? '';

final _capital = RegExp(r'\p{Lu}[\p{L}\p{M}’\x27\-–]+', unicode: true);

/// The first writer's names that an entry opens with, each with the years it has.
Iterable<String> _pairsOf(String entry) sync* {
  final years = {for (final m in _anyYear.allMatches(entry)) m[0]!};
  if (years.isEmpty) return;
  for (final m in _capital.allMatches(_writerOf(entry))) {
    for (final y in years) {
      yield '${m[0]!.toLowerCase()}|$y';
    }
  }
}

/// The first of an entry's writers: "Brook" of "[3] Brook, A. and Mill, L.
/// (2018) …", "Ada Brook" of "Ada Brook and Lena Mill. 2018. …".
String _writerOf(String entry) {
  var end = entry.length > 400 ? 400 : entry.length;
  for (final stop in [_anyYear, RegExp(r'[,;“"«‘:]|\s(?:and|&|et|und|y|και)\s'), RegExp(r'(?<=\p{Ll}{3})\.\s', unicode: true)]) {
    final m = stop.firstMatch(entry);
    if (m != null && m.start > 2 && m.start < end) end = m.start;
  }
  return entry.substring(0, end);
}
