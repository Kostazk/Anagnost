import 'package:tomevoice_document/tomevoice_document.dart';

// A paper numbers its own sections, and its contents came out as "6 What
// about the gates?": the number run into the name as if it were its first
// word, and in a list beside a second one, the row's.

/// A chapter's own number ("6", "3.1"), and its name without it.
typedef ChapterName = ({String? number, String name});

final _numbered = RegExp(r'^(\d{1,4}(?:\.\d{1,3}){0,3})(?:[.):]|\s*[-–—])?\s+(\S.*)$');
final _letter = RegExp(r'\p{L}', unicode: true);

/// [titles] with the numbers they bring themselves taken apart from their
/// names; one without ("Abstract") has none. Null where they do not count
/// their chapters so: fewer than two numbers, or numbers out of order, or
/// that do not begin at the beginning ("10 Downing Street", "1984 again").
List<ChapterName>? chapterNames(List<String> titles) {
  final names = <ChapterName>[];
  List<int>? last;
  var found = 0;
  for (final title in titles) {
    final m = _numbered.firstMatch(title.trim());
    if (m == null || !_letter.hasMatch(m[2]!)) {
      names.add((number: null, name: title));
      continue;
    }
    final at = [for (final n in m[1]!.split('.')) int.parse(n)];
    if (last == null ? at.first > 2 : !_follows(at, last)) return null;
    last = at;
    found++;
    names.add((number: m[1], name: m[2]!));
  }
  return found < 2 ? null : names;
}

/// "4" after "3.2", and "3.2" after "3.1"; not far off, which a title's own
/// "100 Gates" would be.
bool _follows(List<int> next, List<int> last) {
  if (next.first - last.first > 3) return false;
  for (var i = 0; i < next.length; i++) {
    if (i >= last.length) return true;
    if (next[i] != last[i]) return next[i] > last[i];
  }
  return false;
}

/// A chapter's name on a line of its own: "6. What about the gates?".
String chapterLineOf(ChapterName name) => name.number == null ? name.name : '${name.number}. ${name.name}';

final _names = Expando<({int chapters, List<ChapterName>? names})>('names');

extension ChapterNames on ReadingLayout {
  /// What [chapterNames] makes of this book's chapters, found once.
  List<ChapterName>? get chapterNamesApart {
    final known = _names[this];
    if (known != null && known.chapters == chapters.length) return known.names;
    final names = chapterNames([for (var c = 0; c < chapters.length; c++) chapterTitle(c)]);
    _names[this] = (chapters: chapters.length, names: names);
    return names;
  }

  /// [chapterTitle] as a line shows it, its own number set apart.
  String chapterLine(int chapter) {
    final names = chapterNamesApart;
    if (names == null || chapter < 0 || chapter >= names.length) return chapterTitle(chapter);
    return chapterLineOf(names[chapter]);
  }

  /// [chapterLine] beside a count that says [shown] already ("6/14").
  String chapterLineBeside(int chapter, String shown) {
    final names = chapterNamesApart;
    if (names == null || chapter < 0 || chapter >= names.length || names[chapter].number != shown) return chapterLine(chapter);
    return names[chapter].name;
  }
}
