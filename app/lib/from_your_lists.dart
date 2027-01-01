import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'book_actions.dart' show openOriginal;
import 'library_store.dart';
import 'reading_list.dart';
import 'reading_lists.dart';
import 'reading_lists_screen.dart';
import 'reading_next.dart';
import 'same_work.dart' show Shelf;
import 'theme.dart';
import 'ui.dart';

/// At the end of To read: what to read next from each of the reader's lists,
/// on a card each, side by side. A tap opens the list there, and the button
/// adds the piece, after which the card has the one that follows it. Nothing
/// is shown with no lists, nor of one that has nothing left.
class FromYourLists extends StatefulWidget {
  const FromYourLists({super.key, required this.store, required this.has, this.shelf, this.lists});

  final LibraryStore store;

  /// The ids of what is in the library.
  final Set<String> has;

  /// The same, to know a piece by that was saved as something else.
  final Shelf? shelf;

  /// A test's own.
  final ReadingLists? lists;

  @override
  State<FromYourLists> createState() => _FromYourListsState();
}

class _FromYourListsState extends State<FromYourLists> {
  late final _lists = widget.lists ?? ReadingLists.instance;
  final _scroll = ScrollController();

  /// The lists there were, with their newest part, and the order they were
  /// put in: it stays while the page is open, so that no card moves from under
  /// the finger when a week has been gone through.
  List<Object?> _of = const [];
  List<Uri> _order = const [];

  static const _gap = 12.0;

  /// How much of the next card shows.
  static const _edge = 17.0;
  static const _widest = 372.0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// A week that has not been gone through comes first; then the lists in
  /// their own order, those of weeks last.
  void _arrange() {
    final now = [for (final l in _lists.lists) (l.address, l.list.sections.firstOrNull?.id)];
    if (listEquals(now, _of)) return;
    _of = now;
    int rank(KeptList l) => shapeOf(l.list) != ListShape.weeks
        ? 1
        : _lists.weekWaits(l, widget.has.contains, shelf: widget.shelf)
            ? 0
            : 2;
    _order = [
      for (var r = 0; r < 3; r++)
        for (final l in _lists.lists)
          if (rank(l) == r) l.address,
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _lists,
        builder: (context, _) {
          _arrange();
          final looks = _looksOf(_lists.lists);
          final cards = [
            for (final at in _order)
              for (final l in _lists.lists)
                if (l.address == at)
                  if (_lists.nextOf(l, widget.has.contains, shelf: widget.shelf) case final step?) (of: l, step: step, look: looks[at]!),
          ];
          return growIn(context, cards.isEmpty ? null : _shelf(context, cards));
        },
      );

  Widget _shelf(BuildContext context, List<({KeptList of, NextPiece step, _Look look})> cards) =>
      LayoutBuilder(builder: (context, box) {
        final alone = cards.length == 1;
        final width = math.min(_widest, box.maxWidth - 2 * Gap.page + (alone ? 0 : Gap.page - _gap - _edge));
        final sizes = _Sizes(MediaQuery.textScalerOf(context));
        final fits = cards.length * (width + _gap) - _gap + 2 * Gap.page <= box.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.page),
              child: GroupTitle('From your lists', all: 'See all', onAll: () => _open(_shown(cards.length, width))),
            ),
            SizedBox(
              height: sizes.height,
              child: ListView.separated(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                // The cards' shadows fall outside it.
                clipBehavior: Clip.none,
                physics: fits ? null : _ByCard(width + _gap),
                padding: const EdgeInsets.symmetric(horizontal: Gap.page),
                itemCount: cards.length,
                separatorBuilder: (_, __) => const SizedBox(width: _gap),
                itemBuilder: (context, i) {
                  final (:of, :step, :look) = cards[i];
                  return SizedBox(
                    key: ValueKey(of.address),
                    width: width,
                    child: _Card(
                      of: of,
                      step: step,
                      look: look,
                      sizes: sizes,
                      lists: _lists,
                      onOpen: () => _open(of.address, step.piece.id),
                      onTake: () => _take(of, step.piece),
                    ),
                  );
                },
              ),
            ),
            if (!fits)
              Padding(
                padding: const EdgeInsets.only(top: Gap.m),
                child: ListenableBuilder(
                  listenable: _scroll,
                  builder: (context, _) => _Dots(count: cards.length, at: _page(cards.length, width)),
                ),
              ),
          ],
        );
      });

  /// Which card is at the left; the last one, at the end.
  int _page(int count, double width) {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return 0;
    final at = _scroll.position;
    if (at.maxScrollExtent <= 0) return 0;
    return at.pixels >= at.maxScrollExtent - 1 ? count - 1 : (at.pixels / (width + _gap)).round().clamp(0, count - 1);
  }

  /// The list of the card that is shown, for See all.
  Uri? _shown(int count, double width) {
    final page = _page(count, width);
    final there = [
      for (final at in _order)
        for (final l in _lists.lists)
          if (l.address == at && _lists.nextOf(l, widget.has.contains, shelf: widget.shelf) != null) at,
    ];
    return page < there.length ? there[page] : null;
  }

  void _open(Uri? at, [String? piece]) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ReadingListsScreen(store: widget.store, at: at, piece: piece, lists: widget.lists),
      )));

  /// Puts [p] in the library; or opens its page, where that is not to be had.
  void _take(KeptList of, ReadingPiece p) {
    if (!p.readable) {
      unawaited(openOriginal(context, '${p.url}'));
      unawaited(_lists.readElsewhere(of, p));
    } else if (_lists.onlyInBrowser(p)) {
      unawaited(addFromBrowser(context, widget.store, _lists, of, p));
    } else {
      unawaited(_lists.add(widget.store, of, [p]));
    }
  }
}

