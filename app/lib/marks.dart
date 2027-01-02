import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'safe_file.dart';
import 'word_range.dart';

/// A quote kept to read again or share; a bookmark, a place to come back to;
/// or words only highlighted where they stand, which are no quote: not among
/// the quotes, their topics or their files, nor sent to Instapaper. New ones
/// go at the end: an older version takes a kind it does not know for a quote.
enum MarkKind {
  quote('Quote'),
  bookmark('Bookmark'),
  highlight('Highlight');

  const MarkKind(this.label);
  final String label;

  /// "quotes": several of them, in a sentence.
  String get many => '${name}s';
}

/// The colour a quote is washed (or underlined) in on the page: the book's
/// own accent, or one of five highlighter colours. New ones go at the end:
/// a quote keeps its colour by name.
enum MarkColour {
  accent('Accent'),
  yellow('Yellow'),
  green('Green'),
  blue('Blue'),
  red('Red'),
  violet('Violet');

  const MarkColour(this.label);
  final String label;

  static MarkColour byName(Object? name) => values.where((c) => c.name == name).firstOrNull ?? accent;
}

/// Something saved from a book: where it is (the same address as a reading
/// place), and a copy of its words, so it still shows if the book is removed
/// and can be found again if the book's text is re-parsed.
class Mark {
  const Mark({
    required this.id,
    required this.bookId,
    required this.bookTitle,
    required this.kind,
    required this.at,
    required this.text,
    required this.created,
    this.span = 1,
    this.from,
    this.chapter,
    this.note,
    this.colour = MarkColour.accent,
    this.underline = false,
    this.edited,
    this.left,
  });

  final String id;
  final String bookId;
  final String bookTitle;
  final MarkKind kind;

  /// The first sentence.
  final ReadingCursor at;

  /// How many sentences, from [at].
  final int span;

  /// Of a quote of a few words, the letter of the first sentence they begin
  /// at. Its [text] is what says it holds only those (see [rangeOfMark]);
  /// this, which of them, where the sentence has the same words twice.
  final int? from;
  final String text;
  final String? chapter;
  final String? note;

  /// When it was saved, in UTC (as [edited] and [left] are): another phone,
  /// in another time zone, reads the same moment (sync compares them).
  final DateTime created;

  /// A quote's wash on the page.
  final MarkColour colour;

  /// A quote underlined in its colour, instead of washed in it: it stays
  /// plain to see under the voice's own wash on the sentence being read.
  final bool underline;

  /// When its note or colour last changed (null: never since it was saved).
  final DateTime? edited;

  /// When its book was taken out of the library from an open shelf. Kept
  /// so that it is known not to have been a secret book's: those left their
  /// marks behind before 1.4, and a mark of a book no longer here that does
  /// not say this is not shown with a secret shelf shut
  /// (LibraryStore.marksShown).
  final DateTime? left;

  /// Whether it is its words, lit on the page: a quote or a highlight.
  bool get ofWords => kind != MarkKind.bookmark;

  /// When it last changed: what wins when two copies of it meet (sync).
  DateTime get changed => edited ?? created;

  Mark _with({
    MarkKind? kind,
    String? bookId,
    String? bookTitle,
    ReadingCursor? at,
    int? span,
    String? chapter,
    String? note,
    bool clearNote = false,
    MarkColour? colour,
    bool? underline,
    DateTime? edited,
    DateTime? left,
  }) =>
      Mark(
        id: id,
        bookId: bookId ?? this.bookId,
        bookTitle: bookTitle ?? this.bookTitle,
        kind: kind ?? this.kind,
        at: at ?? this.at,
        text: text,
        created: created,
        span: span ?? this.span,
        from: from,
        chapter: chapter ?? this.chapter,
        note: clearNote ? null : (note ?? this.note),
        colour: colour ?? this.colour,
        underline: underline ?? this.underline,
        edited: edited ?? this.edited,
        left: left ?? this.left,
      );

