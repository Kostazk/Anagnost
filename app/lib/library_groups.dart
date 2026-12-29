/// The groups To read and Started are laid out in: what is short, essays,
/// papers, videos and books; and those of the library's Literature side.
library;

import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;

import 'academic.dart' show bookWords;
import 'library_store.dart' show LibraryEntry;
import 'organise.dart' show tagKey;

/// What kind of reading something is, in the order the groups come in.
enum SaveKind {
  short('Short'),
  essay('Essays'),
  paper('Papers'),
  video('Videos'),
  book('Books');

  const SaveKind(this.label);

  /// Its group's name.
  final String label;

  static SaveKind? named(Object? name) => values.where((k) => k.name == name).firstOrNull;
}

/// The groups of the library's Literature side, in the order they come in: a
/// reading or a performance that was recorded, what is read in a sitting or
/// two, and whole books.
enum LiteraryKind {
  recording('Recordings', SaveKind.video),
  piece('Poems and stories', SaveKind.essay),
  book('Books', SaveKind.book);

  const LiteraryKind(this.label, this.kept);

  /// Its group's name.
  final String label;

  /// What is noted of one its reader puts in it: the same note says its group
  /// on either side.
  final SaveKind kept;

  static LiteraryKind of(SaveKind kind) => switch (kind) {
        SaveKind.video => recording,
        SaveKind.book => book,
        SaveKind.short || SaveKind.essay || SaveKind.paper => piece,
      };
}

/// Fewer words than this are short: ten minutes of listening, at the 165 a
/// minute the times on the tiles go by. The speed the reader listens at does
/// not count: nothing changes group with it.
const shortWords = 1650;

/// A thread is short however many posts it has; what is longer than half an
/// hour on X is an essay put up there.
const _threadWords = 5000;

/// What kind [e] is: the one its reader put it in; else by what it is, and
/// only then by its length. [papers] says of a site whether what it has is
/// papers, where the reader has moved something from it. [article]: it is
/// from a page, or pasted.
SaveKind kindOf(LibraryEntry e, {Map<String, bool> papers = const {}, bool article = false}) {
  if (e.kind case final own?) return own;
  final page = article || e.site != null;
  if (e.isWeb || e.isAudiobook || (!page && _books.contains(e.source))) return SaveKind.book;
  // One kept from YouTube before the app knew it for a video is one too.
  if (e.video != null || e.site == 'YouTube') return SaveKind.video;
  if (e.site == 'X') return e.wordCount < _threadWords ? SaveKind.short : SaveKind.essay;
  if (papers[e.site] ?? e.paper ?? false) return SaveKind.paper;
  // A scan not read yet says nothing of its length.
  if (!page && (e.wordCount == 0 || e.wordCount >= bookWords)) return SaveKind.book;
  return e.wordCount < shortWords ? SaveKind.short : SaveKind.essay;
}

/// The name of the group [e] is in, being of [kind]: one of its own side's.
String groupNameOf(LibraryEntry e, SaveKind kind) => e.literature ? LiteraryKind.of(kind).label : kind.label;

/// Whether the group [e] goes in is its reader's to change: until it is
/// finished, and not a web novel or an audiobook, which are books whatever is
/// said of them.
bool groupable(LibraryEntry e) => !e.finished && !e.isWeb && !e.isAudiobook;

/// The formats that only books come in.
const _books = {SourceKind.epub, SourceKind.mobi, SourceKind.fb2, SourceKind.comic, SourceKind.djvu};

/// Whether moving [e] to [to] says something of the site it is from: that
/// what it has is papers, or is not. Between the short and the essays it is
/// a matter of this one's length; X has everything, and so has where
/// videos are.
bool tellsOfSite(LibraryEntry e, SaveKind from, SaveKind to) =>
    e.site != null &&
    e.site != 'X' &&
    from != SaveKind.video &&
    to != SaveKind.book &&
    from != to &&
    (from == SaveKind.paper || to == SaveKind.paper);

/// A group of a page: its name, and what is in it.
typedef SaveGroup = ({String id, String name, List<LibraryEntry> books});

/// [books], in the order they are in, by [kind]; empty when they are all of
/// one, which needs no groups. With [literature], the groups are that side's.
List<SaveGroup> groupsByKind(List<LibraryEntry> books, SaveKind Function(LibraryEntry) kind, {bool literature = false}) {
  final of = <Enum, List<LibraryEntry>>{};
  for (final e in books) {
    (of[literature ? LiteraryKind.of(kind(e)) : kind(e)] ??= []).add(e);
  }
  if (of.length < 2) return const [];
  return [
    if (literature)
      for (final k in LiteraryKind.values)
        if (of[k] case final some?) (id: k.name, name: k.label, books: some),
    if (!literature)
      for (final k in SaveKind.values)
        if (of[k] case final some?) (id: k.name, name: k.label, books: some),
  ];
}

/// What of [books] may be literature, by [LiteraryKind], for their reader to
/// pick from: recordings, books, and what is called a poem or a story by its
/// title or its tags. Only the reader can tell which of them are; nothing
/// that was put on a side already is asked about again.
Map<LiteraryKind, List<LibraryEntry>> perhapsLiterature(
    Iterable<LibraryEntry> books, SaveKind Function(LibraryEntry) kind) {
  final of = {for (final k in LiteraryKind.values) k: <LibraryEntry>[]};
  for (final e in books) {
    final k = LiteraryKind.of(kind(e));
    if (e.side != null || e.literature || (k == LiteraryKind.piece && !_literary(e))) continue;
    of[k]!.add(e);
  }
  return {
    for (final MapEntry(:key, :value) in of.entries)
      if (value.isNotEmpty) key: value,
  };
}

bool _literary(LibraryEntry e) =>
    _literaryWords.hasMatch(tagKey(e.title)) || e.tags.any((t) => _literaryWords.hasMatch(tagKey(t)));

/// As [tagKey] leaves them: in small letters, the Latin ones with no accents.
final _literaryWords = RegExp(
  r'(?<!\p{L}|non[- ])(poems?|poetry|sonnets?|novels?|novellas?|fiction|short stor(y|ies)|'
  r'πο[ιί][ηή](ση|μα(τα)?)|δι[ηή]γ[ηή]μα(τα)?|μυθιστ[οό]ρ[ηή]μα(τα)?|νουβ[εέ]λα|λογοτεχν[ιί]α)(?!\p{L})',
  unicode: true,
);
