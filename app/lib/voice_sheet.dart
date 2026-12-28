import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'auto_download.dart' show onWifi;
import 'book_tint.dart';
import 'find_voice_screen.dart';
import 'listen_sheet.dart';
import 'recordings.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_offers.dart';
import 'voice_rows.dart';
import 'voice_samples.dart';
import 'voices.dart';

/// What the recording an article's site has made of it is called.
const recordingTitle = "The site's own recording";

/// How long [r] is, where it is, and how far, in a line.
String recordingLine(SiteRecording r) {
  final minutes = switch (r.about.seconds) {
    final s? => '${math.max(1, (s / 60).round())} min',
    null => null,
  };
  if (r.fetching) {
    final done = r.progress;
    return done == null ? '${r.phase}…' : '${r.phase}, ${(done * 100).floor()}%. It plays meanwhile';
  }
  if (r.problem case final problem? when !r.waitsForWifi) return problem;
  if (!r.here) {
    return [
      if (minutes != null) minutes,
      if (r.waitsForWifi) 'waits for Wi-Fi' else 'comes as you play it, and goes once the article is finished',
    ].join(' · ');
  }
  final size = '${math.max(1, (r.bytes / 1e6).round())} MB';
  if (r.listened case final share?) return 'Lining up the text, ${(share * 100).floor()}%. It can play meanwhile';
  if (r.following?.follows == false) {
    return 'On the phone, $size. It does not say what the text does, so the place shown is a guess';
  }
  return [if (minutes != null) minutes, 'on the phone, $size', 'lit as it is read'].join(' · ');
}

/// Who reads this, from the few the reader keeps: the voice in use, and under
/// it the starred ones, which read on in turn should it fail, in the order
/// they are dragged into; and the recording it came with, where it has one. A
/// tap on a name uses it at once; the rest are a page away
/// (find_voice_screen.dart).
///
/// [settings] opens the speed, the sleep timer and the style, where this is
/// opened over a player.
Future<void> showVoiceSheet(BuildContext context, ListenController controller, {VoidCallback? settings}) async {
  final next = await showModalBottomSheet<_Next>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => carryTint(context, _VoiceSheet(controller: controller, more: settings != null)),
  );
  if (!context.mounted) return;
  switch (next) {
    case _Next.find:
      await showFindVoice(context, controller);
    case _Next.settings:
      settings?.call();
    case null:
  }
}

/// Where the sheet leads.
enum _Next { find, settings }

class _VoiceSheet extends StatefulWidget {
  const _VoiceSheet({required this.controller, required this.more});

  final ListenController controller;