  /// The same mark with [note] (null or empty: none).
  Mark withNote(String? note) => note == null || note.trim().isEmpty
      ? _with(clearNote: true, edited: DateTime.now().toUtc())
      : _with(note: note.trim(), edited: DateTime.now().toUtc());

  /// The same words, highlighted until now, as a quote.
  Mark asQuote() => _with(kind: MarkKind.quote, edited: DateTime.now().toUtc());

  /// The same quote washed in [colour].
  Mark withColour(MarkColour colour) => _with(colour: colour, edited: DateTime.now().toUtc());

  /// The same quote underlined ([on]) or washed.
  Mark withUnderline(bool on) => _with(underline: on, edited: DateTime.now().toUtc());

  /// The same mark at [place], over [span] sentences and in the chapter
  /// named [chapter] when given.
  Mark movedTo(ReadingCursor place, {int? span, String? chapter}) => _with(at: place, span: span, chapter: chapter);

  /// The same mark in book [id], called [title] (a copy its own was merged
  /// into).
  Mark inBook(String id, String title) => _with(bookId: id, bookTitle: title);

  /// [before], as this one was, with what its reader has changed in it since.
  Mark backAs(Mark before) => before._with(
        kind: kind,
        note: note,
        clearNote: note == null,
        colour: colour,
        underline: underline,
        edited: edited,
      );

  /// The same mark, its book taken out of the library from an open shelf.
  Mark leftAt(DateTime when) => _with(left: when);

  Map<String, Object?> toJson() => {
        'id': id,
        'book': bookId,
        'bookTitle': bookTitle,
        'kind': kind.name,
        'at': at.toJson(),
        if (span != 1) 'span': span,
        if (from != null) 'from': from,
        'text': text,
        if (chapter != null) 'chapter': chapter,
        if (note != null) 'note': note,
        // Left out for the accent, as every mark before colours was.
        if (colour != MarkColour.accent) 'colour': colour.name,
        if (underline) 'underline': true,
        // With a Z: written without one, another phone read the time as
        // its own clock's.
        'created': created.toUtc().toIso8601String(),
        if (edited != null) 'edited': edited!.toUtc().toIso8601String(),
        if (left != null) 'left': left!.toUtc().toIso8601String(),
      };

  /// The mark [json] holds, or null when it cannot be read: one with a
  /// field of the wrong kind (a damaged file, another app's) is passed over
  /// alone. It threw before, and the whole list was set aside with it.
  static Mark? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = json['at'];
    if (json['id'] is! String || json['book'] is! String || at is! Map) return null;
    DateTime? time(String? v) => v == null ? null : DateTime.tryParse(v)?.toUtc();
    try {
      return Mark(
        id: json['id'] as String,
        bookId: json['book'] as String,
        bookTitle: json['bookTitle'] as String? ?? '',
        kind: MarkKind.values.where((k) => k.name == json['kind']).firstOrNull ?? MarkKind.quote,
        at: ReadingCursor.fromJson(Map<String, Object?>.from(at)),
        span: json['span'] as int? ?? 1,
        from: json['from'] as int?,
        text: json['text'] as String? ?? '',
        chapter: json['chapter'] as String?,
        note: json['note'] as String?,
        colour: MarkColour.byName(json['colour']),
        underline: json['underline'] == true,
        // A time from before they carried a Z is this phone's own clock's.
        created: time(json['created'] as String?) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        edited: time(json['edited'] as String?),
        left: time(json['left'] as String?),
      );
    } on Object {
      return null;
    }
  }
}

/// Everything saved, newest first, in `marks.json` at the library root (so
/// a backup carries it).
class MarkStore {
  MarkStore._();

  static final instance = MarkStore._();

  /// Bumped on every change.
  final changes = ValueNotifier<int>(0);

  File? _file;
  List<Mark> _all = const [];

  /// The marks removed here, by id: their book, and when. Sync tells the
  /// other phones of these, and of no others: a mark only missing here (an
  /// unreadable marks.json, one lost) is not taken for removed, which took
  /// every quote off every phone. Kept half a year, in marks_removed.json.
  Map<String, ({String book, DateTime at})> _removed = {};
  File? _removedFile;

