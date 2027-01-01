import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:tomevoice_document/tomevoice_document.dart' show Book, ReadingCursor, ReadingLayout, SourceKind;

import 'ai/memory/memory_db.dart';
import 'ai/memory/memory_service.dart';
import 'book_replace.dart' show followPlace;
import 'journal.dart';
import 'library_store.dart';
import 'listening_session.dart' show BackgroundReading;
import 'marks.dart';
import 'organise.dart' show tagKey;
import 'prefs.dart';
import 'reading_rules.dart';
import 'same_work.dart' show sameDoi;
import 'work_log.dart';

// Two copies of one piece made one: the paper's page saved for its abstract,
// and then its PDF. One text stays, and what its reader gave the other (tags,
// quotes, notes, journal, its place when it is as long) goes to it. The other
// is kept aside for a month, and Undo has both as they were.
//
// By itself only when it is certain ([certainly]): both give the same DOI, and
// one is a short text nearly all of whose words are in the other, many times
// as long. Everything else that looks alike (duplicates.dart) is offered.

/// The longest an abstract's page is taken to be, and how many times as long
/// the whole of its paper is at least.
const _abstractWords = 1200;
const _timesAsLong = 4;

/// How much of an abstract must be in the paper. Not all: a PDF's words may be
/// cut or joined here and there, and its page has a line or two of its own.
const _shared = 0.8;

/// Words in a run, as the runs of two texts are compared; and the fewest runs
/// that say anything.
const _run = 5, _fewestRuns = 40;

/// Whether [e] can be merged with another: something with a text of its own
/// here. Not what is on a secret shelf, whose things are never shown with
/// others'.
bool canMerge(LibraryStore store, LibraryEntry e) =>
    !e.isWeb &&
    !e.isAudiobook &&
    e.source != SourceKind.comic &&
    e.video == null &&
    !e.scan &&
    e.wordCount > 0 &&
    !store.isSecret(e.id);

/// The one of [copies] to keep: the longest; of those about as long, the one
/// its reader has been in furthest.
LibraryEntry fullest(List<LibraryEntry> copies) {
  final most = copies.fold(0, (n, e) => e.wordCount > n ? e.wordCount : n);
  final long = [for (final e in copies) if (e.wordCount * 10 >= most * 9) e];
  return long.reduce((a, b) => b.progress > a.progress || (b.progress == a.progress && b.wordCount > a.wordCount) ? b : a);
}

/// How much of [part] is in [whole], from 0 to 1: of its runs of five words,
/// those that are there too. 0 for one too short to say.
double shareIn(Iterable<String> part, Iterable<String> whole) {
  final runs = _runsOf(part);
  if (runs.length < _fewestRuns) return 0;
  final there = _runsOf(whole).toSet();
  return runs.where(there.contains).length / runs.length;
}

final _notWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

List<String> _runsOf(Iterable<String> texts) {
  final words = [
    for (final t in texts)
      for (final w in t.toLowerCase().split(_notWord))
        if (w.isNotEmpty) w,
  ];
  return [for (var i = 0; i + _run <= words.length; i++) words.sublist(i, i + _run).join(' ')];
}

// Top-level, so that what is handed to the isolate is only the two paths.
Future<double> _shareOf(String part, String whole) => Isolate.run(() {
      List<String> texts(String path) {
        final raw = jsonDecode(File(path).readAsStringSync()) as Map;
        final book = Book.fromJson(Map<String, Object?>.from(raw['book'] as Map));
        return [
          for (final s in book.sections)
            for (final b in s.blocks) b.text,
        ];
      }

      return shareIn(texts(part), texts(whole));
    });

