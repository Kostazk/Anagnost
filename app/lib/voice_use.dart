import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'cloud_voices.dart';

/// Voices whose use is counted together, because their service charges for
/// them together, and how much of them it gives away each month
/// (cloud.google.com/text-to-speech/pricing, read in December 2026).
///
/// Google prints 4 million characters beside WaveNet and beside Standard,
/// under one product number: taken as one amount for both, the careful
/// reading. Its News and first Chirp voices are no longer on that page, so
/// they count with the kind they cost the same as.
enum VoicePot {
  googleNewest(CloudService.google, 'google.chirp', 'Newest', 1000000),
  googleWavenet(CloudService.google, 'google.wavenet', 'WaveNet and Standard', 4000000),
  googleNeural(CloudService.google, 'google.neural', 'Neural2 and News', 1000000),
  googleStudio(CloudService.google, 'google.studio', 'Studio', 1000000),
  openai(CloudService.openai, 'openai', 'OpenAI', 0),
  azure(CloudService.azure, 'azure', 'Azure', 0);

  const VoicePot(this.service, this.code, this.label, this.free);

  final CloudService service;
  final String code;
  final String label;

  /// Characters a month that cost nothing.
  final int free;

  static VoicePot of(CloudService s, String voiceId) => switch (s) {
        CloudService.openai => openai,
        CloudService.azure => azure,
        CloudService.google => voiceId.contains('Chirp')
            ? googleNewest
            : voiceId.contains('Studio')
                ? googleStudio
                : voiceId.contains('Standard') || voiceId.contains('Wavenet')
                    ? googleWavenet
                    : googleNeural,
      };

  static List<VoicePot> under(CloudService s) => [
        for (final p in values)
          if (p.service == s) p,
      ];
}

/// A sentence on its way to a service, counted already: [back] when nothing
/// was said for it after all.
class CountedSend {
  CountedSend._(this._use, this._month, this._pot, this._chars, this._dollars);

  final VoiceUse _use;
  final String _month;
  final VoicePot _pot;
  final int _chars;
  final double _dollars;
  bool _returned = false;

  void back() {
    if (_returned) return;
    _returned = true;
    _use._giveBack(this);
  }
}

/// How much the online voices have been sent this month, and where to stop.
///
/// The services charge by the character, and a budget set at Google only
/// writes an email once it is passed. So every sentence is counted here
/// before it goes, and one that would cost money the reader has not agreed
/// to is not sent at all: Google's voices stop a little before the month's
/// free characters are gone, and the reading goes on in a voice on the phone.
///
/// Only what this phone has sent is known, since the counting began: not the
/// same key used elsewhere.
class VoiceUse extends ChangeNotifier {
  VoiceUse._();

  static final instance = VoiceUse._();

  static const file = 'voice_use.json';

  /// This share of the free characters is used and no more: what was sent
  /// and never answered, or counted another way at the other end, is in the
  /// rest.
  static const careful = 0.98;

  /// Characters in an hour of listening at 1×, about.
  static const anHour = 56000;

  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  File? _file;
  String _month = '';
  DateTime? _since;
  final Map<VoicePot, int> _sent = {};
  final Map<CloudService, double> _spent = {};
  final Map<CloudService, double?> _limits = {};
  Timer? _saving;

  Future<void> open(Directory home) async {
    _file = File('${home.path}/$file');
    _month = '';
    _since = null;
    _sent.clear();
    _spent.clear();
    _limits.clear();
    try {
      if (await _file!.exists()) {
        final j = jsonDecode(await _file!.readAsString());
        if (j is Map) {
          _month = '${j['month'] ?? ''}';
          _since = DateTime.tryParse('${j['since'] ?? ''}');
          for (final p in VoicePot.values) {
            if ((j['sent'] as Map?)?[p.code] case final num n) _sent[p] = n.toInt();
          }
          for (final s in CloudService.values) {
            if ((j['spent'] as Map?)?[s.code] case final num n) _spent[s] = n.toDouble();
            if (j['limits'] case final Map l when l.containsKey(s.code)) _limits[s] = (l[s.code] as num?)?.toDouble();
          }
        }
      }
    } on Object catch (e) {
      // Counted afresh: better than reading aloud nothing at all.
      debugPrint('Anagnost: what the online voices were sent could not be read: $e');
    }
    _turn();
    notifyListeners();
  }

