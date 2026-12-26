import 'reading_list.dart';

// What to read next from a list, and what a card says of it. Every list is
// different, and what is worth saying of its next piece is too: of a week,
// what was talked about; of a unit, what it is for; of a map of works, what a
// work has done since. Which it is, is told by how its sections are named.

/// How a list is laid out.
enum ListShape { weeks, units, themes, plain }

/// A piece where it stands: the [number]th of the [count] of its section.
typedef NextPiece = ({ReadingSection section, ReadingPiece piece, int number, int count});

final _weekOf = RegExp(r'\bweek of (.+)$', caseSensitive: false);
final _numbered = RegExp(r'^(\p{L}+) (\d{1,3})\b\s*[:.–—-]?\s*(.*)$', unicode: true);
final _named = RegExp(r'^(\p{L}+):', unicode: true);

ListShape shapeOf(ReadingList list) {
  final names = [for (final s in list.sections) if (s.id.isNotEmpty && s.title.isNotEmpty) s.title];
  if (names.any(_weekOf.hasMatch)) return ListShape.weeks;
  final numbered = names.where(_numbered.hasMatch).length;
  if (numbered > 0 && numbered * 2 >= names.length) return ListShape.units;
  return names.length > 1 ? ListShape.themes : ListShape.plain;
}

/// The pieces of [section] in the order to read them. Of a week that is a
/// short one first, then what others speak for, and what can be left out
/// last; any other has an order of its own.
List<ReadingPiece> inOrder(ListShape shape, ReadingSection section) {
  if (shape != ListShape.weeks) return section.pieces;
  final all = section.pieces.where((p) => !p.optional).toList();
  ReadingPiece? short;
  for (final p in all) {
    if (!p.endorsed && p.minutes != null && p.minutes! < (short?.minutes ?? 1 << 30)) short = p;
  }
  return [
    if (short != null) short,
    ...all.where((p) => p.endorsed),
    ...all.where((p) => !p.endorsed && p != short),
    ...section.pieces.where((p) => p.optional),
  ];
}

bool _must(ReadingPiece p) => p.label?.toLowerCase() == 'must';

/// All there is, from first to last: of a map of works, what must be read
/// before what should, theme by theme.
List<NextPiece> _steps(ReadingList list, ListShape shape) {
  final all = [
    for (final s in list.sections)
      for (final (i, p) in inOrder(shape, s).indexed) (section: s, piece: p, number: i + 1, count: s.pieces.length),
  ];
  return shape == ListShape.themes
      ? [...all.where((s) => _must(s.piece)), ...all.where((s) => !_must(s.piece))]
      : all;
}

/// What is left of the newest week: what comes after the last piece taken
/// from it.
Iterable<NextPiece> _ofNewest(List<NextPiece> steps, bool Function(ReadingPiece) taken, Map<String, String> places) {
  final week = steps.where((s) => s.section.id == steps.first.section.id).toList();
  final last = week.indexWhere((s) => s.piece.id == places[s.section.id]);
  return week.skip(last + 1).where((s) => !taken(s.piece));
}

/// What to read next from [list]; null when all of it has been [taken]. It
/// goes on from the last piece that was, whichever way: what was passed over
/// comes round again after the end. A new week comes before what is left of
/// an older one. [places]: by section, the last piece taken from it, the
/// latest last.
NextPiece? nextOn(ReadingList list, {required bool Function(ReadingPiece) taken, Map<String, String> places = const {}}) {
  final shape = shapeOf(list);
  final steps = _steps(list, shape);
  if (steps.isEmpty) return null;
  if (shape == ListShape.weeks) {
    if (_ofNewest(steps, taken, places).firstOrNull case final next?) return next;
  }
  final last = places.isEmpty ? -1 : steps.indexWhere((s) => s.piece.id == places.values.last);
  return steps.skip(last + 1).followedBy(steps.take(last + 1)).where((s) => !taken(s.piece)).firstOrNull;
}

/// Whether [list] has a week that has not been gone through, but for what
/// can be left out.
bool weekToRead(ReadingList list, {required bool Function(ReadingPiece) taken, Map<String, String> places = const {}}) {
  if (shapeOf(list) != ListShape.weeks) return false;
  final steps = _steps(list, ListShape.weeks);
  return steps.isNotEmpty && _ofNewest(steps, taken, places).any((s) => !s.piece.optional);
}

/// Where [step] is in [list], a line each: which part, and the number.
List<String> placeOf(ReadingList list, NextPiece step) {
  final (:section, piece: _, :number, :count) = step;
  final shape = shapeOf(list);
  final short = section.shortTitle;
  final where = switch (shape) {
    ListShape.weeks => [short ?? _week(section.title)],
    ListShape.units => _unit(list, section),
    ListShape.themes || ListShape.plain => [short ?? section.title],
  };
  return [
    for (final w in where)
      if (w.isNotEmpty) w,
    '${shape == ListShape.themes ? 'Work' : 'Piece'} $number of $count',
  ];
}

