import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'highlights.dart';
import 'marks.dart';
import 'reader_links.dart' show paragraphOf;
import 'theme.dart';
import 'word_range.dart';

/// Sentences [first] to [last], with those of their words that are [chosen]
/// washed as a quote is: a finger drawn across words chooses them instead,
/// and the two ends can be moved by themselves.
class WordPicker extends StatefulWidget {
  const WordPicker({
    super.key,
    required this.layout,
    required this.first,
    required this.last,
    required this.chosen,
    required this.onChosen,
    required this.style,
  });

  final ReadingLayout layout;
  final int first;
  final int last;
  final WordRange chosen;
  final ValueChanged<WordRange> onChosen;
  final TextStyle style;

  @override
  State<WordPicker> createState() => _WordPickerState();
}

class _WordPickerState extends State<WordPicker> {
  final _key = GlobalKey();

  /// The word that stays while the finger moves.
  ({int unit, int offset})? _stays;

  /// From the finger to the middle of the line it moves an end on.
  Offset _off = Offset.zero;

  ReadingLayout get _l => widget.layout;

  /// Where sentence [unit] begins in the words shown.
  int _begin(int unit) {
    var at = 0;
    for (var u = widget.first; u < unit; u++) {
      at += _l.units[u].text.length + 1;
    }
    return at;
  }

  int get _start => _begin(widget.chosen.first) + widget.chosen.start;
  int get _end => _begin(widget.chosen.last) + widget.chosen.end;

  RenderParagraph? get _paragraph => paragraphOf(_key.currentContext?.findRenderObject());

  ({int unit, int offset})? _at(Offset global) {
    final paragraph = _paragraph;
    if (paragraph == null) return null;
    var left = paragraph.getPositionForOffset(paragraph.globalToLocal(global)).offset;
    for (var u = widget.first; u < widget.last; u++) {
      final n = _l.units[u].text.length;
      if (left <= n) return (unit: u, offset: left);
      left -= n + 1;
    }
    return (unit: widget.last, offset: left.clamp(0, _l.units[widget.last].text.length));
  }

  void _choose(({int unit, int offset})? at) {
    final stays = _stays;
    if (stays == null || at == null) return;
    final next = wordsBetween(_l, stays, at);
    if (next == widget.chosen) return;
    HapticFeedback.selectionClick();
    widget.onChosen(next);
  }

  void _draw(Offset global) {
    _off = Offset.zero;
    _stays = _at(global);
    _choose(_stays);
  }

  void _move(Offset global) => _choose(_at(global + _off));

  /// Whether the finger came down by an end, and which: that one goes with it.
  bool _takes(Offset global) {
    final paragraph = _paragraph;
    if (paragraph == null) return false;
    final ends = endsOf(paragraph, _start, _end);
    final at = paragraph.globalToLocal(global);
    double away(Rect r) => (at - r.center).distance;
    final first = away(ends.$1) < away(ends.$2);
    final near = first ? ends.$1 : ends.$2;
    if (!near.inflate(24).contains(at)) return false;
    _stays = first ? lastWordOf(_l, widget.chosen) : firstWordOf(_l, widget.chosen);
    _off = near.center - at;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final text = [for (var u = widget.first; u <= widget.last; u++) _l.units[u].text].join(' ');
    final accent = Skin.accentOf(context);
    final ink = widget.style.color ?? Skin.inkOn(context);
    final away = TextStyle(color: ink.withValues(alpha: 0.5));
    final start = _start, end = _end;
    return RawGestureDetector(
      gestures: {
        _EndDrag: GestureRecognizerFactoryWithHandlers<_EndDrag>(
          () => _EndDrag(takes: _takes),
          (r) => r.onUpdate = (d) => _move(d.globalPosition),
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // From where the finger came down, not where it was first seen to move.
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (d) => _draw(d.globalPosition),
        onHorizontalDragUpdate: (d) => _move(d.globalPosition),
        onLongPressStart: (d) => _draw(d.globalPosition),
        onLongPressMoveUpdate: (d) => _move(d.globalPosition),
        child: CustomPaint(
          foregroundPainter: _Ends(paragraph: _key, start: start, end: end, colour: Skin.accentMarkOf(context)),
          child: Text.rich(
            key: _key,
            style: widget.style,
            semanticsLabel: text.substring(start, end),
            TextSpan(children: [
              TextSpan(text: text.substring(0, start), style: away),
              TextSpan(
                text: text.substring(start, end),
                style: TextStyle(
                    backgroundColor: highlightWash(MarkColour.accent, accent: accent, dark: darkPage(ink))),
              ),
              TextSpan(text: text.substring(end), style: away),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The two ends of the words [start] to [end] of [paragraph], each a line as
/// high as its line of text.
(Rect, Rect) endsOf(RenderParagraph paragraph, int start, int end) {
  Rect line(int from, int to, {required bool last}) {
    final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: to));
    if (boxes.isEmpty) return Rect.zero;
    final box = last ? boxes.last : boxes.first;
    final x = last ? box.end : box.start;
    return Rect.fromLTRB(x - 1, box.top, x + 1, box.bottom);
  }

  return (line(start, start + 1, last: false), line(end - 1, end, last: true));
}

/// Takes a finger that comes down by one of the ends at once, before the
/// sheet can take it for a drag of its own.
class _EndDrag extends PanGestureRecognizer {
  _EndDrag({required this.takes});

  final bool Function(Offset global) takes;

  @override
  bool isPointerAllowed(PointerEvent event) => super.isPointerAllowed(event) && takes(event.position);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _Ends extends CustomPainter {
  const _Ends({required this.paragraph, required this.start, required this.end, required this.colour});

  final GlobalKey paragraph;
  final int start;
  final int end;
  final Color colour;

  /// Round, and clear of the letters beside it.
  static const _knob = 5.5;

  @override
  void paint(Canvas canvas, Size size) {
    final render = paragraphOf(paragraph.currentContext?.findRenderObject());
    if (render == null || end <= start) return;
    final (a, b) = endsOf(render, start, end);
    final paint = Paint()..color = colour;
    canvas
      ..drawRect(a, paint)
      ..drawCircle(a.topCenter.translate(0, -_knob / 2), _knob, paint)
      ..drawRect(b, paint)
      ..drawCircle(b.bottomCenter.translate(0, _knob / 2), _knob, paint);
  }

  @override
  bool shouldRepaint(_Ends old) => old.start != start || old.end != end || old.colour != colour;
}
