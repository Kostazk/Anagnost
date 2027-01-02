import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'greek_text.dart';
import 'highlights.dart';
import 'hyphenation.dart';
import 'lit_words.dart';
import 'page_curl.dart';
import 'reader_links.dart';
import 'scheduler.dart';
import 'set_apart.dart';
import 'theme.dart';
import 'word_range.dart';

/// How the book is drawn on a page. Built by the reader from the same prefs
/// as the scrolling page, so the two look alike.
@immutable
class PageLook {
  const PageLook({
    required this.text,
    required this.heading,
    required this.chapterHeading,
    required this.title,
    required this.label,
    required this.status,
    required this.accent,
    required this.sentenceWash,
    required this.wordWash,
    required this.textScaler,
    required this.justify,
    required this.indent,
    required this.margin,
    this.lineWidth = 720,
    this.tight = false,
    this.wordInk,
    this.hyphenator,
  });

  /// This look breaking its words with [hyphenator] (null for none).
  PageLook withHyphenator(Hyphenator? hyphenator) => identical(hyphenator, this.hyphenator)
      ? this
      : PageLook(
          text: text,
          heading: heading,
          chapterHeading: chapterHeading,
          title: title,
          label: label,
          status: status,
          accent: accent,
          sentenceWash: sentenceWash,
          wordWash: wordWash,
          textScaler: textScaler,
          justify: justify,
          indent: indent,
          margin: margin,
          lineWidth: lineWidth,
          tight: tight,
          wordInk: wordInk,
          hyphenator: hyphenator,
        );

  final TextStyle text;
  final TextStyle heading;
  final TextStyle chapterHeading;
  final TextStyle title;

  /// "CHAPTER 3" above a chapter's first line.
  final TextStyle label;

  /// The chapter's name above the page and the count below it.
  final TextStyle status;
  final Color accent;
  final Color sentenceWash;
  final Color wordWash;

  /// The word being read, on [wordWash]: an ink that reads there (see
  /// readAloudInks); null for the text's own.
  final Color? wordInk;
  final TextScaler textScaler;
  final bool justify;
  final bool indent;
  final double margin;
  final double lineWidth;

  /// Two pages side by side set as close as they read well, to hold a third
  /// more ("Tight", beside "Comfortable"): margins of their own ([leafSides]),
  /// paragraphs told by their indent alone, and the pages' number in the line
  /// the player keeps at their foot ([tightFoot]).
  final bool tight;

  // Keep the text and its hit surface the same width, even with generous
  // margins on a small cover display or a half-page.
  double sideInset(double available, {double gutter = 0}) => math.max(
        (available - lineWidth) / 2,
        math.min(math.max(margin, gutter), math.max(0, (available - 120) / 2)),
      );

  /// How far in the text of a page [leaf] wide begins and ends: page [side] of
  /// two (0 the first), or a page alone (null).
  ({double start, double end}) leafSides(double leaf, {int? side, double gutter = 0}) {
    if (!tight || side == null) {
      final inset = sideInset(leaf, gutter: gutter);
      return (start: inset, end: inset);
    }
    // Lines of the same length on both, with more room where they begin than
    // where they end: a ragged edge leaves room of its own. The gap between
    // them holds the fold, which is not in its middle.
    const outer = _tightStart + _tightEnd;
    final gap = math.max(_tightGap, outer - 2 * _tightEnd + 2 * gutter);
    final line = math.max(1.0, math.min(lineWidth, (2 * leaf - outer - gap) / 2));
    // What a wide screen has left over goes round the two.
    final spare = (2 * leaf - outer - gap - 2 * line) / 2;
    return side == 0
        ? (start: _tightStart + spare, end: leaf - _tightStart - spare - line)
        : (start: leaf - _tightEnd - spare - line, end: _tightEnd + spare);
  }

  static const _tightStart = 22.0;
  static const _tightEnd = 6.0;
  static const _tightGap = 21.0;

  /// Words broken at lines' ends with this language's patterns, in justified
  /// text, and the long ones in [tight] text; null for none (see
  /// hyphenation.dart).
  final Hyphenator? hyphenator;

  /// Everything the laid-out pages depend on: what changes where lines
  /// break, and the colours painted with them.
  Object get key => Object.hash(
      text, heading, chapterHeading, title, label, textScaler, justify, indent, margin, lineWidth, tight, hyphenator);
}

/// How far apart [PageLook.tight] lines are, as a share of the text size.
const tightLineHeight = 1.37;

/// The line at the foot of [PageLook.tight] pages, for their numbers and the
/// player between them: what they are given as [PagedBook.bottomInset].
const tightFoot = 54.0;

/// How long a look must stay unchanged, after a change just made, before
/// the pages are cut again for the next (see _PagedBookState._takeLook).
const lookQuiet = Duration(milliseconds: 150);

/// A note's type (a footnote, a caption): smaller than the text, in the
/// page's soft ink; shown on the page, never read aloud.
TextStyle noteStyle(PageLook look) => look.text.copyWith(
      fontSize: (look.text.fontSize ?? 19) * 0.82,
      height: 1.4,
      color: look.status.color ?? look.text.color?.withValues(alpha: 0.7),
    );

/// Whether paragraph [item] of [l] opens with an indent when paragraphs are
/// indented: not the first of a chapter, nor one after a heading or a
/// picture (or its words), as in a printed book; nor one of a list, or that
/// begins or comes after a list, a quotation, a box or a table, nor beside a
/// poem's stanza or in it: the space there tells it already.
bool indentedAt(ReadingLayout l, int item) {
  final it = l.items[item];
  final b = it.block;
  if (b == null || b.isImage || b.role == BlockRole.heading) return false;
  if (item == 0 || item == l.chapterFirstItem[it.chapter]) return false;
  final before = l.items[item - 1];
  if (before.chapter != it.chapter) return false;
  final pb = before.block;
  if (b.look.depth > 0 || b.look.boxTitle || b.look.lines.isNotEmpty || b.role == BlockRole.grid) return false;
  if (pb == null || pb.role == BlockRole.grid || pb.look.boxTitle || pb.look.box != b.look.box) return false;
  if (pb.look.depth > 0 || pb.look.lines.isNotEmpty || isQuoted(pb) != isQuoted(b)) return false;
  return !pb.isImage && pb.role != BlockRole.heading && pb.role != BlockRole.caption;
}

/// The room two open pages keep between their words for the screen's fold,
/// each side of it, on a page laid out inside [insets].
double foldGutter(BuildContext context, EdgeInsets insets) {
  final size = MediaQuery.sizeOf(context);
  final centre = insets.left + (size.width - insets.horizontal) / 2;
  var gutter = 0.0;
  for (final feature in MediaQuery.displayFeaturesOf(context)) {
    final bounds = feature.bounds;
    if ((feature.type == DisplayFeatureType.fold || feature.type == DisplayFeatureType.hinge) &&
        bounds.height > bounds.width &&
        bounds.height > size.height / 2) {
      gutter = math.max(gutter, (bounds.center.dx - centre).abs() + bounds.width / 2);
    }
  }
  return gutter;
}

/// How a page turns: curling over like paper, sliding, or at once.
enum PageTurn {
  curl('Curl'),
  slide('Slide'),
  none('Instant');

  const PageTurn(this.label);
  final String label;

  static PageTurn byName(String? name) => values.where((t) => t.name == name).firstOrNull ?? curl;
}

/// The first line's indent, as a share of the text size.
const indentEm = 1.6;
const _tightIndentEm = 1.0;

/// The gap after a paragraph: a line's breath when spaced, a hair when
/// indented (the indent marks the new paragraph), and none on tight pages,
/// whose lines stand level across the two.
double paragraphGap(PageLook look) => look.tight
    ? 0
    : look.indent
        ? 2
        : look.textScaler.scale(look.text.fontSize ?? 19) * 0.8;

/// The space over a heading among paragraphs and under it. With none between
/// tight paragraphs, most of it goes over it: it belongs to what follows.
double headingAbove(PageLook look) => look.tight ? 20 : 12;
double headingBelow(PageLook look) => look.tight ? 8 : 18;

enum _Kind { label, title, text, picture, table }

/// One piece of a page: a window onto an item's laid-out text from [top]
/// for [height], some of a table's rows, or a whole picture, title or
/// chapter label.
class _Piece {
  const _Piece(this.kind, this.item, this.top, this.height,
      {this.gapAfter = 0,
      this.over = 0,
      this.inTop = 0,
      this.inFoot = 0,
      this.first = true,
      this.last = true,
      this.rows,
      this.from = 0,
      this.off = 0,
      this.under = 0});
  final _Kind kind;
  final int item;
  final double top;
  final double height;
  final double gapAfter;

  /// The space round it that how it is set apart asks for ([Apart]), as much
  /// of it as is on this page.
  final double over;
  final double inTop;
  final double inFoot;

  /// Whether the item's first line is in it, and its last.
  final bool first;
  final bool last;

  /// The rows of a table: from, and to.
  final (int, int)? rows;