  /// The month [t] is billed in: Google's begin at midnight in California,
  /// ten hours after they do in Athens. (Its summer time is in force at the
  /// turn of every month from April to November.)
  @visibleForTesting
  static String billedIn(DateTime t) {
    String named(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
    final summer = t.toUtc().subtract(const Duration(hours: 7));
    if (summer.month >= 4 && summer.month <= 11) return named(summer);
    return named(t.toUtc().subtract(const Duration(hours: 8)));
  }

  /// A new month begins with nothing sent.
  void _turn() {
    final month = billedIn(now());
    if (month == _month) return;
    if (_month.isEmpty) _since = now();
    // Counted from the first day on, once a month has turned.
    if (_month.isNotEmpty) _since = null;
    _month = month;
    _sent.clear();
    _spent.clear();
  }

  /// When the counting began, when that was in the month shown: what was
  /// sent before then is not in it.
  DateTime? get since {
    _turn();
    return _since;
  }

  /// Characters of [pot]'s voices sent this month.
  int sent(VoicePot pot) {
    _turn();
    return _sent[pot] ?? 0;
  }

  /// What [s] is likely to charge for this month so far, in US dollars.
  double spent(CloudService s) {
    _turn();
    return _spent[s] ?? 0;
  }

  /// The most [s] may cost in a month, in US dollars, past what it gives
  /// away; null for no limit. Google's is nothing unless the reader raises
  /// it; the others charge from the first word, and were chosen knowing it.
  double? limitOf(CloudService s) => _limits.containsKey(s) ? _limits[s] : (s == CloudService.google ? 0 : null);

  void setLimit(CloudService s, double? dollars) {
    _limits[s] = dollars;
    _save();
    notifyListeners();
  }

  static int _freeOf(VoicePot pot) => (pot.free * careful).floor();

  /// Free characters of [pot]'s left this month.
  int left(VoicePot pot) => math.max(0, _freeOf(pot) - sent(pot));

  /// Hours of listening at [speed] left free this month, about.
  double hoursLeft(VoicePot pot, {double speed = 1}) => left(pot) / (anHour * speed);

  /// What [chars] more of [pot]'s would cost.
  double _costOf(VoicePot pot, int chars, double perMillion) => math.max(0, chars - left(pot)) * perMillion / 1e6;

  /// Whether [pot]'s voices are stopped: a sentence more of them would cost
  /// more than the reader has agreed to.
  bool stopped(VoicePot pot, double perMillion) => _over(pot, 300, perMillion);

  bool _over(VoicePot pot, int chars, double perMillion) {
    final limit = limitOf(pot.service);
    if (limit == null) return false;
    final cost = _costOf(pot, chars, perMillion);
    return cost > 0 && spent(pot.service) + cost > limit;
  }

  /// Count [chars] of [pot]'s, about to be sent, at [perMillion] US dollars
  /// a million once the free ones are gone; throws a [CloudError] where that
  /// would go past the limit, and nothing is to be sent.
  CountedSend begin(VoicePot pot, int chars, double perMillion) {
    _turn();
    if (_over(pot, chars, perMillion)) throw CloudError(stoppedLine(pot), passing: false);
    final dollars = _costOf(pot, chars, perMillion);
    _sent[pot] = sent(pot) + chars;
    if (dollars > 0) _spent[pot.service] = spent(pot.service) + dollars;
    _save();
    notifyListeners();
    return CountedSend._(this, _month, pot, chars, dollars);
  }

  void _giveBack(CountedSend s) {
    // Last month's is no matter now.
    if (s._month != _month) return;
    _sent[s._pot] = math.max(0, sent(s._pot) - s._chars);
    if (s._dollars > 0) _spent[s._pot.service] = math.max(0, spent(s._pot.service) - s._dollars);
    _save();
    notifyListeners();
  }

  /// Why [pot]'s voices have stopped.
  String stoppedLine(VoicePot pot) {
    final limit = limitOf(pot.service) ?? 0;
    if (limit > 0) return 'This month\'s limit of ${dollars(limit)} for ${pot.service.label} is reached.';
    return switch (pot) {
      VoicePot.googleNewest => 'This month\'s free hours of Google\'s newest voices are used up.',
      VoicePot.googleWavenet => 'This month\'s free hours of Google\'s WaveNet voices are used up.',
      _ => 'This month\'s free hours of ${pot.label} voices are used up.',
    };
  }

  /// "55 free hours left", at the speed listened at.
  String leftLine(VoicePot pot, double perMillion, {double speed = 1}) {
    final hours = hoursLeft(pot, speed: speed);
    if (hours >= 1.5) return '${hours.round()} free hours left';
    final minutes = (hours * 60).round();
    if (minutes >= 5) return '$minutes free minutes left';
    if (stopped(pot, perMillion)) return (limitOf(pot.service) ?? 0) > 0 ? 'limit reached' : 'free hours used up';
    return hourLine(perMillion, speed: speed);
  }

  /// "about $0.85 an hour", for a voice that is paid for.
  static String hourLine(double perMillion, {double speed = 1}) =>
      'about ${dollars(perMillion * anHour * speed / 1e6)} an hour';

  static String dollars(double d) => d == d.roundToDouble() ? '\$${d.round()}' : '\$${d.toStringAsFixed(2)}';

  /// Written a moment later, once for a run of sentences.
  void _save() => _saving ??= Timer(const Duration(milliseconds: 400), () => unawaited(settle()));

  /// What has been counted, written down now.
  Future<void> settle() async {
    _saving?.cancel();
    _saving = null;
    final to = _file;
    if (to == null) return;
    final now = File('${to.path}.new');
    try {
      await now.writeAsString(jsonEncode({
        'month': _month,
        if (_since != null) 'since': _since!.toIso8601String(),
        'sent': {for (final e in _sent.entries) e.key.code: e.value},
        'spent': {for (final e in _spent.entries) e.key.code: e.value},
        'limits': {for (final e in _limits.entries) e.key.code: e.value},
      }), flush: true);
      await now.rename(to.path);
    } on Object catch (e) {
      debugPrint('Anagnost: what the online voices were sent could not be kept: $e');
    }
  }
}
