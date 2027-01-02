import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'page_crop.dart';
import 'page_curl.dart';
import 'paged_view.dart' show InstantPagePhysics, PageTurn;
import 'pdf_look.dart';
import 'pdf_places.dart';
import 'prefs.dart';
import 'reader_text.dart' show wordAt;
import 'scheduler.dart' show WordMark;
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';
import 'word_range.dart';

const _svc = SpeechService();

/// Turns [PdfPagesView]'s pages from outside.
class PdfPagesController {
  _PdfPagesViewState? _state;

  /// A page on (1) or back (-1), as by the reader's hand (a key).
  void turn(int delta) => _state?._turn(delta);

  /// Show the page sentence [unit] is on, the place kept: a look around
  /// (a chapter, a search hit, a bookmark).
  void show(int unit) => _state?._show(unit);

  /// The first sentence that begins on [page], once the page has been looked
  /// at: in a long paragraph that began pages before, as good as any.
  int? firstOn(int page) => _state?._places?.firstOn(page);
}

/// Black print on white paper as [ink] on [paper], and every colour between
/// turned over with its hue kept: inverted, then its hue turned half way
/// round, so a picture keeps its colours instead of becoming a negative.
ColorFilter invertedPage({required Color paper, required Color ink}) =>
    ColorFilter.matrix(invertedPageMatrix(paper: paper, ink: ink));

/// The colour matrix of [invertedPage]: rows red, green, blue and alpha,
/// each four weights and an offset out of 255.
List<double> invertedPageMatrix({required Color paper, required Color ink}) {
  // Hue turned 180 degrees, keeping lightness (the CSS hue-rotate matrix).
  const hue = [
    [-0.574, 1.430, 0.144],
    [0.426, 0.430, 0.144],
    [0.426, 1.430, -0.856],
  ];
  final to = [ink.r, ink.g, ink.b];
  final span = [ink.r - paper.r, ink.g - paper.g, ink.b - paper.b];
  return [
    for (var c = 0; c < 3; c++) ...[
      for (final h in hue[c]) -span[c] * h,
      0,
      to[c] * 255,
    ],
    0, 0, 0, 1, 0,
  ];
}

/// A scan's page at night: its colours kept, its light turned down.
const _dimmedMatrix = <double>[
  0.72, 0, 0, 0, 0, //
  0, 0.72, 0, 0, 0,
  0, 0, 0.72, 0, 0,
  0, 0, 0, 1, 0,
];
const _dimmed = ColorFilter.matrix(_dimmedMatrix);

/// A PDF as its real pages: the layout, pictures and typography of the
/// original, while the voice keeps reading the extracted text. The page being
/// read is outlined in amber, its sentence and word lit on it ([light], see
/// pdf_places.dart), and followed as the voice moves on: from page to page,
/// down a page taller than the screen, and over one zoomed in while the
/// sentence before was in sight.
///
/// Each page zooms: pinch it, or tap twice to look closer and twice to come
/// back. A page zoomed in moves under the finger, and the book does not turn
/// (nor the pages scroll) by hand until it is back to its whole size; a key
/// still turns it.
///
/// With its margins cut (the book's Page margins in the reader's settings,
/// followed as they change) each page shows only its print, its white
/// margins cut away, by the book's [CropPlan]: every cut page the same shape
/// and scale, and a page whose print the cut cannot hold shown whole in its
/// place. With the reader's own margins every page is cut where they said.
/// Nothing here is placed by where it lies on the page; what is goes through
/// [ShownPage].
///
/// With the book's Contrast up, faint print is drawn darker and the paper
/// whiter (see [contrastMatrix]), in the same pass that draws a page dark
/// at night.
class PdfPagesView extends StatefulWidget {
  const PdfPagesView({
    super.key,
    required this.path,
    required this.layout,
    required this.cursor,
    required this.detached,
    required this.onTapPage,
    this.onHoldPage,
    this.onHoldWord,
    this.drag,
    this.light,
    this.controller,
    this.turn,
    this.spread = false,
    this.tapToTurn = true,
    this.dark,
    this.printed = false,
    this.onTurned,
    this.onTap,
    this.onZoomed,
    this.inset = EdgeInsets.zero,
    this.startUnit,
    this.bookId,
  });

  final String path;

  /// The book, whose own margins and contrast the pages are drawn with
  /// (ListeningPrefs.pdfLookByBook); without one, as the books not given
  /// their own are.
  final String? bookId;
  final ReadingLayout layout;
  final ValueListenable<int> cursor;

  /// True while the user has scrolled away from the voice.
  final ValueNotifier<bool> detached;

  /// A screen reader's double tap on a page: read from it.
  final ValueChanged<int> onTapPage;

  /// Press and hold on a page; [onTapPage] when not given.
  final ValueChanged<int>? onHoldPage;

  /// Press and hold on a sentence of the page, and the word under the finger.
  /// Where none was found, it is [onHoldPage].
  final void Function(int unit, String word)? onHoldWord;

  /// Held and drawn over words: those are to be kept. Null takes no drawing.
  final WordDrag? drag;

  /// What is lit on the pages; null for nothing.
  final PdfLight? light;
  final PdfPagesController? controller;

  /// Turned like a book's pages, one at a time (two in a [spread]), instead
  /// of scrolled; null scrolls.
  final PageTurn? turn;
  final bool spread;

  /// A tap at a side turns the page, as on the text's pages.
  final bool tapToTurn;

  /// A dark page tone: the page drawn in its paper and its print in its ink
  /// (see [invertedPage]), so a white page is no lamp at night. Null keeps
  /// the page as it was printed.
  final ({Color paper, Color ink})? dark;

  /// Pages that are photographs (a scan): on a dark page tone they are only
  /// dimmed, as printed. Inverted, a scan's yellowed paper and its pictures
  /// looked like a photograph's negative.
  final bool printed;

  /// A page came to rest; [byHand] when the reader turned to it.
  final void Function(int page, {required bool byHand})? onTurned;

  /// A tap on a page that turns nothing (not at a side that turns it, nor
  /// on a page zoomed in): the reader's bars go or come back, as on text.
  final VoidCallback? onTap;

  /// A page was zoomed in, or none is any more.
  final ValueChanged<bool>? onZoomed;

  /// Room the bars laid over the pages take, kept clear at the scroll's
  /// ends so the first page and the last are not under them.
  final EdgeInsets inset;

  /// Shown first instead of the voice's page: something picked to look at
  /// as the reader opened (a chapter from the book's page, a mark).
  final int? startUnit;

  @override
  State<PdfPagesView> createState() => _PdfPagesViewState();
}

class _PdfPagesViewState extends State<PdfPagesView> {
  late final Future<({int pages, List<double> aspects})> _info =
      _svc.pdfInfo(widget.path);

  /// The pages known, and cut if Crop margins is on as they open, so they
  /// first show as they stay.
  late final Future<({int pages, List<double> aspects})> _opened = _open();
  final _scroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();

  /// Each page drawn or waiting to be, by page, width and whether cut.
  final _renders = <String, _Draw>{};

  /// Drawings being made now; at most [_drawing] at once (see [_pump]).
  int _inFlight = 0;
  static const _drawing = 2;

  /// Counts up as pages are asked for: the newest asked is drawn first.
  int _asked = 0;
  bool _pumpDue = false;
  bool _gone = false;
  int _pageCount = 0;
  List<double> _aspects = const [];
  int _current = 0;
  bool _programmatic = false;

  /// The page shown first, fixed once the pages are known; and a sentence
  /// asked to be shown before they were.
  int? _start;
  int? _showWhenOpen;