  /// Which of the item's settings it is a window onto (see [_PagedBookState._lay]).
  final int from;
  final double off;

  /// The space over it that keeps it clear of [PagedBook.corner].
  final double under;

  double get all => under + over + inTop + height + inFoot;
}

class _Page {
  _Page(this.chapter, this.pieces, this.firstUnit, this.lastUnit, this.startItem, this.startOffset);
  final int chapter;
  final List<_Piece> pieces;

  /// The sentence the page opens with (one carried over from the page
  /// before counts as this page's when it starts here).
  final int firstUnit;

  /// The sentence its last line ends in (carried on to the next page, it
  /// counts for both).
  final int lastUnit;

  /// Where its first line begins: an item, and the offset in its block's
  /// text (0 unless the page opens partway through a paragraph).
  final int startItem;
  final int startOffset;
}

/// An item laid out once at the column's width: the painter and the tops
/// of its lines.
class _Laid {
  _Laid(this.painter, this.lineTops, this.shift,
      {this.from = 0, this.hyphenated, this.hyphen, this.spots = const []});
  final TextPainter painter;

  /// Where in the block's text it begins: past 0 for the rest of a paragraph
  /// whose first lines stand beside [PagedBook.corner].
  final int from;

  /// Top of each line, then the bottom of the last.
  final List<double> lineTops;

  /// Characters before the block's own text (1 for an indent's placeholder).
  final int shift;

  /// The text as set with soft hyphens, when hyphenated: offsets in the
  /// painter go through it to the block's text and back.
  final Hyphenated? hyphenated;

  /// The hyphens drawn where lines break at a soft hyphen, and "-" in the
  /// text's type.
  final TextPainter? hyphen;
  final List<HyphenSpot> spots;

  /// Offset [o] of the block's text, in the painter's.
  int toPainter(int o) {
    final s = math.max(0, o - from);
    return shift + (hyphenated?.shown(s) ?? s);
  }

  /// Offset [p] of the painter's text, in the block's.
  int toText(int p) {
    final s = math.max(0, p - shift);
    return from + (hyphenated?.unshown(s) ?? s);
  }
}

/// Moves the paged book from outside: to a sentence, or a page on or back.
class PagedController {
  _PagedBookState? _state;

  /// Show the page with sentence [unit]. With [at] (the offset of the word
  /// being read in the sentence), the page that word is on: the voice is
  /// followed word by word, and the page turns as it reads onto the next.
  /// With [opening], the first words of a chapter are shown from its first
  /// page, its title and pictures there, wherever the words begin.
  void showUnit(int unit, {bool animate = true, int? at, bool opening = false}) =>
      _state?._showUnit(unit, animate: animate, at: at, opening: opening);

  /// A page on (1) or back (-1), as by the reader's hand.
  void turn(int delta) => _state?._turn(delta);

  /// The sentences on the page shown (both pages, in a spread): the first,
  /// and the one after the last. A sentence carried over a page's end is
  /// the next page's. Null before the first page is laid out.
  (int, int)? get range => _state?._range();

  /// The chapters whose pages or painters are kept just now: those near the
  /// page shown, never every chapter turned through.
  @visibleForTesting
  Set<int> get keptChapters => _state?._kept ?? const {};
}

/// The book in pages, a chapter at a time: each chapter is cut into pages
/// of whole lines when it is reached (a 3,000-chapter web novel costs no
/// more than a short story), and the place is a sentence, never a page
/// number, so a new size or font or a turn of the phone keeps it.
class PagedBook extends StatefulWidget {
  const PagedBook({
    super.key,
    required this.layout,
    required this.look,
    required this.controller,
    required this.startUnit,
    required this.marked,
    required this.word,
    required this.chapterName,
    required this.onPage,
    required this.onTapMiddle,
    required this.onHold,
    this.drag,
    required this.pictureOf,
    this.chapterLabel,
    this.turn = PageTurn.curl,
    this.spread = false,
    this.gutter = 0,
    this.vertical = false,
    this.paper = const BoxDecoration(),
    this.scene,
    this.sceneWash,
    this.oneSheet,
    this.crease,
    this.spiral,
    this.tapToTurn = true,
    this.endButton,
    this.topInset = 0,
    this.bottomInset = 0,
    this.footNumbers = true,
    this.marks,
    this.highlights,
    this.onLink,
    this.onTapText,
    this.corner,
    this.leaveOut = const {},
    this.textDirection = TextDirection.ltr,
    this.dim,
  });

  final ReadingLayout layout;
  final PageLook look;

  /// How far the page is dimmed round the sentence being read (0 to 1, see
  /// lit_words.dart); null for never.
  final ValueListenable<double>? dim;

  /// The book's own: an Arabic or Hebrew book is set and turned right to left.
  final TextDirection textDirection;
  final PagedController controller;
  final int startUnit;

  /// The sentence washed on the page (-1 for none), and the word under the
  /// voice.
  final ValueListenable<int> marked;
  final ValueListenable<WordMark> word;

  final String Function(int chapter) chapterName;

  /// "CHAPTER 3", or null when the title carries its number.
  final String? Function(int chapter)? chapterLabel;

  /// A page came to rest: its first sentence, and whether the reader
  /// turned to it (rather than the voice or a jump).
  final void Function(int unit, {required bool byHand}) onPage;
  final VoidCallback onTapMiddle;

  /// Press and hold on text: the item and the offset in its block's text.
  final void Function(int item, int offset) onHold;

  /// Held and drawn over words: those are to be kept. Null takes no drawing.
  final WordDrag? drag;

  /// A picture block drawn in [size].
  final Widget Function(Block block, Size size) pictureOf;

  final PageTurn turn;

  /// Two pages side by side, as an open book (a wide screen).
  final bool spread;
  final double gutter;
  final bool vertical;

  /// The page's paper: a turning page must hide the one under it.
  final BoxDecoration paper;

  /// A scene's ground that curled pages lie on instead of [paper], with
  /// [sceneWash] over it ("Scene behind the page"; see PageCurl.scene).
  final Decoration? scene;
  final Color? sceneWash;

  /// As [PageCurl.oneSheet]: what of the screen is outside the book, when its
  /// paper lies over two pages as one.
  final EdgeInsets? oneSheet;

  /// The shade of the binding between two open pages.
  final Color? crease;

  /// The wire of a spiral binding across [crease] (the Notebook paper).
  final Color? spiral;
  final bool tapToTurn;

  /// The page after the last chapter here (a web novel's next chapter, an
  /// article marked as finished).
  final Widget? endButton;

  /// Room kept clear at the top and foot, under the reader's bars.
  final double topInset;
  final double bottomInset;

  /// Whether tight pages have their numbers in the line at their foot; not
  /// when buttons fill it.
  final bool footNumbers;

  /// Sentences with a bookmark: a page holding one shows a ribbon.
  final ValueListenable<Set<int>>? marks;

  /// Saved quotes by sentence, washed in their colours (painted only: the
  /// pages are cut the same with or without them).
  final ValueListenable<QuotesOn>? highlights;

  /// A tap on words of a block that are a link; null draws and takes none.
  final void Function(Block block, TextLink link)? onLink;

  /// A tap on text that is read aloud, as [onHold] has it; null leaves it to
  /// turn the page or bring the bars.
  final void Function(int item, int offset)? onTapText;

  /// The top right corner that something laid over the pages takes, a video
  /// playing there: every page keeps clear of it (the right-hand one, where
  /// two lie open), its lines shorter beside it. For left to right books, and
  /// not for pictures and tables, which begin under it.
  final Size? corner;

  /// Items not shown, for as long as the book is open: the picture of a video
  /// that is playing in the [corner].
  final Set<int> leaveOut;

  @override
  State<PagedBook> createState() => _PagedBookState();
}

class _PagedBookState extends State<PagedBook> {
  ReadingLayout get _l => widget.layout;

  /// Pages of the chapters near the page shown, cut for the current size
  /// and look, and their paragraphs' painters (see [_trim]).
  final _cut = <int, List<_Page>>{};
  final _laid = <(int, int, double), _Laid>{};
  final _tables = <int, LaidTable>{};
  Object? _cutFor;

  /// Chapters either side of the one shown whose pages are kept: the row
  /// shows the one before and the one after, and one more each way is a
  /// turn back and forth for nothing.
  static const _near = 2;

  late int _chapter = _l.chapterOfUnit(widget.startUnit);
  PageController? _pages;
  final _curl = CurlController();

  /// A new row (another chapter, or a new size): the page view or the
  /// curl is made afresh at its index, in the same frame.
  Object _row = Object();
  int _index = 0;
  bool _turningByHand = false;
  Size _size = Size.zero;

  /// Set when a page is to be shown once the size is known.
  int? _pendingUnit;

  /// The sentence the page shown is kept at: the one being read, or the
  /// first of the page turned to. A new size, look or spread cuts new
  /// pages, and the page that has it is shown.
  int? _anchor;

  /// The size, look and spread the page shown was found for.
  Object? _cutAt;

