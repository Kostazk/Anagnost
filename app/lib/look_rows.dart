import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import 'own_fonts.dart';
import 'page_style.dart';
import 'prefs.dart';
import 'premium.dart';
import 'theme.dart';
import 'ui.dart';

/// What is set by eye, over the page it changes: size, line spacing,
/// margins, font and weight, each on a line of its own with its few choices
/// beside its name, two lines side by side where there is room.
///
/// On a page wide enough for a line's width to set where the text ends, that
/// width takes the margins' place, and they come last only while they still
/// change something.
///
/// A tap chooses. Held, a choice is only shown: [onHeld] is told what is
/// held so that the panel can get out of the way, and letting go puts back
/// what was. The size's buttons, held, go on step by step, and it stays
/// where they are let go.
class LookRows extends StatefulWidget {
  const LookRows({
    super.key,
    required this.prefs,
    required this.onChanged,
    required this.onHeld,
    this.language = 'en',
  });

  final ListeningPrefs prefs;
  final VoidCallback onChanged;

  /// What is being held ("Line spacing: Relaxed"), and null once let go.
  final ValueChanged<String?> onHeld;
  final String language;

  static const minSize = 14.0;
  static const maxSize = 30.0;

  @override
  State<LookRows> createState() => _LookRowsState();
}

class _LookRowsState extends State<LookRows> {
  ListeningPrefs get _prefs => widget.prefs;

  /// What is set here: the type of the language read.
  PageType get _type => _prefs.typeFor(widget.language);

  /// Puts back what a held choice took the place of; null with none held.
  VoidCallback? _putBack;
  Timer? _steps;

