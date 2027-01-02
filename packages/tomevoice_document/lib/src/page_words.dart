import 'dart:math' as math;
import 'dart:typed_data';

import 'formula_letters.dart';
import 'model.dart';
import 'reading_layout.dart';

// Where a book's sentences are on the pages of its PDF. The book's text has
// been put in order: running heads left out, words broken at a line's end
// joined, notes set apart. The page's own words, as its file gives them,
// have not. Only their letters are compared, and each sentence is looked for
// where the one before it ended.

/// A box on a page, in fractions of the page as it is shown.
typedef PageBox = ({double left, double top, double right, double bottom});

/// The words of one page and where each of them is.
class PageWords {
  PageWords(this.words, this.boxes) : assert(boxes.length == words.length * 4);

  /// In the order the page's file has them, which need not be the order
  /// they are read in.
  final List<String> words;

  /// Left, top, right and bottom of each word, in ten-thousandths of the
  /// page's width and height.
  final List<int> boxes;

  /// What the phone gave: `words`, one to a line, and their `boxes`. Null
  /// when it is nothing of the sort.
  static PageWords? fromPlatform(Object? raw) {
    if (raw is! Map) return null;
    final words = raw['words'], boxes = raw['boxes'];
    if (words is! String || boxes is! List) return null;
    final list = words.isEmpty ? const <String>[] : words.split('\n');
    if (boxes.length != list.length * 4) return null;
    return PageWords(list, boxes.cast<int>());
  }

  PageBox _box(int word, [double from = 0, double to = 1]) {
    final l = boxes[word * 4] / 10000, r = boxes[word * 4 + 2] / 10000;
    final (a, b) = _leftward.hasMatch(words[word]) ? (1 - to, 1 - from) : (from, to);
    return (
      left: l + (r - l) * a,
      top: boxes[word * 4 + 1] / 10000,
      right: l + (r - l) * b,
      bottom: boxes[word * 4 + 3] / 10000,
    );
  }
}

/// Written from right to left: Hebrew, Arabic and their neighbours.
final _leftward = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

/// A sentence looked for on a page. [carried]: of a paragraph that began on
/// the page before, so that it may be there whole, here whole, or broken
/// between the two.
typedef PageSentence = ({int unit, String text, bool carried});

/// The sentences of [layout] that may be on PDF page [page]: those of the
/// paragraphs that begin there, and of the last before them, which may run
/// on to it.
List<PageSentence> sentencesOfPage(ReadingLayout layout, int page) {
  if (!layout.hasPages) return const [];
  final units = layout.units, pages = layout.unitPage;
  var first = layout.unitForPage(page);
  // A book whose last paragraphs began before [page].
  if (pages[first] < page) first = units.length;
  final before = <PageSentence>[];
  var paragraphs = 0;
  Speakable? last;
  for (var u = first - 1; u >= 0 && before.length < 80; u--) {
    final unit = units[u];
    if (last == null || unit.blockIndex != last.blockIndex || unit.sectionIndex != last.sectionIndex) {
      if (++paragraphs > 3) break;
    }
    last = unit;
    before.add((unit: u, text: unit.text, carried: true));
  }
  return [
    ...before.reversed,
    for (var u = first; u < units.length && pages[u] == page; u++) (unit: u, text: units[u].text, carried: false),
  ];
}

/// Where sentences are on one page.
class PagePlaces {
  PagePlaces._(this._page, this._letters, this._places) {
    for (final (i, p) in _places.values.indexed) {
      for (var k = 0; k < p.at.length; k++) {
        if (p.at[k] >= 0) _owner[p.at[k]] = (i << 20) | k;
      }
    }
  }

