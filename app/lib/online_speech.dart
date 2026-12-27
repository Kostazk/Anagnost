// What the voices read over the internet have in common, whichever service
// says them (ElevenLabs, or the cloud voices of OpenAI, Google and Azure):
// the line to the service, and what is kept on the phone of what it said.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'cloud_voices.dart' show isCloud;
import 'eleven_labs.dart' show isEleven;
import 'narration.dart' show DecodedAudio, decodeOnPlatform, monoAt;

/// Whether [voiceName]'s words are said over the internet, by a service.
bool isOnline(String? voiceName) => isCloud(voiceName) || isEleven(voiceName);

/// The line to the voice services, and how good it is.
///
/// One connection is kept open between sentences: opened again for each, it
/// cost most of a second every time on a phone. A request that stalls is
/// given up after a few seconds, and the connection with it: after the phone
/// moves from Wi-Fi to mobile data the old one never answers again.
class OnlineLine {
  OnlineLine._();

  static final instance = OnlineLine._();

  /// How long an answer may take to begin when the voice is needed now, and
  /// when there is speech in hand meanwhile.
  static const soon = Duration(seconds: 6);
  static const inTime = Duration(seconds: 12);

  /// How long a connection may take to be made, and an answer may stop for
  /// in its middle.
  @visibleForTesting
  static Duration quiet = const Duration(seconds: 5);

  /// This many quick answers in a row, and the line is steady again.
  static const steadyAfter = 5;

  HttpClient? _client;
  int _good = steadyAfter;

  /// Answers have been slow, or have not come, and not enough good ones
  /// since: more is fetched ahead meanwhile.
  bool get struggling => _good < steadyAfter;

  /// The answer to [method] at [uri]. [chars]: how many characters of speech
  /// it asks for, by which its time is judged (none, for a list of voices).
  Future<({int status, Uint8List body})> send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? body,
    int? chars,
    Duration limit = inTime,
  }) async {
    final watch = Stopwatch()..start();
    try {
      ({int status, Uint8List body}) answer;
      try {
        answer = await _ask(method, uri, headers, body, limit);
      } on HttpException {
        // The connection kept from the last sentence was closed at the other
        // end in the meantime: once more, on a new one.
        _renew();
        answer = await _ask(method, uri, headers, body, limit);
      }
      if (chars != null) {
        final fine = answer.status != 429 && answer.status < 500 && watch.elapsedMilliseconds <= 2500 + 8 * chars;
        _good = fine ? math.min(steadyAfter, _good + 1) : 0;
      }
      return answer;
    } on Object {
      _renew();
      if (chars != null) _good = 0;
      rethrow;
    }
  }

  Future<({int status, Uint8List body})> _ask(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? body,
    Duration limit,
  ) async {
    final client = _client ??= HttpClient()
      ..connectionTimeout = quiet
      ..idleTimeout = const Duration(seconds: 30);
    HttpClientRequest? req;
    try {
      req = await client.openUrl(method, uri).timeout(limit);
      req.headers.set(HttpHeaders.userAgentHeader, 'Anagnost');
      headers.forEach(req.headers.set);
      if (body != null) req.add(body);
      final res = await req.close().timeout(limit);
      final got = BytesBuilder(copy: false);
      await for (final piece in res.timeout(quiet)) {
        got.add(piece);
      }
      return (status: res.statusCode, body: got.takeBytes());
    } on Object {
      req?.abort();
      rethrow;
    }
  }

  /// The next request opens a connection of its own; those under way on the
  /// old ones are left to end.
  void _renew() {
    _client?.close();
    _client = null;
  }

  /// As on a start: for tests.
  @visibleForTesting
  void reset() {
    _client?.close(force: true);
    _client = null;
    _good = steadyAfter;
  }
}

/// What a service sent could not be read here as sound.
class SoundUnread implements Exception {
  const SoundUnread(this.why);
  final Object why;

  @override
  String toString() => 'The speech that came could not be read ($why)';
}

/// What is said of [service] where its speech was to be fetched for later and
/// cannot be: it comes in no form this phone keeps ([SoundUnread]), so it
/// would be paid for and thrown away.
String cannotKeep(String service) => 'This phone cannot read the compressed speech of $service, so none of it can be kept.';

