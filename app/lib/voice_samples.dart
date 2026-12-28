import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';

import 'cloud_voices.dart' show PaidVoiceError;
import 'listening_session.dart';
import 'speech_service.dart';
import 'voice_offers.dart';

/// A line for a voice to say where no article is open to take one from. In
/// a language without one here it counts, which every voice says in its own.
String sampleLine(String language) => switch (language) {
      'en' => 'This is how your articles will sound, read at an easy pace.',
      'el' => 'Έτσι θα ακούγονται τα άρθρα σου, διαβασμένα χωρίς βιασύνη.',
      _ => '1, 2, 3, 4, 5, 6, 7, 8, 9, 10.',
    };

/// Hears one voice after another while whatever was being read waits, and
/// lets it go on once they are over.
///
/// A sample is played apart from the reading, which is only paused: it goes
/// on from the very word it stopped at. One with a free recording is that
/// recording; the rest are made here, or asked of the service.
class VoiceSamples extends ChangeNotifier {
  VoiceSamples({required this.settingsFor, this.engineIdOf, this.keptFor, this.onProblem}) {
    _events = SpeechService.events.listen(_onEvent);
  }

  /// The speed and pitch a voice is listened to at.
  final PipelineSettings Function(String voiceName) settingsFor;
  final String? Function()? engineIdOf;

  /// The article a sentence of it is tried in: what an online voice says is
  /// then kept with it, and not paid for again when it is read.
  final String? keptFor;

  /// Told why a sample did not play.
  final void Function(String why)? onProblem;

  static const _svc = SpeechService();

  /// How long the reading waits after a sample, for another to be asked for.
  static const rest = Duration(milliseconds: 2500);

  StreamSubscription<Map<String, Object?>>? _events;

  /// The voice being heard, or about to be.
  VoiceOffer? get playing => _playing;
  VoiceOffer? _playing;

  /// It is being made or fetched, and is not heard yet.
  bool get coming => _playing != null && _address == null;

  /// Something that was being read waits for the samples to end.
  bool get waiting => _goOn != null;

  Future<void> Function()? _goOn;
  Timer? _resting;

  /// What is playing: a recording's address, or a file made here.
  String? _address;
  String? _made;
  int _turn = 0;
  bool _gone = false;

  /// What the voice says if its recording is not to be had: a few of
  /// Google's have none.
  String? _instead;

  bool isPlaying(VoiceOffer v) => _playing?.voiceName == v.voiceName;

  /// Hear [v]: its recording, or [line] said by it.
  Future<void> hear(VoiceOffer v, {required String line}) {
    final recording = v.kind == VoiceKind.phone ? null : v.sample;
    final heard = _start(v, address: recording, line: line);
    _instead = recording != null && v.here ? line : null;
    return heard;
  }

  /// Hear [v] read [passage], whatever recordings it has.
  Future<void> tryOn(VoiceOffer v, String passage) => _start(v, line: passage, own: true);

  Future<void> _start(VoiceOffer v, {String? address, required String line, bool own = false}) async {
    final turn = ++_turn;
    _resting?.cancel();
    _goOn ??= BackgroundReading.hold();
    _playing = v;
    _address = null;
    _instead = null;
    notifyListeners();
    await _quiet(_svc.stopUrl());
    _sweep();
    try {
      final what = address ?? await _say(v, line, own: own);
      if (turn != _turn || _gone) {
        if (address == null) _delete(what);
        return;
      }
      if (address == null) _made = what;
      _address = what;
      await _svc.playUrl(what);
      if (turn == _turn && !_gone) notifyListeners();
    } on Object catch (e) {
      debugPrint('Anagnost: the sample of ${v.voiceName} did not play: $e');
      if (turn != _turn || _gone) return;
      _over();
      onProblem?.call(e is PaidVoiceError ? e.message : _why(v));
    }
  }

  Future<String> _say(VoiceOffer v, String line, {required bool own}) async {
    final settings = settingsFor(v.voiceName);
    final native = await SpeechService(keptFor: own ? keptFor : null).synthesise(
      text: line,
      engineId: v.engine.isEmpty ? engineIdOf?.call() : v.engine,
      voiceName: v.voiceName,
      rate: settings.speedScale,
      pitch: SpeechService.semitonesToPitch(settings.pitchSemitones),
    );
    return native['wavPath']! as String;
  }

  String _why(VoiceOffer v) => v.online || !v.here
      ? 'The sample could not be fetched. Check the internet connection.'
      : 'That voice could not say a sample.';

  void _onEvent(Map<String, Object?> e) {
    final type = e['type'];
    if (type != 'urlSampleDone' && type != 'urlSampleFailed') return;
    // An earlier sample's late news.
    if (_gone || _playing == null || e['url'] != _address) return;
    final v = _playing!;
    if (type == 'urlSampleFailed') {
      if (_instead case final line?) {
        unawaited(_start(v, line: line));
        return;
      }
    }
    _over();
    if (type == 'urlSampleFailed') onProblem?.call(_why(v));
  }

  /// Nothing is heard now. The reading goes on in a moment, unless another
  /// sample is asked for first.
  void _over({Duration after = rest}) {
    _turn++;
    _playing = null;
    _address = null;
    _sweep();
    _resting?.cancel();
    if (_goOn != null) {
      if (after == Duration.zero) {
        _carryOn();
      } else {
        _resting = Timer(after, _carryOn);
      }
    }
    if (!_gone) notifyListeners();
  }

  void _carryOn() {
    final goOn = _goOn;
    _goOn = null;
    if (goOn != null) unawaited(goOn());
    if (!_gone) notifyListeners();
  }

  /// Stop the sample, and let the reading go on at once.
  Future<void> stop() async {
    final heard = _playing != null;
    _over(after: Duration.zero);
    if (heard) await _quiet(_svc.stopUrl());
  }

  /// The file a sample was made in goes with it.
  void _sweep() {
    final made = _made;
    _made = null;
    if (made != null) _delete(made);
  }

  static void _delete(String path) {
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // The folder is emptied when the app is next opened.
    }
  }

  static Future<void> _quiet(Future<void> f) async {
    try {
      await f;
    } on Object {
      // Nothing was playing, or nothing plays here.
    }
  }

  @override
  void dispose() {
    _gone = true;
    unawaited(_events?.cancel());
    final heard = _playing != null;
    _over(after: Duration.zero);
    if (heard) unawaited(_quiet(_svc.stopUrl()));
    super.dispose();
  }
}
