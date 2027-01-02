import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'book_tint.dart';
import 'marks.dart';
import 'quote_sheet.dart';
import 'share_card.dart';
import 'theme.dart';
import 'ui.dart';
import 'word_range.dart';

// The five highlighter colours; the sixth is the book's own accent.
const _yellow = Color(0xFFF2C230);
const _green = Color(0xFF5DB866);
const _blue = Color(0xFF4F8EDF);
const _red = Color(0xFFE0605A);
const _violet = Color(0xFF9B6BD6);

/// [colour] at full strength: a swatch, a quote's edge in Saved.
Color markSwatch(MarkColour colour, Color accent) => switch (colour) {
      MarkColour.accent => accent,
      MarkColour.yellow => _yellow,
      MarkColour.green => _green,
      MarkColour.blue => _blue,
      MarkColour.red => _red,
      MarkColour.violet => _violet,
    };

/// A saved quote's wash on the page: soft enough to read through, and
/// lighter than the voice's sentence, which is laid over it.
Color highlightWash(MarkColour colour, {required Color accent, required bool dark}) =>
    markSwatch(colour, accent).withValues(
      alpha: switch (colour) {
        MarkColour.accent => dark ? 0.16 : 0.12,
        MarkColour.yellow => dark ? 0.22 : 0.34,
        MarkColour.green => dark ? 0.22 : 0.24,
        MarkColour.blue => dark ? 0.24 : 0.22,
        MarkColour.red => dark ? 0.22 : 0.20,
        MarkColour.violet => dark ? 0.24 : 0.20,
      },
    );

/// An underlined quote's line under its words: its colour at full
/// strength, a little deeper on a light page and lighter on a dark one, so
/// it shows on either.
Color highlightLine(MarkColour colour, {required Color accent, required bool dark}) {
  final c = markSwatch(colour, accent);
  return Color.lerp(c, dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000), 0.12)!;
}

/// How thick an underlined quote's line is, for text [fontSize] high.
double underlineThickness(double fontSize) => (fontSize * 0.09).clamp(1.5, 3.0);

/// Whether text in [ink] sits on a dark page (light ink).
bool darkPage(Color? ink) => (ink?.computeLuminance() ?? 0) > 0.4;

/// What of a sentence a quote holds: from letter [start] to before [end] of
/// it, all of it or a few of its words.
typedef QuoteOn = ({Mark mark, int start, int end});

/// Sentence -> the quotes on it, the oldest first: where two are on the same
/// words, the newer one's colour shows.
typedef QuotesOn = Map<int, List<QuoteOn>>;

/// The quotes and highlights of [layout]'s book on its sentences, for each in one of
/// its chapters (a web novel's chapter not on the phone has none).
QuotesOn highlightUnits(ReadingLayout layout, Iterable<Mark> marks) {
  final out = <int, List<QuoteOn>>{};
  if (layout.isEmpty) return out;
  final chapters = layout.chapters.toSet();
  // Saved newest first: laid oldest first, so the newest is on top.
  for (final m in marks.toList().reversed) {
    if (!m.ofWords || !chapters.contains(m.at.sectionIndex)) continue;
    _lay(out, layout, m, rangeOfMark(layout, m));
  }
  return out;
}

void _lay(QuotesOn on, ReadingLayout layout, Mark m, WordRange r) {
  for (var u = r.first; u <= r.last; u++) {
    final part = (mark: m, start: u == r.first ? r.start : 0, end: u == r.last ? r.end : layout.units[u].text.length);
    if (part.end > part.start) on[u] = [...?on[u], part];
  }
}

/// The part of quote [m] on sentence [unit], if it is on it.
QuoteOn? quoteOn(QuotesOn quotes, int unit, Mark m) => quotes[unit]?.where((q) => q.mark.id == m.id).firstOrNull;

/// The saved quotes of one book by the sentences they hold, kept up to date
/// as quotes are saved, coloured, changed and removed: what the page washes.
class Highlights extends ChangeNotifier implements ValueListenable<QuotesOn> {
  Highlights(this._layout) {
    MarkStore.instance.changes.addListener(_update);
    _value = _found();
  }

