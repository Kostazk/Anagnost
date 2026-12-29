import 'model.dart';
import 'segment.dart';

// The lines of a poem, an address, a song. A paragraph's words are one run
// with a space between any two, for the voice, the search and the places
// saved in it; which of the spaces end a line is kept beside it
// (BlockLook.lines), and it is set, copied and translated in its lines.

/// Where a line ends, in the text a parser hands to makeBlock: a
/// noncharacter, so it can never be confused with text from a book.
final lineMark = String.fromCharCode(0xFDD2);

/// What [block] says, in its own lines where it has some: letter for letter
/// as long as its text.
String linedText(Block block) {
  final lines = block.look.lines;
  if (lines.isEmpty) return block.text;
  final units = [...block.text.codeUnits];
  for (final at in lines) {
    if (at < units.length) units[at] = 0x0A;
  }
  return String.fromCharCodes(units);
}

/// [lined], as [linedText] gives it, as a paragraph's text and where in it
/// the lines end.
({String text, List<int> lines}) unlined(String lined) => (
      text: lined.replaceAll('\n', ' '),
      lines: [
        for (var i = lined.indexOf('\n'); i >= 0; i = lined.indexOf('\n', i + 1)) i,
      ],
    );

/// [lines] as one paragraph that keeps them, for makeBlock.
String inLines(Iterable<String> lines) => [
      for (final l in lines)
        if (collapseWhitespace(l) case final words when words.isNotEmpty) words,
    ].join(' $lineMark').replaceAll(String.fromCharCode(0xAD), '');

/// How long the lines of [lines] are, as far as they go by a width: the
/// length only one in ten is over, or of a few, the longest.
int usualWidth(List<String> lines) {
  final long = [for (final l in lines) if (l.trim().isNotEmpty) l.trim().length]..sort();
  if (long.isEmpty) return 0;
  return long.length < 10 ? long.last : long[(long.length - 1) * 9 ~/ 10];
}

/// How far short of the width a wrapped line may stop, its next word aside.
const _slack = 8;

/// The narrowest that text is taken to be wrapped at by its looks alone:
/// under that, the lines of a poem are about as long as one another too.
const _narrow = 58;

final _goesOn = RegExp(r'^[\p{Ll}\p{Lo}]', unicode: true);
final _brokenWord = RegExp('\\p{L}[-${String.fromCharCode(0x2010)}]\$|${String.fromCharCode(0xAD)}\$', unicode: true);
final _space = RegExp(r'\s');

int _firstWord(String line) {
  final at = line.indexOf(_space);
  return at < 0 ? line.length : at;
}

/// Whether [lines] end where a width ran out (an e-mail, a Gutenberg text),
/// not where their writer ended them: each stops only where the next word had
/// no more room, and the sentence goes on in the next. An empty line is
/// between paragraphs.
bool wrappedAtWidth(List<String> lines) {
  final width = usualWidth(lines);
  final longest = lines.fold(0, (n, l) => l.trim().length > n ? l.trim().length : n);
  var pairs = 0, carried = 0, full = 0, exact = 0, broken = 0;
  for (var i = 1; i < lines.length; i++) {
    final a = lines[i - 1].trim(), b = lines[i].trim();
    if (a.isEmpty || b.isEmpty) continue;
    pairs++;
    final needed = a.length + 1 + _firstWord(b);
    if (needed > longest) exact++;
    if (needed > width - _slack) full++;
    // Without spaces there is no word to have had no room.
    if (!_goesOn.hasMatch(b) || !a.contains(_space)) continue;
    carried++;
    if (_brokenWord.hasMatch(a)) broken++;
  }
  if (pairs == 0) return false;
  return broken * 8 >= pairs && broken > 0 ||
      pairs >= 8 && exact == pairs && carried * 10 >= pairs * 6 ||
      width >= _narrow && carried * 10 >= pairs * 4 && full * 10 >= pairs * 7;
}

/// Whether every line of [lines], a paragraph of a text wrapped at [width],
/// stops well before it had to: a verse quoted in it, an address.
bool stopsShort(List<String> lines, int width) {
  var pairs = 0, carried = 0;
  for (var i = 1; i < lines.length; i++) {
    final a = lines[i - 1].trim(), b = lines[i].trim();
    if (a.length + 1 + _firstWord(b) > width - _slack) return false;
    pairs++;
    if (_goesOn.hasMatch(b)) carried++;
  }
  // Two lines, the second going on in lower case, are a paragraph whose
  // first came out short.
  return pairs > 1 || pairs == 1 && carried == 0;
}

final _lineStops = RegExp('[.!?…${String.fromCharCodes(const [0x3002, 0xFF01, 0xFF1F])}]["”’»)\\]]*\$');
final _lineGoesOn = RegExp('[,;:—–${String.fromCharCodes(const [0xB7, 0xFF0C, 0x3001, 0xFF1B, 0xFF1A])}-]\$');

/// Whether [lines], with hardly an empty one between them, are the lines of
/// a poem and not each a paragraph: short, and many of them no sentence's
/// end.
bool runsOnInLines(List<String> lines) {
  final some = [for (final l in lines) if (l.trim().isNotEmpty) l.trim()];
  if (some.length < 4 || usualWidth(some) > 80) return false;
  var words = 0, stops = 0, on = 0, lower = 0;
  for (final l in some) {
    words += countWords(l);
    if (_lineStops.hasMatch(l)) stops++;
    if (_lineGoesOn.hasMatch(l)) on++;
    if (_goesOn.hasMatch(l)) lower++;
  }
  return words >= some.length * 3 &&
      stops * 10 <= some.length * 6 &&
      (on * 10 >= some.length || lower * 4 >= some.length) &&
      !wrappedAtWidth(lines);
}

/// The stanzas of [text], plain text that is a poem and nothing else; null
/// for any other.
List<List<String>>? stanzasOf(String text) {
  final lines = [for (final l in text.replaceAll('\r', '').split('\n')) collapseWhitespace(l)];
  final out = <List<String>>[[]];
  for (final l in lines) {
    if (l.isNotEmpty) {
      out.last.add(l);
    } else if (out.last.isNotEmpty) {
      out.add([]);
    }
  }
  if (out.last.isEmpty) out.removeLast();
  final all = lines.where((l) => l.isNotEmpty).length;
  final together = out.where((s) => s.length > 1).fold(0, (n, s) => n + s.length);
  if (all < 4 || together * 10 < all * 7 || usualWidth(lines) > 80 || wrappedAtWidth(lines)) return null;
  // Lists stand in lines too, and a line of them is a word or two.
  if (countWords(text) < all * 3) return null;
  return out.length > 1 || runsOnInLines(lines) ? out : null;
}