  /// Leads to the listening settings too.
  final bool more;

  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> {
  ListenController get _c => widget.controller;

  late final _samples = VoiceSamples(
    settingsFor: (v) => _c.prefs.settingsFor(v, book: _c.bookId, language: _c.language),
    engineIdOf: () => _c.prefs.engineId ?? VoiceCatalog.instance.engineId,
    onProblem: (why) {
      if (mounted) setState(() => _problem = why);
    },
  );
  late final _changes = voiceChanges(Listenable.merge([_samples, _c.recording]));

  /// Said in the sheet: a message under it would be behind it.
  String? _problem;

  /// The voices shown, by name: as they were when it opened, so that one
  /// whose star is taken away can be given it back.
  List<String> _names = const [];

  @override
  void initState() {
    super.initState();
    _changes.addListener(_changed);
    _gather();
    unawaited(VoiceCatalog.instance.ensureLoaded());
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    _samples.dispose();
    super.dispose();
  }

  void _gather() {
    _names = {
      ..._names,
      if (_c.voiceName case final now?) now,
      for (final v in favourites(_c.prefs, _c.language)) v.voiceName,
    }.toList();
  }

  bool _starred(VoiceOffer v) => _c.prefs.starredVoices.contains(v.voiceName);

  Widget _lifted(Widget child, int index, Animation<double> animation) => Material(
        color: Skin.capsuleOn(context),
        borderRadius: BorderRadius.circular(Radii.row),
        child: child,
      );

  void _changed() {
    if (!mounted) return;
    setState(_gather);
  }

  void _hear(VoiceOffer v) {
    setState(() => _problem = null);
    unawaited(_samples.isPlaying(v) ? _samples.stop() : _samples.hear(v, line: sampleLine(_c.language)));
  }

  void _use(VoiceOffer v) {
    setState(() {
      _problem = null;
      _c.chooseVoice(v.voiceName);
    });
    unawaited(_samples.stop());
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context));
    final language = languageName(_c.language);
    final voices = [
      for (final name in _names)
        if (offerOf(name) case final v? when v.here) v,
    ];
    final now = voices.where((v) => v.voiceName == _c.voiceName).firstOrNull;
    // Those that read on in its place, as they would.
    final next = [
      for (final v in favourites(_c.prefs, _c.language))
        if (v.here && v.voiceName != now?.voiceName) v,
    ];
    // Those that cannot yet, which is said.
    final away = {
      for (final v in favourites(_c.prefs, _c.language))
        if (!v.here) v.name,
    };
    // One used until a moment ago, or whose star was just taken away.
    final others = [
      for (final v in voices)
        if (v.voiceName != now?.voiceName && !_starred(v)) v,
    ];
    final speed = _c.prefs.speedFor(_c.bookId, language: _c.language);
    // Which way of speaking is said once they differ.
    final regions = {for (final v in voices) v.region}.length > 1;
    Widget row(VoiceOffer v, {int? at}) {
      final using = !_c.narrated && v.voiceName == _c.voiceName;
      return VoiceRow(
        key: ValueKey(v.voiceName),
        voice: v,
        words: voiceWords([
          if (v.word.isNotEmpty) v.word,
          // Standing in, where there is none of this language.
          if (v.language.isNotEmpty && sameLanguage(v.language) != sameLanguage(_c.language)) languageName(v.language),
          if (regions && v.region.isNotEmpty && accentName(v.region) != language) accentName(v.region),
          if (v.kind != VoiceKind.phone) voicePlace(v) else if (v.asks) 'online',
          if (using) 'in use',
        ]),
        inUse: using,
        playing: _samples.isPlaying(v),
        coming: _samples.coming,
        starred: _starred(v),
        onStar: () => setState(() => starVoice(_c.prefs, v)),
        handle: at == null
            ? null
            : ReorderableDragStartListener(
                index: at,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.m, Gap.s, Gap.m),
                  child: Icon(Icons.drag_indicator_rounded,
                      color: Skin.inkFaintOn(context), semanticLabel: 'Move ${v.name}'),
                ),
              ),
        onPlay: () => _hear(v),
        onTap: () => _use(v),
        // Not only once it has stopped.
        below: v.pot != null && (using || voiceStopped(v))
            ? Padding(
                padding: const EdgeInsets.only(left: 36),
                child: Text(voiceLeft(v, speed: speed), style: soft),
              )
            : null,
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: Gap.s),
          children: [
            SheetHeader('$language voice'),
            if (_c.narration || _c.recording != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.xs),
                child: _RecordingRow(controller: _c, onChanged: () => setState(() {})),
              ),
            if (now != null) Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.m), child: row(now)),
            if (now != null && next.isNotEmpty) _line(next.length > 1 ? 'If it fails, in this order' : 'If it fails', soft),
            ReorderableListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.symmetric(horizontal: Gap.m),
              proxyDecorator: _lifted,
              onReorderItem: (from, to) => setState(() {
                final names = [for (final v in next) v.voiceName];
                names.insert(to, names.removeAt(from));
                orderFavourites(_c.prefs, names);
              }),
              children: [for (final (i, v) in next.indexed) row(v, at: next.length > 1 ? i : null)],
            ),
            for (final v in others) Padding(padding: const EdgeInsets.symmetric(horizontal: Gap.m), child: row(v)),
            if (voices.isEmpty && VoiceCatalog.instance.loaded)
              _line('No $language voice yet.', soft)
            else if (_problem case final why?)
              _line(why, soft.copyWith(color: Skin.dangerOn(context)))
            else if (next.isEmpty && voices.isNotEmpty)
              _line('Voices you star are kept here, and read on if this one fails.', soft),
            if (away.isNotEmpty) _line('Starred, but still to download: ${away.join(', ')}.', soft),
            const SizedBox(height: Gap.s),
            SheetAction(
              icon: Icons.search_rounded,
              label: 'Find a voice',
              onTap: () => Navigator.pop(context, _Next.find),
            ),
            if (widget.more)
              SheetAction(
                icon: Icons.tune_rounded,
                label: 'Speed, sleep timer and style',
                onTap: () => Navigator.pop(context, _Next.settings),
              ),
          ],
        ),
      ),
    );
  }

  Widget _line(String words, TextStyle style) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.xs),
        child: Text(words, style: style),
      );
}

/// The book's own narration, or the recording an article's site has made of
/// it, and how far that is.
class _RecordingRow extends StatelessWidget {
  const _RecordingRow({required this.controller, required this.onChanged});

  final ListenController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final r = controller.narration ? null : controller.recording;
    final using = controller.narrated;
    return Material(
      color: using ? Skin.accentOf(context).withValues(alpha: 0.14) : Colors.transparent,
      borderRadius: BorderRadius.circular(Radii.row),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (r != null) {
            unawaited(_choose(context, r));
          } else {
            controller.chooseNarration();
            onChanged();
          }
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.s, Gap.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.headphones_rounded, size: 24, color: Skin.accentInkOf(context)),
                  const SizedBox(width: Gap.l),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r == null ? "Book's own narration" : recordingTitle,
                            style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
                        Text(
                          '${r == null ? 'The recording that came with the book, lit as it is read' : recordingLine(r)}'
                          '${using ? ' · in use' : ''}',
                          style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context)),
                        ),
                      ],
                    ),
                  ),
                  if (r != null && r.fetching) TextButton(onPressed: r.stop, child: const Text('Stop')),
                ],
              ),
              if (r != null && r.fetching)
                Padding(
                  padding: const EdgeInsets.fromLTRB(40, Gap.s, Gap.s, Gap.xs),
                  child: Progress(r.progress ?? 0, height: 4),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Reads the article in [r], fetched when it is not here: off Wi-Fi only
  /// when the reader says so.
  Future<void> _choose(BuildContext context, SiteRecording r) async {
    if (!r.fetching && await r.wanting) {
      if (!await onWifi()) {
        if (!context.mounted) return;
        // As recordings go, a megabyte a minute.
        final sound = r.here ? 0 : r.about.seconds == null ? null : (r.about.seconds! / 60).ceil();
        final more = EarModel.instance.here ? 0 : EarModel.megabytes;
        if (!await confirm(
          context,
          title: 'Fetch it without Wi-Fi?',
          body: sound == null
              ? 'It would come over mobile data, about 1 MB for each minute of it'
                  '${more == 0 ? '' : ', and ${EarModel.size} for what finds its place in the text'}.'
              : 'It would come over mobile data: about ${sound + more} MB.',
          action: 'Fetch it',
        )) {
          return;
        }
      }
      unawaited(r.fetch());
    } else if (!r.fetching) {
      r.again();
    }
    controller.chooseNarration();
    if (context.mounted) onChanged();
  }
}