  /// The look the pages are cut and painted with: [PagedBook.look], except
  /// while the reader is still changing it (a text size tapped up and up):
  /// the first change is cut at once, later ones once they stop for
  /// [lookQuiet], so each tap does not cut the chapter again.
  late PageLook _look = widget.look;
  Timer? _lookTimer;
  bool _lookWaiting = false;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _pendingUnit = widget.startUnit;
  }

  void _takeLook() {
    if (widget.look.key == _look.key) {
      // Colours only (or back to the look shown): painted at once.
      _look = widget.look;
      _lookWaiting = false;
      return;
    }
    if (_lookTimer == null) {
      _look = widget.look;
    } else {
      _lookWaiting = true;
      _lookTimer!.cancel();
    }
    _lookTimer = Timer(lookQuiet, () {
      _lookTimer = null;
      if (!_lookWaiting || !mounted) return;
      _lookWaiting = false;
      setState(() => _look = widget.look);
    });
  }

  @override
  void didUpdateWidget(PagedBook old) {
    super.didUpdateWidget(old);
    if (!identical(old.look, widget.look)) _takeLook();
    if (old.controller != widget.controller) {
      old.controller._state = null;
      widget.controller._state = this;
    }
    if (old.layout != widget.layout) {
      _forget();
      // A sentence asked for past the chapters it had: shown now it has
      // them (see _showUnit).
      final pending = _pendingUnit;
      if (pending != null && _pages != null) {
        _pendingUnit = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showUnit(pending);
        });
      }
    }
  }

  @override
  void dispose() {
    if (widget.controller._state == this) widget.controller._state = null;
    _pages?.dispose();
    _lookTimer?.cancel();
    _forgetLaid();
    super.dispose();
  }

  void _forgetLaid() {
    for (final l in _laid.values) {
      l.painter.dispose();
    }
    _laid.clear();
    for (final t in _tables.values) {
      t.dispose();
    }
    _tables.clear();
  }

  void _forget() {
    _forgetLaid();
    _cut.clear();
  }

  /// Let go of chapters far from the one shown, and their painters: read
  /// through, a long book kept every page it had been through all session.
  /// One come back to is cut again. Run once a new row is on screen, so no
  /// page still drawn loses its painter.
  void _trim() {
    final c = _chapter;
    _cut.removeWhere((k, _) => (k - c).abs() > _near);
    _laid.removeWhere((k, laid) {
      final far = (_l.items[k.$1].chapter - c).abs() > _near;
      if (far) laid.painter.dispose();
      return far;
    });
    _tables.removeWhere((i, table) {
      final far = (_l.items[i].chapter - c).abs() > _near;
      if (far) table.dispose();
      return far;
    });
  }

  Set<int> get _kept => {..._cut.keys, for (final k in _laid.keys) _l.items[k.$1].chapter};

  // ------------------------------------------------------------- geometry

  bool get _rtl => widget.textDirection == TextDirection.rtl;

  bool get _tight => _look.tight && widget.spread;
  double get _leafWidth => widget.spread ? _size.width / 2 : _size.width;

  /// The margins of page [side] of the two open, or of the one.
  ({double start, double end}) _sidesOf(int side) =>
      _look.leafSides(_leafWidth, side: widget.spread ? side : null, gutter: widget.gutter);
  double get _columnWidth {
    final sides = _sidesOf(0);
    return math.max(1, _leafWidth - sides.start - sides.end);
  }

  /// How item [i] is set apart (a list, a box), and the width its own words
  /// are left.
  Apart? _apart(int i) => apartOf(_l, i, _look, _columnWidth);
  double _widthOf(int i) => _apart(i)?.inside(_columnWidth) ?? _columnWidth;

  /// What [PagedBook.corner] takes of page [k] of a chapter: off its lines'
  /// length, down to its foot. Null when it takes nothing.
  ({double off, double foot})? _cornerOf(int k) {
    final corner = widget.corner;
    if (corner == null || (widget.spread && k.isEven)) return null;
    final off = corner.width - _sidesOf(1).end;
    final foot = corner.height - _top;
    return off <= 0 || foot <= 0 ? null : (off: off, foot: foot);
  }

  /// Whether lines [off] shorter are still long enough to read: ten letters'
  /// height, some twenty letters (a little less where long words are broken).
  /// Else the text begins under the corner.
  bool _roomBeside(double off) =>
      _columnWidth - off >= _look.textScaler.scale(_look.text.fontSize ?? 19) * (_tight ? 9 : 10);

  // Tight pages have their numbers beside the player, not over it.
  double get _headBand => _tight ? 22 : 30;
  double get _footBand => _tight ? 0 : 30;
  double get _top => widget.topInset + _headBand;
  double get _foot => widget.bottomInset + _footBand;
  double get _pageHeight => math.max(160, _size.height - _top - _foot);

  // ------------------------------------------------------------ cutting

  int _chapterEnd(int c) => c + 1 < _l.chapters.length ? _l.chapterFirstItem[c + 1] : _l.items.length;

  LaidTable _table(int i) =>
      _tables[i] ??= LaidTable(_l.items[i].block!.look, _look, _widthOf(i), rtl: _rtl);

  bool _isTable(int i) => _l.items[i].block?.role == BlockRole.grid;

  /// Tops of the lines (or the rows) of item [i], and the bottom of the last;
  /// null for a picture.
  List<double>? _topsOf(int i) => _l.items[i].isImage ? null : (_isTable(i) ? _table(i).tops : _lay(i).lineTops);

  /// Item [i] set in lines: the whole of it, or its text on from the letter
  /// [from]; at the column's width, or [off] less than it.
  _Laid _lay(int i, {int from = 0, double off = 0}) => _laid[(i, from, off)] ??= () {
        final look = _look;
        final item = _l.items[i];
        final chapterStart = i == _l.chapterFirstItem[item.chapter];
        final boxTitle = item.block?.look.boxTitle ?? false;
        final width = _widthOf(i) - off;
        final TextStyle style;
        String text;
        var shift = 0;
        final spans = <InlineSpan>[];
        if (item.isTitle) {
          style = look.title;
          text = item.title ?? '';
        } else if (item.displayOnly) {
          // A note (or a caption): shown in smaller type, never read aloud.
          style = noteStyle(look);
          text = shownText(item.block!);
        } else {
          final heading = item.block!.role == BlockRole.heading;
          style = heading
              ? (chapterStart ? look.chapterHeading : look.heading)
              : boxTitle
                  ? boxTitleStyle(look)
                  : look.text;
          text = shownText(item.block!);
          if (from == 0 && look.indent && indentedAt(_l, i)) {
            shift = 1;
            spans.add(const WidgetSpan(child: SizedBox.shrink()));
          }
        }
        text = text.substring(math.min(from, text.length));
        final heading = !item.isTitle && item.block!.role == BlockRole.heading;
        // A poem's lines end where its writer ended them.
        final lined = item.block?.look.lines.isNotEmpty ?? false;
        final justify = look.justify && !heading && !item.isTitle && !boxTitle && !lined;
        // Justified body text is hyphenated when the book's language has
        // patterns: set with soft hyphens, a hyphen's width kept free at
        // the lines' ends for the hyphen drawn where one breaks. In a tight
        // page's narrow columns so are the long words of text with a ragged
        // edge, whose lines take the whole width.
        final ragged = look.tight && !justify && !heading && !item.isTitle && !boxTitle && !lined;
        final hyphenator = (justify || ragged) && !item.displayOnly && !_rtl ? look.hyphenator : null;
        var hyphenated = hyphenator?.hyphenate(text, longOnly: ragged);
        final hyphen = hyphenator == null ? null : hyphenPainter(style, look.textScaler);
        TextPainter layOut(String shown) {
          final tp = TextPainter(
            text: TextSpan(style: style, children: [...spans, TextSpan(text: shown)]),
            textDirection: widget.textDirection,
            textAlign: justify ? TextAlign.justify : TextAlign.start,
            textScaler: look.textScaler,
          );
          if (shift > 0) {
            final size = look.textScaler.scale(look.text.fontSize ?? 19) * (look.tight ? _tightIndentEm : indentEm);
            tp.setPlaceholderDimensions([
              PlaceholderDimensions(size: Size(size, 1), alignment: PlaceholderAlignment.bottom),
            ]);
          }
          tp.layout(maxWidth: math.max(40, width - (ragged ? 0 : hyphen?.width ?? 0)));
          return tp;
        }

        final TextPainter tp;
        var spots = const <HyphenSpot>[];
        if (hyphenated != null && hyphen != null) {
          final set = setHyphenated(hyphenated,
              layOut: layOut, hyphen: hyphen, lead: shift, ragged: ragged ? width : null);
          tp = set.painter;
          spots = set.spots;
          hyphenated = set.text;
        } else {
          tp = layOut(text);
        }
        final tops = <double>[0];
        for (final m in tp.computeLineMetrics()) {
          tops.add(tops.last + m.height);
        }
        // The painter's own height is the truth for the last line.
        if (tops.length > 1) tops[tops.length - 1] = tp.height;
        return _Laid(tp, tops, shift,
            from: from,
            hyphenated: hyphenated != null && !hyphenated.isPlain ? hyphenated : null,
            hyphen: spots.isEmpty ? null : hyphen,
            spots: spots);
      }();

  _Laid _layOf(_Piece p) => _lay(p.item, from: p.from, off: p.off);

  /// The unit whose text holds [offset] of item [i]'s block.
  int _unitAt(int i, int offset) {
    final item = _l.items[i];
    var unit = item.firstUnit;
    for (var u = item.firstUnit; u < item.firstUnit + item.unitCount; u++) {
      if (_l.unitOffset[u] <= offset) unit = u;
    }
    return unit;
  }

  Size _pictureSize(int item) {
    final b = _l.items[item].block!;
    final iw = (b.imageWidth ?? 1).toDouble(), ih = (b.imageHeight ?? 1).toDouble();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    var w = math.min(_widthOf(item), iw / dpr * 2.2);
    var h = w * ih / iw;
    // On one page with the headings over it and its caption, as far as that
    // leaves it most of the page.
    // One of a video filmed upright leaves room for the text.
    final most = b.links.isNotEmpty
        ? _pageHeight * 0.55
        : math.max(_pageHeight * 0.6, _pageHeight - 28 - _besidePicture(item));
    if (h > most) {
      w = w * most / h;
      h = most;
    }
    return Size(w, h);
  }

  List<_Page> _pagesOf(int c) {
    final key = Object.hash(_look.key, _size, widget.spread, widget.gutter, widget.textDirection, widget.corner);
    if (_cutFor != key) {
      _forget();
      _cutFor = key;
    }
    return _cut[c] ??= _cutChapter(c);
  }

  /// What stands with picture [i]: the headings right over it, and its caption.
  double _besidePicture(int i) {
    final c = _l.items[i].chapter;
    var room = _captionUnder(i, _chapterEnd(c), _apart(i)?.gap ?? 0);
    for (var j = i - 1; j >= _l.chapterFirstItem[c] && _isHeading(j); j--) {
      room += _headingRoom(j);
    }
    return room;
  }

  bool _isHeading(int i) => _l.items[i].isTitle || _l.items[i].block?.role == BlockRole.heading;

  /// The space under heading [i], when it is not set apart: a chapter's own
  /// keeps its room.
  double _under(int i) =>
      i == _l.chapterFirstItem[_l.items[i].chapter] || _l.items[i].isTitle ? 18 : headingBelow(_look);

  /// Heading [i] with the space above it and below.
  double _headingRoom(int i) => headingAbove(_look) + _lay(i).lineTops.last + (_apart(i)?.gap ?? _under(i));

  /// The least of item [i] that has to stand on the page of a heading over
  /// it: two lines, a table's first rows, a picture and its caption; under
  /// another heading, what that has to have.
  double _leastOf(int i, int to) {
    if (i >= to) return 0;
    if (widget.leaveOut.contains(i)) return _leastOf(i + 1, to);
    final item = _l.items[i];
    if (item.isImage) return _pictureSize(i).height + 28 + _captionUnder(i, to, _apart(i)?.gap ?? 0);
    if (_isHeading(i)) return _headingRoom(i) + _leastOf(i + 1, to);
    final tops = _topsOf(i)!;
    return tops[math.min(_isTable(i) ? math.max(2, item.block!.look.heads + 1) : 2, tops.length - 1)];
  }

  /// The room the caption under picture or table [i] takes, [gap] below it: 0
  /// when none follows before [to].
  double _captionUnder(int i, int to, double gap) {
    if (i + 1 >= to || _l.items[i + 1].block?.role != BlockRole.caption) return 0;
    final apart = _apart(i + 1);
    return gap + (apart?.over ?? 0) + (apart?.top ?? 0) + _lay(i + 1).lineTops.last + (apart?.bottom ?? 0);
  }

  List<_Page> _cutChapter(int c) {
    final look = _look;
    final height = _pageHeight;
    final pages = <_Page>[];
    var pieces = <_Piece>[];
    var y = 0.0;
    var first = -1;
    var last = -1;
    var startOffset = 0;
    void close() {
      if (pieces.isEmpty) return;
      final firstItem = pieces.first.item;
      final opens = first >= 0 ? first : _l.items[firstItem].firstUnit;
      pages.add(_Page(c, pieces, opens, last >= opens ? last : opens, firstItem, startOffset));
      pieces = [];
      y = 0;
      first = -1;
      last = -1;
      startOffset = 0;
    }

    void place(_Piece p, {int unit = -1, int lastUnit = -1, int at = 0}) {
      if (pieces.isEmpty) startOffset = at;
      if (first < 0 && unit >= 0) first = unit;
      if (lastUnit >= 0) last = lastUnit;
      pieces.add(p);
      y += p.all + p.gapAfter;
    }

    // How the next lines keep clear of the corner: begun [under] it, or [off]
    // the length of those beside it, whose tops are over its [foot]. What is
    // [whole] (a table, a box) always goes under it.
    ({double under, double off, double foot}) besideCorner(double before, {bool whole = false}) {
      final corner = _cornerOf(pages.length);
      if (corner == null || y + before >= corner.foot) return (under: 0, off: 0, foot: 0);
      return whole || !_roomBeside(corner.off)
          ? (under: corner.foot - y, off: 0, foot: 0)
          : (under: 0, off: corner.off, foot: corner.foot);
    }

    final from = _l.chapterFirstItem[c], to = _chapterEnd(c);
    // A chapter opens with its label, as on the scrolling page.
    final label = _l.chapters.length > 1 ? widget.chapterLabel?.call(c) : null;
    final labelHeight = _labelHeight(label);
    if (labelHeight > 0) {
      final beside = besideCorner(0);
      place(_Piece(_Kind.label, from, 0, labelHeight, off: beside.off, under: beside.under));
    }
    for (var i = from; i < to; i++) {
      if (widget.leaveOut.contains(i)) continue;
      final item = _l.items[i];
      final apart = _apart(i);
      // Clear space only between what is on one page, not at its top.
      double over() => y > 0 ? apart?.over ?? 0 : 0;
      final inTop = apart?.top ?? 0, inFoot = apart?.bottom ?? 0;
      if (item.isImage) {
        final size = _pictureSize(i);
        final h = size.height + 28;
        // With its caption, where one page holds the two.
        final all = inTop + h + inFoot;
        final both = all + _captionUnder(i, to, apart?.gap ?? 0);
        // (Made to fill what the headings over it leave, it is not turned
        // away for the last of a sum's decimals.)
        final under = besideCorner(0, whole: true).under;
        if (y + under + over() + (both <= height ? both : all) > height + 0.5 && pieces.isNotEmpty) close();
        place(
            _Piece(_Kind.picture, i, 0, h,
                over: over(),
                inTop: inTop,
                inFoot: inFoot,
                gapAfter: apart?.gap ?? 0,
                under: besideCorner(0, whole: true).under),
            unit: item.firstUnit < _l.units.length ? item.firstUnit : -1);
        continue;
      }
      if (_isTable(i)) {
        final tops = _table(i).tops;
        final rows = tops.length - 1;
        // Whole on the next page rather than cut, or parted from its caption,
        // when it fits one and no more than half of this is left empty.
        final alone = inTop + tops.last + inFoot;
        final both = alone + _captionUnder(i, to, apart?.gap ?? paragraphGap(look));
        final all = both <= height ? both : alone;
        if (all <= height && y + over() + all > height && y >= height / 2) close();
        // Else cut between its rows.
        for (var a = 0; a < rows;) {
          final under = besideCorner(0, whole: true).under;
          final before = under + (a == 0 ? over() + inTop : 0.0);
          var b = a;
          while (b < rows && y + before + tops[b + 1] - tops[a] + (b + 1 == rows ? inFoot : 0) <= height) {
            b++;
          }
          // Its headings go with a row under them.
          if (b < rows && a == 0 && b <= item.block!.look.heads && pieces.isNotEmpty) b = a;
          if (b == a) {
            if (pieces.isNotEmpty) {
              close();
              continue;
            }
            b = a + 1;
          }
          final whole = b == rows;
          place(_Piece(_Kind.table, i, tops[a], tops[b] - tops[a],
              rows: (a, b),
              first: a == 0,
              last: whole,
              over: a == 0 ? over() : 0,
              inTop: a == 0 ? inTop : 0,
              inFoot: whole ? inFoot : 0,
              under: under,
              gapAfter: whole ? apart?.gap ?? paragraphGap(look) : 0));
          a = b;
          if (!whole) close();
        }
        continue;
      }
      final heading = item.isTitle || item.block!.role == BlockRole.heading;
      final chapterStart = i == _l.chapterFirstItem[item.chapter];
      final above = heading && !chapterStart && !item.isTitle ? headingAbove(look) : 0.0;
      // (Tight paragraphs have none between them, and a caption or a note is
      // no paragraph of the text's.)
      final gap = apart?.gap ??
          (heading
              ? _under(i)
              : look.tight && item.displayOnly
                  ? look.textScaler.scale(look.text.fontSize ?? 19) * 0.5
                  : paragraphGap(look));
      if (heading) {
        final tops = _lay(i).lineTops;
        // A heading stays with what follows it: never last on a page.
        final h = above + tops.last;
        final least = _leastOf(i + 1, to);
        // What no page has room for is not waited for.
        final needs = h + gap + (h + gap + least <= height ? least : 0);
        if (y + needs > height && pieces.isNotEmpty) close();
        // Its space above only between paragraphs, not at a page's top.
        final pad = y > 0 ? above : 0.0;
        final beside = besideCorner(pad + over() + inTop, whole: apart != null);
        place(
            _Piece(item.isTitle ? _Kind.title : _Kind.text, i, -pad, _lay(i, off: beside.off).lineTops.last + pad,
                gapAfter: gap, over: over(), inTop: inTop, inFoot: inFoot, off: beside.off, under: beside.under),
            unit: item.isTitle ? -1 : item.firstUnit,
            lastUnit: item.isTitle || item.unitCount == 0 ? -1 : item.firstUnit + item.unitCount - 1);
        continue;
      }
      bool note(int j) => j >= from && j < to && _l.items[j].block?.role == BlockRole.footnote;
      final overNotes = note(i) && _lay(i).lineTops.length == 2 && !note(i - 1) && note(i + 1);
      if ((overNotes || (apart != null && apart.title)) && pieces.isNotEmpty && i + 1 < to) {
        // Nor is what a box is called, without some of the box; nor "Notes",
        // without the first of them.
        final next = _topsOf(i + 1);
        final needs = over() + inTop + _lay(i).lineTops.last + gap + (next == null ? 0 : next[math.min(2, next.length - 1)]);
        if (y + needs > height) close();
      }
      // Set at the column's width, or less beside the corner: past its foot
      // (or on a new page, beside it again) the rest of the paragraph is set
      // afresh, from the line [a] reached.
      var off = besideCorner(over() + inTop, whole: apart != null).off;
      var laid = _lay(i, off: off);
      var a = 0;
      while (true) {
        final opens = laid.from == 0 && a == 0;
        var before = opens ? over() + inTop : 0.0;
        final beside = besideCorner(before, whole: apart != null);
        before += beside.under;
        // A line begins at its left edge, or its right in a right-to-left book.
        final width = _widthOf(i) - off;
        final lineStart = _rtl ? width - 1 : 1.0;
        final lineEnd = _rtl ? 1.0 : width - 1;
        final at = a == 0
            ? laid.from
            : laid.toText(laid.painter.getPositionForOffset(Offset(lineStart, laid.lineTops[a] + 1)).offset);
        if (beside.off != off) {
          off = beside.off;
          laid = _lay(i, from: at, off: off);
          a = 0;
          continue;
        }
        final tops = laid.lineTops;
        final lines = tops.length - 1;
        if (lines == 0) break;
        var b = a;
        while (b < lines &&
            y + before + (tops[b + 1] - tops[a]) + (b + 1 == lines ? inFoot : 0) <= height &&
            (off == 0 || y + before + (tops[b] - tops[a]) < beside.foot)) {
          b++;
        }
        if (b == a) {
          if (pieces.isNotEmpty) {
            close();
            continue;
          }
          b = a + 1; // A line taller than the page: it goes alone.
        }
        final whole = b == lines;
        // A note holds no sentence: a page of notes claims none.
        final silent = item.displayOnly;
        final unit = silent ? -1 : (opens ? item.firstUnit : _unitAt(i, at));
        // The sentence the last line here ends in.
        final ends = silent
            ? -1
            : whole
                ? item.firstUnit + item.unitCount - 1
                : _unitAt(i, laid.toText(laid.painter.getPositionForOffset(Offset(lineEnd, tops[b] - 1)).offset));
        place(
            _Piece(_Kind.text, i, tops[a], tops[b] - tops[a],
                gapAfter: whole ? gap : 0,
                first: opens,
                last: whole,
                over: opens ? over() : 0,
                inTop: opens ? inTop : 0,
                inFoot: whole ? inFoot : 0,
                from: laid.from,
                off: off,
                under: beside.under),
            unit: unit,
            lastUnit: ends,
            at: at);
        if (whole) break;
        a = b;
        // Stopped at the page's foot, or only at the corner's.
        if (off == 0) close();
      }
    }
    close();
    if (pages.isEmpty) {
      pages.add(_Page(c, const [], _l.chapterFirstUnit[c], _l.chapterFirstUnit[c], _l.chapterFirstItem[c], 0));
    }
    return pages;
  }

  double _labelHeight(String? label) {
    if (label == null) return 0;
    final tp = TextPainter(
      text: TextSpan(text: label, style: _look.label),
      textDirection: TextDirection.ltr,
      textScaler: _look.textScaler,
    )..layout();
    final h = tp.height + 8 + 12;
    tp.dispose();
    return h;
  }

  /// The page of chapter [c] that sentence [unit] is on.
  int _pageOfUnit(List<_Page> pages, int unit) {
    var p = 0;
    for (var k = 0; k < pages.length; k++) {
      if (pages[k].firstUnit <= unit) p = k;
    }
    return p;
  }

  /// The page of chapter [c] that offset [offset] of item [item]'s text is
  /// on: the last page beginning at or before it.
  int _pageOfPlace(List<_Page> pages, int item, int offset) {
    var p = 0;
    for (var k = 0; k < pages.length; k++) {
      final s = pages[k];
      if (s.startItem < item || (s.startItem == item && s.startOffset <= offset)) p = k;
    }
    return p;
  }

  // ------------------------------------------------------------- turning

  /// Pages shown at once: two side by side in a spread.
  int get _per => widget.spread ? 2 : 1;
  int _itemsIn(int c) => (_pagesOf(c).length + _per - 1) ~/ _per;
  int _itemOf(int c, int unit) => _pageOfUnit(_pagesOf(c), unit) ~/ _per;

  /// The same, where a chapter's first words are looked for at its opening.
  int _openingOf(int c, int unit) => unit == _l.chapterFirstUnit[c] ? 0 : _itemOf(c, unit);

  /// Items laid out in a row: the last of the chapter before, this
  /// chapter's, and the first of the next (or the way on). Turning onto
  /// either edge moves to that chapter once the page comes to rest.
  bool get _hasBefore => _chapter > 0;
  bool get _hasNext => _chapter + 1 < _l.chapters.length;
  bool get _hasEnd => !_hasNext && widget.endButton != null;
  int get _before => _hasBefore ? 1 : 0;
  int get _count => _before + _itemsIn(_chapter) + (_hasNext || _hasEnd ? 1 : 0);

  void _ensureController(int index) {
    if (_pages == null) {
      _pages = PageController(initialPage: index);
      _index = index;
    }
  }

  /// Show chapter [c] at item [index] of its row. The row is made afresh
  /// (keyed by [_row]) on a new controller, so it opens there in the same
  /// frame: a jump on the old one showed the wrong page for a frame.
  void _moveTo(int c, int index) {
    final old = _pages;
    setState(() {
      _chapter = c;
      _index = index;
      _pages = PageController(initialPage: index);
      _row = Object();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old?.dispose();
      if (mounted) _trim();
    });
  }

  void _showUnit(int unit, {bool animate = true, int? at, bool opening = false}) {
    // Not laid out yet; or past these chapters (a web novel's next ones,
    // joined on to the reading before these pages are built with them,
    // with the screen off): shown once they are.
    if (_size == Size.zero || _pages == null || unit >= _l.units.length) {
      _pendingUnit = unit;
      return;
    }
    _anchor = unit;
    final c = _l.chapterOfUnit(unit);
    // The voice reading on into the next chapter turns onto its first page,
    // already at the row's end, as a hand would.
    final onward = at != null && c == _chapter + 1 && _followed(c, unit, at) == 0;
    if (c != _chapter && !onward) {
      _moveTo(c, (c > 0 ? 1 : 0) + (opening ? _openingOf(c, unit) : _itemOf(c, unit)));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _settled(byHand: false);
      });
      return;
    }
    final i = onward
        ? _before + _itemsIn(_chapter)
        : _before +
            (at != null
                ? _followed(c, unit, at)
                : opening
                    ? _openingOf(c, unit)
                    : _itemOf(c, unit));
    if (i == _index) return;
    // A sentence begun on the page before and carried onto this one: the
    // voice starting it here (Play on this page) does not turn back.
    if (at != null && i < _index && _pageAt(_index)?.firstUnit == unit) return;
    final near = (i - _index).abs() == 1;
    _turningByHand = false;
    if (widget.turn == PageTurn.curl) {
      _curl.turnTo(i, animate: animate && near);
      return;
    }
    final d = Motion.of(context, Motion.standard);
    if (near && widget.turn == PageTurn.slide && d > Duration.zero) {
      unawaited(_pages!.animateToPage(i, duration: d, curve: Motion.out));
    } else {
      _pages!.jumpToPage(i);
    }
  }

  /// The item of chapter [c] holding the word at [at] in sentence [unit].
  int _followed(int c, int unit, int at) =>
      _pageOfPlace(_pagesOf(c), _l.unitItem[unit], _l.unitOffset[unit] + at) ~/ _per;

  void _turn(int delta) {
    if (widget.turn == PageTurn.curl) {
      _curl.step(delta);
      return;
    }
    final p = _pages;
    if (p == null) return;
    final i = (_index + delta).clamp(0, _count - 1);
    if (i == _index) return;
    _turningByHand = true;
    final d = Motion.of(context, Motion.standard);
    if (widget.turn == PageTurn.slide && d > Duration.zero) {
      unawaited(p.animateToPage(i, duration: d, curve: Motion.out));
    } else {
      p.jumpToPage(i);
    }
  }

  /// The page at rest: an edge item becomes its own chapter's, and the
  /// reader hears which sentence the page opens with.
  void _settled({required bool byHand}) {
    if (_hasBefore && _index == 0) {
      final c = _chapter - 1;
      _moveTo(c, (c > 0 ? 1 : 0) + _itemsIn(c) - 1);
    } else if (_hasNext && _index == _before + _itemsIn(_chapter)) {
      _moveTo(_chapter + 1, 1);
    }
    final page = _pageAt(_index);
    if (page != null) {
      // Kept while it is on the page shown, so new cuts find the same
      // sentence again instead of drifting back a page each time.
      final shown = _range();
      final a = _anchor;
      if (a == null || shown == null || a < shown.$1 || a >= shown.$2) _anchor = page.firstUnit;
      widget.onPage(page.firstUnit, byHand: byHand);
    }
    // Cut the chapters either side ahead of time, a frame apart, so
    // turning onto them never waits.
    final c = _chapter;
    Timer(const Duration(milliseconds: 60), () {
      if (!mounted || c != _chapter) return;
      if (_hasBefore) _pagesOf(c - 1);
      Timer(const Duration(milliseconds: 60), () {
        if (mounted && c == _chapter && _hasNext) _pagesOf(c + 1);
      });
    });
  }

  /// The chapter and item at [index] of the row; null for the way on.
  (int, int)? _itemAt(int index) {
    if (index < _before) return _hasBefore ? (_chapter - 1, _itemsIn(_chapter - 1) - 1) : null;
    final k = index - _before;
    if (k < _itemsIn(_chapter)) return (_chapter, k);
    if (_hasNext) return (_chapter + 1, 0);
    return null;
  }

  /// Page [side] (0 left or alone, 1 right) of item [index].
  _Page? _leafPage(int index, int side) {
    final at = _itemAt(index);
    if (at == null) return null;
    final pages = _pagesOf(at.$1);
    final k = at.$2 * _per + side;
    return k < pages.length ? pages[k] : null;
  }

  _Page? _pageAt(int index) => _leafPage(index, 0);

  /// The sentence after [p]'s own: the next page's first (a sentence carried
  /// over a page's end is the next page's, so a bookmark is on one page),
  /// or after the last for a chapter's last page or a sentence longer than
  /// a page.
  int _endOf(_Page p) {
    final pages = _pagesOf(p.chapter);
    final k = pages.indexOf(p);
    if (k >= 0 && k + 1 < pages.length && pages[k + 1].firstUnit > p.firstUnit) return pages[k + 1].firstUnit;
    return p.lastUnit + 1;
  }

  (int, int)? _range() {
    if (_size == Size.zero) return null;
    final a = _leafPage(_index, 0);
    if (a == null) return null;
    final b = widget.spread ? (_leafPage(_index, 1) ?? a) : a;
    return (a.firstUnit, _endOf(b));
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: widget.textDirection,
        child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          final cut = Object.hash(_look.key, size, widget.spread, widget.gutter, widget.textDirection, widget.corner);
          if (cut != _cutAt) {
            _cutAt = cut;
            _size = size;
            // A new size, look or spread cuts new pages; the page keeps its
            // sentence. (Asked of the pages after the cut, the old page's
            // number came back, with other text on it.)
            final keep = _pendingUnit ?? _anchor;
            if (keep != null) {
              // Opened, or still on a chapter's first page: that page, though
              // the words begin on one after it (a picture has it).
              final opening = _pages == null || (_index == _before && _chapter == _l.chapterOfUnit(keep));
              _anchor = keep;
              _chapter = _l.chapterOfUnit(keep);
              final i = _before + (opening ? _openingOf(_chapter, keep) : _itemOf(_chapter, keep));
              if (_pages == null) {
                _ensureController(i);
              } else if (i != _index) {
                final old = _pages;
                _index = i;
                _pages = PageController(initialPage: i);
                _row = Object();
                WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
              }
            }
            _pendingUnit = null;
          }
          _ensureController(0);
          if (widget.turn == PageTurn.curl) {
            final curl = PageCurl(
              key: ValueKey(_row),
              controller: _curl,
              itemCount: _count,
              initialIndex: _index,
              leaf: _rtl ? (context, i, side) => _mirror(_leafView(context, i, side)) : _leafView,
              paper: widget.paper,
              scene: widget.scene,
              sceneWash: widget.sceneWash,
              oneSheet: widget.spread ? widget.oneSheet : null,
              spread: widget.spread,
              crease: widget.crease,
              spiral: widget.spiral,
              tapToTurn: widget.tapToTurn,
              onTapMiddle: widget.onTapMiddle,
              onSettled: (i, {required byHand}) {
                _index = i;
                _settled(byHand: byHand);
              },
            );
            // A right-to-left book turns from the left: the curl is mirrored
            // whole, and each page mirrored back so its words read.
            return _turnable(_rtl ? _mirror(curl) : curl);
          }
          return _turnable(NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.depth != 0) return false;
              if (n is ScrollStartNotification && n.dragDetails != null) _turningByHand = true;
              if (n is ScrollEndNotification) {
                final byHand = _turningByHand;
                _turningByHand = false;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _settled(byHand: byHand);
                });
              }
              return false;
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // TalkBack turns pages by the actions in _turnable: its double
              // tap arrives here with no place on the page, read as "back".
              excludeFromSemantics: true,
              onTapUp: (d) {
                final across = d.localPosition.dx / size.width;
                // Back is on the right in a right-to-left book.
                final x = _rtl ? 1 - across : across;
                if (widget.tapToTurn && x < 0.28) {
                  _turn(-1);
                } else if (widget.tapToTurn && x > 0.72) {
                  _turn(1);
                } else {
                  widget.onTapMiddle();
                }
              },
              child: PageView.builder(
                key: ValueKey(_row),
                controller: _pages,
                itemCount: _count,
                scrollDirection: widget.vertical ? Axis.vertical : Axis.horizontal,
                pageSnapping: !widget.vertical,
                physics: widget.vertical
                    ? const ClampingScrollPhysics()
                    : widget.turn == PageTurn.slide
                        ? const PageScrollPhysics()
                        : const InstantPagePhysics(),
                onPageChanged: (i) => _index = i,
                itemBuilder: (context, i) => widget.spread
                    ? Stack(
                        children: [
                          Row(
                            children: [
                              Expanded(child: _leafView(context, i, 0)),
                              Expanded(child: _leafView(context, i, 1)),
                            ],
                          ),
                          if (widget.crease != null)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Center(
                                    child: SizedBox(
                                        width: 68,
                                        child: CustomPaint(painter: Crease(widget.crease!, spiral: widget.spiral)))),
                              ),
                            ),
                        ],
                      )
                    : _leafView(context, i, 0),
              ),
            ),
          ));
        },
      ),
      );

  Widget _mirror(Widget child) => Transform.flip(flipX: true, child: child);

  /// The page turns, and the bars, as TalkBack actions (with the two-finger
  /// swipe): the pages are painted and turned by taps at their sides, which
  /// a screen reader could not reach.
  Widget _turnable(Widget child) => Semantics(
        container: true,
        explicitChildNodes: true,
        onScrollLeft: () => _turn(_rtl ? -1 : 1),
        onScrollRight: () => _turn(_rtl ? 1 : -1),
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Next page'): () => _turn(1),
          const CustomSemanticsAction(label: 'Previous page'): () => _turn(-1),
          const CustomSemanticsAction(label: 'Show the controls'): widget.onTapMiddle,
        },
        child: child,
      );

  /// The words a slice of a paragraph shows, for TalkBack: the page is
  /// painted, and read out only the chapter's name and the page count.
  String _sliceText(_Piece p, _Laid laid) {
    final text = laid.painter.plainText;
    final width = _widthOf(p.item) - p.off;
    final first = Offset(_rtl ? width : 0, p.top + 1);
    final last = Offset(_rtl ? 0 : width, p.top + p.height - 1);
    final s = laid.painter.getPositionForOffset(first).offset.clamp(0, text.length);
    final e = laid.painter.getPositionForOffset(last).offset.clamp(s, text.length);
    // The indent is a placeholder in the painter's text; a hyphenated
    // paragraph's soft hyphens are not the book's.
    final said = withoutSoftHyphens(text.substring(s, e).replaceAll(String.fromCharCode(0xFFFC), '')).trim();
    final mark = p.first ? _l.items[p.item].block?.look.mark : null;
    return mark == null ? said : '$mark $said';
  }

  /// [words], a piece as [_widthOf] has it, with what is drawn beside it and
  /// round it, and the gap after it ([last] on the page has none).
  Widget _setApart(_Piece p, Widget words, {required bool last}) {
    final apart = _apart(p.item);
    final gap = last ? 0.0 : p.gapAfter;
    if (apart == null) return Padding(padding: EdgeInsets.only(bottom: gap), child: words);
    final within = apart.runsOn ? gap : 0.0;
    final style = _l.items[p.item].displayOnly || p.kind != _Kind.text ? _look.text : _layOf(p).painter.text!.style!;
    return Padding(
      padding: EdgeInsets.only(bottom: gap - within),
      child: CustomPaint(
        painter: ApartPainter(
          apart: apart,
          look: _look,
          style: style,
          rtl: _rtl,
          over: p.over,
          top: p.inTop,
          bottom: p.inFoot,
          gap: within,
          first: p.first,
          last: p.last,
        ),
        child: SizedBox(
          width: _columnWidth,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(apart.start, p.over + p.inTop, apart.end, p.inFoot + within),
            child: Align(alignment: AlignmentDirectional.topStart, heightFactor: 1, child: words),
          ),
        ),
      ),
    );
  }

  Widget _leafView(BuildContext context, int index, int side) {
    if (_itemAt(index) == null && _hasEnd) {
      return side == 0 ? Center(child: widget.endButton) : const SizedBox.shrink();
    }
    final page = _leafPage(index, side);
    if (page == null) return const SizedBox.shrink();
    final pages = _pagesOf(page.chapter);
    final number = pages.indexOf(page) + 1;
    final look = _look;
    final (:start, end: past) = _sidesOf(side);
    final tight = _tight;
    final unitsLeft = _wordsLeft(page);
    final minutes = (unitsLeft / _readingWpm).ceil();
    final marks = widget.marks;
    final end = _endOf(page);
    // An article is one chapter: it has none to speak of, and its name stands
    // at the head of its first page already.
    final whole = _l.chapters.length == 1;
    final opening = whole && page.startItem == 0 && page.startOffset == 0;
    final body = Padding(
        padding: EdgeInsetsDirectional.fromSTEB(start, widget.topInset, past, tight ? 0 : widget.bottomInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _headBand,
              child: Container(
                alignment: tight ? AlignmentDirectional.topStart : AlignmentDirectional.centerStart,
                padding: EdgeInsets.only(right: _cornerOf(number - 1)?.off ?? 0),
                // Over the first of two tight pages alone.
                child: Text(opening || tight && side > 0 ? '' : inCapitals(widget.chapterName(page.chapter)),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: look.status),
              ),
            ),
            SizedBox(
              height: _pageHeight,
              child: ClipRect(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  // The last piece's gap is the page's foot, not a gap.
                  children: [
                    for (final p in page.pieces) ...[
                      if (p.under > 0) SizedBox(height: p.under),
                      _pieceView(context, p, last: identical(p, page.pieces.last)),
                    ],
                  ],
                ),
              ),
            ),
            if (tight)
              // In the corners, in line with the player between them; the
              // count is the last one's to give.
              SizedBox(
                height: widget.bottomInset,
                child: !widget.footNumbers
                    ? null
                    : Padding(
                        padding: EdgeInsetsDirectional.only(end: math.max(0, 14 - past)),
                        child: Align(
                          alignment: side == 0 ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
                          child: Text(side == 0 && number < pages.length ? '$number' : '$number / ${pages.length}',
                              maxLines: 1, style: look.status),
                        ),
                      ),
              )
            else
              SizedBox(
                height: _footBand,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        minutes <= 0
                            ? (whole ? 'THE END' : 'END OF CHAPTER')
                            : (whole ? '$minutes MIN LEFT' : '$minutes MIN LEFT IN CHAPTER'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: look.status,
                      ),
                    ),
                    Text('$number / ${pages.length}', style: look.status),
                  ],
                ),
              ),
          ],
        ),
    );
    if (marks == null) return body;
    // A bookmark on this page: a ribbon at its top corner.
    return Stack(
      children: [
        body,
        PositionedDirectional(
          top: widget.topInset,
          end: math.max(0, past - 6),
          child: ValueListenableBuilder<Set<int>>(
            valueListenable: marks,
            builder: (context, set, _) => AnimatedSwitcher(
              duration: Motion.of(context, Motion.quick),
              child: set.any((u) => u >= page.firstUnit && u < end)
                  ? Icon(Icons.bookmark_rounded,
                      key: const ValueKey('ribbon'), size: 22, semanticLabel: 'Bookmarked', color: look.accent)
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  /// Words a reader reads in a minute, silently (about 230 for most).

  static const _readingWpm = 230;

  int _wordsLeft(_Page page) {
    final end = page.chapter + 1 < _l.chapters.length ? _l.chapterFirstUnit[page.chapter + 1] : _l.units.length;
    final from = page.firstUnit.clamp(0, _l.units.length);
    return _l.wordsBefore[end] - _l.wordsBefore[from];
  }

  /// Where the finger is held: what it is for is known once it is up, held
  /// still or drawn over other words (see [WordDrag]).
  int? _held;

  void _hold(int item, int offset) {
    final drag = widget.drag;
    if (drag == null) return widget.onHold(item, offset);
    _held = offset;
    final unit = _unitAt(item, offset);
    drag.begin(unit, offset - _l.unitOffset[unit]);
  }

  void _draw(int item, int offset, Offset moved) {
    if (_held == null) return;
    final unit = _unitAt(item, offset);
    widget.drag!.over(unit, offset - _l.unitOffset[unit], moved);
  }

  void _letGo(int item) {
    final held = _held;
    _held = null;
    if (held != null && !widget.drag!.end()) widget.onHold(item, held);
  }

  Widget _pieceView(BuildContext context, _Piece p, {required bool last}) {
    final look = _look;
    switch (p.kind) {
      case _Kind.label:
        final label = widget.chapterLabel?.call(_l.items[p.item].chapter) ?? '';
        return SizedBox(
          height: p.height,
          width: _columnWidth - p.off,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 12),
            child: Row(
              children: [
                // Without one (the title has its own number), the line is as
                // long as the text's.
                if (label.isNotEmpty) ...[Text(label, style: look.label), const SizedBox(width: Gap.m)],
                Expanded(child: Container(height: 1, color: look.accent.withValues(alpha: 0.35))),
              ],
            ),
          ),
        );
      case _Kind.picture:
        final b = _l.items[p.item].block!;
        return _setApart(
          p,
          last: last,
          SizedBox(
            height: p.height,
            width: _widthOf(p.item),
            child: Center(child: widget.pictureOf(b, _pictureSize(p.item))),
          ),
        );
      case _Kind.table:
        final (from, to) = p.rows!;
        final table = _table(p.item);
        return _setApart(
          p,
          last: last,
          Semantics(
            label: tableSaid(_l.items[p.item].block!.look, from, to),
            child: CustomPaint(size: Size(table.width, p.height), painter: TablePainter(table, from, to)),
          ),
        );
      case _Kind.title:
      case _Kind.text:
        final laid = _layOf(p);
        final block = _l.items[p.item].block;
        final silent = p.kind == _Kind.title || _l.items[p.item].displayOnly;
        int letterAt(Offset local) =>
            laid.toText(laid.painter.getPositionForOffset(local + Offset(0, p.top)).offset);
        final onTapText = widget.onTapText;
        final onLink = widget.onLink;
        final links = p.kind == _Kind.title || onLink == null ? const <TextLink>[] : block?.links ?? const [];
        Widget slice(Widget page) => links.isEmpty
            ? page
            : LinkTaps(
                linkAt: (local, _) => linkUnder(
                    links,
                    local + Offset(0, p.top),
                    (s, e) => laid.painter.getBoxesForSelection(
                        TextSelection(baseOffset: laid.toPainter(s), extentOffset: laid.toPainter(e)))),
                onLink: (l) => onLink?.call(block!, l),
                child: page,
              );
        return _setApart(
          p,
          last: last,
          Semantics(
            label: _sliceText(p, laid),
            child: GestureDetector(
            onLongPressStart: silent ? null : (d) => _hold(p.item, letterAt(d.localPosition)),
            onLongPressMoveUpdate:
                silent || widget.drag == null ? null : (d) => _draw(p.item, letterAt(d.localPosition), d.offsetFromOrigin),
            onLongPressEnd: silent || widget.drag == null ? null : (_) => _letGo(p.item),
            onTapUp: silent || onTapText == null ? null : (d) => onTapText(p.item, letterAt(d.localPosition)),
            child: slice(CustomPaint(
              size: Size(_widthOf(p.item) - p.off, p.height),
              painter: _SlicePainter(
                laid: laid,
                top: p.top,
                item: _l.items[p.item],
                layout: _l,
                marked: widget.marked,
                word: widget.word,
                sentenceWash: look.sentenceWash,
                wordWash: look.wordWash,
                wordInk: look.wordInk,
                dim: widget.dim,
                // The accent, in an ink that reads on the paper.
                litInk: look.chapterHeading.color,
                highlights: widget.highlights,
                links: links,
                accent: look.accent,
              ),
            )),
          ),
          ),
        );
    }
  }
}

/// A window onto one laid-out paragraph, with its saved quotes washed in
/// their colours, and over them the sentence being read. Its word lies on
/// its own wash alone, as on the scroll, in the ink that reads on it: laid
/// over the sentence's wash (and a quote's), it no longer read by night.
class _SlicePainter extends CustomPainter {
  _SlicePainter({
    required this.laid,
    required this.top,
    required this.item,
    required this.layout,
    required this.marked,
    required this.word,
    required this.sentenceWash,
    required this.wordWash,
    this.wordInk,
    this.highlights,
    this.links = const [],
    this.accent = const Color(0x00000000),
    this.dim,
    this.litInk,
  }) : super(repaint: Listenable.merge([marked, word, if (highlights != null) highlights, if (dim != null) dim]));

  final _Laid laid;
  final double top;
  final LayoutItem item;
  final ReadingLayout layout;
  final ValueListenable<int> marked;
  final ValueListenable<WordMark> word;
  final Color sentenceWash;
  final Color wordWash;
  final Color? wordInk;
  final ValueListenable<QuotesOn>? highlights;
  final List<TextLink> links;
  final Color accent;

  /// How far the rest of the page is dimmed, and the ink of its word then.
  final ValueListenable<double>? dim;
  final Color? litInk;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(0, -top);
    final u = marked.value;
    final text = item.block?.text ?? '';
    // The sentence being read, and its word.
    var ss = -1, se = -1, ws = -1, we = -1;
    if (u >= 0 && item.containsUnit(u)) {
      ss = layout.unitOffset[u].clamp(0, text.length);
      se = (ss + layout.units[u].text.length).clamp(ss, text.length);
      final w = word.value;
      if (w.unit == u && w.start >= 0) {
        ws = (ss + w.start).clamp(ss, se);
        we = (ss + w.end).clamp(ws, se);
      }
    }
    final spoken = we > ws ? _shape(ws, we) : null;
    // Everything but the word, where the washes under it go.
    final around = spoken == null
        ? null
        : Path.combine(
            PathOperation.difference,
            Path()..addRect(Rect.fromLTWH(-8, top - 8, size.width + 16, size.height + 16)),
            spoken,
          );
    final d = dim?.value ?? 0;
    // A word lit, and not washed, leaves a quote's colour under it whole.
    final washed = around != null && d < 1;
    if (washed) {
      canvas.save();
      canvas.clipPath(around);
    }
    final quotes = highlights?.value ?? const <int, List<QuoteOn>>{};
    // Underlined quotes: drawn last, over every wash, so the voice's
    // sentence never hides them.
    final lines = <(int, int, Color)>[];
    if (quotes.isNotEmpty) {
      final dark = darkPage(laid.painter.text?.style?.color);
      final end = item.firstUnit + item.unitCount;
      // A quote's sentences in one wash, across the gaps between them: two
      // washes meeting overlapped in a darker seam.
      for (var v = item.firstUnit; v < end; v++) {
        for (final q in quotes[v] ?? const <QuoteOn>[]) {
          final m = q.mark;
          if (v > item.firstUnit && quoteOn(quotes, v - 1, m) != null) continue;
          final s = (layout.unitOffset[v] + q.start).clamp(0, text.length);
          var last = v, to = q.end;
          while (last + 1 < end) {
            final next = quoteOn(quotes, last + 1, m);
            if (next == null) break;
            last++;
            to = next.end;
          }
          final e = (layout.unitOffset[last] + to).clamp(s, text.length);
          if (m.underline) {
            lines.add((s, e, highlightLine(m.colour, accent: accent, dark: dark)));
          } else {
            _wash(canvas, s, e, highlightWash(m.colour, accent: accent, dark: dark));
          }
        }
      }
    }
    if (se > ss && d < 1) _wash(canvas, ss, se, washAt(sentenceWash, d));
    final ink = wordInk;
    if (washed) {
      canvas.restore();
      _wash(canvas, ws, we, washAt(wordWash, d));
    }
    if (d > 0) {
      _paintLit(canvas, size, d, se > ss ? _shape(ss, se) : null, spoken);
    } else if (spoken != null && around != null && ink != null && ink != laid.painter.text?.style?.color) {
      // The paragraph but the word, then the word in its own ink.
      canvas.save();
      canvas.clipPath(around);
      laid.painter.paint(canvas, Offset.zero);
      canvas.restore();
      canvas.save();
      canvas.clipPath(spoken);
      canvas.saveLayer(null, Paint()..colorFilter = ColorFilter.mode(ink, BlendMode.srcIn));
      laid.painter.paint(canvas, Offset.zero);
      canvas.restore();
      canvas.restore();
    } else {
      laid.painter.paint(canvas, Offset.zero);
    }
    for (final l in links) {
      if (noteOf(l) != null) continue;
      _underline(canvas, l.start, l.end, linkLine(laid.painter.text?.style?.color), thin: true);
    }
    for (final (s, e, c) in lines) {
      _underline(canvas, s, e, c);
    }
    // The hyphens where lines break inside a word.
    final hyphen = laid.hyphen;
    if (hyphen != null) {
      for (final s in laid.spots) {
        hyphen.paint(canvas, s.paintAt);
      }
    }
    canvas.restore();
  }

  /// The paragraph dimmed by [d], with its [sentence] in the page's own ink
  /// and its [word] in the accent.
  void _paintLit(Canvas canvas, Size size, double d, Path? sentence, Path? word) {
    void within(Path? shape, VoidCallback draw) {
      canvas.save();
      if (shape != null) canvas.clipPath(shape);
      draw();
      canvas.restore();
    }

    void words(Paint through) {
      canvas.saveLayer(null, through);
      laid.painter.paint(canvas, Offset.zero);
      canvas.restore();
    }

    final page = Path()..addRect(Rect.fromLTWH(-8, top - 8, size.width + 16, size.height + 16));
    within(sentence == null ? null : Path.combine(PathOperation.difference, page, sentence),
        () => words(Paint()..color = Color.fromRGBO(0, 0, 0, restOf(d))));
    if (sentence == null) return;
    within(word == null ? sentence : Path.combine(PathOperation.difference, sentence, word),
        () => laid.painter.paint(canvas, Offset.zero));
    if (word == null) return;
    final own = laid.painter.text?.style?.color;
    final ink = Color.lerp(wordInk ?? own, litInk ?? wordInk ?? own, d);
    within(
        word,
        () => ink == null
            ? laid.painter.paint(canvas, Offset.zero)
            : words(Paint()..colorFilter = ColorFilter.mode(ink, BlendMode.srcIn)));
  }

  /// The boxes of [from] to [to] as [_wash] rounds them, as one shape.
  Path _shape(int from, int to) {
    final path = Path();
    for (final b in _boxes(from, to)) {
      path.addRRect(b);
    }
    return path;
  }

  Iterable<RRect> _boxes(int from, int to) sync* {
    for (final b in laid.painter.getBoxesForSelection(
      TextSelection(baseOffset: laid.toPainter(from), extentOffset: laid.toPainter(to)),
    )) {
      if (b.bottom < top || b.top > top + 10000) continue;
      yield RRect.fromRectAndRadius(b.toRect().inflate(1.5), const Radius.circular(3));
    }
  }

  void _wash(Canvas canvas, int from, int to, Color color) {
    final paint = Paint()..color = color;
    for (final b in _boxes(from, to)) {
      canvas.drawRRect(b, paint);
    }
  }

  /// A line under [from] to [to], line by line, just below the words.
  void _underline(Canvas canvas, int from, int to, Color color, {bool thin = false}) {
    final size = laid.painter.text?.style?.fontSize ?? 18;
    final thick = thin ? 1.0 : underlineThickness(size);
    final paint = Paint()..color = color;
    for (final b in _boxes(from, to)) {
      final r = b.outerRect;
      if (r.width <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(r.left, r.bottom - thick * 1.5, r.width, thick), Radius.circular(thick / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SlicePainter old) =>
      old.laid != laid ||
      old.top != top ||
      old.sentenceWash != sentenceWash ||
      old.wordWash != wordWash ||
      old.wordInk != wordInk ||
      old.marked != marked ||
      old.word != word ||
      old.highlights != highlights ||
      old.links != links ||
      old.dim != dim ||
      old.litInk != litInk ||
      old.accent != accent;
}

/// Page turns with no slide: a swipe or a tap moves a whole page at once.
/// (A PDF's real pages turn the same way.)
class InstantPagePhysics extends PageScrollPhysics {
  const InstantPagePhysics({super.parent});

  @override
  InstantPagePhysics applyTo(ScrollPhysics? ancestor) => InstantPagePhysics(parent: buildParent(ancestor));

  @override
  SpringDescription get spring => const SpringDescription(mass: 0.1, stiffness: 4000, damping: 40);
}
