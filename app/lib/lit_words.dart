import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

// The page lit as the Now screen is ([ListeningPrefs.litWords]): while the
// voice reads, the rest of the page is dimmed, its sentence keeps its ink and
// its word takes the accent, with no wash behind either. Paused, or looked
// over elsewhere, the page is as it always is.

/// How much of its ink the rest of the page keeps.
const litRest = 0.42;

/// What is left of the ink's strength with the page dimmed by [dim], from 0
/// (not at all) to 1.
double restOf(double dim) => 1 - (1 - litRest) * dim;

/// [color] on a page dimmed by [dim].
Color dimmed(Color color, double dim) => dim <= 0 ? color : color.withValues(alpha: color.a * restOf(dim));

/// [wash] going as the page dims.
Color washAt(Color wash, double dim) => dim <= 0 ? wash : wash.withValues(alpha: wash.a * (1 - dim.clamp(0, 1)));

/// Words of the page that are never read (a note, a title), dimmed with it.
class Dimmed extends StatelessWidget {
  const Dimmed({super.key, required this.dim, required this.child});

  final ValueListenable<double> dim;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
        valueListenable: dim,
        builder: (context, d, child) => Opacity(opacity: restOf(d), child: child),
        child: child,
      );
}