  List<Mark> get all => _all;

  List<Mark> forBook(String bookId) => [for (final m in _all) if (m.bookId == bookId) m];

  /// Book [bookId]'s marks removed here, and when (UTC).
  Map<String, DateTime> removedOf(String bookId) => {
        for (final e in _removed.entries)
          if (e.value.book == bookId) e.key: e.value.at,
      };

  /// Forget everything without writing (between widget tests: a write left
  /// waiting inside one test's fake clock held up every save after it).
  @visibleForTesting
  void reset() {
    _file = null;
    _all = const [];
    _removedFile = null;
    _removed = {};
    changes.value++;
  }

  Future<void> attach(Directory root) async {
    _file = File('${root.path}/marks.json');
    _all = const [];
    try {
      if (await _file!.exists()) {
        final raw = jsonDecode(await _file!.readAsString()) as List;
        // One by one: a mark that cannot be read is passed over, not the
        // rest with it, and a copy of the file is kept beside.
        final read = [for (final m in raw) Mark.fromJson(m)];
        _all = read.whereType<Mark>().toList();
        if (_all.length < read.length) await _keepCopy();
        changes.value++;
      }
    } on Object {
      // A broken file: start empty, but keep it beside as marks.json.broken
      // so the next save does not destroy what may be recovered from it.
      await setAside(_file);
    }
    _removedFile = File('${root.path}/marks_removed.json');
    _removed = {};
    try {
      if (await _removedFile!.exists()) {
        final raw = jsonDecode(await _removedFile!.readAsString());
        for (final e in raw is Map ? raw.entries : const <MapEntry<Object?, Object?>>[]) {
          final r = e.value;
          if (e.key is! String || r is! Map || r['book'] is! String) continue;
          final at = DateTime.tryParse('${r['at']}')?.toUtc();
          if (at != null) _removed[e.key as String] = (book: r['book'] as String, at: at);
        }
      }
    } on Object {
      // Unreadable: no removal is told, and none is taken for one.
    }
  }

  /// marks.json as it was read, beside it as marks.json.broken: what could
  /// not be read may still be recovered from it.
  Future<void> _keepCopy() async {
    try {
      await _file!.copy('${_file!.path}.broken');
    } on Object {
      // Nothing more to keep.
    }
  }

  Future<Mark> add({
    required String bookId,
    required String bookTitle,
    required MarkKind kind,
    required ReadingCursor at,
    required String text,
    int span = 1,
    int? from,
    String? chapter,
    String? note,
    MarkColour colour = MarkColour.accent,
    bool underline = false,
  }) async {
    final now = DateTime.now();
    final mark = Mark(
      id: '${now.microsecondsSinceEpoch.toRadixString(36)}${math.Random().nextInt(1 << 20).toRadixString(36)}',
      bookId: bookId,
      bookTitle: bookTitle,
      kind: kind,
      at: at,
      text: text,
      span: span,
      from: from,
      chapter: chapter,
      note: note == null || note.trim().isEmpty ? null : note.trim(),
      colour: colour,
      underline: underline,
      created: now.toUtc(),
    );
    _all = [mark, ..._all];
    await _save();
    return mark;
  }

  /// [marks], made elsewhere (another reading app's highlights and
  /// bookmarks, imported), added together, newest first. One write.
  Future<void> addAll(List<Mark> marks) async {
    if (marks.isEmpty) return;
    _all = [..._all, ...marks]..sort((a, b) => b.created.compareTo(a.created));
    await _save();
  }

  /// Replace the mark with [mark]'s id (a note added or changed).
  Future<void> update(Mark mark) async {
    _all = [for (final m in _all) m.id == mark.id ? mark : m];
    await _save();
  }

  Future<void> remove(String id) async {
    final gone = [for (final m in _all) if (m.id == id) m];
    _all = [for (final m in _all) if (m.id != id) m];
    _noteRemoved(gone);
    await _save();
  }