  /// The chapters washed: more of them once a web novel's chapters after
  /// the page's are joined on, and the quotes in them washed too.
  ReadingLayout get layout => _layout;
  ReadingLayout _layout;
  set layout(ReadingLayout next) {
    if (identical(next, _layout)) return;
    _layout = next;
    _update();
  }

  QuotesOn _value = const {};

  @override
  QuotesOn get value => _value;

  /// The quote over letter [offset] of sentence [unit], if one is.
  Mark? at(int unit, int offset) => _value[unit]
      ?.where((q) => offset >= q.start && (offset <= q.end || q.end == layout.units[unit].text.length))
      .lastOrNull
      ?.mark;

  /// The first sentence of quote [m] on the page.
  int? startOf(Mark m) {
    int? first;
    for (final u in _value.keys) {
      if (quoteOn(_value, u, m) != null && (first == null || u < first)) first = u;
    }
    return first;
  }

  /// The words a finger is being drawn over, washed as they will be, [like]
  /// this mark (a quote's wash without one); null for none.
  void choose(WordRange? words, {Mark? like}) {
    _choosing = words;
    _like = like;
    _update();
  }

  WordRange? _choosing;
  Mark? _like;

  QuotesOn _found() {
    final quotes = highlightUnits(layout, MarkStore.instance.forBook(layout.book.id));
    if (_choosing case final r? when r.last < layout.units.length) {
      _lay(
        quotes,
        layout,
        Mark(
          id: '',
          bookId: layout.book.id,
          bookTitle: '',
          kind: MarkKind.quote,
          at: cursorOf(layout.units[r.first]),
          text: '',
          created: DateTime.fromMillisecondsSinceEpoch(0),
          colour: _like?.colour ?? MarkColour.accent,
          underline: _like?.underline ?? false,
        ),
        r,
      );
    }
    return quotes;
  }

  void _update() {
    final next = _found();
    final same = sameQuotes(next, _value);
    // Also when they look the same: a note changed is read from here.
    _value = next;
    if (!same) notifyListeners();
  }

  @override
  void dispose() {
    MarkStore.instance.changes.removeListener(_update);
    super.dispose();
  }
}

/// Whether [a] and [b] wash the same words the same way.
bool sameQuotes(QuotesOn a, QuotesOn b) {
  if (a.length != b.length) return false;
  for (final MapEntry(:key, :value) in a.entries) {
    final other = b[key];
    if (other == null || other.length != value.length) return false;
    for (var i = 0; i < value.length; i++) {
      final (mark: m, :start, :end) = value[i];
      final (mark: o, start: s, end: e) = other[i];
      if (o.id != m.id || o.colour != m.colour || o.underline != m.underline || s != start || e != end) return false;
    }
  }
  return true;
}

/// One piece of a paragraph and what lies behind it; [spoken] in the
/// sentence being read, [word] its word.
/// [line]: the colour of an underlined quote's line under it.
typedef WashRun = ({int start, int end, Color? wash, bool spoken, bool word, Color? line});