/// The sentences online voices have said, kept on the phone so that hearing
/// one again, at any speed, is neither asked for nor paid for twice.
///
/// They are kept as they come, compressed (Opus, about 4 kB a second; the
/// raw sound they were once kept as is twelve times that), at the voice's own
/// speed. Each is in the folder of the article or book it was read in, and
/// goes with it once that is finished; until then, those heard longest ago
/// go when there are more than [most] bytes of them. What was fetched to be
/// heard without a connection ([holdFor]) is not counted, and stays.
class OnlineSpeech extends ChangeNotifier {
  OnlineSpeech._();

  static final instance = OnlineSpeech._();

  /// The folder, in the app's private storage: a cache, in no backup.
  static const folder = 'online_voices';

  /// Where they were kept before, as raw sound.
  static const _before = ['cloud_voices', 'elevenlabs'];

  /// At most this much of what is kept only for hearing again: some fourteen
  /// hours of speech.
  @visibleForTesting
  static int most = 200 * 1024 * 1024;

  static const _heldName = 'offline.json';

  /// Reads the sound file at a path, as the platform does.
  @visibleForTesting
  static Future<DecodedAudio> Function(String path) decode = readSound;

  @visibleForTesting
  static Future<DecodedAudio> readSound(String path) =>
      decodeOnPlatform(path: path, offset: 0, length: -1, beginUs: 0, endUs: -1);

  Directory? _root;

  /// Bytes of what may go, as last counted and added to since.
  int? _size;

  /// Whose folder is held, and what is noted of it, as read from the disk.
  final _held = <String, OfflineNote?>{};

  /// Kept in [home] from now on.
  void open(Directory home) {
    if (_root?.path == home.path) return;
    _root = home;
    _size = null;
    _held.clear();
    for (final name in _before) {
      final old = Directory('${home.path}/$name');
      unawaited(old.exists().then((there) async {
        if (there) await old.delete(recursive: true);
      }).catchError((Object _) {}));
    }
  }

  Directory get _dir => Directory('${(_root ?? Directory.systemTemp).path}/$folder');

  String _in(String? of) => of == null ? _dir.path : '${_dir.path}/$of';

  /// The sound kept as [name], in the folder of [of] or of nothing.
  File? _file(String name, String? of) {
    for (final dir in [if (of != null) _in(of), _in(null)]) {
      final f = File('$dir/$name.ogg');
      if (f.existsSync()) return f;
    }
    return null;
  }

  /// Whether the sentence called [name] is here for [of].
  bool has(String name, {String? of}) => _file(name, of) != null;

  /// The sentence called [name]: its 16-bit samples at [rate], and what was
  /// noted with it. Null when it is not here, or can no longer be read.
  Future<({Uint8List pcm, Object? about})?> find(String name, {String? of, required int rate}) async {
    final f = _file(name, of);
    if (f == null) return null;
    try {
      final about = jsonDecode(await File('${f.parent.path}/$name.json').readAsString());
      final pcm = await _samples(f.path, rate);
      // Heard again: last to go when room is made.
      unawaited(f.setLastModified(DateTime.now()).catchError((Object _) {}));
      return (pcm: pcm, about: about);
    } on Object {
      return null;
    }
  }

  /// [sound], as it came, read and kept as [name] for [of], with what
  /// [about] makes of its samples noted beside it. Its samples; throws
  /// [SoundUnread], and keeps nothing, when they cannot be had.
  Future<Uint8List> keep(
    String name,
    Uint8List sound, {
    String? of,
    required int rate,
    required Object Function(Uint8List pcm) about,
  }) async {
    final dir = Directory(_in(of));
    await dir.create(recursive: true);
    final part = File('${dir.path}/$name.part');
    await part.writeAsBytes(sound, flush: true);
    final Uint8List pcm;
    try {
      pcm = await _samples(part.path, rate);
      if (pcm.length < 2) throw const FormatException('no sound in it');
    } on Object catch (e) {
      await part.delete().catchError((Object _) => part);
      throw SoundUnread(e);
    }
    // The sound last: a sentence that is here has its words here too.
    await File('${dir.path}/$name.json').writeAsString(jsonEncode(about(pcm)));
    await part.rename('${dir.path}/$name.ogg');
    if (of == null || heldFor(of) == null) unawaited(_trim(sound.length));
    return pcm;
  }

  static Future<Uint8List> _samples(String path, int rate) async => compute(_pcmAt, (await decode(path), rate));