  /// Put back a mark just removed (Undo).
  Future<void> restore(Mark mark) async {
    _all = [mark, ..._all]..sort((a, b) => b.created.compareTo(a.created));
    _notRemoved([mark.id]);
    await _save();
  }

  /// Every mark of book [bookId] gone, in one write: a book on a secret
  /// shelf leaves none behind it when it is removed (LibraryStore.remove).
  /// Not noted as removed: the book is gone, and so not synced.
  Future<void> removeBook(String bookId) async {
    if (!_all.any((m) => m.bookId == bookId)) return;
    _all = [for (final m in _all) if (m.bookId != bookId) m];
    await _save();
  }

  /// Book [bookId] was taken out of the library from an open shelf: its
  /// marks stay, and say so (see [Mark.left]).
  Future<void> leaveBook(String bookId) async {
    if (!_all.any((m) => m.bookId == bookId && m.left == null)) return;
    final now = DateTime.now().toUtc();
    _all = [for (final m in _all) m.bookId == bookId && m.left == null ? m.leftAt(now) : m];
    await _save();
  }

  /// The marks with [ids] gone, in one write (Saved's clearing of those
  /// whose books are gone).
  Future<void> removeAll(Set<String> ids) async {
    if (ids.isEmpty) return;
    final gone = [for (final m in _all) if (ids.contains(m.id)) m];
    _all = [for (final m in _all) if (!ids.contains(m.id)) m];
    _noteRemoved(gone);
    await _save();
  }

  /// Put back [marks] just removed together (Undo).
  Future<void> restoreAll(List<Mark> marks) async {
    final have = {for (final m in _all) m.id};
    _all = [..._all, for (final m in marks) if (!have.contains(m.id)) m]..sort((a, b) => b.created.compareTo(a.created));
    _notRemoved([for (final m in marks) m.id]);
    await _save();
  }

  /// Book [bookId]'s marks are [marks] now (synced from another phone):
  /// those not among them go, the rest are added or replaced. One write.
  /// The removals came from elsewhere, and are not noted as made here.
  Future<void> replaceBook(String bookId, List<Mark> marks) async {
    final keep = [for (final m in _all) if (m.bookId != bookId) m];
    final theirs = [...marks.where((m) => m.bookId == bookId)];
    _all = [...keep, ...theirs]..sort((a, b) => b.created.compareTo(a.created));
    _notRemoved([for (final m in theirs) m.id]);
    await _save();
  }

  /// Web novel [bookId]'s downloads were filed again (its list changed on
  /// the site): each mark goes to where its chapter is now, [to].
  Future<void> moveChapters(String bookId, int Function(int chapter) to) async {
    var moved = false;
    final next = <Mark>[];
    for (final m in _all) {
      final c = m.bookId == bookId ? to(m.at.sectionIndex) : m.at.sectionIndex;
      moved |= c != m.at.sectionIndex;
      next.add(c == m.at.sectionIndex ? m : m.movedTo(m.at.copyWith(sectionIndex: c)));
    }
    if (!moved) return;
    _all = next;
    await _save();
  }

  /// Book [bookId] was cut into chapters again (LibraryStore.setTextChapters):
  /// each mark goes from where it was in [before] to where its words are in
  /// [after], found as a saved place is (see relocateCursor), and is named
  /// by its chapter there. One write.
  Future<void> refile(String bookId, ReadingLayout before, ReadingLayout after) async {
    if (before.isEmpty || after.isEmpty || !_all.any((m) => m.bookId == bookId)) return;
    var moved = false;
    final next = <Mark>[];
    for (final m in _all) {
      if (m.bookId != bookId) {
        next.add(m);
        continue;
      }
      final from = cursorOf(before.units[unitOfMark(before, m)]);
      final u = relocateCursor(before.units, from, after, pages: before.unitPage).clamp(0, after.units.length - 1);
      final at = cursorOf(after.units[u]);
      final chapter = m.chapter == null ? null : after.chapterTitle(after.chapterOfUnit(u));
      final same = at.sectionIndex == m.at.sectionIndex &&
          at.blockIndex == m.at.blockIndex &&
          at.sentenceIndex == m.at.sentenceIndex &&
          chapter == m.chapter;
      moved |= !same;
      next.add(same ? m : m.movedTo(at, chapter: chapter));
    }
    if (!moved) return;
    _all = next;
    await _save();
  }