/// Paragraph [item] of [layout] cut where its washes change: [quotes]' colours
/// first, and over them the sentence being read ([spoken], -1 for none). Its
/// word ([wordStart] to [wordEnd] in that sentence, -1 for none) lies on its
/// own wash alone, as the guard reads it (see readAloudOf): laid over a
/// quote's, it no longer read by night. A quote of several sentences is
/// washed across the gaps between them too.
List<WashRun> washRuns({
  required ReadingLayout layout,
  required LayoutItem item,
  required QuotesOn quotes,
  required Color Function(Mark m) quoteWash,
  Color Function(Mark m)? quoteLine,
  required int spoken,
  required Color sentenceWash,
  required Color wordWash,
  int wordStart = -1,
  int wordEnd = -1,
}) {
  final text = item.block?.text ?? '';
  final n = text.length;
  final cuts = <int>{0, n};
  final under = <(int, int, Color)>[];
  final lines = <(int, int, Color)>[];
  final end = item.firstUnit + item.unitCount;
  for (var u = item.firstUnit; u < end; u++) {
    for (final (mark: m, start: from, end: to) in quotes[u] ?? const <QuoteOn>[]) {
      final at = layout.unitOffset[u];
      final s = (at + from).clamp(0, n);
      final on = u + 1 < end && quoteOn(quotes, u + 1, m) != null;
      final next = on ? layout.unitOffset[u + 1].clamp(s, n) : (at + to).clamp(s, n);
      if (next <= s) continue;
      if (m.underline && quoteLine != null) {
        // Underlined to the end of its last word, not across the gap after.
        final last = on ? next : (at + layout.units[u].text.substring(0, to).trimRight().length).clamp(s, n);
        lines.add((s, last, quoteLine(m)));
        cuts
          ..add(s)
          ..add(last)
          ..add(next);
        continue;
      }
      under.add((s, next, quoteWash(m)));
      cuts
        ..add(s)
        ..add(next);
    }
  }
  var ss = -1, se = -1, ws = -1, we = -1;
  if (spoken >= 0 && item.containsUnit(spoken)) {
    ss = layout.unitOffset[spoken].clamp(0, n);
    se = (ss + layout.units[spoken].text.length).clamp(ss, n);
    cuts
      ..add(ss)
      ..add(se);
    if (wordStart >= 0) {
      ws = (ss + wordStart).clamp(ss, se);
      we = (ss + wordEnd).clamp(ws, se);
      if (we > ws) {
        cuts
          ..add(ws)
          ..add(we);
      } else {
        ws = we = -1;
      }
    }
  }
  final points = cuts.toList()..sort();
  final out = <WashRun>[];
  for (var i = 0; i + 1 < points.length; i++) {
    final a = points[i], b = points[i + 1];
    if (b <= a) continue;
    Color? base;
    for (final (s, e, c) in under) {
      if (a >= s && a < e) base = c;
    }
    Color? line;
    for (final (s, e, c) in lines) {
      if (a >= s && a < e) line = c;
    }
    final inSentence = a >= ss && a < se;
    final inWord = a >= ws && a < we;
    final over = inSentence ? sentenceWash : null;
    // A word lit, and not washed, leaves a quote's colour under it whole.
    final wash = inWord && wordWash.a > 0 ? wordWash : (over == null ? base : (base == null ? over : Color.alphaBlend(over, base)));
    final last = out.lastOrNull;
    if (last != null &&
        last.wash == wash &&
        last.line == line &&
        last.spoken == inSentence &&
        last.word == inWord &&
        last.end == a) {
      out
        ..removeLast()
        ..add((start: last.start, end: b, wash: wash, spoken: inSentence, word: inWord, line: line));
    } else {
      out.add((start: a, end: b, wash: wash, spoken: inSentence, word: inWord, line: line));
    }
  }
  return out;
}

