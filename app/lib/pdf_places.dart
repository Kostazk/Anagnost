import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'highlights.dart';
import 'lit_words.dart';
import 'marks.dart';
import 'page_crop.dart';
import 'error_log.dart' show scrubLine;
import 'scheduler.dart';
import 'speech_service.dart';
import 'work_log.dart';

// The sentence being read, and the saved quotes, lit on a PDF's own pages.
// The pages are pictures; where a sentence is on one is found from the page's
// words (page_words.dart), asked of the phone a page at a time.

/// Where a PDF's sentences are on its pages, found as pages are wanted: the
/// page being read and the next, and those with saved quotes in sight. A page
/// whose words could not be had (a scan has none) has an empty answer, and
/// nothing on it is lit.
class PdfPlaces extends ChangeNotifier {
  PdfPlaces(this._path, this._layout);

  static const _svc = SpeechService();

  final String _path;

  /// Pages kept, the last wanted of them.
  static const _keep = 24;

  ReadingLayout _layout;

  /// The book read another way (its notes too, say): the same words on the
  /// pages, and other sentences to find among them.
  set layout(ReadingLayout next) {
    if (identical(next, _layout)) return;
    _layout = next;
    _places.clear();
  }

  final _words = <int, PageWords>{};
  final _places = <int, PagePlaces>{};
  final _waiting = <int, Completer<void>>{};
  bool _reading = false;
  bool _asked = false;
  bool _gone = false;

  /// The phone cannot read the file: no page of it is asked for again.
  bool _closed = false;

  /// What is known of page [page]; null when it has not been looked at.
  PagePlaces? of(int page) {
    final known = _places[page];
    if (known != null) return known;
    final words = _words[page];
    if (words == null) return null;
    return _places[page] = PagePlaces.find(words, sentencesOfPage(_layout, page));
  }

  /// Looks at [page], unless it has been; listeners are told once it is
  /// known. The one wanted last is looked at first.
  Future<void> want(int page) {
    if (_gone || _closed || page < 0 || !_layout.hasPages) return Future.value();
    final known = _words.remove(page);
    if (known != null) {
      _words[page] = known;
      return Future.value();
    }
    final done = _waiting.remove(page) ?? Completer<void>();
    _waiting[page] = done;
    if (!_reading) unawaited(_read());
    return done.future;
  }

  Future<void> _read() async {
    _reading = true;
    _asked = true;
    while (_waiting.isNotEmpty && !_gone) {
      final page = _waiting.keys.last;
      var words = PageWords(const [], const []);
      if (!_closed) {
        try {
          words = await _svc.pdfWords(_path, page);
        } on Object catch (e) {
          _closed = true;
          WorkLog.instance.note('pdf page', {'page': page + 1, 'result': 'not read', 'said': scrubLine('$e', max: 300)});
        }
      }
      if (_gone) break;
      _words[page] = words;
      while (_words.length > _keep) {
        final old = _words.keys.first;
        _words.remove(old);
        _places.remove(old);
      }
      _waiting.remove(page)?.complete();
      notifyListeners();
    }
    _reading = false;
  }

  /// The pages sentence [unit] may be on: the one its paragraph begins on, to
  /// the one that begins after it. Two more paragraphs are looked at, as a
  /// caption of the first page may come between.
  (int, int) spanOf(int unit) {
    final l = _layout;
    final first = l.unitPage[unit];
    var at = l.units[unit], last = first, after = 0;
    for (var u = unit + 1; u < l.units.length; u++) {
      final next = l.units[u];
      if (next.blockIndex == at.blockIndex && next.sectionIndex == at.sectionIndex) continue;
      at = next;
      last = math.max(last, l.unitPage[u]);
      if (++after == 3) break;
    }
    // At the book's end nothing says where its last paragraph stops.
    return (first, after == 0 ? first + 2 : math.min(last, first + 3));
  }