/// Whether [a] and [b] are, for certain, a paper and its abstract alone: then
/// they are merged without asking. Anything short of that is only offered:
/// two whole texts (a preprint and what was printed may differ), a quote or a
/// note in the abstract whose words are not in the paper, one that is being
/// read aloud.
Future<bool> certainly(LibraryStore store, LibraryEntry a, LibraryEntry b) async {
  final (short, long) = a.wordCount <= b.wordCount ? (a, b) : (b, a);
  if (a.id == b.id || !canMerge(store, a) || !canMerge(store, b) || a.apart.contains(b.id) || b.apart.contains(a.id)) return false;
  if (sameDoi(a, b) != true) return false;
  final live = BackgroundReading.current.value?.bookId;
  var share = 0.0;
  String? why;
  if (live == a.id || live == b.id) {
    why = 'being read';
  } else if (short.wordCount > _abstractWords || long.wordCount < short.wordCount * _timesAsLong) {
    why = 'both whole';
  } else {
    try {
      share = await _shareOf('${store.bookDir(short.id)}/parsed.json', '${store.bookDir(long.id)}/parsed.json');
      if (share < _shared) {
        why = 'not all there';
      } else if (MarkStore.instance.forBook(short.id).isNotEmpty &&
          notIn(short, await store.loadLayout(long.id)).isNotEmpty) {
        why = 'a quote not there';
      }
    } on Object {
      why = 'could not be compared';
    }
  }
  if (why == null) return true;
  WorkLog.instance.note('copies', {
    'of': WorkLog.book(long.id),
    'copy': WorkLog.book(short.id),
    'words': '${short.wordCount} and ${long.wordCount}',
    'share': share.toStringAsFixed(2),
    'only offered': why,
  });
  return false;
}

/// What was saved from [other] whose words are not in [into].
List<Mark> notIn(LibraryEntry other, ReadingLayout into) => [
      for (final m in MarkStore.instance.forBook(other.id))
        if (wordsOfMark(into, m, 0, within: into.units.length) == null) m,
    ];

/// A merge as it was made, for Undo: the two as they were, and what was saved
/// and written in the one that went.
class MergedCopy {
  const MergedCopy({
    required this.keep,
    required this.other,
    required this.marks,
    required this.journal,
    required this.at,
    this.same = const {},
    this.placed,
    this.settings = const {},
    this.rules = false,
    this.itself = false,
  });

  final LibraryEntry keep;
  final LibraryEntry other;
  final List<Mark> marks;
  final List<JournalEntry> journal;
  final DateTime at;

  /// Those of [marks] let go, as [keep] had the same.
  final Set<String> same;

  /// Where [keep] was put, when the other's place went to it.
  final ReadingCursor? placed;

  /// Which of the other's settings (its voice, its speed) [keep] was given, and
  /// whether its rules.
  final Set<String> settings;
  final bool rules;

  /// Made without its reader having asked.
  final bool itself;

  MergedCopy letGo(Set<String> same) => MergedCopy(
      keep: keep, other: other, marks: marks, journal: journal, at: at, same: same, placed: placed, settings: settings, rules: rules, itself: itself);

  Map<String, Object?> toJson() => {
        'at': at.toUtc().toIso8601String(),
        'keep': keep.toJson(),
        'other': other.toJson(),
        'marks': [for (final m in marks) m.toJson()],
        'journal': [for (final e in journal) e.toJson()],
        if (same.isNotEmpty) 'same': [...same],
        if (placed != null) 'placed': placed!.toJson(),
        if (settings.isNotEmpty) 'settings': [...settings],
        if (rules) 'rules': true,
        if (itself) 'itself': true,
      };

  static MergedCopy? fromJson(Map<String, Object?>? json) {
    if (json == null) return null;
    try {
      Map<String, Object?> map(Object? o) => Map<String, Object?>.from(o as Map);
      return MergedCopy(
        at: DateTime.parse(json['at'] as String),
        keep: LibraryEntry.fromJson(map(json['keep'])),
        other: LibraryEntry.fromJson(map(json['other'])),
        marks: [for (final m in json['marks'] as List) Mark.fromJson(m)].nonNulls.toList(),
        journal: [for (final e in json['journal'] as List) JournalEntry.fromJson(e)].nonNulls.toList(),
        same: {for (final s in json['same'] as List? ?? const []) '$s'},
        placed: json['placed'] is Map ? ReadingCursor.fromJson(map(json['placed'])) : null,
        settings: {for (final s in json['settings'] as List? ?? const []) '$s'},
        rules: json['rules'] == true,
        itself: json['itself'] == true,
      );
    } on Object {
      return null;
    }
  }
}

/// The last copy merged into [e] that can still be had back; null for none.
MergedCopy? lastMerged(LibraryStore store, LibraryEntry e) {
  for (final id in e.also.reversed) {
    if (MergedCopy.fromJson(store.mergedNote(id)) case final m? when m.keep.id == e.id) return m;
  }
  return null;
}