  /// Book [bookId] was read again as it opened (by a newer reader of PDFs,
  /// say): each of its marks goes to where its words are in [layout],
  /// however its sentences are cut now. One whose words are gone stays
  /// where it was. One write. How many moved, and how many were not found.
  Future<({int moved, int lost})> settle(String bookId, ReadingLayout layout) async {
    if (layout.isEmpty) return (moved: 0, lost: 0);
    var moved = 0, lost = 0;
    final next = <Mark>[];
    for (final m in _all) {
      final found = m.bookId != bookId
          ? null
          : wordsOfMark(layout, m, unitAtCursor(layout.units, m.at), within: layout.units.length);
      if (found == null) {
        if (m.bookId == bookId) lost++;
        next.add(m);
        continue;
      }
      final at = cursorOf(layout.units[found.unit]);
      final chapter = m.chapter == null ? null : layout.chapterTitle(layout.chapterOfUnit(found.unit));
      final same = at.sectionIndex == m.at.sectionIndex &&
          at.blockIndex == m.at.blockIndex &&
          at.sentenceIndex == m.at.sentenceIndex &&
          found.span == m.span &&
          chapter == m.chapter;
      if (!same) moved++;
      next.add(same ? m : m.movedTo(at, span: found.span, chapter: chapter));
    }
    if (moved > 0) {
      _all = next;
      await _save();
    }
    return (moved: moved, lost: lost);
  }

  /// What was saved from copy [from] is in the copy it was merged into, [to],
  /// called [title] (merge_copies.dart): each where its words are in [layout],
  /// looked for from sentence [near] of it. One that says what one there says,
  /// with no note of its own, goes ([same]); one whose words are not there
  /// stays by itself, as those of a book that has left do ([left]). One write.
  Future<({Set<String> moved, Set<String> same, Set<String> left})> mergeBook(
      String from, String to, String title, ReadingLayout layout, int Function(Mark mark) near) async {
    final moved = <String>{}, same = <String>{}, left = <String>{};
    final now = DateTime.now().toUtc();
    final there = {
      for (final m in _all)
        if (m.bookId == to) (m.kind, _plain(m.text)),
    };
    final next = <Mark>[];
    for (final m in _all) {
      if (m.bookId != from) {
        next.add(m);
        continue;
      }
      final found = wordsOfMark(layout, m, near(m), within: layout.units.length);
      if (found == null) {
        left.add(m.id);
        next.add(m.leftAt(now));
      } else if (m.note == null && there.contains((m.kind, _plain(m.text)))) {
        same.add(m.id);
      } else {
        moved.add(m.id);
        next.add(m.inBook(to, title).movedTo(
              cursorOf(layout.units[found.unit]),
              span: found.span,
              chapter: m.chapter == null ? null : layout.chapterTitle(layout.chapterOfUnit(found.unit)),
            ));
      }
    }
    if (moved.isNotEmpty || same.isNotEmpty || left.isNotEmpty) {
      _all = next;
      await _save();
    }
    return (moved: moved, same: same, left: left);
  }

  /// The merge undone: [before] is what was saved from the copy as it was
  /// then, each back in it with what was changed in it since. One its reader
  /// has removed since stays removed; [same] are those [mergeBook] let go.
  Future<void> partBook(List<Mark> before, Set<String> same) async {
    if (before.isEmpty) return;
    final was = {for (final m in before) m.id: m};
    final here = {for (final m in _all) m.id};
    _all = [
      for (final m in _all)
        if (was[m.id] case final old?) m.backAs(old) else m,
      for (final m in before)
        if (same.contains(m.id) && !here.contains(m.id)) m,
    ]..sort((a, b) => b.created.compareTo(a.created));
    await _save();
  }

