import 'dart:async';

import 'package:flutter/foundation.dart';

import 'speech_service.dart';

/// Whether the phone is on its charger, for work that waits for that. This
/// one is told (a test's); [instance] is the phone's own.
class Charger extends ValueNotifier<bool> {
  Charger(super.value);

  static final Charger instance = _PhoneCharger();

  /// Asked again: it may have been put in or taken out unheard.
  Future<void> look() async {}

  /// Android is to go on with the summaries when the phone next charges,
  /// with the app closed too, or, with none waiting, not to.
  Future<void> summariesWait(bool any) async {}
}

/// As Android says it (ReadingCore.kt, SummaryWorker.kt). On it where nobody
/// can say, so that nothing waits for ever.
class _PhoneCharger extends Charger {
  _PhoneCharger() : super(true);

  static const _phone = SpeechService();

  /// Heard from the first look on. Not from when it is made: articles can be
  /// queued before there is an app to hear anything with.
  StreamSubscription<Map<String, Object?>>? _said;

  @override
  Future<void> look() async {
    final now = await _phone.onCharger();
    if (now == null) return;
    _said ??= SpeechService.events.where((e) => e['type'] == 'power').listen((e) => value = e['on'] == true);
    value = now;
  }

  @override
  Future<void> summariesWait(bool any) => _phone.summariesWait(any);
}