  /// A sentence opened at or asked for (a quote, a search hit), still to be
  /// brought into sight on its scrolled page: where on the page it is comes
  /// to be known only once the page is there. [now]: the book is opening at
  /// it, and is not seen to scroll there.
  ({int unit, bool now})? _look;

  static ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  /// How the book's margins go, as the reader's settings have it: whole,
  /// cut by TomeVoice, or the reader's own.
  ({PageMargins margins, OwnMargins own}) get _cutSetting {
    final look = _prefs.pdfLookOf(widget.bookId);
    return (margins: look.marginsWith(cropDefault: _prefs.pdfCrop), own: look.own);
  }

  late ({PageMargins margins, OwnMargins own}) _cut = _cutSetting;

  /// The book's contrast, as the reader's settings have it (followed as its
  /// slider moves: see [pdfLookMoved]).
  late double _contrast = _prefs.pdfLookOf(widget.bookId).contrast;

  /// How the pages are cut once that is found; null shows them whole.
  CropPlan? _plan;
  Future<CropPlan?>? _planned;

  /// Where the print lies on each page asked about (null: a blank page).
  final _prints = <int, Future<Rect?>>{};

  /// Pages zoomed in just now. While any is, a finger moves the page and
  /// does not turn or scroll the book.
  final _zoomed = <int>{};

  /// Changed to bring every page back to its whole size.
  final _unzoom = ValueNotifier<int>(0);

  /// Where the sentences are on the pages, when anything is lit there; the
  /// light over each page on screen, and each page's zoom.
  late final PdfPlaces? _places = widget.light == null ? null : (PdfPlaces(widget.path, widget.layout)..addListener(_follow));
  final _lights = <int, PdfPageLightState>{};
  final _zooms = <int, _ZoomPageState>{};

  /// A page the voice went on to from one zoomed in with it: brought as
  /// close, once it is there and the sentence on it is known.
  ({int page, double scale})? _carry;

