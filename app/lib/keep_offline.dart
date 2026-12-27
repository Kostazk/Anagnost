import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cloud_voices.dart' show CloudVoices, PaidVoiceError;
import 'keep_alive.dart';
import 'library_store.dart';
import 'listening_session.dart';
import 'online_speech.dart';
import 'prefs.dart';
import 'scheduler.dart';
import 'speech_service.dart';
import 'theme.dart';

/// The articles whose online voice is being fetched to be heard without a
/// connection, as their reader asked: from where they are in each to its
/// end, in the voice it is read in now. What has come is kept if this is
/// stopped or fails, and it goes on from there.
class KeepOffline extends ChangeNotifier {
  KeepOffline._();

  static final instance = KeepOffline._();
  static const _keepKey = 'offline';

  /// This many sentences are asked for at once.
  static const _together = 3;

  /// How long each sentence that does not come is waited with before it is
  /// asked for again; not coming after the last, the fetching ends.
  @visibleForTesting
  static List<Duration> waits = const [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  final _asked = <String>[];
  final _problems = <String, String>{};
  Future<void>? _running;
  String? _active;
  int _percent = 0;

  /// The service that did not answer when last asked, being asked again.
  String? _waitingFor;

  bool isFetching(String id) => _asked.contains(id);

  /// How [id]'s stands, while it is asked for.
  String phaseOf(String id) {
    if (id != _active) return 'Fetching for offline…';
    final so = _percent == 0 ? '…' : ': $_percent%';
    return _waitingFor == null ? 'Fetching for offline$so' : 'Waiting for $_waitingFor$so';
  }

  /// Why it ended before all of [id] came, when it did.
  String? problemOf(String id) => _problems[id];

  /// The rest of article [id] fetched. Done when all that were asked for are.
  /// [service] is for tests.
  Future<void> keep(LibraryStore store, String id, {required String language, SpeechService? service}) {
    _problems.remove(id);
    if (!_asked.contains(id)) _asked.add(id);
    notifyListeners();
    _languages[id] = language;
    return _running ??= _all(store, service).whenComplete(() => _running = null);
  }

  final _languages = <String, String>{};

  /// No more of [id], for now: what there is of it is kept.
  void stop(String id) {
    if (_asked.remove(id)) notifyListeners();
  }

  void _stopAll() {
    _asked.clear();
    notifyListeners();
  }

  /// What was fetched of [id] goes.
  Future<void> letGo(String id) async {
    stop(id);
    _problems.remove(id);
    await OnlineSpeech.instance.forget(id);
    notifyListeners();
  }

  Future<void> _all(LibraryStore store, SpeechService? service) async {
    LongJobs.instance.begin(KeepAliveJob(
      key: _keepKey,
      kind: KeepAliveKind.offline,
      text: 'Fetching…',
      total: 100,
      onStop: _stopAll,
      onHold: _stopAll,
    ));
    try {
      while (_asked.isNotEmpty) {
        final id = _asked.first;
        _active = id;
        _percent = 0;
        _waitingFor = null;
        notifyListeners();
        try {
          await _one(store, id, service);
        } on PaidVoiceError catch (e) {
          _problems[id] = e.message;
        } on Object catch (e) {
          _problems[id] = '$e';
        }
        _asked.remove(id);
      }
    } finally {
      _active = null;
      LongJobs.instance.end(_keepKey);
      notifyListeners();
    }
  }

  Future<void> _one(LibraryStore store, String id, SpeechService? service) async {
    bool wanted() => _asked.contains(id);
    final layout = await store.loadLayout(id);
    if (layout.isEmpty) return;
    // The voice and what it says as they are now, whatever is changed while
    // this goes on.
    final now = ListeningPrefs.fromJson((ListeningPrefs.loaded ?? ListeningPrefs.memory).toJson());
    final reading = readingScheduler(
      layout: layout,
      prefs: () => now,
      language: _languages[id] ?? 'en',
      bookId: id,
      service: service,
    );
    try {
      final voice = reading.voiceNameOf();
      if (voice == null || !isOnline(voice)) return;
      // Held from the start: none of it goes to make room for the rest.
      await OnlineSpeech.instance.holdFor(id, OfflineNote(voice: voice));
      final from = layout.unitForCursor(await store.cursorFor(id), saved: true);
      final parts = [
        for (var i = from; i < layout.units.length; i++) ...await reading.onlineParts(i),
      ];
      final all = parts.fold(0, (n, p) => n + p.text.length);
      var come = 0;
      var next = 0;
      Object? failed;
      Future<void> fetch() async {
        while (wanted() && failed == null && next < parts.length) {
          final p = parts[next++];
          try {
            await _patiently(id, reading, p.voice, p.text, p.before, p.after, () => wanted() && failed == null);
          } on Object catch (e) {
            failed ??= e;
            return;
          }
          come += p.text.length;
          _percent = (100 * come / math.max(1, all)).floor().clamp(1, 99);
          _waitingFor = null;
          _show(id);
        }
      }

      await Future.wait([for (var k = 0; k < _together; k++) fetch()]);
      if (failed case final e?) throw e;
      if (wanted()) await OnlineSpeech.instance.holdFor(id, OfflineNote(voice: voice, done: true));
    } finally {
      reading.dispose();
    }
  }

  /// On the article's page and in the notification.
  void _show(String id) {
    LongJobs.instance.update(_keepKey, text: phaseOf(id), done: _percent, total: 100);
    notifyListeners();
  }

  Future<void> _patiently(
    String id,
    PlaybackScheduler reading,
    String voice,
    String text,
    String? before,
    String? after,
    bool Function() wanted,
  ) async {
    for (var tries = 0;; tries++) {
      try {
        return await reading.service.fetch(voice, text, previousText: before, nextText: after);
      } on PaidVoiceError catch (e) {
        if (!e.passing || tries >= waits.length) rethrow;
        // Said, or it would stand at one number for a minute as if stuck.
        _waitingFor = CloudVoices.instance.byVoiceName(voice)?.service.label ?? 'ElevenLabs';
        _show(id);
        await Future<void>.delayed(waits[tries]);
        if (!wanted()) return;
      }
    }
  }
}

/// On an article's page, once its reader has asked for it to be kept for
/// offline: how far that is, and what became of it.
class KeepOfflineRow extends StatelessWidget {
  const KeepOfflineRow({super.key, required this.store, required this.id, required this.language, required this.voice});