  /// The page what stands at [offset] of sentence [unit] is printed on; of one
  /// that was not found (a formula), the page of the sentence before it. Null
  /// when that is not known yet, and then it is looked for.
  int? pageOf(int unit, {int offset = 0}) {
    final (first, last) = spanOf(unit);
    if (first == last) return first;
    int? on;
    for (var page = first; page <= last; page++) {
      final places = of(page);
      if (places == null) {
        unawaited(want(page));
        return null;
      }
      if (places.hasAt(unit, offset)) return page;
      if (on == null && places.has(unit)) on = page;
    }
    if (on != null) return on;
    final at = _layout.units[unit], before = unit > 0 ? _layout.units[unit - 1] : null;
    final same = before != null && before.blockIndex == at.blockIndex && before.sectionIndex == at.sectionIndex;
    return same ? pageOf(unit - 1, offset: before.text.length - 1) : first;
  }

  /// The first sentence that begins on [page]; null when it is not known.
  int? firstOn(int page) {
    final places = of(page);
    return places?.units.where((u) => places.hasAt(u, 0)).firstOrNull;
  }

  @override
  void dispose() {
    _gone = true;
    for (final done in _waiting.values) {
      done.complete();
    }
    _waiting.clear();
    if (_asked) unawaited(_svc.pdfWordsClose().catchError((Object _) {}));
    super.dispose();
  }
}

/// What the reader lights on the book's pages, and in which colours.
class PdfLight {
  const PdfLight({
    required this.marked,
    required this.word,
    required this.accent,
    required this.sentenceWash,
    required this.wordWash,
    this.highlights,
    this.dim,
    this.litInk,
  });

  /// The sentence washed (-1 for none), and its word being said.
  final ValueListenable<int> marked;
  final ValueListenable<WordMark> word;

  /// Saved quotes, by the sentences they hold.
  final ValueListenable<QuotesOn>? highlights;

  /// How far the page is dimmed round the sentence being read, and the ink
  /// its word is lit in then (see lit_words.dart).
  final ValueListenable<double>? dim;
  final Color? litInk;

  final Color accent;
  final Color sentenceWash;
  final Color wordWash;
}

/// The light over one page's picture, which it lies exactly on.
class PdfPageLight extends StatefulWidget {
  const PdfPageLight({
    super.key,
    required this.page,
    required this.shown,
    required this.places,
    required this.light,
    required this.pages,
    this.aspect,
    this.paper = Colors.white,
    this.night = false,
    this.onReady,
  });

  final int page;
  final ShownPage shown;

  /// The picture's shape, width over height, when it stands whole in the
  /// middle of its place; null when it fills it.
  final double? aspect;
  final PdfPlaces places;
  final PdfLight light;

  /// The page's paper as it is drawn, and whether its print is light on it.
  final Color paper;
  final bool night;

  /// The pages on screen now, by number: this one is put in, and taken out
  /// as it goes.
  final Map<int, PdfPageLightState> pages;

  /// The page has come on screen.
  final ValueChanged<int>? onReady;

  @override
  State<PdfPageLight> createState() => PdfPageLightState();
}

