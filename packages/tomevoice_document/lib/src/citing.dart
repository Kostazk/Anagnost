import 'model.dart';
import 'note_links.dart';

// A number in brackets is passed over by the voice, which is right for
// nearly all of them: they say where a claim comes from. But some sentences
// lean on theirs, "As shown in [34], the …", and were read out broken: "As
// shown in, the …". There the voice says who and what the number stands for.
// (Of 2,208 in thirteen papers and essays, some forty were such.)

/// What the voice says for a stretch of a block's text: words, or nothing.
typedef SaidStretch = ({int start, int end, String say});

/// Of [book], whose numbers lead to what they are the numbers of
/// (withNotesLinked), the stretches where a sentence cannot do without one:
/// by block id, in order. The first time the writer and the title, then the
/// writer, and the title alone where the sentence names the writer itself.
/// One whose entry cannot be made out is left as it was. English only, by
/// [language] where the book does not say what it is in.
Map<String, List<SaidStretch>> citationsSaid(Book book, {String? language}) {
  language ??= book.metadata.language;
  if (language != null && !language.toLowerCase().startsWith('en')) return const {};
  final texts = <String, String>{};
  var any = false;
  for (final s in book.sections) {
    for (final b in s.blocks) {
      texts[b.id] = b.text;
      any = any || (b.links.isNotEmpty && b.links.any((l) => noteOf(l) != null));
    }
  }
  if (!any) return const {};
  final works = <String, CitedWork?>{};
  CitedWork? workOf(String id) => works.putIfAbsent(id, () => citedWork(texts[id] ?? ''));
  final named = <String>{};
  final out = <String, List<SaidStretch>>{};
  for (final s in book.sections) {
    for (final b in s.blocks) {
      if (b.links.isEmpty || b.role == BlockRole.heading || b.role == BlockRole.footnote) continue;
      for (final sentence in b.sentences) {
        final (from, to) = (sentence.startOffset, sentence.endOffset);
        if (from < 0 || to > b.text.length || from >= to) continue;
        final said = _inSentence(b, from, to, workOf, named);
        if (said.isNotEmpty) (out[b.id] ??= []).addAll(said);
      }
    }
  }
  return out;
}

final _brackets = RegExp(r'\[[^\[\]]{1,80}\]');

List<SaidStretch> _inSentence(Block b, int from, int to, CitedWork? Function(String id) workOf, Set<String> named) {
  final text = b.text.substring(from, to);
  final out = <SaidStretch>[];
  var leant = -1;
  for (final m in _brackets.allMatches(text)) {
    final ids = <String>[
      for (final l in b.links)
        if (l.start >= from + m.start && l.end <= from + m.end)
          if (noteOf(l) case final id?) id,
    ];
    if (ids.isEmpty) continue;
    final before = text.substring(0, m.start), after = text.substring(m.end);
    // "(see [7])", "(cf. [3, 8])": nothing but where to look.
    final opens = _lookThere.firstMatch(before);
    final closes = RegExp(r'^\s*\)').firstMatch(after);
    if (opens != null && closes != null) {
      final space = opens.start > 0 && text[opens.start - 1] == ' ' ? 1 : 0;
      out.add((start: from + opens.start - space, end: from + m.end + closes.end, say: ''));
      continue;
    }
    // "such as [2] and [9]": the second leans as the first does.
    final follows = leant >= 0 && RegExp(r'^\s*(?:,|,?\s*(?:and|or))\s*$').hasMatch(text.substring(leant, m.start));
    if (!follows && !leansOn(before, after)) continue;
    final inner = m[0]!;
    final span = RegExp(r'(\d+)\s*[–—-]\s*(\d+)').allMatches(inner).fold(0, (n, r) {
      final between = int.parse(r[2]!) - int.parse(r[1]!) - 1;
      return between > 0 && between < 30 ? n + between : n;
    });
    final say = _sayFor([for (final id in {...ids}) (id, workOf(id))], more: span, sentence: '$before $after', named: named);
    if (say == null) continue;
    leant = m.end;
    // What comes next is the sentence going on, and not the title.
    final goesOn = say.contains('”') && RegExp(r'^\s*[\p{L}\p{N}(]', unicode: true).hasMatch(after);
    out.add((start: from + m.start, end: from + m.end, say: goesOn ? '$say,' : say));
  }
  return out;
}

