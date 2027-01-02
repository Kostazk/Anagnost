import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:tomevoice_document/tomevoice_document.dart';

/// A run of a book's words, across its sentences: from letter [start] of
/// sentence [first] to before letter [end] of sentence [last].
typedef WordRange = ({int first, int start, int last, int end});

/// The most sentences one quote takes in.
const mostSentences = 8;

/// All of the sentences [first] to [last] of [layout].
WordRange wholeSentences(ReadingLayout layout, int first, int last) =>
    (first: first, start: 0, last: last, end: layout.units[last].text.length);

/// Whether [r] is sentences and no parts of them.
bool isWhole(ReadingLayout layout, WordRange r) => r.start == 0 && r.end == layout.units[r.last].text.length;

int _inOrder(int unit, int letter, int otherUnit, int otherLetter) =>
    unit != otherUnit ? unit.compareTo(otherUnit) : letter.compareTo(otherLetter);

/// Whether [a] and [b] have words in common.
bool overlap(WordRange a, WordRange b) =>
    _inOrder(a.first, a.start, b.last, b.end) < 0 && _inOrder(b.first, b.start, a.last, a.end) < 0;

/// From where the first of [a] and [b] begins to where the last of them ends.
WordRange joined(WordRange a, WordRange b) {
  final opens = _inOrder(a.first, a.start, b.first, b.start) <= 0 ? a : b;
  final ends = _inOrder(a.last, a.end, b.last, b.end) >= 0 ? a : b;
  return (first: opens.first, start: opens.start, last: ends.last, end: ends.end);
}

/// What [r] says: its sentences a space apart, as a quote is kept.
String wordsIn(ReadingLayout layout, WordRange r) {
  final all = [for (var u = r.first; u <= r.last; u++) layout.units[u].text].join(' ');
  final before = all.length - layout.units[r.last].text.length;
  return all.substring(r.start, before + r.end);
}

/// The words from the one [a] is in to the one [b] is in, whichever comes
/// first, both with them; as near to [b] as [mostSentences] reach. The mark
/// that opens a sentence goes with its first word, and the stop that ends it
/// with its last.
WordRange wordsBetween(
    ReadingLayout layout, ({int unit, int offset}) a, ({int unit, int offset}) b) {
  final order = a.unit != b.unit ? a.unit.compareTo(b.unit) : a.offset.compareTo(b.offset);
  final (from, to) = order <= 0 ? (a, b) : (b, a);
  // [a] is held: what is too far from it is left out, on either side.
  final first = order <= 0 ? from.unit : math.max(from.unit, to.unit - mostSentences + 1);
  final last = order <= 0 ? math.min(to.unit, from.unit + mostSentences - 1) : to.unit;
  final opens = layout.units[first].text, ends = layout.units[last].text;
  final start = first > from.unit ? 0 : pickBounds(opens, from.offset).start;
  final end = last < to.unit ? ends.length : pickBounds(ends, to.offset).end;
  return (
    first: first,
    start: _hasWord(opens, 0, start) ? start : 0,
    last: last,
    end: _hasWord(ends, end, ends.length) ? end : ends.length,
  );
}

// Marks too (\p{M}): Bengali and Hindi vowel signs and the virama are
// marks, and without them বাংলা came back as ব.
final _letter = RegExp(r"[\p{L}\p{M}\p{N}'’-]", unicode: true);
final _sound = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Scripts that put no space between words: one sign at a time there.
final _unspaced = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}]',
    unicode: true);
final _mark = RegExp(r'\p{M}', unicode: true);

bool _hasWord(String text, int from, int to) => from < to && _sound.hasMatch(text.substring(from, to));

/// The word around [offset] in [text] (letters, digits, apostrophes,
/// hyphens), or the one just beside it; nothing far from any word.
({int start, int end}) wordBounds(String text, int offset) {
  bool isLetter(int i) => i >= 0 && i < text.length && _letter.hasMatch(text[i]);
  var i = offset.clamp(0, text.length);
  // A finger on a space or a comma means the word beside it.
  if (!isLetter(i)) {
    i = [i - 1, i + 1, i - 2, i + 2].firstWhere(isLetter, orElse: () => -1);
    if (i < 0) return (start: offset.clamp(0, text.length), end: offset.clamp(0, text.length));
  }
  var s = i, e = i;
  while (isLetter(s - 1)) {
    s--;
  }
  while (isLetter(e)) {
    e++;
  }
  bool edge(int i) => const {"'", '’', '-'}.contains(text[i]);
  while (s < e && edge(s)) {
    s++;
  }
  while (e > s && edge(e - 1)) {
    e--;
  }
  return (start: s, end: e);
}

/// [wordBounds], or a single sign of a script that puts no space between
/// its words.
({int start, int end}) pickBounds(String text, int offset) {
  final at = offset.clamp(0, math.max(0, text.length - 1)).toInt();
  if (text.isEmpty || !_unspaced.hasMatch(text[at])) return wordBounds(text, offset);
  var e = at + 1;
  while (e < text.length && _mark.hasMatch(text[e])) {
    e++;
  }
  return (start: at, end: e);
}

/// Where the first word of [r] is, and its last: what is held still while
/// its other end is moved.
({int unit, int offset}) firstWordOf(ReadingLayout layout, WordRange r) {
  final text = layout.units[r.first].text;
  var i = r.start;
  while (i < text.length - 1 && !_sound.hasMatch(text[i])) {
    i++;
  }
  return (unit: r.first, offset: i);
}

({int unit, int offset}) lastWordOf(ReadingLayout layout, WordRange r) {
  final text = layout.units[r.last].text;
  var i = math.min(r.end, text.length) - 1;
  while (i > 0 && !_sound.hasMatch(text[i])) {
    i--;
  }
  return (unit: r.last, offset: math.max(0, i));
}

/// A finger held on the text, and drawn from there over other words to keep
/// just those. Held still, it is for the sentence, as ever.
class WordDrag {
  WordDrag({required this.layout, required this.onShow, required this.onPicked});

  final ReadingLayout Function() layout;

  /// The words the finger is over so far, to be lit; null for none.
  final ValueChanged<WordRange?> onShow;

  /// The finger has left the words it was drawn over.
  final ValueChanged<WordRange> onPicked;

  ({int unit, int offset})? _from;
  WordRange? _word, _now;

  void begin(int unit, int offset) {
    _from = (unit: unit, offset: offset);
    _word = _now = _between(_from!, _from!);
    onShow(_now);
  }

  /// Over this letter now, [moved] from where it was held. A finger that only
  /// trembles is on its word still, though the next one may be under it.
  void over(int unit, int offset, Offset moved) {
    final from = _from;
    if (from == null) return;
    final next = moved.distance < kTouchSlop ? _word : _between(from, (unit: unit, offset: offset));
    if (next == _now) return;
    _now = next;
    onShow(next);
  }

  /// The finger is up: whether it had gone over more than the word it was
  /// held on, and those words were taken.
  bool end() {
    final picked = _now;
    final drawn = picked != null && picked != _word;
    cancel();
    if (drawn) onPicked(picked);
    return drawn;
  }

  void cancel() {
    if (_from == null) return;
    _from = null;
    _word = _now = null;
    onShow(null);
  }

  WordRange _between(({int unit, int offset}) a, ({int unit, int offset}) b) => wordsBetween(layout(), a, b);
}
