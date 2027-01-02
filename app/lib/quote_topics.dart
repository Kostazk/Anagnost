import 'library_store.dart';
import 'marks.dart';
import 'organise.dart';

/// What each of [marks] is about, by its id, as the keys of tags (see
/// [tagKey]): the tags of the article it is from, among [books], and any
/// other tag there that its own words or its note name. Nothing is asked of
/// the reader, or of a model: the articles have their tags already.
Map<String, Set<String>> topicsOfMarks(Iterable<Mark> marks, Map<String, LibraryEntry> books) {
  final named = {
    for (final t in tagsIn(books.values)) tagKey(t.name): _whole(t.name),
  };
  return {
    for (final m in marks)
      m.id: {
        for (final t in books[m.bookId]?.tags ?? const <String>[]) tagKey(t),
        for (final MapEntry(:key, value: name) in named.entries)
          if (name.hasMatch(m.text) || (m.note != null && name.hasMatch(m.note!))) key,
      },
  };
}

/// [tag] as a word of its own. A short one as it is written: "AI" is not in
/// "j'ai", nor "US" in "us".
RegExp _whole(String tag) => RegExp(
      r'(?<![\p{L}\p{N}])' + RegExp.escape(tag) + r'(?![\p{L}\p{N}])',
      caseSensitive: tag.length <= 3,
      unicode: true,
    );

/// The topics of [of] (see [topicsOfMarks]) as [books] spell them, those of
/// the most marks first, then by name.
List<({String name, int count})> topicsCounted(Map<String, Set<String>> of, Iterable<LibraryEntry> books) {
  final counts = <String, int>{};
  for (final topics in of.values) {
    for (final t in topics) {
      counts[t] = (counts[t] ?? 0) + 1;
    }
  }
  // In alphabetical order already, which breaks the ties.
  final tags = [for (final t in tagsIn(books)) if (counts[tagKey(t.name)] case final n?) (name: t.name, count: n)];
  final at = {for (final (i, t) in tags.indexed) t.name: i};
  return tags..sort((a, b) => b.count != a.count ? b.count - a.count : at[a.name]!.compareTo(at[b.name]!));
}