class PdfPageLightState extends State<PdfPageLight> {
  @override
  void initState() {
    super.initState();
    widget.pages[widget.page] = this;
    widget.light.highlights?.addListener(_onQuotes);
    _onQuotes();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady?.call(widget.page);
    });
  }

  @override
  void didUpdateWidget(PdfPageLight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.light.highlights != widget.light.highlights) {
      oldWidget.light.highlights?.removeListener(_onQuotes);
      widget.light.highlights?.addListener(_onQuotes);
      _onQuotes();
    }
  }

  @override
  void dispose() {
    widget.light.highlights?.removeListener(_onQuotes);
    if (widget.pages[widget.page] == this) widget.pages.remove(widget.page);
    super.dispose();
  }

  /// A quote saved on this page, or on one before it that may run on to it:
  /// the page is looked at for where it is. One without any is not.
  void _onQuotes() {
    final quotes = widget.light.highlights?.value;
    if (quotes == null || quotes.isEmpty) return;
    for (final unit in quotes.keys) {
      final (first, last) = widget.places.spanOf(unit);
      if (widget.page < first || widget.page > last) continue;
      unawaited(widget.places.want(widget.page));
      return;
    }
  }

  RenderBox? get _box {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  /// The box round sentence [unit], from [start] to [end] of it when they are
  /// given, in this page's own place; null when it is not on it.
  Rect? boundsOf(int unit, [int start = 0, int? end]) {
    final box = _box;
    final found = widget.places.of(widget.page)?.boxes(unit, start, end) ?? const [];
    if (box == null || found.isEmpty) return null;
    final on = _Picture(widget.shown, widget.aspect, box.size);
    return found.map(on.rect).reduce((a, b) => a.expandToInclude(b));
  }

  /// [local], in this page's place, on the screen; as it is zoomed.
  Rect? onScreen(Rect local) {
    final box = _box;
    return box == null ? null : MatrixUtils.transformRect(box.getTransformTo(null), local);
  }

  /// The sentence under the finger at [global], and the place in it.
  ({int unit, int offset})? at(Offset global) {
    final box = _box;
    if (box == null) return null;
    final p = _Picture(widget.shown, widget.aspect, box.size).page(box.globalToLocal(global));
    return widget.places.of(widget.page)?.at(p.dx, p.dy);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: CustomPaint(
          size: Size.infinite,
          // Laid on what is under it (see the painter): never kept as a
          // picture of its own.
          willChange: true,
          painter: PdfLightPainter(
            page: widget.page,
            shown: widget.shown,
            aspect: widget.aspect,
            places: widget.places,
            light: widget.light,
            paper: widget.paper,
            night: widget.night,
          ),
        ),
      );
}

/// A page's picture in its place of [size]: where a part of the page is in
/// it, and what part is at a point of it.
class _Picture {
  _Picture(this.shown, double? aspect, Size size)
      : place = aspect == null
            ? Offset.zero & size
            : Alignment.center.inscribe(applyBoxFit(BoxFit.contain, Size(aspect, 1), size).destination, Offset.zero & size);

  final ShownPage shown;

  /// The picture itself.
  final Rect place;

  Rect rect(PageBox b) => Rect.fromPoints(
        place.topLeft + shown.toShown(Offset(b.left, b.top), place.size),
        place.topLeft + shown.toShown(Offset(b.right, b.bottom), place.size),
      );

  Offset page(Offset local) => shown.toPage(local - place.topLeft, place.size);
}

/// Lights [page]: saved quotes in their colours, the sentence being read and
/// its word in the page tone's washes, as on the text. The print is part of
/// the picture, so the washes are laid on it as a marker pen's ink is, and it
/// stays as black as it was; on a page drawn light on dark, as light is.
/// With the words lit and not washed, the page round the sentence pales
/// into its paper instead.
@visibleForTesting
class PdfLightPainter extends CustomPainter {
  PdfLightPainter({
    required this.page,
    required this.shown,
    required this.aspect,
    required this.places,
    required this.light,
    this.paper = Colors.white,
    this.night = false,
  }) : super(repaint: Listenable.merge([places, light.marked, light.word, light.highlights, light.dim]));

  final int page;
  final ShownPage shown;
  final double? aspect;
  final PdfPlaces places;
  final PdfLight light;
  final Color paper;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    final picture = _Picture(shown, aspect, size);
    final here = places.of(page);
    final voice = light.marked.value;
    final dim = light.dim?.value ?? 0.0;
    canvas
      ..save()
      ..clipRect(picture.place);

    final spoken = here == null || voice < 0 ? const <PageBox>[] : here.boxes(voice);
    final sentence = _around(spoken.map(picture.rect));
    final w = light.word.value;
    final word = spoken.isNotEmpty && w.unit == voice && w.end > w.start
        ? _around(here!.boxes(voice, w.start, w.end).map(picture.rect))
        : null;