/// [other] merged into [keep]: see the top of this file. [keep] as it is now;
/// [itself] when nobody asked for it.
Future<LibraryEntry> mergeCopies(LibraryStore store, {required String keep, required String other, bool itself = false}) async {
  await store.attached;
  // Its voice stops before its text goes.
  if (BackgroundReading.current.value case final reading? when reading.bookId == other) await reading.stop();
  final into = await store.loadLayout(keep), from = await store.loadLayout(other);
  final place = await store.cursorFor(other);
  final here = await store.list(all: true);
  final a = here.firstWhere((e) => e.id == keep), b = here.firstWhere((e) => e.id == other);
  if (MemoryDb.existsIn(store.bookDir(other))) await MemoryService.instance.letGo(other);

  // How far its reader was in a text about as long is how far they are in
  // this one. Having read an abstract is not having read the paper.
  final further = b.progress > a.progress && b.wordCount * 10 >= a.wordCount * 6;
  final placed = further ? followPlace(from, into, place) : null;
  final prefs = ListeningPrefs.loaded;
  final settings = prefs == null ? const <String>{} : _lend(prefs, other, keep);
  if (settings.isNotEmpty) prefs!.save();
  final rules = await ReadingRules.instance.lendBook(other, keep);
  final marks = MarkStore.instance.forBook(other);
  final journal = JournalStore.instance.forBook(other);
  final record = MergedCopy(
    keep: a,
    other: b,
    marks: marks,
    journal: journal,
    at: DateTime.now(),
    placed: placed,
    settings: settings,
    rules: rules,
    itself: itself,
  );
  final address = addressOf(from.book);
  final now = await store.takeIn(keep, other, note: record.toJson(), join: (a, b) => _joined(a, b, placed, address));
  final units = from.units.length;
  final went = await MarkStore.instance.mergeBook(other, keep, now.title, into,
      (m) => units == 0 ? 0 : unitOfMark(from, m) * into.units.length ~/ units);
  if (went.same.isNotEmpty) await store.noteMerged(other, record.letGo(went.same).toJson());
  await JournalStore.instance.rebook(other, keep, (c) => followPlace(from, into, c),
      chapterOf: (c) => into.isEmpty ? 0 : into.chapterOfUnit(into.unitForCursor(c, saved: true)));
  WorkLog.instance.note('merged', {
    'into': WorkLog.book(keep),
    'copy': WorkLog.book(other),
    'words': '${b.wordCount} into ${a.wordCount}',
    'by': itself ? 'itself' : 'hand',
    'highlights': marks.length,
    'moved': went.moved.length,
    'same': went.same.length,
    'left': went.left.length,
    'journal': journal.length,
  });
  return now;
}

/// The merge [m] undone: both in the library as they were, but for what was
/// done since.
Future<void> undoMerge(LibraryStore store, MergedCopy m) async {
  await store.attached;
  final shut = store.isSecret(m.keep.id);
  final keep = (await store.list(all: true)).where((e) => e.id == m.keep.id).firstOrNull;
  await store.bringBack(
    // Merged into what has been put on a secret shelf since: that is where it
    // comes back to.
    shut && keep?.category != null ? m.other.copyWith(category: keep!.category) : m.other,
    m.keep.id,
    (now) => _parted(now, m),
  );
  await MarkStore.instance.partBook(m.marks, m.same);
  await JournalStore.instance.part(m.journal);
  final prefs = ListeningPrefs.loaded;
  if (prefs != null && m.settings.isNotEmpty) {
    _takeBack(prefs, m.settings, m.other.id, m.keep.id);
    prefs.save();
  }
  if (m.rules) await ReadingRules.instance.dropBook(m.keep.id);
  // Merged without being asked, and not wanted: not asked about again either.
  if (m.itself) await store.keepApart({m.keep.id, m.other.id});
  WorkLog.instance.note('merge undone', {'into': WorkLog.book(m.keep.id), 'copy': WorkLog.book(m.other.id)});
}

LibraryEntry _joined(LibraryEntry keep, LibraryEntry other, ReadingCursor? placed, String? address) {
  final tags = {for (final t in keep.tags) tagKey(t)};
  final now = keep.copyWith(
    tags: [...keep.tags, for (final t in other.tags) if (!tags.contains(tagKey(t))) t],
    anthology: keep.anthology || other.anthology,
    literature: keep.side ?? other.side,
    kind: keep.kind ?? other.kind,
    dois: {...?keep.dois, ...?other.dois}.toList(),
    page: keep.page ?? address ?? other.page,
    also: {...keep.also, other.id, ...other.also}.toList(),
    apart: {...keep.apart, ...other.apart}.toList(),
    cursor: placed,
    progress: placed == null ? null : other.progress,
    openedAt: placed == null ? null : _later(keep.openedAt, other.openedAt),
    movedAt: placed == null ? null : other.movedAt ?? other.openedAt,
  );
  // The name its reader gave it stands over the one it came with.
  return keep.ownTitle == null && other.ownTitle != null ? now.renamed(other.title) : now;
}

