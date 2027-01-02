import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'book_tint.dart';
import 'stats.dart';
import 'theme.dart';

/// Says that today's reading has reached its goal, for the page it stands
/// on: of several open, the last does. The library has one as the reader
/// does, since a book may read on with its own page closed, when the goal
/// went by unsaid. Reached with the phone away, or its screen off, it is
/// said when the app is next looked at that day.
class GoalWatch with WidgetsBindingObserver {
  GoalWatch(this._page) {
    _open.add(this);
    StatsStore.instance.goalMet.addListener(_met);
    WidgetsBinding.instance.addObserver(this);
  }

  final State _page;

  static final _open = <GoalWatch>[];

  /// The day whose goal is still to be said.
  static String? _waits;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _waits == dayKey(DateTime.now())) _met();
  }

  void _met() {
    if (!identical(_open.last, this) || !_page.mounted) return;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) {
      _waits = dayKey(DateTime.now());
      return;
    }
    _waits = null;
    final stats = StatsStore.instance;
    showGoalCard(_page.context, minutes: stats.goal.inMinutes, streak: stats.streak());
  }

  void dispose() {
    _open.remove(this);
    StatsStore.instance.goalMet.removeListener(_met);
    WidgetsBinding.instance.removeObserver(this);
  }
}

/// Today's reading reached its goal: a card that comes down under the top
/// bar for a few seconds, over whatever is open, and goes by itself, or at a
/// touch. It was one more message at the screen's foot, where messages say
/// that something was copied.
void showGoalCard(BuildContext context, {required int minutes, required int streak}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => carryTint(context, GoalCard(minutes: minutes, streak: streak, onGone: () => entry.remove())),
  );
  overlay.insert(entry);
}

class GoalCard extends StatefulWidget {
  const GoalCard({super.key, required this.minutes, required this.streak, required this.onGone});

  final int minutes;

  /// Days in a row that reached the goal, today with them.
  final int streak;

  /// It has gone from sight.
  final VoidCallback onGone;

  /// How long it stays once it is down.
  static const stays = Duration(seconds: 7);

  @override
  State<GoalCard> createState() => _GoalCardState();
}

class _GoalCardState extends State<GoalCard> with TickerProviderStateMixin {
  late final _down = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  /// The ring drawn round, and then its tick.
  late final _ring = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  Timer? _up;
  bool _begun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_begun) return;
    _begun = true;
    if (Motion.reduced(context)) {
      _down.value = _ring.value = 1;
    } else {
      unawaited(_down.forward().then((_) => mounted ? _ring.forward() : null));
    }
    _up = Timer(GoalCard.stays, _leave);
  }

  void _leave() {
    _up?.cancel();
    if (!mounted) return;
    if (Motion.reduced(context)) return widget.onGone();
    unawaited(_down.reverse().then((_) {
      if (mounted) widget.onGone();
    }));
  }

  @override
  void dispose() {
    _up?.cancel();
    _down.dispose();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = Skin.onDark(context);
    final accent = Skin.accentInkOf(context);
    final days = widget.streak > 1 ? '${widget.streak} days in a row' : null;
    final drop = CurvedAnimation(parent: _down, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return Positioned(
      // Under the top bar's height, whether it is shown or not.
      top: MediaQuery.viewPaddingOf(context).top + 64,
      left: Gap.l,
      right: Gap.l,
      child: Center(
        child: FadeTransition(
          opacity: drop,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -0.6), end: Offset.zero).animate(drop),
            child: Semantics(
              liveRegion: true,
              label: "Today's ${widget.minutes} minutes are read.${days == null ? '' : ' $days.'}",
              excludeSemantics: true,
              child: GestureDetector(
                onTap: _leave,
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) < 0) _leave();
                },
                child: Skin.floating(
                  context,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card)),
                  radius: BorderRadius.circular(Radii.card),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 24, 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 40,
                          child: AnimatedBuilder(
                            animation: _ring,
                            builder: (context, _) => CustomPaint(painter: _RingPainter(_ring.value, accent)),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${widget.minutes} minutes today',
                                  style: Skin.ui(size: 16, weight: FontWeight.w600, color: ink)),
                              if (days != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(days,
                                      style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: ink.withValues(alpha: 0.72))),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A ring closing ([at] 0 to 0.7), and the tick in it (0.7 to 1).
class _RingPainter extends CustomPainter {
  const _RingPainter(this.at, this.color);

  final double at;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final ring = (Offset.zero & size).deflate(1.5);
    canvas.drawArc(ring, 0, math.pi * 2, false, pen..color = color.withValues(alpha: 0.22));
    final round = Curves.easeInOutCubic.transform((at / 0.7).clamp(0.0, 1.0));
    pen.color = color;
    if (round > 0) canvas.drawArc(ring, -math.pi / 2, math.pi * 2 * round, false, pen);
    final tick = Curves.easeOut.transform(((at - 0.7) / 0.3).clamp(0.0, 1.0));
    if (tick <= 0) return;
    final s = size.width;
    final line = Path()
      ..moveTo(s * 0.31, s * 0.52)
      ..lineTo(s * 0.45, s * 0.65)
      ..lineTo(s * 0.70, s * 0.37);
    for (final m in line.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * tick), pen);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.at != at || old.color != color;
}
