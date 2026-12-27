// Stand-ins for compressed speech, which nothing on this machine can make or
// read: "Opus" that is the samples themselves behind a mark, and its reader.

import 'dart:io';
import 'dart:typed_data';

import 'package:tomevoice_spike/narration.dart' show DecodedAudio;

const _mark = 'OggS';

/// [pcm] (24,000 samples a second) as a service would send it compressed.
Uint8List opusOf(Uint8List pcm) => Uint8List.fromList([..._mark.codeUnits, ...pcm]);

/// The file at [path] read as the phone would, which gives Opus at 48,000
/// samples a second whatever it was made from.
Future<DecodedAudio> readOpus(String path) async {
  final bytes = await File(path).readAsBytes();
  if (bytes.length < 4 || String.fromCharCodes(bytes.sublist(0, 4)) != _mark) throw const FormatException('not Opus');
  final from = ByteData.sublistView(bytes, 4);
  final n = from.lengthInBytes ~/ 2;
  final to = ByteData(n * 4);
  for (var i = 0; i < n; i++) {
    final a = from.getInt16(i * 2, Endian.little);
    final b = i + 1 < n ? from.getInt16(i * 2 + 2, Endian.little) : a;
    to
      ..setInt16(i * 4, a, Endian.little)
      ..setInt16(i * 4 + 2, (a + b) ~/ 2, Endian.little);
  }
  return (
    pcm: to.buffer.asUint8List(),
    channels: 1,
    sampleRate: 48000,
    firstUs: 0,
    durationUs: n * 1000000 ~/ 24000,
  );
}