/// Comes to rest with a card at the left.
class _ByCard extends ScrollPhysics {
  const _ByCard(this.extent, {super.parent});

  final double extent;

  @override
  _ByCard applyTo(ScrollPhysics? ancestor) => _ByCard(extent, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    var page = position.pixels / extent;
    if (velocity.abs() > tolerance.velocity) page += velocity < 0 ? -0.5 : 0.5;
    final to = (page.roundToDouble() * extent).clamp(position.minScrollExtent, position.maxScrollExtent);
    if (to == position.pixels) return null;
    return ScrollSpringSimulation(spring, position.pixels, to, velocity, tolerance: tolerance);
  }

  @override
  bool get allowImplicitScrolling => false;
}

class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.at});

  final int count;
  final int at;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count; i++)
              AnimatedContainer(
                duration: Motion.of(context, Motion.quick),
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                width: i == at ? 14 : 5,
                height: 5,
                decoration: BoxDecoration(
                  color: i == at ? Skin.accentOf(context) : Skin.inkFaintOn(context).withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      );
}

/// How large the words of a card are, each line of them so high. All the
/// cards are as high as one another, and grow with the reader's letters.
class _Sizes {
  _Sizes(this.scaler);

  final TextScaler scaler;

  static const title = 17.0, facts = 12.0, why = 13.0, fits = 12.0, name = 11.5, place = 11.0;
  static const _titleHigh = 1.18, _factsHigh = 1.34, _whyHigh = 1.32, _fitsHigh = 1.34, _placeHigh = 1.3;

  static const top = 9.0, foot = 9.0;

  /// Over the reason, and over and under the line that is under it.
  static const apart = 3.0, rule = 10.0;

  double get titleLine => scaler.scale(title) * _titleHigh;
  double get factsLine => scaler.scale(facts) * _factsHigh;
  double get whyLine => scaler.scale(why) * _whyHigh;
  double get fitsLine => scaler.scale(fits) * _fitsHigh;

  /// A title, a line of facts, three lines of why and four of where it fits
  /// in; or two of the title and two of why.
  double get height => top + titleLine + factsLine + apart + 3 * whyLine + rule + 4 * fitsLine + foot + 5;

  /// Of the picture and what is under it.
  double get strip => 92 * (scaler.scale(place) / place).clamp(1, 1.45);
}

/// What a list looks like: its picture, and its colours by day and by night.
/// They are its own in every theme, as a cover's are.
enum _Look {
  dusk(Color(0xFFFDF3E6), Color(0xFF8A4F1C), Color(0xFF2C2329), Color(0xFFF0B684), Color(0xFF472F46)),
  arches(Color(0xFFEFF1DF), Color(0xFF2F6A50), Color(0xFF202A24), Color(0xFFA9D0A7), Color(0xFF24463A)),
  scales(Color(0xFFFBE9DC), Color(0xFF9A452C), Color(0xFF2F221C), Color(0xFFF0A988), Color(0xFF6E3226));

  const _Look(this.day, this.dayInk, this.night, this.nightInk, this.base);

  final Color day;
  final Color dayInk;
  final Color night;
  final Color nightInk;

  /// Under its words on the left.
  final Color base;
}