  /// Finds [sentences], in the order they are read in, among the words of
  /// [page]. One that is not there, or of which too little is, has no place:
  /// a page read by its picture has no words at all, and some fonts give
  /// letters that are not the ones they draw.
  factory PagePlaces.find(PageWords page, List<PageSentence> sentences) {
    final letters = _PageLetters(page);
    final all = [for (final s in sentences) _Folded.of(s.text)];
    final found = List<Int32List?>.filled(all.length, null);
    final taken = Uint8List(letters.length);
    void place(int i, Int32List at) {
      found[i] = at;
      for (final p in at) {
        if (p >= 0) taken[p] = 1;
      }
    }

    // What runs on from the page before runs on to its end: one sentence of
    // it here, with the rest after it not, only reads like one of this page.
    void letGo() {
      final on = sentences.indexWhere((s) => !s.carried);
      var later = 0, here = 0;
      for (var i = (on < 0 ? all.length : on) - 1; i >= 0; i--) {
        if (found[i] case final at? when here * 2 < later) {
          for (final p in at) {
            if (p >= 0) taken[p] = 0;
          }
          found[i] = null;
        }
        later++;
        if (found[i] != null) here++;
      }
    }

    // The long ones first, where they are on the page once: what the others
    // are looked for between.
    for (var i = 0; i < all.length; i++) {
      final s = all[i].letters;
      if (s.length < 24) continue;
      final at = letters.text.indexOf(s);
      if (at >= 0 && letters.text.indexOf(s, at + 1) < 0) place(i, _run(s.length, at));
    }
    letGo();
    var next = 0;
    for (var i = 0; i < all.length; i++) {
      if (i > 0 && sentences[i - 1].carried && !sentences[i].carried) {
        letGo();
        if (!found.take(i).any((f) => f != null)) next = 0;
      }
      final s = all[i].letters;
      if (s.isEmpty) continue;
      if (found[i] == null) {
        // A few words of a paragraph that began on the page before are here
        // only after others of it.
        final astray = sentences[i].carried && (i == 0 || found[i - 1] == null);
        final whole = letters.nearest(s, next, taken, far: astray ? 0 : 400);
        final at = whole >= 0 ? _run(s.length, whole) : letters.pieces(s, next, taken, carried: sentences[i].carried);
        if (at != null) place(i, at);
      }
      final end = found[i]?.lastWhere((p) => p >= 0, orElse: () => -1) ?? -1;
      if (end >= 0) next = end + 1;
    }
    return PagePlaces._(page, letters, {
      for (var i = 0; i < all.length; i++)
        if (found[i] case final at?) sentences[i].unit: (at: at, from: all[i].from),
    });
  }

  final PageWords _page;
  final _PageLetters _letters;

  /// For each sentence found: for each of its letters, which of the page's it
  /// is (-1 for none), and where in the sentence's text it stands.
  final Map<int, ({Int32List at, Int32List from})> _places;

  /// The sentence each of the page's letters is in, and which letter of it.
  late final Int32List _owner = Int32List(_letters.length)..fillRange(0, _letters.length, -1);

  /// The sentences found, in the order they were asked for.
  Iterable<int> get units => _places.keys;

  bool has(int unit) => _places.containsKey(unit);

  /// Whether what stands at [offset] of sentence [unit] is on this page: of
  /// one broken between two pages, only a part is.
  bool hasAt(int unit, int offset) {
    final place = _places[unit];
    if (place == null) return false;
    final k = _letterAt(place.from, offset);
    return k < place.at.length && place.at[k] >= 0;
  }