  /// The sentence (and the line of it) last scrolled to: one the list could
  /// not bring further was asked for again with every word.
  (int, int)? _brought;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    widget.cursor.addListener(_onCursor);
    widget.light?.word.addListener(_onWord);
    widget.light?.marked.addListener(_follow);
    widget.detached.addListener(_onDetached);
    ListeningPrefs.revision.addListener(_onPrefs);
    pdfLookMoved.addListener(_onPrefs);
  }

  @override
  void didUpdateWidget(PdfPagesView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._state == this) old.controller?._state = null;
      widget.controller?._state = this;
    }
    if (old.light?.word != widget.light?.word) {
      old.light?.word.removeListener(_onWord);
      widget.light?.word.addListener(_onWord);
    }
    if (old.light?.marked != widget.light?.marked) {
      old.light?.marked.removeListener(_follow);
      widget.light?.marked.addListener(_follow);
    }
    _places?.layout = widget.layout;
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    widget.cursor.removeListener(_onCursor);
    widget.light?.word.removeListener(_onWord);
    widget.light?.marked.removeListener(_follow);
    _places?.dispose();
    widget.detached.removeListener(_onDetached);
    ListeningPrefs.revision.removeListener(_onPrefs);
    pdfLookMoved.removeListener(_onPrefs);
    // Pages not begun are not drawn for a book that has gone.
    _gone = true;
    _renders.removeWhere((_, d) => !d.started);
    _turner.dispose();
    _unzoom.dispose();
    super.dispose();
  }

  Future<({int pages, List<double> aspects})> _open() async {
    final info = await _info;
    final cut = _cut;
    if (cut.margins != PageMargins.off) {
      final plan = await _planOf(cut, info);
      if (_cut == cut) _plan = plan;
    }
    // Left, or opened, in a paragraph that runs over a page: which of the two
    // it is on is asked first, rather than opened on one and turned to the
    // other. Not for long.
    final places = _places, at = widget.startUnit ?? -1, unit = at < 0 ? widget.cursor.value : at;
    if (places != null && widget.layout.hasPages && unit < widget.layout.units.length) {
      if (at >= 0) _look = (unit: at, now: true);
      for (var i = 0; i < 3 && !_gone && places.pageOf(unit) == null; i++) {
        final (first, last) = places.spanOf(unit);
        final page = [for (var p = first; p <= last; p++) p].where((p) => places.of(p) == null).firstOrNull;
        if (page == null) break;
        await places.want(page).timeout(const Duration(milliseconds: 400), onTimeout: () {});
      }
    }
    return info;
  }

  /// The book's margins or contrast changed: the pages cut another way, or
  /// whole again, once the cut is found; drawn clearer or as printed.
  void _onPrefs() {
    final contrast = _prefs.pdfLookOf(widget.bookId).contrast;
    if (contrast != _contrast && mounted) setState(() => _contrast = contrast);
    final cut = _cutSetting;
    if (cut == _cut) return;
    _cut = cut;
    unawaited(_recrop(cut));
  }

  /// The cut [cut] makes of the book: found from its pages, or the
  /// reader's own; null for none.
  Future<CropPlan?> _planOf(({PageMargins margins, OwnMargins own}) cut, ({int pages, List<double> aspects}) info) async =>
      switch (cut.margins) {
        PageMargins.off => null,
        PageMargins.auto => await _planFor(info),
        PageMargins.own => cut.own.planFor(_usualAspect(info.aspects)),
      };

  /// The shape most of the book's pages are, width over height.
  static double _usualAspect(List<double> aspects) {
    if (aspects.isEmpty) return 0.75;
    final sorted = [...aspects]..sort();
    return sorted[sorted.length ~/ 2];
  }

  Future<void> _recrop(({PageMargins margins, OwnMargins own}) cut) async {
    try {
      final info = await _info;
      final plan = await _planOf(cut, info);
      if (!mounted || _cut != cut || plan == _plan) return;
      _keepPlace();
      // About to change shape: every page back to its whole size.
      if (_zoomed.isNotEmpty) _unzoom.value++;
      setState(() => _plan = plan);
    } on Object {
      // The pages cannot be shown: the view says so already.
    }
  }

  /// The book's cut, found once from a few of its pages.
  Future<CropPlan?> _planFor(({int pages, List<double> aspects}) info) => _planned ??= _findPlan(info);

  Future<CropPlan?> _findPlan(({int pages, List<double> aspects}) info) async {
    final sample = cropSample(info.pages);
    try {
      final prints = await _svc.pdfPrint(widget.path, sample);
      for (final (i, page) in sample.indexed) {
        _prints.putIfAbsent(page, () => Future.value(prints[i]));
      }
      return CropPlan.from(sample, prints, info.aspects);
    } on Object {
      // Not looked at: the pages show whole.
      return null;
    }
  }

  /// Where the print lies on page [index], asked of the phone once.
  Future<Rect?> _printOf(int index) =>
      _prints.putIfAbsent(index, () async => (await _svc.pdfPrint(widget.path, [index])).single);

  /// The drawing of page [index] at [px] wide, as the plan has it now: the
  /// one asked for before, or a new one waiting its turn.
  String _keyOf(int index, int px) => '$index@$px${_plan == null ? '' : ' cut ${_plan.hashCode}'}';

  /// Page [index] drawn [px] wide: cut as the plan has it once its print is
  /// found, else whole. Asked for by a page on screen ([_PageImage], which
  /// lets it go as it leaves) or [keep]: drawn even with no page showing it
  /// (a leaf drawn ahead).
  ///
  /// Pages are drawn [_drawing] at a time: those on screen first, then the
  /// nearest, the newest asked first among equals. After a fling the page
  /// landed on comes next, not after every page passed, and a page passed
  /// (let go before it began) is not drawn at all. A drawing
  /// that failed is forgotten, so the page asks again (see [_PageImage]).
  _Draw _want(int index, int px, {bool keep = false}) {
    final key = _keyOf(index, px);
    final draw = _renders.putIfAbsent(key, () {
      final plan = _plan;
      return _Draw(key, index, () async {
        final aspect = index < _aspects.length ? _aspects[index] : 0.0;
        Rect? crop;
        if (plan != null && plan.fixed) {
          // The reader's own margins: its print is not looked for.
          crop = plan.cropFor(index, null, aspect);
        } else if (plan != null && plan.fits(aspect)) {
          try {
            crop = plan.cropFor(index, await _printOf(index), aspect);
          } on Object {
            // Its print not found: the page shows whole.
          }
        }
        return ShownPage(await _svc.pdfRender(widget.path, index, px, crop: crop), crop: crop);
      });
    });
    if (keep) {
      draw.keep = true;
    } else {
      draw.holders++;
    }
    if (!draw.started) draw.asked = ++_asked;
    _schedulePump();
    return draw;
  }

  /// A page on screen no longer shows [draw]; not begun and wanted by no
  /// other, it is not drawn.
  void _letGo(_Draw draw) {
    draw.holders--;
    if (draw.holders <= 0 && !draw.keep && !draw.started && _renders[draw.key] == draw) {
      _renders.remove(draw.key);
    }
  }

  /// The pump after this frame's pages have all asked, so the newest of
  /// them is the one drawn first.
  void _schedulePump() {
    if (_pumpDue) return;
    _pumpDue = true;
    scheduleMicrotask(() {
      _pumpDue = false;
      _pump();
    });
  }

  /// How far page [index] is from the pages on screen, scrolled (0: on
  /// it). The list builds two screens either side ahead of time, and those
  /// wait for the ones being looked at. Turned as a book, only the leaves
  /// shown and the next are asked for: all 0.
  int _offScreen(int index) {
    if (widget.turn != null || !_scroll.isAttached) return 0;
    int? lo, hi;
    for (final p in _positions.itemPositions.value) {
      if (p.itemTrailingEdge <= 0 || p.itemLeadingEdge >= 1) continue;
      if (lo == null || p.index < lo) lo = p.index;
      if (hi == null || p.index > hi) hi = p.index;
    }
    if (lo == null || hi == null) return 0;
    if (index < lo) return lo - index;
    if (index > hi) return index - hi;
    return 0;
  }

  void _pump() {
    while (!_gone && _inFlight < _drawing) {
      _Draw? next;
      var nextOff = 0;
      for (final d in _renders.values) {
        if (d.started || (d.holders <= 0 && !d.keep)) continue;
        final off = _offScreen(d.index);
        if (next == null || off < nextOff || (off == nextOff && d.asked > next.asked)) {
          next = d;
          nextOff = off;
        }
      }
      final draw = next;
      if (draw == null) return;
      draw.started = true;
      _inFlight++;
      unawaited(() async {
        try {
          final shown = await draw.make();
          draw.shown = shown;
          draw.done.complete(shown);
        } on Object catch (e) {
          // Forgotten, so it is drawn again when asked.
          if (_renders[draw.key] == draw) _renders.remove(draw.key);
          draw.done.completeError(e);
        } finally {
          _inFlight--;
          _pump();
        }
      }());
    }
  }

  /// Pixels across for a page [width] wide here, rounded up so a small
  /// change of layout does not draw every page again.
  int _px(BuildContext context, double width) =>
      ((width * MediaQuery.devicePixelRatioOf(context)) / 120).ceil() * 120;

  /// The leaves of [item] drawn ahead, so a turn to them finds them ready
  /// (a page looked at for its print, then drawn cut, takes longer).
  void _warm(BuildContext context, int item, int pages, double width) {
    final px = _px(context, width);
    for (var side = 0; side < _per; side++) {
      final page = item * _per + side;
      if (page < pages) _want(page, px, keep: true);
    }
  }

  /// The page at the top of the screen stays there as the pages change
  /// shape (cut, or whole again).
  void _keepPlace() {
    if (widget.turn != null || !_scroll.isAttached) return;
    ItemPosition? top;
    for (final p in _positions.itemPositions.value) {
      if (p.itemTrailingEdge <= 0) continue;
      if (top == null || p.index < top.index) top = p;
    }
    final at = top;
    if (at == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.isAttached) _scroll.jumpTo(index: at.index, alignment: at.itemLeadingEdge);
    });
  }

  int _pageOf(int unit) {
    final l = widget.layout;
    if (l.units.isEmpty || _pageCount == 0) return 0;
    final u = unit.clamp(0, l.units.length - 1);
    if (l.hasPages) {
      final page = _places?.pageOf(u, offset: u == widget.cursor.value ? _said(u) : 0);
      return (page ?? l.unitPage[u]).clamp(0, _pageCount - 1);
    }
    // Parsed before page numbers were kept: place by position in the book.
    return (u * _pageCount ~/ l.units.length).clamp(0, _pageCount - 1);
  }

  /// How far the voice is through sentence [unit].
  int _said(int unit) {
    final word = widget.light?.word.value ?? WordMark.none;
    return word.unit == unit ? math.max(0, word.start) : 0;
  }

  void _onCursor() => _follow();

  void _onWord() {
    if (widget.light?.word.value.unit == widget.cursor.value) _follow();
  }

  /// The page the voice is on, and its sentence on the page, kept in sight as
  /// it reads on, and as where the sentences are comes to be known.
  void _follow() {
    if (!mounted || _pageCount == 0) return;
    final page = _pageOf(widget.cursor.value);
    final together = !widget.detached.value;
    if (together) {
      _look = null;
    } else {
      _bringLook();
    }
    if (page != _current) {
      final close = together ? _zooms[_current]?.withVoice : null;
      setState(() => _current = page);
      if (together) {
        _carry = close == null ? null : (page: page, scale: close);
        _reveal(page);
      }
    } else if (together) {
      _keepInSight();
    }
    _lookAhead();
  }

  /// The page being read is looked at for its sentences, and then the next.
  void _lookAhead() {
    final places = _places;
    if (places == null) return;
    for (final page in [_current + 1, _current]) {
      if (page < _pageCount && places.of(page) == null) unawaited(places.want(page));
    }
  }

  /// A page's light has come on screen.
  void _onLight(int page) {
    if (!mounted) return;
    _bringLook();
    if (page != _current) return;
    _lookAhead();
    if (!widget.detached.value) _keepInSight();
  }

  /// Brings the sentence looked for ([_look]) into sight on its page, once
  /// where it is there is known.
  void _bringLook() {
    final look = _look, places = _places;
    if (look == null || places == null || _moving) return;
    if (widget.turn != null || !widget.layout.hasPages || look.unit >= widget.layout.units.length) {
      _look = null;
      return;
    }
    if (!_scroll.isAttached) return;
    final page = places.pageOf(look.unit);
    if (page == null) return;
    final on = places.of(page);
    if (on == null) {
      unawaited(places.want(page));
      return;
    }
    // Told again as the page comes on screen ([_onLight]), or back to its
    // whole size.
    if (_zoomed.isNotEmpty) return;
    if (_lights[page] == null) {
      // Not the page it was thought to be on.
      if (!_positions.itemPositions.value.any((p) => p.index == page)) _moveTo(page, _pageTop, now: look.now);
      return;
    }
    _look = null;
    final at = on.has(look.unit) ? _alignment(page, look: look.unit) : null;
    if (at != null) _moveTo(page, at, now: look.now);
  }

  /// The sentence being read where it is lit on page [_current], and as much
  /// of it as is to be in sight: all of it when it fits in [room], or else
  /// the line being said. Null when it is not lit there. [look]: another
  /// sentence, on page [page], lit or not.
  ({Rect sentence, Rect need})? _lit(Size room, {int? look, int? page}) {
    final light = _lights[page ?? _current], unit = look ?? widget.cursor.value;
    if (light == null || look == null && widget.light?.marked.value != unit) return null;
    final sentence = light.boundsOf(unit);
    if (sentence == null) return null;
    if (sentence.height <= room.height && sentence.width <= room.width) return (sentence: sentence, need: sentence);
    final word = widget.light!.word.value;
    final said = word.unit == unit && word.end > word.start ? light.boundsOf(unit, word.start, word.end) : null;
    final first = widget.layout.units[unit].text.indexOf(' ');
    return (sentence: sentence, need: said ?? light.boundsOf(unit, 0, first < 1 ? null : first) ?? sentence);
  }

  /// Brings the sentence being read into sight on its page: down a page
  /// taller than the screen, or over one zoomed in.
  void _keepInSight() {
    final zoom = _zooms[_current];
    if (zoom != null) {
      final carry = _carry;
      final on = _lit(zoom.room(carry?.scale));
      if (on == null) return;
      if (carry != null && carry.page == _current) {
        // Not while the book is still turning to it.
        if (_moving) return;
        _carry = null;
        zoom.follow(on.need, across: on.sentence, scale: carry.scale);
        return;
      }
      zoom.follow(on.need, across: on.sentence);
    }
    if (widget.turn != null || _zoomed.isNotEmpty || _moving || !_scroll.isAttached) return;
    final at = _alignment(_current);
    if (at == null) return;
    _moveTo(_current, at);
  }

  /// Turning or scrolling to a page the voice went on to.
  bool _moving = false;

  /// Where the scrolled page [page] is put for its sentence to be in sight;
  /// null when it is, or is not known. [turned]: the page is being gone to,
  /// and stands at its top if the sentence is in sight so. [look]: for
  /// another sentence than the one being read.
  double? _alignment(int page, {bool turned = false, int? look}) {
    final light = _lights[page];
    final list = context.findRenderObject();
    if (light == null || look == null && page != _current || list is! RenderBox || !list.hasSize) return null;
    final height = list.size.height;
    final low = widget.inset.top + 4, high = height - widget.inset.bottom - 20;
    final on = high - low < 80 ? null : _lit(Size(double.infinity, high - low), look: look, page: page);
    final shown = on == null ? null : light.onScreen(on.need);
    final whole = light.onScreen(Offset.zero & (light.context.size ?? Size.zero));
    if (on == null || shown == null || whole == null) return null;
    final top = list.localToGlobal(Offset.zero).dy;
    // The page's border stands round its picture.
    final now = turned ? height * _pageTop + 3 : whole.top - top;
    final need = shown.top - whole.top;
    if (now + need >= low && now + need + shown.height <= high) return null;
    final line = (widget.cursor.value, need.round());
    if (look == null) {
      if (!turned && line == _brought) return null;
      _brought = line;
    }
    return (low + math.min((high - low) * 0.25, high - low - shown.height) - need - 3) / height;
  }

  /// Where a page gone to has its top, in screens.
  static const _pageTop = 0.02;

  final _curl = CurlController();
  late final _turner = PageController(initialPage: (_start ?? _current) ~/ _per);

  void _show(int unit) {
    // Not open yet: shown first once it is.
    if (_pageCount == 0) {
      _showWhenOpen = unit;
      return;
    }
    final page = _pageOf(unit);
    _look = unit < 0 ? null : (unit: unit, now: false);
    _reveal(page, force: true);
    // In a paragraph that runs over a page, it may be on the next.
    final places = _places;
    if (places == null || !widget.layout.hasPages || unit < 0 || unit >= widget.layout.units.length) return;
    if (places.of(page) == null) unawaited(places.want(page));
    final (first, last) = places.spanOf(unit);
    // Scrolled, _bringLook goes on from there.
    if (widget.turn == null || first == last || places.pageOf(unit) != null) return;
    unawaited(Future.wait([for (var p = first; p <= last; p++) places.want(p)]).then((_) {
      if (!mounted) return;
      final found = _pageOf(unit);
      if (found != page) _reveal(found, force: true);
    }));
  }

  /// The pages were turned by a finger since they last settled.
  bool _hand = false;
  int get _per => widget.spread ? 2 : 1;

  void _onDetached() {
    if (widget.detached.value) return;
    _look = null;
    _reveal(_current, force: true);
  }

  /// A page zoomed in, or back to its whole size: the book turns by hand
  /// again only once none is zoomed.
  void _onZoom(int page, bool zoomed) {
    final was = _zoomed.isNotEmpty;
    if (zoomed) {
      _zoomed.add(page);
    } else {
      _zoomed.remove(page);
    }
    if (mounted && _zoomed.isNotEmpty != was) {
      setState(() {});
      widget.onZoomed?.call(_zoomed.isNotEmpty);
      _bringLook();
    }
  }

  void _reveal(int page, {bool force = false}) {
    // Following the voice to another page: every page back to its size.
    if (_zoomed.isNotEmpty) _unzoom.value++;
    if (widget.turn != null) {
      final item = page ~/ _per;
      if (widget.turn == PageTurn.curl) {
        _moving = _curl.index != item;
        _curl.turnTo(item);
      } else if (_turner.hasClients) {
        final near = (_turner.page?.round() ?? item) - item;
        if (near.abs() == 1 && widget.turn == PageTurn.slide && !Motion.reduced(context)) {
          _moving = true;
          unawaited(_turner.animateToPage(item, duration: Motion.standard, curve: Motion.out).whenComplete(_moved));
        } else {
          _turner.jumpToPage(item);
        }
      }
      return;
    }
    if (!_scroll.isAttached) return;
    if (!force) {
      for (final p in _positions.itemPositions.value) {
        if (p.index == page && p.itemLeadingEdge >= -0.05 && p.itemTrailingEdge <= 1.05) return;
      }
    }
    _brought = null;
    _moveTo(page, _alignment(page, turned: true) ?? _pageTop);
  }

  /// Scrolls page [page] to stand with its top at [alignment], in screens;
  /// [now]: without being seen to.
  void _moveTo(int page, double alignment, {bool now = false}) {
    _programmatic = true;
    // Far away or motion turned down: straight there, without the list's
    // cross-fade of two copies of the pages.
    if (now || !_positions.itemPositions.value.any((p) => p.index == page) || Motion.reduced(context)) {
      _scroll.jumpTo(index: page, alignment: alignment);
      _programmatic = false;
      _moved();
      return;
    }
    _moving = true;
    unawaited(_scroll
        .scrollTo(
          index: page,
          alignment: alignment,
          duration: Motion.follow,
          curve: Curves.easeInOutCubic,
        )
        .whenComplete(() {
          _programmatic = false;
          _moved();
        }));
  }

  /// Come to rest where the voice went: the sentence there is brought into
  /// sight, if it is not.
  void _moved() {
    _moving = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.detached.value) {
        _bringLook();
      } else {
        _keepInSight();
      }
    });
  }

  /// A page on or back by a key, a tap at a side or TalkBack, as the text's
  /// pages turn: curled over, slid, or at once.
  void _turn(int delta) {
    if (widget.turn == null || _pageCount == 0) return;
    if (widget.turn == PageTurn.curl) {
      _curl.step(delta);
      return;
    }
    if (!_turner.hasClients) return;
    final items = (_pageCount + _per - 1) ~/ _per;
    final now = _turner.page?.round() ?? 0;
    final i = (now + delta).clamp(0, items - 1);
    if (i == now) return;
    _hand = true;
    final d = Motion.of(context, Motion.standard);
    if (widget.turn == PageTurn.slide && d > Duration.zero) {
      unawaited(_turner.animateToPage(i, duration: d, curve: Motion.out));
    } else {
      _turner.jumpToPage(i);
    }
  }

  /// The page drawn dark on a dark page tone, and clearer with the book's
  /// Contrast up: both in one filter.
  Widget _ink(Widget page) {
    final dark = widget.dark;
    final clearer = _contrast > 0 ? contrastMatrix(_contrast) : null;
    if (dark == null) {
      return clearer == null ? page : ColorFiltered(colorFilter: ColorFilter.matrix(clearer), child: page);
    }
    if (clearer == null) {
      if (widget.printed) return ColorFiltered(colorFilter: _dimmed, child: page);
      return ColorFiltered(colorFilter: invertedPage(paper: dark.paper, ink: dark.ink), child: page);
    }
    final night = widget.printed ? _dimmedMatrix : invertedPageMatrix(paper: dark.paper, ink: dark.ink);
    return ColorFiltered(colorFilter: ColorFilter.matrix(combinedMatrix(night, clearer)), child: page);
  }

  /// The paper behind a page: white, or the dark tone's.
  Color get _paper => widget.dark?.paper ?? Colors.white;

  /// [picture], the page as [shown], with the light over it. [whole]: it
  /// stands whole in the middle of its place, and does not fill it.
  Widget _lighted(int index, ShownPage shown, Widget picture, {required bool whole}) {
    final light = widget.light, places = _places;
    if (light == null || places == null) return picture;
    final crop = shown.crop;
    final aspect = index < _aspects.length ? _aspects[index] : 0.75;
    final night = widget.dark != null && !widget.printed;
    return Stack(
      fit: StackFit.expand,
      children: [
        picture,
        PdfPageLight(
          key: ValueKey(index),
          page: index,
          shown: shown,
          aspect: whole ? aspect * (crop == null ? 1 : crop.width / crop.height) : null,
          places: places,
          light: light,
          pages: _lights,
          // A scan's page at night is a light one, turned down.
          paper: widget.dark != null && widget.printed ? const Color(0xFFB8B8B8) : _paper,
          night: night,
          onReady: _onLight,
        ),
      ],
    );
  }

  /// Where the finger is held: what it is for is known once it is up, held
  /// still or drawn over other words (see [WordDrag]).
  (int, Offset)? _held;

  void _onHold(int page, Offset global) {
    final drag = widget.drag;
    if (drag == null) return unawaited(_hold(page, global));
    _held = (page, global);
    unawaited(_places?.want(page));
    if (_lights[page]?.at(global) case final at?) drag.begin(at.unit, at.offset);
  }

  void _onDraw(Offset global, Offset moved) {
    final held = _held;
    final at = held == null ? null : _lights[held.$1]?.at(global);
    if (at != null) widget.drag!.over(at.unit, at.offset, moved);
  }

  void _onLetGo() {
    final held = _held;
    _held = null;
    if (held != null && !widget.drag!.end()) unawaited(_hold(held.$1, held.$2));
  }

  /// Held: what to do with the sentence under the finger, or with the page
  /// where there is none.
  Future<void> _hold(int page, Offset global) async {
    final places = _places, onWord = widget.onHoldWord;
    if (places != null && onWord != null) {
      if (places.of(page) == null) {
        await places.want(page).timeout(const Duration(seconds: 1), onTimeout: () {});
        if (!mounted) return;
      }
      if (_lights[page]?.at(global) case final at?) {
        onWord(at.unit, wordAt(widget.layout.units[at.unit].text, at.offset));
        return;
      }
    }
    unawaited(HapticFeedback.selectionClick());
    (widget.onHoldPage ?? widget.onTapPage)(page);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _opened,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  'This PDF\'s pages cannot be shown here. The text view still works.',
                  textAlign: TextAlign.center,
                  style: Skin.label(context, size: 13),
                ),
              ),
            );
          }
          final info = snap.data;
          if (info == null) {
            return Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentMarkOf(context)),
              ),
            );
          }
          _pageCount = info.pages;
          _aspects = info.aspects;
          _current = _pageOf(widget.cursor.value);
          final look = _showWhenOpen ?? widget.startUnit;
          _start ??= look == null || look < 0 ? _current : _pageOf(look);
          // Cut or whole again, the pages fade into their new shape.
          if (widget.turn != null) return FadeIn(trigger: _plan, child: _book(context, info.pages, info.aspects));
          // The pages fade in over the spinner's place, rather than cut in.
          return FadeIn(
            trigger: _plan,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollStartNotification && n.dragDetails != null && !_programmatic) {
                  _look = null;
                  widget.detached.value = true;
                }
                return false;
              },
              child: ScrollablePositionedList.builder(
                itemCount: info.pages,
                itemScrollController: _scroll,
                itemPositionsListener: _positions,
                initialScrollIndex: _start ?? _current,
                // A page zoomed in takes the finger: it moves under it.
                physics: _zoomed.isEmpty ? null : const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(12, 4 + widget.inset.top, 12, 120 + widget.inset.bottom),
                itemBuilder: (context, i) => _page(context, i, info.aspects[i]),
              ),
            ),
          );
        },
      );

  /// The pages as a book: each leaf the page's own shape (a cut page's,
  /// when cut), so the paper that turns is the page itself.
  Widget _book(BuildContext context, int pages, List<double> aspects) => LayoutBuilder(
        builder: (context, box) {
          final per = _per;
          final aspect = _plan?.shownAspect ?? (aspects.isEmpty ? 0.75 : aspects.first);
          final room = Size(box.maxWidth - 24, box.maxHeight - 24);
          var w = room.width;
          var h = w / (aspect * per);
          if (h > room.height) {
            h = room.height;
            w = h * aspect * per;
          }
          final items = (pages + per - 1) ~/ per;
          final start = (_start ?? _current) ~/ per;
          final zoomed = _zoomed.isNotEmpty;
          // The next leaves are drawn while this one is read.
          _warm(context, start + 1, pages, w / per);
          void settled(int i, {required bool byHand}) {
            _warm(context, i + 1, pages, w / per);
            if (byHand) unawaited(_places?.want(i * per) ?? Future.value());
            widget.onTurned?.call(i * per, byHand: byHand);
            _moved();
          }

          Widget leaf(BuildContext context, int i, int side) {
            final page = i * per + side;
            if (page >= pages) return const SizedBox.shrink();
            return GestureDetector(
              onLongPressStart: (d) => _onHold(page, d.globalPosition),
              onLongPressMoveUpdate: widget.drag == null ? null : (d) => _onDraw(d.globalPosition, d.offsetFromOrigin),
              onLongPressEnd: widget.drag == null ? null : (_) => _onLetGo(),
              child: _ZoomPage(
                key: ValueKey(page),
                page: page,
                zooms: _zooms,
                unzoom: _unzoom,
                onZoom: _onZoom,
                // Two taps zoom where one does nothing else: between the
                // sides that turn the page, or anywhere once zoomed in.
                quiet: (at, size) {
                  if (_zoomed.isNotEmpty || !widget.tapToTurn) return true;
                  final x = (side + at.dx / size.width) / per;
                  return x >= 0.28 && x <= 0.72;
                },
                child: _image(context, page, w / per),
              ),
            );
          }

          final Widget book = widget.turn == PageTurn.curl
              ? PageCurl(
                  controller: _curl,
                  itemCount: items,
                  initialIndex: start,
                  leaf: leaf,
                  paper: BoxDecoration(color: _paper),
                  spread: widget.spread,
                  crease: Colors.black,
                  tapToTurn: widget.tapToTurn,
                  held: zoomed,
                  onTapMiddle: widget.onTap,
                  onSettled: settled,
                )
              : NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    if (n is ScrollStartNotification && n.dragDetails != null) _hand = true;
                    if (n is ScrollEndNotification && _turner.hasClients) {
                      settled(_turner.page?.round() ?? 0, byHand: _hand);
                      _hand = false;
                    }
                    return false;
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    // TalkBack turns pages by the book's actions (see
                    // _turnable): its double tap arrives here with no place.
                    excludeFromSemantics: true,
                    onTapUp: (d) {
                      // Zoomed in, a tap anywhere is for the bars: no side
                      // of the page turns it.
                      final x = zoomed ? 0.5 : d.localPosition.dx / w;
                      if (widget.tapToTurn && x < 0.28) {
                        _turn(-1);
                      } else if (widget.tapToTurn && x > 0.72) {
                        _turn(1);
                      } else {
                        widget.onTap?.call();
                      }
                    },
                    child: PageView.builder(
                      controller: _turner,
                      itemCount: items,
                      // Zoomed in, a drag moves the page instead of turning it.
                      physics: zoomed
                          ? const NeverScrollableScrollPhysics()
                          : widget.turn == PageTurn.slide
                              ? null
                              : const InstantPagePhysics(),
                      itemBuilder: (context, i) => Row(
                        children: [
                          for (var side = 0; side < per; side++)
                            Expanded(child: ColoredBox(color: _paper, child: leaf(context, i, side))),
                        ],
                      ),
                    ),
                  ),
                );
          return Center(
            child: _turnable(
              Container(
                width: w,
                height: h,
                decoration: BoxDecoration(boxShadow: Skin.lift(context)),
                child: book,
              ),
            ),
          );
        },
      );

  /// The page turns as TalkBack actions (with the two-finger swipe), as on
  /// the text's pages: the taps at the sides are not reachable to it.
  Widget _turnable(Widget child) => Semantics(
        container: true,
        explicitChildNodes: true,
        onScrollLeft: () => _turn(1),
        onScrollRight: () => _turn(-1),
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Next page'): () => _turn(1),
          const CustomSemanticsAction(label: 'Previous page'): () => _turn(-1),
        },
        child: child,
      );

  /// Page [index] rendered for a width of [width], fading in over its number.
  /// A page shown whole in a cut page's leaf sits in the middle of it.
  Widget _image(BuildContext context, int index, double width) {
    final px = _px(context, width);
    return _PageImage(
      id: _keyOf(index, px),
      want: () => _want(index, px),
      letGo: _letGo,
      builder: (context, shown) {
        final number = Center(
          child: Text('${index + 1}', style: Skin.meta(context, color: Skin.inkFaint, size: 11)),
        );
        if (shown == null) return _ink(number);
        return _lighted(
          index,
          shown,
          _ink(Image.file(
            File(shown.file),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            frameBuilder: fadeInOver(number),
          )),
          whole: true,
        );
      },
    );
  }

  Widget _page(BuildContext context, int index, double aspect) {
    final current = index == _current;
    // Cut, every page of the book's shape takes a cut page's shape; one
    // shown whole (its print past the cut) sits in it, so the pages below
    // do not move as it arrives.
    final plan = _plan;
    final cut = plan != null && plan.fits(aspect) ? plan.shownAspect : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, c) {
          final px = _px(context, c.maxWidth);
          // Press and hold offers what to do at the page: a tap (to stop a
          // fling) must not move the voice. A screen reader's double tap
          // reads from the page, as its label says.
          return GestureDetector(
            onTap: widget.onTap,
            onLongPressStart: (d) => _onHold(index, d.globalPosition),
            onLongPressMoveUpdate: widget.drag == null ? null : (d) => _onDraw(d.globalPosition, d.offsetFromOrigin),
            onLongPressEnd: widget.drag == null ? null : (_) => _onLetGo(),
            child: Semantics(
              button: true,
              label: 'Page ${index + 1}. Double tap to read from here',
              onTap: () => widget.onTapPage(index),
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.standard),
                decoration: BoxDecoration(
                  color: _paper,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: current ? Skin.accentMarkOf(context) : Colors.transparent,
                    width: 3,
                  ),
                  boxShadow: Skin.lift(context),
                ),
                child: AspectRatio(
                  aspectRatio: cut ?? aspect,
                  child: _ZoomPage(
                    key: ValueKey(index),
                    page: index,
                    zooms: _zooms,
                    unzoom: _unzoom,
                    onZoom: _onZoom,
                    // A tap on the scrolling pages does nothing else.
                    quiet: (_, __) => true,
                    child: _PageImage(
                      id: _keyOf(index, px),
                      want: () => _want(index, px),
                      letGo: _letGo,
                      builder: (context, shown) {
                        final number = Center(
                          child: Text('${index + 1}', style: Skin.meta(context, color: Skin.inkFaint, size: 11)),
                        );
                        if (shown == null) return _ink(number);
                        final whole = cut != null && shown.crop == null;
                        // The page fades in over its number as it decodes,
                        // instead of popping over it.
                        return _lighted(
                          index,
                          shown,
                          _ink(Image.file(
                            File(shown.file),
                            fit: whole ? BoxFit.contain : BoxFit.fill,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.medium,
                            frameBuilder: fadeInOver(number),
                          )),
                          whole: whole,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One page's drawing at one width, waiting its turn, being made, or made
/// (see _PdfPagesViewState._want).
class _Draw {
  _Draw(this.key, this.index, this.make) {
    // Failed with nobody left to show it: not an error of the app's.
    done.future.ignore();
  }

  final String key;
  final int index;
  final Future<ShownPage> Function() make;
  final done = Completer<ShownPage>();

  /// Made: shown at once by a page built again (scrolled back to).
  ShownPage? shown;

  /// Pages on screen showing it; drawn even with none when [keep].
  int holders = 0;
  bool keep = false;
  bool started = false;

  /// When it was last asked for: the newest asked is drawn first.
  int asked = 0;
}

/// A page's drawing, asked for while this is on screen and let go as it
/// leaves; its number shows until it is made. One that fails is asked for
/// again a few times, a little later each time (a page drawn when memory
/// was short draws once there is room), instead of staying a number.
class _PageImage extends StatefulWidget {
  const _PageImage({required this.id, required this.want, required this.letGo, required this.builder});

  /// Which drawing (page, width, cut): another asks again.
  final String id;
  final _Draw Function() want;
  final void Function(_Draw draw) letGo;
  final Widget Function(BuildContext context, ShownPage? shown) builder;

  @override
  State<_PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<_PageImage> {
  static const _tries = 3;

  _Draw? _draw;
  ShownPage? _shown;
  int _failed = 0;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  void _ask() {
    final draw = widget.want();
    _draw = draw;
    final made = draw.shown;
    if (made != null) {
      _shown = made;
      return;
    }
    draw.done.future.then((shown) {
      if (mounted && _draw == draw) setState(() => _shown = shown);
    }, onError: (Object _) {
      if (!mounted || _draw != draw) return;
      widget.letGo(draw);
      _draw = null;
      if (_failed >= _tries) return;
      _failed++;
      _again = Timer(Duration(milliseconds: 800 * _failed), () {
        if (mounted) setState(_ask);
      });
    });
  }

  @override
  void didUpdateWidget(_PageImage old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) return;
    // Another width or cut: the one shown stays until the new one is made.
    _again?.cancel();
    final draw = _draw;
    if (draw != null) old.letGo(draw);
    _failed = 0;
    _ask();
  }

  @override
  void dispose() {
    _again?.cancel();
    final draw = _draw;
    if (draw != null) widget.letGo(draw);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _shown);
}

/// One page, zoomed by a pinch or by two taps, and moved under a finger
/// while zoomed in. The pinch is claimed as soon as a second finger is down
/// (see [_Pinch]), so the book's turn or the list's scroll, which follow one
/// finger, never take a pinch for themselves.
class _ZoomPage extends StatefulWidget {
  const _ZoomPage({
    super.key,
    required this.page,
    this.zooms,
    required this.unzoom,
    required this.onZoom,
    required this.quiet,
    required this.child,
  });

  final int page;

  /// The pages there are now, by number, when the voice is to be followed
  /// over them: this one is put in, and taken out as it goes.
  final Map<int, _ZoomPageState>? zooms;

  /// Brings the page back to its whole size each time it changes.
  final Listenable unzoom;

  /// The page was zoomed in ([zoomed]), or came back to its whole size.
  final void Function(int page, bool zoomed) onZoom;

  /// Whether a tap at [at] on the page (of [size]) does nothing else, so two
  /// of them zoom: a tap at a side turns the page instead.
  final bool Function(Offset at, Size size) quiet;
  final Widget child;

  @override
  State<_ZoomPage> createState() => _ZoomPageState();
}

class _ZoomPageState extends State<_ZoomPage> with SingleTickerProviderStateMixin {
  /// As close as a page comes, and how close two taps bring it.
  static const _most = 5.0;
  static const _closer = 2.5;

  final _zoom = TransformationController();

  /// The page itself, kept as it is when the zoom viewer comes and goes.
  final _pageKey = GlobalKey();
  late final _glide = AnimationController(vsync: this, duration: Motion.standard)..addListener(_onGlide);
  Matrix4Tween? _tween;
  bool _zoomed = false;

  /// A pinch begun: the page's zoom then, and the point of the page under
  /// the fingers, which stays under them.
  double _pinchScale = 1;
  Offset _pinchAt = Offset.zero;

  /// The finger on the page, and whether it is still a tap: not moved, not
  /// joined by another.
  int? _finger;
  Offset _downAt = Offset.zero;
  Duration _downTime = Duration.zero;
  bool _tap = false;

  /// The tap before, while a second can still make it two, and whether the
  /// finger on the page came down in time to be that second.
  Offset? _tapAt;
  Timer? _tapWindow;
  bool _second = false;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_onZoom);
    widget.unzoom.addListener(_whole);
    widget.zooms?[widget.page] = this;
  }

  @override
  void didUpdateWidget(_ZoomPage old) {
    super.didUpdateWidget(old);
    if (old.unzoom != widget.unzoom) {
      old.unzoom.removeListener(_whole);
      widget.unzoom.addListener(_whole);
    }
  }

  @override
  void dispose() {
    widget.unzoom.removeListener(_whole);
    if (widget.zooms?[widget.page] == this) widget.zooms?.remove(widget.page);
    _tapWindow?.cancel();
    _glide.dispose();
    _zoom.dispose();
    if (_zoomed) {
      // Gone while zoomed in (turned or scrolled away): the book turns by
      // hand again. After this frame: the tree is being taken down now.
      final page = widget.page, onZoom = widget.onZoom;
      WidgetsBinding.instance.addPostFrameCallback((_) => onZoom(page, false));
    }
    super.dispose();
  }

  void _onZoom() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed == _zoomed) return;
    // The viewer that pans a zoomed page is there only while zoomed in.
    setState(() => _zoomed = zoomed);
    widget.onZoom(widget.page, zoomed);
  }

  /// Zoom [s] with the page's corner at [at], held so the page still fills
  /// its place: nothing beside it shows while zoomed in.
  Matrix4 _fit(double s, Offset at) {
    final size = context.size ?? Size.zero;
    final x = at.dx.clamp(size.width * (1 - s), 0.0);
    final y = at.dy.clamp(size.height * (1 - s), 0.0);
    return Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, x, y, 0, 1);
  }

  void _glideTo(Matrix4 to) {
    _glide.stop();
    if (Motion.reduced(context)) {
      _zoom.value = to;
      return;
    }
    _tween = Matrix4Tween(begin: _zoom.value.clone(), end: to);
    unawaited(_glide.forward(from: 0));
  }

  void _onGlide() {
    final tween = _tween;
    if (tween != null) _zoom.value = tween.transform(Motion.out.transform(_glide.value));
  }

  /// What the voice was reading here last, in the page's own place.
  Rect? _with;

  /// The zoom as it is, or as it will be once it has glided there.
  Matrix4 get _going => _glide.isAnimating ? (_tween?.end ?? _zoom.value) : _zoom.value;

  /// How much of the page is in sight at zoom [scale] (now, when null).
  Size room(double? scale) {
    final size = context.size ?? Size.zero;
    final s = scale ?? _going.getMaxScaleOnAxis();
    return Size(size.width * 0.96 / s, size.height * (s > 1.01 ? 0.8 : 1) / s);
  }

  bool _inSight(Rect r) => (Offset.zero & (context.size ?? Size.zero)).overlaps(MatrixUtils.transformRect(_going, r));

  /// How far zoomed in the page is, with what the voice reads in sight; null
  /// when it is whole, or another part of it is being looked at.
  double? get withVoice {
    final at = _with;
    return _zoomed && at != null && _inSight(at) ? _going.getMaxScaleOnAxis() : null;
  }

  /// The voice reads [to], in the page's own place: zoomed in, the page goes
  /// with it, as long as what it read before was in sight. Someone looking
  /// at a picture elsewhere on it is left there. [across]: the whole
  /// sentence, whose sides are kept in sight when they fit; [scale]: brought
  /// as close as this, from the page before.
  void follow(Rect to, {required Rect across, double? scale}) {
    final before = _with;
    _with = to;
    final size = context.size;
    if (size == null || size.isEmpty || scale == null && (!_zoomed || before == null || !_inSight(before))) return;
    final m = _going;
    final s = scale ?? m.getMaxScaleOnAxis();
    var x = m.storage[12], y = m.storage[13];
    final side = size.width * 0.02;
    if (across.width * s > size.width - side * 2 && across.width * s < size.width * 1.08) {
      // A column about as wide as the screen: in the middle of it, and there
      // for every sentence of it.
      x = (size.width - across.width * s) / 2 - across.left * s;
    } else if (across.width * s <= size.width - side * 2) {
      if (across.right * s + x > size.width - side) x = size.width - side - across.right * s;
      if (across.left * s + x < side) x = side - across.left * s;
    } else if (to.right * s + x > size.width - side || to.left * s + x < side) {
      // A line longer than the screen: the word near its left side, with the
      // words that come after it in sight too, and the page then left still
      // until the voice has read up to the other side.
      x = side * 5 - to.left * s;
    }
    final low = size.height * 0.06, high = size.height * 0.88;
    if (to.top * s + y < low || to.bottom * s + y > high) {
      y = low + math.max(0, math.min(size.height * 0.16, high - low - to.height * s)) - to.top * s;
    }
    final next = _fit(s, Offset(x, y));
    if (scale == null && (next.storage[12] - m.storage[12]).abs() < 2 && (next.storage[13] - m.storage[13]).abs() < 2) return;
    _glideTo(next);
  }

  /// Back to the whole page (the book moved on).
  void _whole() {
    if (_zoom.value.getMaxScaleOnAxis() > 1.01) _glideTo(Matrix4.identity());
  }

  /// Two taps: closer, there; or back out to the whole page.
  void _toggle(Offset at) {
    if (_zoom.value.getMaxScaleOnAxis() > 1.01) {
      _glideTo(Matrix4.identity());
    } else {
      _glideTo(_fit(_closer, at - at * _closer));
    }
  }

  void _pinchStart(Offset focal) {
    _glide.stop();
    final m = _zoom.value;
    _pinchScale = m.getMaxScaleOnAxis();
    _pinchAt = Offset((focal.dx - m.storage[12]) / _pinchScale, (focal.dy - m.storage[13]) / _pinchScale);
  }

  void _pinchUpdate(double scale, Offset focal) {
    final s = (_pinchScale * scale).clamp(1.0, _most);
    _zoom.value = _fit(s, focal - _pinchAt * s);
  }

  void _pinchEnd() {
    // Let go near its whole size: exactly whole, so it turns again.
    if (_zoom.value.getMaxScaleOnAxis() < 1.01) _zoom.value = Matrix4.identity();
  }

  // Two taps, from the raw pointer: a recogniser for them would hold every
  // single tap back until it knew, and a tap at a side turns the page.

  void _down(PointerDownEvent e) {
    if (_finger != null) {
      _tap = false;
      return;
    }
    _finger = e.pointer;
    _downAt = e.localPosition;
    _downTime = e.timeStamp;
    _tap = true;
    _second = _tapAt != null;
    _tapWindow?.cancel();
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer == _finger && (e.localPosition - _downAt).distance > kTouchSlop) _tap = false;
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    // The page went while the finger was on it (the voice turned it, the
    // crop or the spread changed): its finger still lifts here, but there
    // is no page left to have tapped.
    if (!mounted) {
      _tapAt = null;
      return;
    }
    final size = context.size;
    // Held long, it was a press and hold (read from here), not a tap.
    final tap = _tap && size != null && e.timeStamp - _downTime < kLongPressTimeout && widget.quiet(e.localPosition, size);
    final before = _tapAt;
    _tapAt = null;
    if (!tap) return;
    if (_second && before != null && (e.localPosition - before).distance <= kDoubleTapSlop) {
      _toggle(e.localPosition);
      return;
    }
    _tapAt = e.localPosition;
    _tapWindow = Timer(kDoubleTapTimeout, () => _tapAt = null);
  }

  @override
  Widget build(BuildContext context) => Listener(
        // The whole page takes a finger, its blank parts too, as it did
        // when the zoom viewer (opaque) was always round it.
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: (e) {
          if (e.pointer != _finger) return;
          _finger = null;
          _tapAt = null;
        },
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            _Pinch: GestureRecognizerFactoryWithHandlers<_Pinch>(
              () => _Pinch(debugOwner: this),
              (pinch) => pinch
                ..onStart = _pinchStart
                ..onUpdate = _pinchUpdate
                ..onEnd = _pinchEnd,
            ),
          },
          // Only a zoomed page has the viewer that pans it. At its whole
          // size the viewer's own gesture took a fast flick of the list
          // (its first move past both slops at once, the viewer asked
          // first) and moved nothing, so the pages would not fling.
          child: _zoomed
              ? InteractiveViewer(
                  transformationController: _zoom,
                  minScale: 1,
                  maxScale: _most,
                  onInteractionStart: (_) => _glide.stop(),
                  child: KeyedSubtree(key: _pageKey, child: widget.child),
                )
              : KeyedSubtree(key: _pageKey, child: widget.child),
        ),
      );
}