/// "Week of 26 Dec", of "Catch-up: week of 26 December 2026".
String _week(String title) {
  final day = _weekOf.firstMatch(title)?[1];
  if (day == null) return title;
  return 'Week of ${day.replaceFirst(RegExp(r',?\s+\d{4}$'), '').replaceFirstMapped(
        RegExp(r'\p{L}{4,}', unicode: true),
        (m) => m[0]!.substring(0, 3),
      )}';
}

/// "Unit 1 of 10:" and "Opening salvos", of "Unit 1: Opening salvos, 2021–2023".
List<String> _unit(ReadingList list, ReadingSection section) {
  final own = _numbered.firstMatch(section.title);
  if (own == null) return [section.shortTitle ?? section.title];
  final last = [
    for (final s in list.sections)
      if (_numbered.firstMatch(s.title) case final m? when m[1] == own[1]) int.parse(m[2]!),
  ].reduce((a, b) => a > b ? a : b);
  final name = section.shortTitle ?? own[3]!.replaceFirst(RegExp(r',\s*\d{4}(\s*[–-]\s*\d{4})?$'), '');
  return ['${own[1]} ${own[2]} of $last${name.isEmpty ? '' : ':'}', name];
}

/// What is known of [piece] on one line, the fullest first and then with less
/// and less, for the room there is. What is not known is not spoken of.
List<String> factsOf(ListShape shape, ReadingPiece piece) {
  final venue = piece.venue?.split(RegExp(r' \(|, ')).first;
  final names = piece.byline?.split(RegExp(r', (?:and )?| and '));
  final by = names == null || names.length < 3 ? piece.byline : '${names.first} and others';
  // A work is known by who wrote it, an article by where it is.
  final who = shape == ListShape.themes ? by ?? venue : venue ?? by;
  final label = switch (piece.label?.toLowerCase()) {
    null || 'must' || 'should' || 'optional' => null,
    _ => piece.label,
  };
  final kind = piece.kind?.toLowerCase() == label?.toLowerCase() ? null : piece.kind;
  final when = piece.minutes == null ? piece.published?.split(RegExp('[;,(]')).first.trim() : null;
  String line({bool what = true, bool free = true, bool day = true, bool whom = true}) => [
        if (what && label != null) label,
        [if (whom && who != null) who, if (kind == null && day && when != null) when].join(', '),
        if (kind != null) [kind, if (day && when != null) when].join(', '),
        if (piece.minutes case final m?) '$m min',
        if (_must(piece)) 'must-read',
        if (piece.paywalled ?? false) 'paywalled' else if (free && piece.paywalled == false) 'free to read',
        if (piece.optional) 'optional',
      ].where((s) => s.isNotEmpty).join(' · ');
  return {
    line(),
    line(what: false),
    line(what: false, free: false),
    line(what: false, free: false, day: false),
    line(what: false, free: false, day: false, whom: false),
  }.where((s) => s.isNotEmpty).toList();
}

/// The start of why [step] is on [list], and under it where it fits in:
/// what the week, the unit or the work is about. No [about]: the words are
/// the list's own next ones.
({String why, String? about, String fits}) wordsOf(ReadingList list, NextPiece step) {
  final (:section, :piece, number: _, count: _) = step;
  final shape = shapeOf(list);
  final reasons = piece.reasons;
  final why = reasons.firstOrNull ?? '';
  final more = reasons.skip(1).join(' ');
  if (piece.whyItMatters case final matters?) return (why: why, about: 'Why it matters', fits: matters);
  final note = section.note.replaceAll(RegExp(r'\s+'), ' ');
  if (note.isNotEmpty && (shape == ListShape.weeks || shape == ListShape.units)) {
    // "Unit 3: Stone", or "Interlude: a wave" between two of them.
    final unit = (_numbered.firstMatch(section.title) ?? _named.firstMatch(section.title))?[1]?.toLowerCase();
    return (
      why: why,
      about: shape != ListShape.weeks
          ? 'The ${unit ?? 'part'}'
          : section.id == list.sections.first.id
              ? 'This week'
              : 'That week',
      fits: _capital(note.replaceFirst(_itsWeek, '')),
    );
  }
  if (more.isNotEmpty) return (why: why, about: null, fits: more);
  // Of a list that says of its works why each matters, one without that has
  // nothing there: the note on its theme is about the others.
  if (note.isEmpty || list.pieces.any((p) => p.whyItMatters != null)) return (why: why, about: null, fits: '');
  return (why: why, about: 'The theme', fits: note);
}

/// "The conversation this week:", which the card says itself.
final _itsWeek = RegExp(r'^[^.:]{0,40}\bthis week:\s+', caseSensitive: false);

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// What adding [piece] puts in the library, when that is not the work itself
/// but something about it.
String? wayInOf(ReadingPiece piece) {
  final way = piece.wayIn;
  return way == null || way.startsWith(RegExp(r'the (article|entry|essay|paper|text)\b', caseSensitive: false)) ? null : way;
}

/// [title] without what follows its name (a subtitle, a year, a second work),
/// for where all of it has no room.
String shortTitleOf(String title) =>
    RegExp(r'^.{8,}?(?=: | \(|; )').stringMatch(title) ?? title;