  final LibraryStore store;
  final String id;
  final String language;

  /// The voice it is read in now.
  final String? voice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([KeepOffline.instance, OnlineSpeech.instance]),
        builder: (context, _) {
          final jobs = KeepOffline.instance;
          final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
          if (jobs.isFetching(id)) {
            return Row(
              children: [
                Flexible(child: Text(jobs.phaseOf(id), style: faint)),
                TextButton(onPressed: () => jobs.stop(id), child: const Text('Stop')),
              ],
            );
          }
          final note = OnlineSpeech.instance.heldFor(id);
          // Fetched in another voice than it is read in now: of no use to it.
          if (note == null || note.voice != voice) return const SizedBox.shrink();
          final problem = jobs.problemOf(id);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(Radii.pill),
                onTap: note.done ? null : () => unawaited(jobs.keep(store, id, language: language)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(note.done ? Icons.download_done_rounded : Icons.download_rounded,
                          size: 18, color: Skin.inkSoftOn(context)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(note.done ? 'Kept for offline' : 'Partly kept for offline · go on',
                            style: Skin.ui(size: 14, weight: FontWeight.w600, color: Skin.inkSoftOn(context))),
                      ),
                    ],
                  ),
                ),
              ),
              if (problem != null) Text(problem, style: faint),
            ],
          );
        },
      );
}