/// Two fingers on a page, claimed the moment the second is down: before a
/// one-finger drag (the book's turn, the list's scroll) has gone far enough
/// to take them, which it did as one finger of a pinch moved. One finger
/// alone is never this gesture; it is left to the rest.
class _Pinch extends OneSequenceGestureRecognizer {
  _Pinch({super.debugOwner});

  void Function(Offset focal)? onStart;
  void Function(double scale, Offset focal)? onUpdate;
  VoidCallback? onEnd;

  final _at = <int, Offset>{};
  bool _pinching = false;
  double _span = 0;

  Offset get _focal {
    var sum = Offset.zero;
    for (final p in _at.values) {
      sum += p;
    }
    return sum / _at.length.toDouble();
  }

  double get _spread {
    final f = _focal;
    var sum = 0.0;
    for (final p in _at.values) {
      sum += (p - f).distance;
    }
    return sum / _at.length;
  }

  /// A pinch (re)started from where the fingers are now.
  void _begin() {
    _pinching = true;
    _span = _spread;
    onStart?.call(_focal);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _at[event.pointer] = event.localPosition;
    if (_at.length < 2) return;
    // Another finger joined a pinch: carry on from where they all are.
    if (_pinching) _begin();
    resolve(GestureDisposition.accepted);
  }

