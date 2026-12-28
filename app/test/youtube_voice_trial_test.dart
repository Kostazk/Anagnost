import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/transcript.dart';

void main() {
  test('caption times survive sentence and caption boundaries', () {
    final times = SaidTimes.of(
      '<p data-at="0:2 2:5 5:8">The river still flows. The river never stops.</p>'
      '<p data-at="0:12">The river still flows.</p>',
    )!;
    final ranges = times.ranges([
      'The river still flows.',
      'The river never stops.',
      'A heading written by the app.',
      'The river still flows.',
    ]);
    expect(ranges.map((r) => (r.unit, r.seconds)), [
      (0, 2),
      (0, 5),
      (1, 5),
      (1, 8),
      (3, 12),
    ]);
    final clock = CaptionClock(ranges);
    expect(clock.at(1.9), isNull);
    expect(clock.at(2.0)?.unit, 0);
    expect(clock.at(5.2)?.unit, 0);
    expect(clock.at(5.2, preferUnit: 1)?.unit, 1);
    expect(clock.at(8.0)?.unit, 1);
    expect(clock.at(12.0)?.unit, 3);
    expect(clock.forUnit(1).seconds, 5);
    expect(clock.forUnit(3).seconds, 12);
    expect(clock.lights(0, 0, 3, 2), isTrue);
    expect(clock.lights(0, 10, 15, 2), isFalse);
    expect(clock.lights(1, 0, 3, 5), isTrue);
  });

  test('punctuation is ignored and repeated sentences remain in order', () {
    final times = SaidTimes.of(
      '<p data-at="0:3 2:11">Yes again. Yes again.</p>',
    )!;
    final ranges = times.ranges(['“Yes, again!”', 'Yes again.']);
    expect(ranges.map((r) => r.seconds), [3, 11]);
    expect(ranges.last.unit, 1);
  });
}