  /// The first letter of [from] at or after [offset].
  static int _letterAt(Int32List from, int offset) {
    var lo = 0, hi = from.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (from[mid] < offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// The boxes of [units], sentences one after another, a line each and
  /// across the spaces between them; from letter [start] of the first, and to
  /// [end] of the last, when they are given.
  List<PageBox> boxesOf(List<int> units, {int start = 0, int? end}) {
    final out = <PageBox>[];
    for (final (n, unit) in units.indexed) {
      for (final (i, box) in boxes(unit, n == 0 ? start : 0, n == units.length - 1 ? end : null).indexed) {
        final last = i == 0 ? out.lastOrNull : null;
        final height = box.bottom - box.top;
        if (last == null || !_follows(last, box) || math.max(box.left - last.right, last.left - box.right) > height) {
          out.add(box);
          continue;
        }
        out.last = (
          left: math.min(last.left, box.left),
          top: math.min(last.top, box.top),
          right: math.max(last.right, box.right),
          bottom: math.max(last.bottom, box.bottom),
        );
      }
    }
    return out;
  }

  /// The boxes of sentence [unit], a line each; only of its text from [start]
  /// to [end] when they are given. None when it is not on the page.
  List<PageBox> boxes(int unit, [int start = 0, int? end]) {
    final place = _places[unit];
    if (place == null) return const [];
    final a = _letterAt(place.from, start), b = end == null ? place.at.length : _letterAt(place.from, end);
    final out = <PageBox>[];
    var from = -1, to = -1;
    for (var k = a; k < b; k++) {
      final p = place.at[k];
      if (p < 0) continue;
      // What the text leaves out of a sentence (a note's mark) is washed
      // with it; a caption it runs on past is not.
      if (from >= 0 && p > to && p - to <= 24) {
        to = p;
        continue;
      }
      if (from >= 0) _lines(from, to, out);
      from = to = p;
    }
    if (from >= 0) _lines(from, to, out);
    return out;
  }

  /// The boxes of the page's letters [from] to [to], a line each.
  void _lines(int from, int to, List<PageBox> out) {
    final line = <PageBox>[];
    void close() {
      if (line.isEmpty) return;
      // As high as the words themselves: a raised mark makes no line taller.
      final tallest = line.map((b) => b.bottom - b.top).reduce(math.max);
      final full = [
        for (final b in line)
          if (b.bottom - b.top >= tallest * 0.8) b,
      ];
      out.add((
        left: line.map((b) => b.left).reduce(math.min),
        top: full.map((b) => b.top).reduce(math.min),
        right: line.map((b) => b.right).reduce(math.max),
        bottom: full.map((b) => b.bottom).reduce(math.max),
      ));
      line.clear();
    }

    final l = _letters;
    for (var w = l.word[from]; w <= l.word[to]; w++) {
      final first = l.first[w], count = l.first[w + 1] - first;
      if (count == 0) continue;
      final box = _page._box(
        w,
        from <= first ? 0 : (from - first) / count,
        to >= first + count - 1 ? 1 : (to + 1 - first) / count,
      );
      if (line.isNotEmpty && !_follows(line.last, box)) close();
      line.add(box);
    }
    close();
  }

  /// Whether [b] goes on the line [a] is in, and not across a gutter.
  static bool _follows(PageBox a, PageBox b) {
    final ha = a.bottom - a.top, hb = b.bottom - b.top;
    final shared = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    if (shared < math.min(ha, hb) * 0.4) return false;
    final gap = math.max(b.left - a.right, a.left - b.right);
    return gap < math.max(ha, hb) * 3;
  }

  /// The sentence at [x], [y] (in fractions of the page) and where in its
  /// text; null where no sentence found is, give or take half a line.
  ({int unit, int offset})? at(double x, double y) {
    ({int unit, int offset})? best;
    var nearest = double.infinity;
    final l = _letters;
    for (var w = 0; w < _page.words.length; w++) {
      final first = l.first[w], count = l.first[w + 1] - first;
      if (count == 0) continue;
      final box = _page._box(w);
      final half = (box.bottom - box.top) / 2;
      final dx = math.max(0.0, math.max(box.left - x, x - box.right));
      final dy = math.max(0.0, math.max(box.top - y, y - box.bottom));
      if (dx > half * 2 || dy > half) continue;
      final away = dx + dy * 2;
      if (away >= nearest) continue;
      var part = box.right > box.left ? ((x - box.left) / (box.right - box.left)).clamp(0.0, 1.0) : 0.0;
      if (_leftward.hasMatch(_page.words[w])) part = 1 - part;
      final int k = first + math.min(count - 1, (part * count).floor());
      // The letter under the finger, or the nearest of the word that is in a
      // sentence.
      for (var d = 0; d < count; d++) {
        final o = [k - d, k + d].where((p) => p >= first && p < first + count && _owner[p] >= 0).firstOrNull;
        if (o == null) continue;
        final MapEntry(:key, :value) = _places.entries.elementAt(_owner[o] >> 20);
        best = (unit: key, offset: value.from[_owner[o] & 0xFFFFF]);
        nearest = away;
        break;
      }
    }
    return best;
  }
}

/// [n] letters one after another from [at].
Int32List _run(int n, int at) => Int32List.fromList([for (var k = 0; k < n; k++) at + k]);

/// The letters of a page's words, one after another.
class _PageLetters {
  factory _PageLetters(PageWords page) {
    final text = StringBuffer();
    final word = <int>[], first = Int32List(page.words.length + 1);
    final starts = <int>[];
    for (var w = 0; w < page.words.length; w++) {
      first[w] = word.length;
      var digit = -1;
      var skipped = true;
      _fold(page.words[w], (letter, _) {
        final d = _isDigit(letter) ? 1 : 0;
        starts.add(skipped || d != digit ? 1 : 0);
        skipped = false;
        digit = d;
        text.writeCharCode(letter);
        word.add(w);
      }, onOther: () => skipped = true);
    }
    first[page.words.length] = word.length;
    return _PageLetters._('$text', Int32List.fromList(word), first, Uint8List.fromList(starts));
  }

  _PageLetters._(this.text, this.word, this.first, this._starts);

  final String text;

  /// Letter -> its word; word -> its first letter (and one more, past them).
  final Int32List word;
  final Int32List first;

  /// Whether a word can begin at each letter: after a space, a sign, or
  /// between a number and a letter ("sea.3 Then" may be written "sea3Then").
  final Uint8List _starts;

  int get length => text.length;

  bool _whole(int from, int to) => _starts[from] == 1 && (to >= length || _starts[to] == 1);

  /// Where [s] stands whole, as words and not within one, and not [taken]:
  /// the first place from [next] on, or the last before it when that is
  /// nearer. A short one, which may be anywhere by chance, only within [far]
  /// letters, or when it is on the page once ("References"). -1 for nowhere.
  int nearest(String s, int next, Uint8List taken, {required int far}) {
    var best = -1, cost = s.length < 12 ? far : length * 4;
    var places = 0, any = -1;
    for (var at = text.indexOf(s); at >= 0; at = text.indexOf(s, at + 1)) {
      if (taken[at] == 1 || taken[at + s.length - 1] == 1 || !_whole(at, at + s.length)) continue;
      places++;
      any = at;
      final away = at >= next ? at - next : (next - at) * 3;
      if (away < cost) {
        best = at;
        cost = away;
      }
    }
    return best < 0 && places == 1 && far > 0 && s.length >= 7 ? any : best;
  }

  /// Letters this many together are looked up; a piece of a sentence is as
  /// long or longer.
  static const _gram = 8;

  /// Every place of each [_gram] letters.
  late final Map<String, List<int>> _grams = () {
    final out = <String, List<int>>{};
    for (var i = 0; i + _gram <= length; i++) {
      (out[text.substring(i, i + _gram)] ??= []).add(i);
    }
    return out;
  }();

  /// The longest pieces of [s] that are on the page, from its start to its
  /// end: a sentence with something else between its lines (a caption, a
  /// running head), with a few letters the text has mended, or broken
  /// between two pages. Null when what is here is too little to be it.
  Int32List? pieces(String s, int next, Uint8List taken, {required bool carried}) {
    if (s.length < _gram) return null;
    final at = Int32List(s.length)..fillRange(0, s.length, -1);
    final used = Uint8List.fromList(taken);
    var expected = next, known = false;
    var total = 0, first = -1, last = -1;
    for (var i = 0; i + _gram <= s.length;) {
      final places = _grams[s.substring(i, i + _gram)];
      var best = -1, length = 0;
      for (final p in places ?? const <int>[]) {
        if (used[p] == 1) continue;
        var n = _gram;
        while (i + n < s.length && p + n < this.length && used[p + n] == 0 && s.codeUnitAt(i + n) == text.codeUnitAt(p + n)) {
          n++;
        }
        final nearer = best < 0 || (p - expected).abs() < (best - expected).abs();
        if (n > length || n == length && nearer) {
          best = p;
          length = n;
        }
      }
      // A few letters alone are chance, but where the sentence is going.
      final close = known && best >= expected && best - expected < 80;
      if (best < 0 || length < 14 && !close) {
        i++;
        continue;
      }
      // Back over the letters before it that agree, left by a search that
      // steps over what does not.
      var back = 0;
      while (i - back > last + 1 &&
          best - back > 0 &&
          used[best - back - 1] == 0 &&
          s.codeUnitAt(i - back - 1) == text.codeUnitAt(best - back - 1)) {
        back++;
      }
      if (first < 0) first = i - back;
      for (var k = -back; k < length; k++) {
        at[i + k] = best + k;
        used[best + k] = 1;
      }
      total += length + back;
      last = i + length - 1;
      i += length;
      expected = best + length;
      known = true;
    }
    if (total == 0) return null;
    // Most of it; or its first words, at the foot of the page; or its last,
    // at the head of the next.
    final most = total * 2 >= s.length;
    final part = total >= 14 && total * 3 >= (last - first + 1) * 2;
    final ends = carried ? s.length - last <= 6 : first <= 2;
    return most || part && ends ? at : null;
  }
}

/// A sentence's letters, and where in its text each stands.
class _Folded {
  _Folded._(this.letters, this.from);

  factory _Folded.of(String text) {
    final letters = StringBuffer();
    final from = <int>[];
    _fold(text, (letter, offset) {
      letters.writeCharCode(letter);
      from.add(offset);
    });
    return _Folded._('$letters', Int32List.fromList(from));
  }

  final String letters;
  final Int32List from;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// Gives [add] the letters and digits of [text], small, without accents, a
/// joined letter as the ones it joins, and each one's offset; [onOther] is
/// told of anything else.
void _fold(String text, void Function(int letter, int offset) add, {void Function()? onOther}) {
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c >= 0x61 && c <= 0x7A || c >= 0x30 && c <= 0x39) {
      add(c, i);
    } else if (c >= 0x41 && c <= 0x5A) {
      add(c + 32, i);
    } else if (c < 0x80) {
      onOther?.call();
    } else {
      final pair = c >= 0xD800 && c < 0xDC00 && i + 1 < text.length;
      final rune = pair ? 0x10000 + ((c - 0xD800) << 10) + (text.codeUnitAt(i + 1) - 0xDC00) : c;
      final folded = _folds[rune] ??= _foldOf(rune);
      if (folded.isEmpty && !_marks.hasMatch(String.fromCharCode(rune))) onOther?.call();
      for (final f in folded.codeUnits) {
        add(f, i);
      }
      if (pair) i++;
    }
  }
}

final _folds = <int, String>{};

/// Accents by themselves, which belong to the letter before them, and the
/// hyphen a word may be broken at.
final _marks = RegExp('[\u00AD\u0300-\u036F]');
final _letter = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

String _foldOf(int rune) {
  if (rune >= 0x1D400 && rune <= 0x1D7FF) return plainLetter(rune).toLowerCase();
  final one = String.fromCharCode(rune);
  if (_marks.hasMatch(one)) return '';
  final lower = one.toLowerCase();
  for (final MapEntry(:key, :value) in _plain.entries) {
    if (key.contains(lower)) return value;
  }
  return _letter.hasMatch(one) ? lower.replaceAll(_marks, '') : '';
}

/// What letters are taken for when two texts of one page are compared: one
/// may have an accent as a sign of its own, or two letters as one.
const _plain = {
  'àáâãäåāăą': 'a',
  'çćĉċč': 'c',
  'ďđ': 'd',
  'èéêëēĕėęě': 'e',
  'ĝğġģ': 'g',
  'ĥħ': 'h',
  'ìíîïĩīĭįı': 'i',
  'ĵ': 'j',
  'ķ': 'k',
  'ĺļľŀł': 'l',
  'ñńņňŉ': 'n',
  'òóôõöøōŏő': 'o',
  'ŕŗř': 'r',
  'śŝşšșſ': 's',
  'ţťŧț': 't',
  'ùúûüũūŭůűų': 'u',
  'ŵ': 'w',
  'ýÿŷ': 'y',
  'źżž': 'z',
  'æ': 'ae',
  'œ': 'oe',
  'ß': 'ss',
  'ﬀ': 'ff',
  'ﬁ': 'fi',
  'ﬂ': 'fl',
  'ﬃ': 'ffi',
  'ﬄ': 'ffl',
  'ﬅﬆ': 'st',
  'ά': 'α',
  'έ': 'ε',
  'ή': 'η',
  'ίϊΐ': 'ι',
  'ό': 'ο',
  'ύϋΰ': 'υ',
  'ώ': 'ω',
  'ς': 'σ',
  'µ': 'μ',
  '⁰₀': '0',
  '¹₁': '1',
  '²₂': '2',
  '³₃': '3',
  '⁴₄': '4',
  '⁵₅': '5',
  '⁶₆': '6',
  '⁷₇': '7',
  '⁸₈': '8',
  '⁹₉': '9',
};
