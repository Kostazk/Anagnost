import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

import 'cloud_screen.dart';
import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'eleven_screen.dart';
import 'find_voice_screen.dart';
import 'listening_session.dart';
import 'neural_screen.dart';
import 'neural_voices.dart';
import 'online_speech.dart';
import 'prefs.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_offers.dart';
import 'voice_rows.dart';
import 'voice_sheet.dart';
import 'voice_use.dart';
import 'voices.dart';

/// Everything about voices that is not choosing one, in one place: the usual
/// voice of each language, the keys and what they have been used for this
/// month, the voices downloaded, and the phone's speech engine.
class VoiceSettingsScreen extends StatefulWidget {
  const VoiceSettingsScreen({super.key});

  @override
  State<VoiceSettingsScreen> createState() => _VoiceSettingsScreenState();
}

class _VoiceSettingsScreenState extends State<VoiceSettingsScreen> {
  final _catalog = VoiceCatalog.instance;
  final _cloud = CloudVoices.instance;
  final _eleven = ElevenLabs.instance;
  late final _changes = voiceChanges(OnlineSpeech.instance);
  ({int sentences, int bytes})? _kept;

  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  @override
  void initState() {
    super.initState();
    _changes.addListener(_changed);
    unawaited(_catalog.ensureLoaded());
    unawaited(NeuralVoices.instance.ready);
    unawaited(_loadKept());
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadKept() async {
    final k = await OnlineSpeech.instance.kept();
    if (mounted) setState(() => _kept = k);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) setState(() {});
  }