/// The look of each of [lists]: by how it is laid out, and another where that
/// one is taken, so that they are told apart at a glance.
Map<Uri, _Look> _looksOf(List<KeptList> lists) {
  final out = <Uri, _Look>{};
  for (final l in lists) {
    final own = switch (shapeOf(l.list)) {
      ListShape.weeks => _Look.dusk,
      ListShape.units => _Look.arches,
      ListShape.themes || ListShape.plain => _Look.scales,
    };
    final left = _Look.values.where((k) => !out.values.contains(k));
    out[l.address] = left.isEmpty || left.contains(own) ? own : left.first;
  }
  return out;
}

/// What to read next from one list.
class _Card extends StatelessWidget {
  const _Card({
    required this.of,
    required this.step,
    required this.look,
    required this.sizes,
    required this.lists,
    required this.onOpen,
    required this.onTake,
  });

  final KeptList of;
  final NextPiece step;
  final _Look look;
  final _Sizes sizes;
  final ReadingLists lists;
  final VoidCallback onOpen;
  final VoidCallback onTake;

  static const _round = BorderRadius.all(Radius.circular(14));

  @override
  Widget build(BuildContext context) {
    final dark = Skin.isDark(context);
    final paper = dark ? look.night : look.day;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: _round,
        boxShadow: [
          BoxShadow(
            color: dark ? const Color(0x59000000) : const Color(0x293C230A),
            offset: const Offset(0, 3),
            blurRadius: 10,
          ),
        ],
      ),
      child: Material(
        color: paper,
        borderRadius: _round,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: sizes.strip, child: _strip(context)),
              // The next piece takes the place of one that was taken.
              Expanded(
                child: fadeSwitch(context, KeyedSubtree(key: ValueKey(step.piece.id), child: _words(context, dark))),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The picture, and under it which list it is and where in it this is.
  Widget _strip(BuildContext context) {
    TextStyle line(double size, FontWeight weight, double seen) =>
        Skin.ui(size: size, weight: weight, color: Colors.white.withValues(alpha: seen)).copyWith(height: _Sizes._placeHigh);
    final place = placeOf(of.list, step);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: CustomPaint(painter: _LookPainter(look))),
        ColoredBox(
          color: look.base,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 5, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(of.list.shortTitle ?? of.list.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: line(_Sizes.name, FontWeight.w700, 1)),
                for (final (i, p) in place.indexed)
                  Text(p,
                      // The name of a unit has its number over it.
                      maxLines: i == place.length - 1 || (i == 0 && place.length == 3) ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: line(_Sizes.place, FontWeight.w500, 0.92)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _words(BuildContext context, bool dark) {
    final p = step.piece;
    final accent = dark ? look.nightInk : look.dayInk;
    final ink = dark ? Skin.nightInk : const Color(0xFF231A12);
    final soft = dark ? const Color(0xFFC6BDAD) : const Color(0xFF5C5145);
    final base = DefaultTextStyle.of(context).style;
    TextStyle ui(double size, double high, Color color, [FontWeight weight = FontWeight.w400]) =>
        base.merge(Skin.ui(size: size, weight: weight, color: color).copyWith(height: high));
    final titleStyle =
        base.merge(Skin.title(context, size: _Sizes.title, color: ink).copyWith(height: _Sizes._titleHigh));
    final factsStyle = ui(_Sizes.facts, _Sizes._factsHigh, soft, FontWeight.w500);
    final whyStyle = ui(_Sizes.why, _Sizes._whyHigh, ink);
    final fitsStyle = ui(_Sizes.fits, _Sizes._fitsHigh, soft);
    final strong = TextStyle(
        fontWeight: FontWeight.w700, color: accent, fontVariations: const [FontVariation('wght', 700)]);

    final adding = lists.adding(p);
    final shut = p.readable && lists.onlyInBrowser(p);
    final words = wordsOf(of.list, step);
    // What the button does, where that is not to add the piece itself.
    final does = shut
        ? TextSpan(children: [
            TextSpan(text: 'Opens its page here: ', style: strong),
            const TextSpan(text: 'tap “Extract article”'),
          ])
        : p.readable && wayInOf(p) != null
            ? TextSpan(children: [
                TextSpan(text: '+ adds a way in: ', style: strong),
                TextSpan(text: wayInOf(p)),
              ])
            : null;
    final problem = adding?.problem;
    final fits = problem != null
        ? TextSpan(text: problem, style: TextStyle(color: dark ? Skin.nightDanger : Skin.danger))
        : words.fits.isEmpty
            ? null
            : TextSpan(children: [
                if (words.about case final about?) TextSpan(text: '$about: ', style: strong),
                TextSpan(text: words.fits),
              ]);

    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, _Sizes.top, 9, 0),
            child: LayoutBuilder(builder: (context, box) {
              int lines(InlineSpan span, double width) {
                final painter = TextPainter(
                    text: span, textDirection: Directionality.of(context), textScaler: sizes.scaler, maxLines: 9)
                  ..layout(maxWidth: width);
                final n = painter.computeLineMetrics().length;
                painter.dispose();
                return n;
              }

              final width = box.maxWidth;
              // Beside the button.
              final beside = width - 33;
              var title = p.title;
              if (lines(titleWithDashes(title, titleStyle), beside) > 2) title = shortTitleOf(title);
              final titleLines = math.min(2, lines(titleWithDashes(title, titleStyle), beside));
              final factsWidth = titleLines > 1 ? width : beside;
              final fresh = of.fresh.contains(p.id);
              TextSpan facts(String s) => TextSpan(style: factsStyle, children: [
                    if (fresh) TextSpan(text: 'New', style: strong),
                    if (fresh && s.isNotEmpty) const TextSpan(text: ' · '),
                    TextSpan(text: s),
                  ]);
              final known = factsOf(shapeOf(of.list), p);
              final fact = known.where((s) => lines(facts(s), factsWidth) == 1).firstOrNull ?? known.lastOrNull ?? '';
              final hasFacts = fresh || fact.isNotEmpty;

              // The room there is under them goes to the reason first, three
              // lines of it, then to where it fits in, and what that leaves
              // to the reason again.
              var room = sizes.height -
                  _Sizes.top -
                  _Sizes.foot -
                  titleLines * sizes.titleLine -
                  (hasFacts ? sizes.factsLine : 0) -
                  _Sizes.apart;
              final doesLines =
                  does == null ? 0 : math.min(shut ? 2 : 1, lines(TextSpan(style: fitsStyle, children: [does]), width));
              room -= doesLines * sizes.fitsLine;
              if (fits != null || does != null) room -= _Sizes.rule;
              final whyNeeds = words.why.isEmpty ? 0 : lines(TextSpan(text: words.why, style: whyStyle), width);
              final fitsNeeds = fits == null ? 0 : lines(TextSpan(style: fitsStyle, children: [fits]), width);
              var whyLines = math.min(whyNeeds, titleLines > 1 ? 2 : 3);
              final fitsLines =
                  math.min(fitsNeeds, math.max(0, ((room - whyLines * sizes.whyLine) / sizes.fitsLine).floor()));
              whyLines = math.min(whyNeeds, math.max(whyLines, ((room - fitsLines * sizes.fitsLine) / sizes.whyLine).floor()));

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 33),
                    child: Text.rich(titleWithDashes(title, titleStyle), maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                  if (hasFacts)
                    Padding(
                      padding: EdgeInsets.only(right: width - factsWidth),
                      child: Text.rich(facts(fact), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  if (whyLines > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: _Sizes.apart),
                      child: Text(words.why, maxLines: whyLines, overflow: TextOverflow.ellipsis, style: whyStyle),
                    ),
                  if (fitsLines > 0 || does != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: (_Sizes.rule - 1) / 2),
                      child: SizedBox(height: 1, child: ColoredBox(color: ink.withValues(alpha: 0.13))),
                    ),
                  if (fitsLines > 0)
                    Text.rich(TextSpan(style: fitsStyle, children: [fits!]),
                        maxLines: fitsLines, overflow: TextOverflow.ellipsis),
                  if (does != null)
                    Text.rich(TextSpan(style: fitsStyle, children: [does]),
                        maxLines: doesLines, overflow: TextOverflow.ellipsis),
                ],
              );
            }),
          ),
        ),
        Positioned(
          top: 0,
          right: 0,
          child: _Take(
            said: adding != null && adding.problem == null
                ? (adding.now ? 'Adding…' : 'Waiting')
                : !p.readable
                    ? 'Open ${p.site}'
                    : shut
                        ? 'Open the page'
                        : adding == null
                            ? 'Add'
                            : 'Try again',
            icon: !p.readable
                ? Icons.open_in_new_rounded
                : shut
                    ? Icons.web_rounded
                    : adding == null
                        ? Icons.add_rounded
                        : Icons.refresh_rounded,
            busy: adding != null && adding.problem == null,
            color: accent,
            fill: dark ? const Color(0x1FFFFFFF) : const Color(0xA6FFFFFF),
            onTap: onTake,
          ),
        ),
      ],
    );
  }
}

