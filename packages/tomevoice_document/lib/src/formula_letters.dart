/// Unicode's letters and digits for formulas: bold, slanted, script, and so
/// on, each alphabet after the other.
final mathLetters = RegExp('[\u{1D400}-\u{1D7FF}]', unicode: true);

/// A formula's letter as the plain one it is: fifty-two Latin letters to a
/// style, fifty-eight Greek ones (the capitals, the small ones, and a few
/// shapes of those), ten digits.
String plainLetter(int rune) {
  final n = rune - 0x1D400;
  if (n < 0x2A4) {
    final k = n % 52;
    return String.fromCharCode(k < 26 ? 0x41 + k : 0x61 + k - 26);
  }
  if (n < 0x2A6) return n == 0x2A4 ? 'ı' : 'ȷ';
  if (n >= 0x3CE) return String.fromCharCode(0x30 + (n - 0x3CE) % 10);
  final k = (n - 0x2A8) % 58;
  if (k == 17) return 'Θ';
  if (k < 25) return String.fromCharCode(0x391 + k);
  if (k == 25) return '∇';
  if (k < 51) return String.fromCharCode(0x3B1 + k - 26);
  return const ['∂', 'ε', 'θ', 'κ', 'φ', 'ρ', 'π'][k - 51];
}