/// A bracket that only sends the reader somewhere.
final _lookThere = RegExp(r'\((?:see(?: also)?|cf\.?|e\.\s?g\.?,?|also|as in|for example,?)?\s*$', caseSensitive: false);

/// A word a sentence does not stop at, right before the number.
final _leaning = RegExp(
  r'(?:^|[\s(“"])(in|from|by|of|see|to|with|than|like|per|following|as|and|both|against|unlike|on|for|through|via|using|'
  r'extend|extends|extending|adopt|adopts|replicate|replicates|called|between|under|within|about|after|before|around|cite|cites)\s*$',
  caseSensitive: false,
);

/// A verb that keeps its "in" or "on" to itself: "the world they live in [3]".
final _stranded = RegExp(
  r'\b(?:liv(?:e|es|ed|ing)|work\w*|believ\w*|engag\w*|participat\w*|interested|involved|result\w*|rel(?:y|ies|ied|ying)|'
  r'depend\w*|look\w*|deal\w*|dealt|cop(?:e|es|ed|ing)|car(?:e|es|ed|ing)|come|comes|came|gr[oe]w\w*|account\w*|hoped|'
  r'aim\w*|talk\w*|think\w*|thought|invest\w*|agreed?|belong\w*|listen\w*|object\w*|subject\w*|used|brought|born|raised|'
  r'referred|responded|adher\w*|composed|consist\w*|taken|carried|went|going|goes|go|called|log\w*|sign\w*|opt\w*|set)'
  r'\s+(?:in|on|to|for|with|of|by|from|at|about|after|through)\s*$',
  caseSensitive: false,
);

/// Whether a sentence leans on a number that stands between [before] and
/// [after], what it says to either side.
bool leansOn(String before, String after) {
  // "[34] shows that …"
  if (before.trim().isEmpty) return RegExp(r'^\s*(?:[’\x27]s\s+)?[a-z]{2,}').hasMatch(after);
  if (!_leaning.hasMatch(before)) return false;
  final ends = RegExp(r'^\s*(?:[.,;:)?!]|$)').hasMatch(after);
  return !(ends && _stranded.hasMatch(before));
}

String? _sayFor(List<(String, CitedWork?)> cited, {required int more, required String sentence, required Set<String> named}) {
  final known = [for (final (id, w) in cited) if (w != null) (id, w)];
  if (known.isEmpty) return null;
  if (cited.length + more > 1) {
    final said = [for (final (_, w) in known.take(3)) w.who];
    final left = cited.length + more - said.length;
    named.addAll([for (final (id, _) in known.take(3)) id]);
    final all = [...said, if (left > 0) left == 1 ? 'one more' : '$left more'];
    return '${all.take(all.length - 1).join(', ')}, and ${all.last}';
  }
  final (id, work) = known.single;
  final title = work.title == null ? null : '“${work.title}”';
  if (RegExp('(?<!\\p{L})${RegExp.escape(work.surname)}(?!\\p{L})', unicode: true).hasMatch(sentence)) {
    // "Another proof was given by Ada Brook in [3]."
    named.add(id);
    return title;
  }
  return named.add(id) && title != null ? '${work.who}, $title' : work.who;
}

/// What an entry of a list of references says of a work: by whom it is as one
/// says it ("Press and Wolf", "Hoffmann and others"), the first of them, and
/// what it is called for short, when that can be told.
class CitedWork {
  const CitedWork({required this.who, required this.surname, this.title});
  final String who;
  final String surname;
  final String? title;

  @override
  String toString() => '$who | $title';
}

/// The work that [entry] of a list of references is, or null when it cannot
/// be told who it is by: better a number passed over than a wrong name.
CitedWork? citedWork(String entry) {
  var t = entry.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (noteNumber(t) != null) t = t.replaceFirst(RegExp(r'^\s*(?:\[\s*\d{1,3}\s*\]|\d{1,3}[.)]?(?=\s))\s*'), '');
  t = t.replaceAllMapped(RegExp(r'\s+([.,;:])(?=\s|$)'), (m) => m[1]!);
  if (t.length < 12) return null;
  for (final form in _forms) {
    final found = form(t);
    if (found == null) continue;
    final (authors, rest) = found;
    final who = _people(authors);
    if (who == null) continue;
    return CitedWork(who: who.said, surname: who.first, title: _shortTitle(rest));
  }
  return null;
}

