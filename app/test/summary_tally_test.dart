// The length at which a summary comes by itself follows what its reader
// cancels, and only on their word.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/summary_tally.dart';

void main() {
  SummaryFate cancelled(int words) => (words: words, cancelled: true);
  SummaryFate kept(int words) => (words: words, cancelled: false);

  test('nothing is said of a few, nor of as many kept as cancelled', () {
    expect(betterStart(const [], 1200), isNull);
    expect(betterStart([cancelled(1300), cancelled(1400)], 1200), isNull);
    expect(betterStart([for (var i = 0; i < 3; i++) ...[cancelled(1300 + i), kept(1400 + i)]], 1200), isNull);
  });

  test('the shorter ones cancelled, it begins above them', () {
    expect(betterStart([cancelled(1300), kept(6000), cancelled(1500), cancelled(1210)], 1200), (from: 1650, cancelled: 3, of: 3));
    expect(
      betterStart([cancelled(1300), cancelled(2000), kept(1400), cancelled(2300), kept(9000)], 1200),
      (from: 2475, cancelled: 3, of: 4),
    );
  });

  test('no further than it has to', () {
    expect(betterStart([for (var i = 0; i < 4; i++) cancelled(1300), kept(1700), kept(2600)], 1200)!.from, 1650);
    expect(betterStart([for (var i = 0; i < 4; i++) cancelled(1300)], 1200)!.from, 1650);
  });

  test('those under where it begins now, and long ones, say nothing of it', () {
    expect(betterStart([for (var i = 0; i < 5; i++) cancelled(1300)], 1650), isNull);
    expect(betterStart([for (var i = 0; i < 5; i++) cancelled(20000)], 1200), isNull);
    expect(betterStart([for (var i = 0; i < 5; i++) cancelled(4000)], 3300), isNull);
  });
}