  /// Which of the line's width and the margins are offered.
  var _wide = false;
  var _margins = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOwnFont());
  }

  /// The reader's own font is loaded with the page that uses it. Here it is
  /// one of the choices, drawn in its own letters, before any does.
  Future<void> _loadOwnFont() async {
    final (root, file) = (ListeningPrefs.libraryDir, _prefs.ownFont);
    if (root == null || file == null || OwnFonts.family != null) return;
    if (await OwnFonts.use(root, file) && mounted) setState(() {});
  }

  @override
  void dispose() {
    _steps?.cancel();
    final back = _putBack;
    if (back != null) {
      final prefs = _prefs;
      // Closed with a choice still held. Not now: the page may not be told
      // of a change while this is being taken down.
      scheduleMicrotask(() {
        back();
        prefs.save();
      });
    }
    super.dispose();
  }

  void _choose(VoidCallback change) {
    HapticFeedback.selectionClick();
    change();
    _prefs.save();
    widget.onChanged();
  }

  /// [change] on the page only, until [_letGo]. Nothing is written.
  void _hold(String what, {required VoidCallback change, required VoidCallback back}) {
    _putBack?.call();
    _putBack = back;
    change();
    ListeningPrefs.revision.value++;
    widget.onHeld(what);
  }

  void _letGo() {
    final back = _putBack;
    if (back == null) return;
    _putBack = null;
    back();
    _prefs.save();
    widget.onHeld(null);
    widget.onChanged();
  }

  bool _step(double by) {
    final to = _type.textSize + by;
    if (to < LookRows.minSize || to > LookRows.maxSize) return false;
    _type.textSize = to;
    return true;
  }

  void _holdSize(double by) {
    void step() {
      if (!_step(by)) {
        _steps?.cancel();
        HapticFeedback.mediumImpact();
      }
      ListeningPrefs.revision.value++;
      widget.onHeld('Text size: ${_type.textSize.round()}');
    }

    _steps?.cancel();
    _steps = Timer.periodic(const Duration(milliseconds: 260), (_) => step());
    step();
  }

  void _letGoSize() {
    if (_steps == null) return;
    _steps?.cancel();
    _steps = null;
    _prefs.save();
    widget.onHeld(null);
    widget.onChanged();
  }

  Widget _row(BuildContext context, String name, List<Widget> choices) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Row(
          children: [
            Expanded(
              child: Text(name, style: Skin.ui(size: 14.5, weight: FontWeight.w500, color: Skin.inkOn(context))),
            ),
            const SizedBox(width: Gap.s),
            Stack(
              children: [
                // Drawn as the app's other choices are (ChoiceRow): 38 tall,
                // the chosen one 32 in it, and more than either to touch.
                Positioned.fill(
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Skin.trackOn(context),
                      borderRadius: BorderRadius.circular(Radii.pill),
                    ),
                  ),
                ),
                Row(mainAxisSize: MainAxisSize.min, children: choices),
              ],
            ),
          ],
        ),
      );

  /// The choices of one setting, each drawn by [sign] in its colour.
  List<Widget> _choices<T>(
    String name,
    List<(T, String)> options, {
    required T value,
    required void Function(T) set,
    required Widget Function(T, Color) sign,
    Future<bool> Function(T)? allowed,
  }) =>
      [
        for (final (option, label) in options)
          _Choice(
            label: '$name: $label',
            selected: option == value,
            onTap: () async {
              if (allowed != null && !await allowed(option)) return;
              if (mounted) _choose(() => set(option));
            },
            onHold: () => _hold('$name: $label', change: () => set(option), back: () => set(value)),
            onLetGo: _letGo,
            sign: (color) => sign(option, color),
          ),
      ];

  // All on one line, whatever room each font leaves over its letters.
  Widget _letters(Color color, {BookFont? font, int? weight}) => SizedBox(
        height: 24,
        child: Baseline(
          baseline: 17.5,
          baselineType: TextBaseline.alphabetic,
          child: Text(
            isGreekLanguage(widget.language) ? 'Αα' : 'Aa',
            // A sign, not text to read: it keeps its size with large text.
            textScaler: TextScaler.noScaling,
            style: Skin.page(
              context,
              size: 17,
              font: font ?? _type.bookFont,
              language: widget.language,
              height: 1.1,
              weight: weight ?? 400,
            ).copyWith(color: color),
          ),
        ),
      );

  /// Whether [f] is one of the fonts to choose from. Newsreader has no Greek
  /// and Literata stands in for it there, at the size that matches the rest
  /// (Skin.page): offered beside it, Literata was the same letters twice.
  bool _offered(BookFont f) => switch (f) {
        BookFont.own => _prefs.ownFont != null,
        BookFont.literata => !isGreekLanguage(widget.language) || _type.bookFont == f,
        _ => true,
      };

  /// The name of the letters [f] is read in.
  String _nameOf(BookFont f) =>
      f == BookFont.newsreader && isGreekLanguage(widget.language) ? BookFont.literata.label : f.label;

  @override
  Widget build(BuildContext context) {
    // Kept by what puts a held choice back, which may outlive this.
    final type = _type;
    final size = type.textSize;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    // Not while a choice is held: its line would go from under the finger.
    if (_putBack == null) {
      final page = PageStyle.pageWidth(context, _prefs);
      _wide = PageStyle.widthCounts(context, type, page, language: widget.language);
      _margins = !_wide || PageStyle.marginCounts(context, type, page, language: widget.language);
    }
    // Tight pages have their own lines and margins.
    final tight = PageStyle.isTight(context, _prefs);
    final margins = _row(
      context,
      'Margins',
      _choices<double>(
        'Margins',
        [
          if (narrow) ...const [(0.0, 'None'), (7.0, 'Slim')],
          ...const [(14.0, 'Narrow'), (22.0, 'Normal'), (34.0, 'Wide')],
          if (!narrow) const (72.0, 'Extra wide'),
        ],
        value: type.margin,
        set: (v) => type.margin = v,
        sign: (v, color) => CustomPaint(size: const Size(18, 22), painter: _PageSign(_insetOf(v), color)),
      ),
    );
    final rows = [
      _row(context, 'Text size', [
        _Choice(
          label: 'Smaller text',
          onTap: size > LookRows.minSize ? () => _choose(() => _step(-1)) : null,
          onHold: () => _holdSize(-1),
          onLetGo: _letGoSize,
          sign: (color) => Icon(Icons.remove_rounded, size: 20, color: color),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '${size.round()}',
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: Skin.ui(size: 15, weight: FontWeight.w700, color: Skin.inkOn(context), tabular: true),
          ),
        ),
        _Choice(
          label: 'Larger text',
          onTap: size < LookRows.maxSize ? () => _choose(() => _step(1)) : null,
          onHold: () => _holdSize(1),
          onLetGo: _letGoSize,
          sign: (color) => Icon(Icons.add_rounded, size: 20, color: color),
        ),
      ]),
      if (!tight)
        _row(
          context,
          'Line spacing',
          _choices<double>(
            'Line spacing',
            const [(1.45, 'Compact'), (1.6, 'Normal'), (1.8, 'Relaxed')],
            value: type.lineHeight,
            set: (v) => type.lineHeight = v,
            sign: (v, color) => Icon(
              v < 1.5
                  ? Icons.density_small_rounded
                  : v < 1.7
                      ? Icons.density_medium_rounded
                      : Icons.density_large_rounded,
              size: 19,
              color: color,
            ),
          ),
        ),
      if (!tight && _wide)
        _row(
          context,
          'Line width',
          _choices<LineWidth>(
            'Line width',
            [for (final width in LineWidth.values) (width, width.label)],
            value: type.lineWidth,
            set: (v) => type.lineWidth = v,
            // A page as wide as it is tall, or wider, with its column on it.
            sign: (v, color) => CustomPaint(
              size: const Size(26, 20),
              painter: _PageSign(
                switch (v) {
                  LineWidth.narrow => 8.6,
                  LineWidth.comfortable => 6.6,
                  LineWidth.wide => 4.6,
                  LineWidth.full => 2.6,
                },
                color,
              ),
            ),
          ),
        )
      else if (!tight)
        margins,
      _row(
        context,
        'Font',
        _choices<BookFont>(
          'Font',
          [
            for (final f in BookFont.values)
              if (_offered(f)) (f, _nameOf(f)),
          ],
          value: type.bookFont,
          set: (f) => type.bookFont = f,
          allowed: (f) async => f != BookFont.own || await premiumGate(context, PremiumFeature.ownFont),
          sign: (f, color) => _letters(color, font: f),
        ),
      ),
      _row(
        context,
        'Weight',
        _choices<int>(
          'Weight',
          const [(300, 'Lighter'), (400, 'Regular'), (500, 'Medium'), (600, 'Bold')],
          value: type.textWeight,
          set: (w) => type.textWeight = w,
          sign: (w, color) => _letters(color, weight: w),
        ),
      ),
      if (!tight && _wide && _margins) margins,
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 560) return Column(children: rows);
        return Column(
          children: [
            for (var i = 0; i < rows.length; i += 2)
              Row(
                children: [
                  Expanded(child: rows[i]),
                  const SizedBox(width: Gap.xxl),
                  Expanded(child: i + 1 < rows.length ? rows[i + 1] : const SizedBox.shrink()),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Which pages these settings are for, said where there is more than one
/// set of them, and the way back to how the app sets them. Once taken, that
/// can be undone for as long as this is open.
class LookScope extends StatefulWidget {
  const LookScope({super.key, required this.prefs, required this.onChanged, this.language = 'en'});

  final ListeningPrefs prefs;
  final VoidCallback onChanged;
  final String language;

  @override
  State<LookScope> createState() => _LookScopeState();
}

class _LookScopeState extends State<LookScope> {
  /// What Restore defaults took the place of, and the screen it was on.
  (OwnType, ScreenKind?)? _before;

  void _set(PageType to) {
    HapticFeedback.selectionClick();
    widget.prefs.typeFor(widget.language).take(to);
    widget.prefs.save();
    widget.onChanged();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    final type = prefs.typeFor(widget.language);
    final plain = type.sameAs(prefs.defaultType);
    final before = switch (_before) {
      (final was, final screen) when plain && screen == prefs.screen => was,
      _ => null,
    };
    final greek = isGreekLanguage(widget.language);
    final here = prefs.looks.isNotEmpty;
    // Greek is named to whoever reads it, and to nobody else.
    final what = greek
        ? 'For Greek${here ? ', on this screen' : ''}'
        : [
            if (here) 'For this screen' else if (prefs.readsGreek) 'For all languages',
            if (prefs.readsGreek) 'except Greek',
          ].join(here ? ', ' : ' ');
    if (what.isEmpty && plain && before == null) return growIn(context, null);
    // In line with the rows over it, at both its ends.
    final button = TextButton.styleFrom(padding: EdgeInsets.zero);
    // As tall with the button as without, so nothing under it moves as the
    // first thing is changed. With large text the button takes its own line.
    final line = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48, minWidth: double.infinity),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runAlignment: WrapAlignment.center,
        spacing: Gap.m,
        children: [
          Text(what, style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
          if (before != null)
            TextButton(
              style: button,
              onPressed: () {
                _before = null;
                _set(before);
              },
              child: const Text('Undo'),
            )
          else if (!plain)
            TextButton(
              style: button,
              onPressed: () {
                _before = (OwnType.of(type), prefs.screen);
                _set(prefs.defaultType);
              },
              child: const Text('Restore defaults'),
            ),
        ],
      ),
    );
    return growIn(context, line);
  }
}

/// One choice: its sign, on the accent when it is the one in use. A screen
/// reader hears its name.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.onTap,
    required this.onHold,
    required this.onLetGo,
    required this.sign,
    this.selected,
  });

  final String label;

  /// Null for a button, which is never the one in use.
  final bool? selected;

  /// Null where it can go no further.
  final VoidCallback? onTap;
  final VoidCallback onHold;
  final VoidCallback onLetGo;
  final Widget Function(Color) sign;

  @override
  Widget build(BuildContext context) {
    final on = selected ?? false;
    final color = on
        ? Skin.onAccentOf(context)
        : onTap == null
            ? Skin.inkFaintOn(context)
            : Skin.inkOn(context);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: onTap == null ? null : (_) => onHold(),
        onLongPressEnd: (_) => onLetGo(),
        onLongPressCancel: onLetGo,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              curve: Motion.out,
              width: 38,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? Skin.accentFillOf(context) : Colors.transparent,
                borderRadius: BorderRadius.circular(Radii.pill),
              ),
              child: sign(color),
            ),
          ),
        ),
      ),
    );
  }
}

/// How far in the text of a [_PageSign] is for a margin: told apart at that
/// size, not to scale.
double _insetOf(double margin) => margin < 5
    ? 1.6
    : margin < 10
        ? 2.8
        : margin < 18
            ? 4.0
            : margin < 28
                ? 5.2
                : margin < 50
                    ? 6.4
                    : 7.4;

/// A little page with its text set in from both its sides.
class _PageSign extends CustomPainter {
  const _PageSign(this.inset, this.color);

  final double inset;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRRect(
      RRect.fromRectAndRadius((Offset.zero & size).deflate(0.6), const Radius.circular(3)),
      edge,
    );
    final line = Paint()
      ..color = color
      ..strokeWidth = 1.6;
    for (var i = 1; i <= 4; i++) {
      final y = size.height * i / 5;
      canvas.drawLine(Offset(inset, y), Offset(size.width - inset, y), line);
    }
  }

  @override
  bool shouldRepaint(_PageSign old) => old.inset != inset || old.color != color;
}