/// The ways a list is set, each giving the writers and what comes after.
final _forms = <(String, String)? Function(String)>[
  // "J. Wei, M. Bosma (2022) Finetuned …", "Wei, J., & Bosma, M. (2022). Finetuned …"
  (t) => _parts(RegExp(r'^([^\d]{3,}?)[\s,.]*\((?:\p{L}+\.? )?(?:1[4-9]|20)\d\d[a-z]?(?:,[^)]{1,20})?\)[.:,]?\s*(.+)$', unicode: true), t),
  // "Jonas Wei and Maarten Bosma. 2022. Finetuned …"
  (t) => _parts(RegExp(r'^([^\d]{3,}?)\.?\s+(?:1[4-9]|20)\d\d[a-z]?\.\s+(.+)$'), t),
  // "J. Wei and M. Bosma, “Finetuned …,” in …"
  (t) => _parts(RegExp(r'^([^\d“"]{3,}?)[,.:]?\s+([“"].+)$'), t),
  // "Wei, J., Bosma, M.: Finetuned …"
  _byColon,
  // "Jonas Wei and Maarten N. Bosma. Finetuned …", "Wei J, Bosma MN. Finetuned …"
  _byStop,
];

(String, String)? _parts(RegExp form, String t) {
  final m = form.firstMatch(t);
  return m == null ? null : (m[1]!, m[2]!);
}

/// Cut at the first colon, where an initial or "et al." stands before it.
(String, String)? _byColon(String t) {
  final at = t.indexOf(': ');
  if (at < 4 || at > 600) return null;
  final before = t.substring(0, at);
  final ends = RegExp(r'(?:\p{Lu}\.|et al\.?)$', unicode: true).hasMatch(before);
  return ends && !RegExp(r'\d').hasMatch(before) ? (before, t.substring(at + 2)) : null;
}

/// Cut at the first full stop that is not an initial's.
(String, String)? _byStop(String t) {
  for (final m in RegExp(r'\.\s+(?=\S)').allMatches(t)) {
    final before = t.substring(0, m.start);
    final word = before.substring(before.lastIndexOf(RegExp(r'[\s.\-–]')) + 1);
    if (word.length == 1 || const {'Jr', 'Sr', 'St', 'al', 'eds', 'ed'}.contains(word) && !before.endsWith('et al')) continue;
    return RegExp(r'\d').hasMatch(before) ? null : (before, t.substring(m.end));
  }
  return null;
}

final _initials = RegExp(r'^(?:\p{Lu}(?:\p{Ll}{1,2}\.|\.)?[-–\s]?){1,4}$', unicode: true);
final _dotted = RegExp(r'^(?:\p{Lu}\p{Ll}?\.[-–\s]?\s*)+', unicode: true);
final _particles = {'de', 'la', 'le', 'du', 'des', 'da', 'dos', 'di', 'del', 'della', 'van', 'von', 'der', 'den', 'ter', 'ten', 'el', 'al', 'bin', 'ibn', 'las'};
final _nameWord = RegExp(r'^(?:\p{Lu}[\p{L}\p{M}’\x27.\-–]*|(?:d|l|o)[’\x27]\p{Lu}[\p{L}\-]+)$', unicode: true);