    // Only round a sentence that is lit: a formula, which is not found, left
    // the whole page pale.
    if (dim > 0 && voice >= 0 && (spoken.isNotEmpty || _litElsewhere(voice))) {
      canvas.drawPath(
        Path.combine(PathOperation.difference, Path()..addRect(picture.place), sentence),
        Paint()..color = paper.withValues(alpha: 1 - restOf(dim)),
      );
    }
    final quotes = light.highlights?.value ?? const <int, List<QuoteOn>>{};
    if (here != null && quotes.isNotEmpty) _quotes(canvas, picture, here, quotes);
    if (spoken.isNotEmpty) {
      _wash(
        canvas,
        word == null ? sentence : Path.combine(PathOperation.difference, sentence, word),
        washAt(light.sentenceWash, dim),
      );
      if (word != null) {
        _wash(canvas, word, washAt(light.wordWash, dim));
        if (light.litInk case final ink? when dim > 0) _ink(canvas, word, ink, dim);
      }
    }
    canvas.restore();
  }

  bool _litElsewhere(int unit) {
    final (first, last) = places.spanOf(unit);
    for (var p = first; p <= last; p++) {
      if (p != page && (places.of(p)?.has(unit) ?? false)) return true;
    }
    return false;
  }

  /// The saved quotes on the page, each washed (or underlined) as one, over
  /// the spaces between its sentences too.
  void _quotes(Canvas canvas, _Picture picture, PagePlaces here, QuotesOn quotes) {
    final units = [
      for (final u in here.units)
        if (quotes.containsKey(u)) u,
    ]..sort();
    for (final unit in units) {
      for (final (:mark, :start, :end) in quotes[unit]!) {
        // Washed with the sentence before it, when that is on the page too.
        if (here.has(unit - 1) && quoteOn(quotes, unit - 1, mark) != null) continue;
        final on = [unit];
        var to = end;
        while (here.has(on.last + 1)) {
          final next = quoteOn(quotes, on.last + 1, mark);
          if (next == null) break;
          on.add(on.last + 1);
          to = next.end;
        }
        _quote(canvas, mark, here.boxesOf(on, start: start, end: to).map(picture.rect));
      }
    }
  }

  void _quote(Canvas canvas, Mark mark, Iterable<Rect> rects) {
    if (mark.underline) {
      final line = Paint()..color = highlightLine(mark.colour, accent: light.accent, dark: night);
      for (final r in rects) {
        final thick = math.max(r.height * 0.09, 1.0);
        canvas.drawRect(Rect.fromLTWH(r.left, r.bottom - r.height * 0.1, r.width, thick), line);
      }
    } else {
      _wash(canvas, _around(rects), highlightWash(mark.colour, accent: light.accent, dark: night));
    }
  }

  /// [rects], a line each, as one shape with a little room at its sides.
  static Path _around(Iterable<Rect> rects) {
    final path = Path();
    for (final r in rects) {
      final h = r.height;
      path.addRRect(RRect.fromRectAndRadius(
        Rect.fromLTRB(r.left - h * 0.1, r.top - h * 0.02, r.right + h * 0.1, r.bottom + h * 0.02),
        Radius.circular(h * 0.16),
      ));
    }
    return path;
  }

  void _wash(Canvas canvas, Path path, Color wash) {
    if (wash.a <= 0) return;
    canvas.drawPath(
      path,
      night
          ? (Paint()
            ..color = wash
            ..blendMode = BlendMode.plus)
          : (Paint()
            ..color = Color.alphaBlend(wash, Colors.white)
            ..blendMode = BlendMode.modulate),
    );
  }

  /// The print in [path] turned to [ink], by [dim]: black print made lighter
  /// by it, and white paper as it was; light print made darker.
  void _ink(Canvas canvas, Path path, Color ink, double dim) => canvas.drawPath(
        path,
        night
            ? (Paint()
              ..color = Color.lerp(Colors.white, ink.withValues(alpha: 1), dim)!
              ..blendMode = BlendMode.modulate)
            : (Paint()
              ..color = ink.withValues(alpha: dim)
              ..blendMode = BlendMode.plus),
      );

  @override
  bool shouldRepaint(PdfLightPainter old) =>
      old.page != page ||
      old.shown != shown ||
      old.aspect != aspect ||
      old.places != places ||
      old.light != light ||
      old.paper != paper ||
      old.night != night;
}