  /// Book [from]'s marks are book [to]'s now (a web novel moved to another
  /// source), each at its chapter there, [chapter]. One write.
  Future<void> moveBook(String from, String to, int Function(int chapter) chapter) =>
      rebook(from, to, (at) => at.copyWith(sectionIndex: chapter(at.sectionIndex)));

  /// Book [from]'s marks are book [to]'s now, each at [place] of where it
  /// was (a web novel moved to another source; a book's file replaced by
  /// another edition). One write.
  Future<void> rebook(String from, String to, ReadingCursor Function(ReadingCursor at) place) async {
    if (!_all.any((m) => m.bookId == from)) return;
    _all = [
      for (final m in _all)
        if (m.bookId != from)
          m
        else
          Mark(
            id: m.id,
            bookId: to,
            bookTitle: m.bookTitle,
            kind: m.kind,
            at: place(m.at),
            text: m.text,
            created: m.created,
            span: m.span,
            from: m.from,
            chapter: m.chapter,
            note: m.note,
            colour: m.colour,
            underline: m.underline,
            edited: m.edited,
            left: m.left,
          ),
    ];
    await _save();
  }

  /// [gone], removed here now (see [_removed]).
  void _noteRemoved(List<Mark> gone) {
    if (gone.isEmpty) return;
    final now = DateTime.now().toUtc();
    _removed = {
      // Half a year on, a removal is let go, as sync lets go of its own.
      for (final e in _removed.entries)
        if (now.difference(e.value.at).inDays < 183) e.key: e.value,
      for (final m in gone) m.id: (book: m.bookId, at: now),
    };
    unawaited(_saveRemoved());
  }

  /// [ids] here again (Undo, or back from another phone): not removed.
  void _notRemoved(List<String> ids) {
    if (!ids.any(_removed.containsKey)) return;
    _removed = {..._removed}..removeWhere((id, _) => ids.contains(id));
    unawaited(_saveRemoved());
  }

  Future<void> _saveRemoved() async {
    if (RestoreGate.shut) return;
    try {
      await writeSafely(_removedFile, jsonEncode({
        for (final e in _removed.entries) e.key: {'book': e.value.book, 'at': e.value.at.toIso8601String()},
      }));
    } on Object {
      // Kept in memory until the next removal.
    }
  }

  Future<void> _save() async {
    changes.value++;
    // Kept in memory while a restore is under way (see RestoreGate).
    if (RestoreGate.shut) return;
    try {
      await writeSafely(_file, jsonEncode([for (final m in _all) m.toJson()]));
    } on Object {
      // Kept in memory until the next change.
    }
  }
}

/// The sentence [c] points at in [units] (a layout's, in reading order), as
/// a saved place is found: the sentence itself, or the first after its
/// paragraph when that is gone. Searched by halves: a book's quotes are all
/// looked for each time one changes, and a long book has 30,000 sentences.
int unitAtCursor(List<Speakable> units, ReadingCursor c) {
  if (units.isEmpty) return 0;
  var lo = 0, hi = units.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    final u = units[mid];
    if (u.sectionIndex < c.sectionIndex || (u.sectionIndex == c.sectionIndex && u.blockIndex < c.blockIndex)) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  var i = lo;
  while (i < units.length && units[i].sectionIndex == c.sectionIndex && units[i].blockIndex == c.blockIndex) {
    if (units[i].sentenceIndex == c.sentenceIndex) return i;
    i++;
  }
  return i < units.length ? i : units.length - 1;
}

/// Where mark [m] is in [layout]: its address when that still holds its
/// words, otherwise the nearest sentence that does (a book re-parsed since).
int unitOfMark(ReadingLayout layout, Mark m) {
  if (layout.isEmpty) return 0;
  // What unitForCursor finds for a saved place, without its walk through
  // the whole book: every sentence of a layout is in one of its chapters.
  final u = unitAtCursor(layout.units, m.at);
  final want = m.text.split(RegExp(r'\s+')).take(6).join(' ');
  bool holds(int i) => i >= 0 && i < layout.units.length && layout.units[i].text.startsWith(want);
  if (want.isEmpty || holds(u)) return u;
  // A few words from the middle of it.
  if (m.from != null && _joined(layout, u, m.span).contains(want)) return u;
  for (var d = 1; d < 400; d++) {
    if (holds(u - d)) return u - d;
    if (holds(u + d)) return u + d;
  }
  return wordsOfMark(layout, m, u)?.unit ?? u;
}