/// Those [authors] lists, as they are said, and the first one's surname.
({String said, String first})? _people(String authors) {
  var others = false;
  var t = authors.trim().replaceFirst(RegExp(r'[,;:.\s]+$'), '');
  final etAl = RegExp(r',?\s*(?:,|and|&)?\s*(?:et\s+al|and others|and colleagues)\.?\s*$', caseSensitive: false);
  if (etAl.hasMatch(t)) {
    others = true;
    t = t.replaceFirst(etAl, '');
  }
  t = t.replaceFirst(RegExp(r'\s*\((?:eds?|editors?)\.?\)\s*$', caseSensitive: false), '');
  final parts = [
    for (final p in t.split(RegExp(r'\s*;\s*|,?\s+(?:and|&)\s+|\s*,\s*(?:(?:and|&)\s+)?')))
      if (p.trim().isNotEmpty && !RegExp(r'^(?:Jr|Sr|II|III|IV)\.?$').hasMatch(p.trim())) p.trim(),
  ];
  if (parts.isEmpty || parts.length > 400) return null;
  final surnames = <String>[];
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i];
    final next = i + 1 < parts.length ? parts[i + 1] : null;
    // "Wei, J.", "Brook, Ada" (only the first is turned round so).
    if (next != null && !_initials.hasMatch(p) && (_initials.hasMatch(next) || (i == 0 && _turnedRound(parts)))) {
      if (!_isName(p)) return null;
      surnames.add(p);
      i++;
      continue;
    }
    final surname = _surnameOf(p);
    if (surname == null) return null;
    surnames.add(surname);
  }
  final first = surnames.first;
  final said = switch (surnames.length) {
    1 => others ? '$first and others' : first,
    2 when !others => '$first and ${surnames[1]}',
    _ => '$first and others',
  };
  return (said: said, first: first);
}

/// Whether the first two of [parts] are one person's: "Brook", "Ada", then
/// others by their whole names, or nobody else.
bool _turnedRound(List<String> parts) {
  bool one(String s) => s.split(' ').where((w) => !_particles.contains(w)).length == 1;
  final given = parts[1].split(' ');
  if (!one(parts[0]) || given.length > 3 || !given.every(_nameWord.hasMatch)) return false;
  return given.length == 1 || _initials.hasMatch(given.last) ? parts.length == 2 || !one(parts[2]) : false;
}

bool _isName(String s) {
  final words = s.split(' ');
  return words.length <= 5 && words.every((w) => _particles.contains(w) || _nameWord.hasMatch(w));
}

/// "Wolf" of "Lior Wolf", "L. Wolf" and "Wolf L"; "de Brook" of "Ada de Brook".
String? _surnameOf(String person) {
  final after = person.replaceFirst(_dotted, '').trim();
  if (after.isEmpty) return null;
  var words = after.split(' ');
  // Vancouver's "Wolf LA", with no stops.
  if (words.length > 1 && RegExp(r'^\p{Lu}{1,3}$', unicode: true).hasMatch(words.last) && after == person) {
    words = words.sublist(0, words.length - 1);
    return _isName(words.join(' ')) ? words.join(' ') : null;
  }
  if (!_isName(after)) return null;
  var at = words.length - 1;
  while (at > 0 && _particles.contains(words[at - 1].toLowerCase()) && words[at - 1] != 'Al') {
    at--;
  }
  return words.sublist(at).join(' ');
}

/// The most words of a title that are said.
const _titleWords = 12;

/// What the title that [rest] opens with is for short: as far as its colon,
/// when it is long. Null when it is long all the same, or none.
String? _shortTitle(String rest) {
  var t = rest.trim();
  final quoted = RegExp(r'^[“"](.+?)[,.]?[”"]').firstMatch(t);
  if (quoted != null) {
    t = quoted[1]!;
  } else {
    final end = RegExp(r'(?<!\b(?:vs|St|Dr|Mr|Mrs|No|U\.S|e\.g|i\.e))[.?!](?=\s|$)').firstMatch(t);
    if (end != null) t = t.substring(0, end.start + (t[end.start] == '?' ? 1 : 0));
  }
  t = t.replaceAll(RegExp(r'[“”"]'), '').replaceFirst(RegExp(r'[,\s]+(?:19|20)\d\d$'), '').trim();
  int words(String s) => RegExp(r'[\p{L}\p{N}][\p{L}\p{N}’\x27\-–.]*', unicode: true).allMatches(s).length;
  if (words(t) > 8) {
    final cut = RegExp(r':\s|\?\s|\s[–—]\s').firstMatch(t);
    if (cut != null) t = t.substring(0, cut.start + (t[cut.start] == '?' ? 1 : 0)).trim();
  }
  final n = words(t);
  if (n == 0 || n > _titleWords || !RegExp(r'^[\p{Lu}\p{N}“‘]|^[a-z]+\p{Lu}', unicode: true).hasMatch(t)) return null;
  if (RegExp(r'^(?:In|Proceedings|Proc|arXiv|Journal|https?)\b', caseSensitive: true).hasMatch(t) && n < 4) return null;
  return t;
}