  static Uint8List _pcmAt((DecodedAudio, int) job) {
    final x = monoAt(job.$1, 0, -1, job.$2);
    final out = Int16List(x.length);
    for (var i = 0; i < x.length; i++) {
      out[i] = (x[i] * 32768).round().clamp(-32768, 32767);
    }
    return out.buffer.asUint8List();
  }

  /// What is held for hearing [of] without a connection; null when nothing is.
  OfflineNote? heldFor(String of) => _held.putIfAbsent(of, () {
        try {
          final f = File('${_in(of)}/$_heldName');
          return f.existsSync() ? OfflineNote.of(jsonDecode(f.readAsStringSync())) : null;
        } on Object {
          return null;
        }
      });

  /// What is kept for [of] stays until it is let go of, noted as [note]; or,
  /// with null, goes in its turn again.
  Future<void> holdFor(String of, OfflineNote? note) async {
    _held[of] = note;
    _size = null;
    final f = File('${_in(of)}/$_heldName');
    try {
      if (note != null) {
        await f.parent.create(recursive: true);
        await f.writeAsString(jsonEncode(note.toJson()));
      } else if (await f.exists()) {
        await f.delete();
      }
    } on FileSystemException {
      // Held until the app is closed, then.
    }
    notifyListeners();
  }

  /// Everything kept for [of] goes.
  Future<void> forget(String of) async {
    _held.remove(of);
    _size = null;
    try {
      await Directory(_in(of)).delete(recursive: true);
    } on FileSystemException {
      // Nothing was.
    }
    notifyListeners();
  }

  /// Whether anything is kept for some article or book.
  Future<bool> get any async => await _dir.exists() && await _dir.list().any((e) => e is Directory);

  /// What is kept for others than [ids] goes: they are finished, or gone.
  Future<void> keepOnly(Set<String> ids) async {
    if (!await _dir.exists()) return;
    for (final d in (await _dir.list().toList()).whereType<Directory>()) {
      final of = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (!ids.contains(of)) await forget(of);
    }
  }

  /// Those heard longest ago go, once there is more than [most] of what may.
  Future<void> _trim(int added) async {
    final size = _size;
    if (size != null && (_size = size + added) <= most) return;
    try {
      final files = <File, FileStat>{};
      var total = 0;
      await for (final e in _dir.list(recursive: true)) {
        if (e is! File || !e.path.endsWith('.ogg')) continue;
        final of = e.parent.path == _dir.path ? null : e.parent.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (of != null && heldFor(of) != null) continue;
        final s = await e.stat();
        files[e] = s;
        total += s.size;
      }
      if (total > most) {
        final old = files.entries.toList()..sort((a, b) => a.value.modified.compareTo(b.value.modified));
        for (final e in old) {
          if (total <= most * 0.9) break;
          total -= e.value.size;
          await e.key.delete();
          final about = File(e.key.path.replaceFirst(RegExp(r'\.ogg$'), '.json'));
          if (await about.exists()) await about.delete();
        }
      }
      _size = total;
    } on Object {
      // Tried again after the next sentence.
      _size = null;
    }
  }

  /// How many sentences are kept, all of them or those for [of], and their
  /// size in bytes.
  Future<({int sentences, int bytes})> kept({String? of}) async {
    var n = 0, bytes = 0;
    try {
      await for (final e in Directory(_in(of)).list(recursive: true)) {
        if (e is File && e.path.endsWith('.ogg')) {
          n++;
          bytes += await e.length();
        }
      }
    } on Object {
      // None.
    }
    return (sentences: n, bytes: bytes);
  }

  /// Forget every sentence: heard again, it is asked for, and paid for, again.
  Future<void> clear() async {
    _held.clear();
    _size = null;
    try {
      await _dir.delete(recursive: true);
    } on FileSystemException {
      // None was kept.
    }
    notifyListeners();
  }
}

/// What was fetched to hear an article without a connection: in which voice,
/// and whether all of it came.
@immutable
class OfflineNote {
  const OfflineNote({required this.voice, this.done = false});

  final String voice;
  final bool done;

  static OfflineNote? of(Object? raw) =>
      raw is Map && raw['voice'] is String ? OfflineNote(voice: raw['voice'] as String, done: raw['done'] == true) : null;

  Map<String, Object?> toJson() => {'voice': voice, 'done': done};
}