LibraryEntry _parted(LibraryEntry now, MergedCopy m) {
  final own = {for (final t in m.keep.tags) tagKey(t)};
  final came = {for (final t in m.other.tags) if (!own.contains(tagKey(t))) tagKey(t)};
  final gone = {m.other.id, ...m.other.also};
  final still = m.placed != null &&
      now.progress == m.other.progress &&
      now.cursor.sectionIndex == m.placed!.sectionIndex &&
      now.cursor.blockIndex == m.placed!.blockIndex &&
      now.cursor.sentenceIndex == m.placed!.sentenceIndex;
  final back = now.copyWith(
    tags: [for (final t in now.tags) if (!came.contains(tagKey(t))) t],
    anthology: now.anthology && (m.keep.anthology || !m.other.anthology),
    clearSide: m.keep.side == null && now.side == m.other.side,
    clearKind: m.keep.kind == null && now.kind == m.other.kind,
    clearPage: m.keep.page == null,
    also: [for (final id in now.also) if (!gone.contains(id)) id],
    cursor: still ? m.keep.cursor : null,
    progress: still ? m.keep.progress : null,
    where: still ? m.keep.where : null,
    movedAt: still ? m.keep.movedAt ?? m.keep.openedAt ?? m.keep.addedAt : null,
  );
  return m.keep.ownTitle == null && m.other.ownTitle != null && now.title == m.other.title ? back.renamed('') : back;
}

DateTime? _later(DateTime? a, DateTime? b) => a == null || (b != null && b.isAfter(a)) ? b : a;

/// The maps of [prefs] that say how one book is read aloud, by name.
Map<String, Map<String, Object?>> _spoken(ListeningPrefs prefs) => {
      'voice': prefs.voiceByBook,
      'dialogue': prefs.dialogueByBook,
      'speed': prefs.speedByBook,
    };

/// How [from] is read aloud is how [to] is, where nothing was chosen for it;
/// what it was given.
Set<String> _lend(ListeningPrefs prefs, String from, String to) {
  final lent = <String>{};
  for (final MapEntry(key: name, value: map) in _spoken(prefs).entries) {
    if (!map.containsKey(from) || map.containsKey(to)) continue;
    map[to] = map[from];
    lent.add(name);
  }
  return lent;
}

void _takeBack(ListeningPrefs prefs, Set<String> lent, String from, String to) {
  for (final MapEntry(key: name, value: map) in _spoken(prefs).entries) {
    if (lent.contains(name) && map[to] == map[from]) map.remove(to);
  }
}

/// [fresh], just come, merged with each of [shown] that is for certain the
/// same piece (see [certainly]): what it is now, and the merges made, the last
/// first. None when nothing was certain.
Future<({LibraryEntry entry, List<String> merged, bool whole})?> mergeCertain(
    LibraryStore store, LibraryEntry fresh, Iterable<LibraryEntry> shown) async {
  await store.attached;
  var now = (await store.list(all: true)).where((e) => e.id == fresh.id).firstOrNull;
  if (now == null || (now.dois ?? const []).isEmpty) return null;
  final merged = <String>[];
  final others = [
    for (final e in shown)
      if (e.id != fresh.id && sameDoi(e, now) == true) e,
  ]..sort((a, b) => b.wordCount.compareTo(a.wordCount));
  for (final o in others) {
    if (!await certainly(store, now!, o)) continue;
    final keep = o.wordCount > now.wordCount ? o : now, other = identical(keep, o) ? now : o;
    now = await mergeCopies(store, keep: keep.id, other: other.id, itself: true);
    merged.insert(0, other.id);
    // It has gone into the paper that was here: there is nothing left of it to
    // merge.
    if (identical(keep, o)) return (entry: now, merged: merged, whole: false);
  }
  return merged.isEmpty ? null : (entry: now!, merged: merged, whole: true);
}