  /// The languages read here, as far as what has been chosen tells, the
  /// phone's own first.
  List<String> get _languages => {
        PlatformDispatcher.instance.locale.languageCode.toLowerCase(),
        ..._prefs.voiceByLanguage.keys,
        if (_prefs.readsGreek) 'el',
      }.toList();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: 'Voices', onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                            Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                        children: [
                          for (final l in _languages) _usual(context, l),
                          const SizedBox(height: Gap.l),
                          const SectionTitle('Online voices'),
                          const SizedBox(height: Gap.s),
                          for (final s in const [CloudService.google, CloudService.openai, CloudService.azure])
                            ..._service(context, s),
                          _line(
                            context,
                            title: 'ElevenLabs',
                            detail: _eleven.hasKey ? 'Paid from the credits of your plan' : 'Needs your own key',
                            onTap: () => unawaited(_open(const ElevenLabsScreen())),
                          ),
                          if (_kept case final kept? when kept.sentences > 0) _keptRow(context, kept),
                          const SizedBox(height: Gap.xl),
                          const SectionTitle('On this phone'),
                          const SizedBox(height: Gap.s),
                          _line(
                            context,
                            title: 'Natural voices',
                            detail: _downloaded(),
                            onTap: () => unawaited(_open(const NeuralVoicesScreen())),
                          ),
                          ..._engine(context),
                          _line(
                            context,
                            title: 'The phone’s speech settings',
                            detail: 'More voices for its own speech engine',
                            onTap: () => unawaited(const SpeechService().openTtsSettings()),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _line(BuildContext context, {required String title, String detail = '', required VoidCallback onTap}) => InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.s),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Skin.ui(size: 16, weight: FontWeight.w600, color: Skin.inkOn(context))),
                      if (detail.isNotEmpty)
                        Text(detail, style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: Skin.inkFaintOn(context)),
              ],
            ),
          ),
        ),
      );

  /// The voice [language]'s articles are read in, who reads on should it
  /// fail, and the way to others.
  Widget _usual(BuildContext context, String language) {
    final c = usualVoiceOf(language, _prefs);
    final v = offerOf(c.voiceName);
    final next = [
      for (final f in favourites(_prefs, language))
        if (f.here && f.voiceName != c.voiceName) f.name,
    ];
    return _line(
      context,
      title: '${languageName(language)} voice',
      detail: v != null
          ? [
              voiceWords([
                v.name,
                if (v.region.isNotEmpty && accentName(v.region) != languageName(language)) accentName(v.region),
                voicePlace(v),
              ]),
              if (next.isNotEmpty) 'Then ${next.join(', ')}',
            ].join('\n')
          : _catalog.loaded
              ? 'None yet'
              : '',
      onTap: () => unawaited(showVoiceSheet(context, c).then((_) => _changed())),
    );
  }

  // ------------------------------------------------------ the online ones

  /// [s]'s key and, with one, what it has been used for this month and
  /// where that stops.
  List<Widget> _service(BuildContext context, CloudService s) {
    final has = _cloud.hasKey(s);
    final use = VoiceUse.instance;
    final soft = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context));
    if (!has) {
      return [
        _line(context,
            title: s.label,
            detail: s == CloudService.google ? 'Needs your own key. Some hours free each month' : 'Needs your own key',
            onTap: () => unawaited(_open(CloudVoicesScreen(service: s)))),
      ];
    }
    final free = s == CloudService.google;
    final limit = use.limitOf(s);
    final spent = use.spent(s);
    return [
      _line(context, title: s.label, detail: 'Key ${_cloud.keyHint(s)}', onTap: () => unawaited(_open(CloudVoicesScreen(service: s)))),
      if (free)
        for (final pot in VoicePot.under(s))
          // The two worth choosing between, and any other that has been used.
          if (pot == VoicePot.googleNewest || pot == VoicePot.googleWavenet || use.sent(pot) > 0) _bar(context, pot),
      if (!free || spent >= 0.005)
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.s),
          child: Text('About ${VoiceUse.dollars(spent)} to pay this month', style: soft),
        ),
      const SizedBox(height: Gap.xs),
      Text(free ? 'Once the free hours are used up' : 'Each month', style: soft),
      const SizedBox(height: Gap.s),
      ChoiceRow<double>(
        options: [
          if (free) (0, 'Stop') else (-1, 'No limit'),
          for (final d in const [5.0, 10.0, 20.0]) (d, 'Up to ${VoiceUse.dollars(d)}'),
          if (free) (-1, 'No limit'),
        ],
        value: limit ?? -1,
        minSegment: 76,
        onChanged: (d) => use.setLimit(s, d < 0 ? null : d),
      ),
      const SizedBox(height: Gap.s),
      Text(
        [
          if (free && limit == 0)
            'Another voice reads on from there.'
          else if (limit != null)
            'Another voice reads on once that is spent.',
          if (use.since case final since?) 'Counted since ${since.day} ${_months[since.month - 1]}.',
          'What the same key is used for elsewhere is not counted.',
        ].join(' '),
        style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4),
      ),
      const SizedBox(height: Gap.l),
    ];
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  Widget _bar(BuildContext context, VoicePot pot) {
    final use = VoiceUse.instance;
    final speed = _prefs.speedFor(null, language: 'en');
    final share = (use.sent(pot) / (pot.free * VoiceUse.careful)).clamp(0.0, 1.0);
    // (At no price of its own: only the free hours are said here.)
    final left = use.left(pot) == 0 ? 'used up' : use.leftLine(pot, 0, speed: speed);
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.m),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(pot.label, style: Skin.ui(size: 14, weight: FontWeight.w500, color: Skin.inkOn(context))),
                ),
                Text(left, style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
              ],
            ),
            const SizedBox(height: 6),
            Progress(share, height: 4),
          ],
        ),
      ),
    );
  }

  Widget _keptRow(BuildContext context, ({int sentences, int bytes}) kept) => Row(
        children: [
          Expanded(
            child: Text(
              'Speech kept for unfinished articles, ${(kept.bytes / 1048576).ceil()} MB',
              style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)),
            ),
          ),
          TextButton(
            onPressed: () async {
              await OnlineSpeech.instance.clear();
              await _loadKept();
            },
            child: const Text('Clear'),
          ),
        ],
      );

  // ------------------------------------------------------------ the phone

  String _downloaded() {
    final voices = NeuralVoices.instance;
    final n = voices.installedVoices.length;
    return n == 0
        ? 'Voices that sound like people, made on your phone'
        : '${n == 1 ? '1 voice' : '$n voices'} downloaded, ${(voices.bytesUsed / 1048576).round()} MB';
  }

  /// Which app on the phone gives it its own voices, where there are two.
  List<Widget> _engine(BuildContext context) {
    if (_catalog.engines.length < 2) return const [];
    return [
      const SizedBox(height: Gap.s),
      Text('Speech engine', style: Skin.ui(size: 16, weight: FontWeight.w600, color: Skin.inkOn(context))),
      const SizedBox(height: Gap.s),
      ChoiceRow<String?>(
        options: [
          for (final e in _catalog.engines) (e['name'], (e['label'] ?? '').isEmpty ? e['name']! : e['label']!),
        ],
        value: _catalog.engineId,
        minSegment: 120,
        onChanged: (id) async {
          if (id == null) return;
          _prefs.engineId = id;
          _prefs.save();
          await _catalog.switchEngine(id);
          BackgroundReading.voiceChanged();
        },
      ),
      const SizedBox(height: Gap.s),
    ];
  }
}