/// [span] sentences of [layout] from [first], a space apart as a quote of
/// them is kept.
String _joined(ReadingLayout layout, int first, int span) =>
    [for (var u = first; u < first + span && u < layout.units.length; u++) layout.units[u].text].join(' ');

/// The words quote [m] holds in [layout]: its sentences, or only the few of
/// them it was made of, here or in another app. Its sentences too when its
/// words are not in them as they are written.
WordRange rangeOfMark(ReadingLayout layout, Mark m) {
  final first = unitOfMark(layout, m);
  final int span = math.max(m.span, 1);
  final last = math.min(first + span, layout.units.length) - 1;
  final whole = wholeSentences(layout, first, last);
  final said = m.text.trim(), all = _joined(layout, first, last - first + 1);
  if (said.isEmpty || said.length >= all.length) return whole;
  // Where they are there twice, the nearest to where they began.
  final near = m.from ?? 0;
  var at = -1;
  for (var i = all.indexOf(said); i >= 0; i = all.indexOf(said, i + 1)) {
    if (at < 0 || (i - near).abs() < (at - near).abs()) at = i;
  }
  if (at < 0) return whole;
  (int, int) place(int offset, {bool end = false}) {
    int left = offset;
    for (var u = first; u < last; u++) {
      final n = layout.units[u].text.length;
      if (end ? left <= n : left < n) return (u, left);
      left = left > n ? left - n - 1 : 0;
    }
    return (last, left);
  }

  final (a, start) = place(at);
  final (b, end) = place(at + said.length, end: true);
  return (first: a, start: start, last: b, end: end);
}

final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// [text]'s words, lowercase, one space apart: what it says, whatever
/// quotes and spacing another reading gave it.
String _plain(String text) => text.toLowerCase().replaceAll(_notWord, ' ').trim();

/// The sentence of [layout] that [m]'s words begin in, and how many they go
/// on over, looked for from sentence [near] outwards and no further than
/// [within] from it; null when they are not there. A text read again may
/// have its sentences cut elsewhere: words that were a sentence of their
/// own may begin in the middle of one now, or at its end.
({int unit, int span})? wordsOfMark(ReadingLayout layout, Mark m, int near, {int within = 400}) {
  final units = layout.units;
  final said = _plain(m.text);
  if (said.isEmpty || units.isEmpty) return null;
  final words = said.split(' ');
  final opening = ' ${words.take(6).join(' ')} ';
  bool begins(int i) {
    if (i < 0 || i >= units.length) return false;
    final own = _plain(units[i].text);
    if (own.isEmpty) return false;
    // A word or two are in many a sentence that is not theirs: the nearest,
    // for a quote that was no more than those.
    if (words.length < 4) return m.from == null ? own == said : ' $own '.contains(' $said ');
    if (' $own '.contains(opening)) return true;
    if (i + 1 >= units.length) return false;
    final at = ' $own ${_plain(units[i + 1].text)} '.indexOf(opening);
    return at >= 0 && at < own.length;
  }

  int? first;
  for (var d = 0; d <= within && first == null; d++) {
    if (near - d < 0 && near + d >= units.length) break;
    first = begins(near - d)
        ? near - d
        : begins(near + d)
            ? near + d
            : null;
  }
  if (first == null) return null;
  var joined = '';
  for (var n = 1; n <= m.span + 6 && first + n <= units.length; n++) {
    joined = '$joined ${_plain(units[first + n - 1].text)}'.trimRight();
    if ('$joined '.contains(' $said ')) return (unit: first, span: n);
  }
  // Not to their end as they were: as many sentences as before.
  return (unit: first, span: m.span);
}