  @override
  void acceptGesture(int pointer) {
    if (!_pinching && _at.length >= 2) _begin();
  }

  @override
  void rejectGesture(int pointer) {
    _at.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      if (!_at.containsKey(event.pointer)) return;
      _at[event.pointer] = event.localPosition;
      if (_pinching && _at.length >= 2) onUpdate?.call(_span > 0 ? _spread / _span : 1, _focal);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _at.remove(event.pointer);
      if (_pinching) {
        if (_at.length >= 2) {
          _begin();
        } else {
          _pinching = false;
          onEnd?.call();
        }
      }
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (_pinching) onEnd?.call();
    _pinching = false;
    _at.clear();
    resolve(GestureDisposition.rejected);
  }

  @override
  String get debugDescription => 'pinch';
}

/// A page that zooms as a PDF's does: a pinch (claimed once a second finger
/// is down, so a swipe or a scroll is never taken for one), two taps where
/// [quiet] says a tap does nothing else, moved under a finger while zoomed
/// in. For another reader's pages (the comic reader's).
class ZoomablePage extends StatelessWidget {
  const ZoomablePage({
    super.key,
    required this.page,
    required this.unzoom,
    required this.onZoom,
    required this.quiet,
    required this.child,
  });

  final int page;

  /// Brings the page back to its whole size each time it changes.
  final Listenable unzoom;
  final void Function(int page, bool zoomed) onZoom;
  final bool Function(Offset at, Size size) quiet;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _ZoomPage(page: page, unzoom: unzoom, onZoom: onZoom, quiet: quiet, child: child);
}

/// A picture from the book, full screen, pinch to zoom.
class PictureViewer extends StatelessWidget {
  const PictureViewer({super.key, required this.file, this.caption});

  final File file;
  final String? caption;

  static Future<void> open(BuildContext context, File file, {String? caption}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => PictureViewer(file: file, caption: caption),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 1,
                maxScale: 8,
                child: Center(child: Image.file(file, fit: BoxFit.contain)),
              ),
            ),
            // Positioned, so the stack takes the whole screen: as the only
            // unpositioned child this button sized the stack to itself and
            // squeezed the picture into its corner.
            Positioned(
              top: 0,
              left: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: RoundButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    color: Colors.white.withValues(alpha: 0.14),
                    iconColor: Colors.white,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ),
            if ((caption ?? '').isNotEmpty)
              Positioned(
                left: 20,
                right: 20,
                bottom: 28,
                child: SafeArea(
                  child: Text(
                    caption!,
                    textAlign: TextAlign.center,
                    style: Skin.label(context, color: Colors.white70, size: 12.5),
                  ),
                ),
              ),
          ],
        ),
      );
}