/// A tap on a saved quote or a highlight on the page: its words and note, its colour, and
/// what can be done with it. True when the reader chose to read from it.
Future<bool> showQuoteActions(BuildContext context, Mark mark, {String? cover, String? author}) async {
  final store = MarkStore.instance;
  var shown = mark;
  final picked = await showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => carryTint(
      context,
      SafeArea(
        child: StatefulBuilder(
          builder: (ctx, setSheet) => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                  child: Text(
                    shown.text,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'Newsreader',
                      fontStyle: FontStyle.italic,
                      fontSize: 16,
                      height: 1.4,
                      color: Skin.inkSoftOn(ctx),
                    ),
                  ),
                ),
                if (shown.note != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2, right: Gap.s),
                          child: Icon(Icons.sticky_note_2_outlined, size: 18, color: Skin.accentInkOf(ctx)),
                        ),
                        Expanded(
                          child: Text(shown.note!,
                              style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(ctx))),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xs, Gap.xl, Gap.s),
                  child: ColourChoice(
                    value: shown.colour,
                    onChanged: (c) {
                      shown = shown.withColour(c);
                      setSheet(() {});
                      unawaited(store.update(shown));
                    },
                    underline: shown.underline,
                    onUnderline: (on) {
                      shown = shown.withUnderline(on);
                      setSheet(() {});
                      unawaited(store.update(shown));
                    },
                  ),
                ),
                SheetAction(
                  icon: Icons.edit_note_rounded,
                  label: shown.note == null ? 'Add a note' : 'Change the note',
                  onTap: () => Navigator.pop(ctx, 'note'),
                ),
                if (shown.kind == MarkKind.highlight)
                  SheetAction(
                    icon: Icons.format_quote_rounded,
                    label: 'Save as a quote',
                    onTap: () => Navigator.pop(ctx, 'quote'),
                  ),
                SheetAction(
                    icon: Icons.ios_share_rounded, label: 'Share as a picture', onTap: () => Navigator.pop(ctx, 'share')),
                SheetAction(icon: Icons.play_arrow_rounded, label: 'Read from here', onTap: () => Navigator.pop(ctx, 'read')),
                SheetAction(
                  icon: Icons.delete_outline_rounded,
                  label: 'Remove the ${shown.kind.name}',
                  onTap: () => Navigator.pop(ctx, 'remove'),
                ),
                const SizedBox(height: Gap.s),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (!context.mounted) return false;
  switch (picked) {
    case 'note':
      final note = await askNote(context, initial: shown.note ?? '');
      if (note != null) await store.update(shown.withNote(note));
    case 'quote':
      await store.update(shown.asQuote());
      if (context.mounted) {
        showSnack(context, 'Saved to your quotes.',
            actionLabel: 'Undo', onAction: () => unawaited(store.update(shown)));
      }
    case 'share':
      await showQuoteShare(context, shown, cover: cover, author: author);
    case 'read':
      return true;
    case 'remove':
      await store.remove(shown.id);
      if (context.mounted) {
        showSnack(context, '${shown.kind.label} removed.', actionLabel: 'Undo', onAction: () => unawaited(store.restore(shown)));
      }
  }
  return false;
}

/// The colours a quote can be washed in, as a row of swatches, and, when
/// [onUnderline] is given, whether it is underlined instead of washed.
/// It wraps onto a second line on a narrow phone or with large text.
class ColourChoice extends StatelessWidget {
  const ColourChoice({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 30,
    this.underline = false,
    this.onUnderline,
  });

  final MarkColour value;
  final ValueChanged<MarkColour> onChanged;
  final double size;
  final bool underline;
  final ValueChanged<bool>? onUnderline;

  @override
  Widget build(BuildContext context) {
    final accent = Skin.accentOf(context);
    final ink = Skin.inkOn(context);
    return Wrap(
      spacing: Gap.m,
      runSpacing: Gap.s,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final c in MarkColour.values)
          Semantics(
            button: true,
            selected: c == value,
            label: '${c.label} highlight',
            child: InkResponse(
              onTap: () => onChanged(c),
              radius: size * 0.8,
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.quick),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: markSwatch(c, accent),
                  shape: BoxShape.circle,
                  border: Border.all(color: c == value ? ink : Colors.transparent, width: 2),
                ),
                child: c == value ? Icon(Icons.check_rounded, size: size * 0.55, color: Colors.white) : null,
              ),
            ),
          ),
        if (onUnderline != null)
          Semantics(
            button: true,
            toggled: underline,
            label: 'Underline instead of a wash',
            child: Tooltip(
              message: 'Underline',
              child: InkResponse(
                onTap: () => onUnderline!(!underline),
                radius: size * 0.8,
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.quick),
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: underline ? ink.withValues(alpha: 0.14) : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(color: underline ? ink : Skin.inkSoftOn(context), width: underline ? 2 : 1),
                  ),
                  child: Icon(Icons.format_underlined_rounded, size: size * 0.6, color: ink),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