/// The round button in the corner of a card, larger to touch than it looks.
class _Take extends StatelessWidget {
  const _Take({
    required this.said,
    required this.icon,
    required this.busy,
    required this.color,
    required this.fill,
    required this.onTap,
  });

  final String said;
  final IconData icon;
  final bool busy;
  final Color color;
  final Color fill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: said,
        child: Semantics(
          button: true,
          enabled: !busy,
          child: InkResponse(
            onTap: busy ? null : onTap,
            radius: 24,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(11, 7, 7, 11),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                  child: busy
                      ? Padding(
                          padding: const EdgeInsets.all(8),
                          child: CircularProgressIndicator(strokeWidth: 2, color: color),
                        )
                      : Icon(icon, size: icon == Icons.add_rounded ? 20 : 16, color: color),
                ),
              ),
            ),
          ),
        ),
      );
}

/// The picture of a list, drawn to the room it has. Nothing in it is of any
/// one list: hills at dusk, arches in one another, a tiled roof.
class _LookPainter extends CustomPainter {
  const _LookPainter(this.look);

  final _Look look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    switch (look) {
      case _Look.dusk:
        _dusk(canvas, size);
      case _Look.arches:
        _arches(canvas, size);
      case _Look.scales:
        _scales(canvas, size);
    }
    canvas.restore();
  }

  void _dusk(Canvas canvas, Size size) {
    final w = size.width / 140, h = size.height / 196;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF5F86A3), Color(0xFFE8B48A), Color(0xFFF2CF9C)],
          stops: [0, 0.54, 0.84],
        ).createShader(Offset.zero & size),
    );
    canvas.drawCircle(Offset(96 * w, 66 * h), 20 * w, Paint()..color = const Color(0xFFFBF0D2));
    void hill(Color color, void Function(Path p) along) {
      final p = Path();
      along(p);
      p
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(p, Paint()..color = color);
    }

    hill(const Color(0xFFC98F7B), (p) {
      p.moveTo(0, 126 * h);
      for (final (x, y) in const [(30, 98), (52, 118), (84, 86), (140, 130)]) {
        p.lineTo(x * w, y * h);
      }
    });
    void wave(Color color, double from, List<double> c) => hill(color, (p) {
          p.moveTo(0, from * h);
          for (var i = 0; i < c.length; i += 6) {
            p.cubicTo(c[i] * w, c[i + 1] * h, c[i + 2] * w, c[i + 3] * h, c[i + 4] * w, c[i + 5] * h);
          }
        });
    wave(const Color(0xFFA4666A), 146, const [30, 122, 52, 134, 76, 142, 100, 150, 118, 120, 140, 132]);
    wave(const Color(0xFF74485A), 168, const [36, 146, 66, 166, 92, 158, 118, 150, 126, 150, 140, 156]);
    wave(look.base, 192, const [30, 178, 74, 196, 140, 178]);
  }

  void _arches(Canvas canvas, Size size) {
    final w = size.width / 140;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF2C5344));
    // What is seen of them, however high the room is, is the same.
    final foot = size.height * 0.78;
    for (final (r, color) in const [
      (92.0, Color(0xFF3F7059)),
      (74.0, Color(0xFF5B8C6C)),
      (56.0, Color(0xFF86AD83)),
      (38.0, Color(0xFFBCCB9C)),
      (21.0, Color(0xFFF0E6BF)),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTRB((70 - r) * w, foot - r * w, (70 + r) * w, size.height),
          topLeft: Radius.circular(r * w),
          topRight: Radius.circular(r * w),
        ),
        Paint()..color = color,
      );
    }
  }

  void _scales(Canvas canvas, Size size) {
    final w = size.width / 141;
    const colors = [Color(0xFFE9B98A), Color(0xFFD98A5B), Color(0xFF8C4330)];
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFB4623F));
    for (var row = 0; row * 34 * w < size.height + 24 * w; row++) {
      for (var i = 0; i < 5; i++) {
        final centre = Offset(((row.isEven ? -23.5 : -0.5) + i * 47) * w, (26 + row * 34) * w);
        canvas.drawArc(Rect.fromCircle(center: centre, radius: 23.5 * w), math.pi, math.pi, true,
            Paint()..color = colors[(row + i) % 3]);
      }
    }
  }

  @override
  bool shouldRepaint(_LookPainter old) => old.look != look;
}
