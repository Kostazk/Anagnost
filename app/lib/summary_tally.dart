import 'package:tomevoice_document/tomevoice_document.dart' show articleChapterWords;

/// How long an article is to be before it gets a summary by itself, in
/// words: what Settings offers. At normal speed they take 7, 10, 15 and 20
/// minutes to listen to.
const summarySteps = [articleChapterWords, 1650, 2475, 3300];

/// What became of a summary that came by itself: how many words its article
/// has, and whether its reader cancelled it.
typedef SummaryFate = ({int words, bool cancelled});

/// How many of the last ones are kept.
const summaryFates = 30;

/// Fewer than this cancelled say nothing yet.
const _least = 3;

/// Where to begin instead of at [from], when most of the shorter ones are
/// cancelled: [cancelled] of the [of] under it were. Null to leave it as it
/// is; so for long ones cancelled, which no step would leave out alone.
({int from, int cancelled, int of})? betterStart(Iterable<SummaryFate> fates, int from) {
  ({int from, int cancelled, int of})? best;
  for (final step in summarySteps) {
    if (step <= from) continue;
    final under = [for (final f in fates) if (f.words >= from && f.words < step) f.cancelled];
    final cancelled = under.where((c) => c).length;
    if (cancelled < _least || cancelled * 2 <= under.length) continue;
    // The one that leaves out the most of them for each that was let finish.
    if (best == null || cancelled * 2 - under.length > best.cancelled * 2 - best.of) {
      best = (from: step, cancelled: cancelled, of: under.length);
    }
  }
  return best;
}
