import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_screen.dart';
import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'eleven_screen.dart';
import 'listen_sheet.dart';
import 'listening_session.dart';
import 'neural_screen.dart';
import 'neural_voices.dart';
import 'prefs.dart';
import 'sources/bridge.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_offers.dart';
import 'voice_rows.dart';
import 'voice_samples.dart';
import 'voice_settings_screen.dart';
import 'voice_use.dart';
import 'voices.dart';

/// Find a voice, from what is being read, or for [language] from Settings.
Future<void> showFindVoice(BuildContext context, ListenController controller) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => FindVoiceScreen(controller: controller)));

/// What choosing a voice away from any book edits: the usual voice of
/// [language], heard at once in whatever reads in the background.
ListenController usualVoiceOf(String language, ListeningPrefs prefs) => ListenController(
      prefs: prefs,
      language: language,
      article: true,
      onChanged: ({required bool restart}) {
        if (restart) BackgroundReading.voiceChanged();
      },
    );

/// Whose online voices are looked at.
enum _Provider {
  google('Google', {VoiceKind.newest, VoiceKind.wavenet, VoiceKind.older}),
  openai('OpenAI', {VoiceKind.openai}),
  azure('Azure', {VoiceKind.azure}),
  eleven('ElevenLabs', {VoiceKind.eleven});

  const _Provider(this.label, this.kinds);

  final String label;
  final Set<VoiceKind> kinds;

  CloudService? get service => switch (this) {
        google => CloudService.google,
        openai => CloudService.openai,
        azure => CloudService.azure,
        eleven => null,
      };

  bool get hasKey => switch (service) {
        null => ElevenLabs.instance.hasKey,
        final s => CloudVoices.instance.hasKey(s),
      };
}

/// Every voice there is for a language, reached one choice at a time: this
/// app's own voices or a speech engine's; of this app's, made on the phone or
/// online; then by which model, or whose, and which pack of theirs. Only then
/// are there voices, and only those of what was chosen. A choice with one
/// answer is not asked.
///
/// It opens at the voice in use, on its accent and sex. The search looks
/// through all of them, wherever they are.
///
/// Hearing a voice never chooses it. On a wide screen the voice looked at
/// opens beside the list; on a narrow one, in its row.
class FindVoiceScreen extends StatefulWidget {
  const FindVoiceScreen({super.key, required this.controller});

  final ListenController controller;

  @override
  State<FindVoiceScreen> createState() => _FindVoiceScreenState();
}

class _FindVoiceScreenState extends State<FindVoiceScreen> {
  late ListenController _c = widget.controller;
  late VoiceSamples _samples;
  late Listenable _changes;
  final _find = TextEditingController();
  final _scroll = ScrollController();

  ListeningPrefs get _prefs => _c.prefs;
  String get _language => _c.language;

  List<VoiceOffer> _all = const [];

  /// The voice in use and the starred as they were when the list was last
  /// drawn up: choosing or starring one does not move it from under the
  /// finger.
  String? _first;
  Set<String> _stars = const {};

  /// The way to the voices shown. This app's own, or a speech engine's; the
  /// app's made on the phone, or online; and what of those.
  bool _ours = true;
  bool _online = false;
  String _model = '';
  _Provider _provider = _Provider.google;
  VoiceKind _pack = VoiceKind.newest;
  String _engine = '';

  /// All the voices of the engine looked at, once it has named them, when it
  /// is not the one in use.
  List<VoiceInfo>? _lent;

  /// The way led to the voice in use, or was chosen: it is not changed by
  /// voices that come later.
  bool _settled = false;

  /// The filters: a region, and "w" or "m"; each empty for all.
  String _accent = '';
  String _sex = '';
  String _query = '';

  /// The voice looked at.
  String? _open;

  /// The voice just chosen, and what puts the last one back.
  String? _chosen;
  VoidCallback? _undo;

  bool _offline = false;
  Timer? _asking;

  /// What Piper's voices go by among the models: each is one of its own.
  static const _piper = 'piper';

  /// How many of the voices searched for are shown.
  static const _found = 12;

  @override
  void initState() {
    super.initState();
    _begin();
    unawaited(VoiceCatalog.instance.ensureLoaded());
    unawaited(NeuralVoices.instance.ready);
    unawaited(_connected());
  }

  void _begin() {
    _samples = VoiceSamples(
      settingsFor: (v) => _prefs.settingsFor(v, book: _c.bookId, language: _language),
      engineIdOf: () => _prefs.engineId ?? VoiceCatalog.instance.engineId,
      keptFor: _c.bookId,
      onProblem: (why) {
        if (mounted) showSnack(context, why, long: true);
        unawaited(_connected());
      },
    );
    _changes = voiceChanges(_samples)..addListener(_changed);
    _drawUp();
    _openOnInUse();
  }

  @override
  void dispose() {
    _changes.removeListener(_changed);
    _samples.dispose();
    _asking?.cancel();
    _find.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      _list();
      // The voices came after the page did.
      if (!_settled) {
        _first = _c.voiceName;
        _openOnInUse();
      }
    });
  }

  bool get _downloads => _prefs.naturalVoices != false;

  void _list() => _all = voicesFor(_language, keep: _c.voiceName, downloads: _downloads);

  /// The list afresh, with the voice in use first and the starred next.
  void _drawUp() {
    _first = _c.voiceName;
    _stars = {..._prefs.starredVoices};
    _open = null;
    _list();
  }

  /// To the voice in use, on its accent and sex; with none of this language,
  /// to where there is one.
  void _openOnInUse() {
    final now = offerOf(_c.voiceName);
    final here = now != null && _all.any((v) => v.voiceName == now.voiceName);
    _accent = _sex = _model = '';
    _settled = here;
    final to = here ? now : _all.where((v) => v.here).firstOrNull ?? _all.firstOrNull;
    if (to != null) {
      _follow(to);
    } else {
      _ours = false;
      _engine = _current;
      if (VoiceCatalog.instance.loaded) unawaited(_lookElsewhere());
    }
    if (here && _regions.length > 1) _accent = now.region;
    if (here && _sexes.length > 1 && now.woman != null) _sex = now.woman! ? 'w' : 'm';
  }

  /// The way that leads to [v].
  void _follow(VoiceOffer v) {
    _ours = v.kind != VoiceKind.phone || v.natural != null;
    if (!_ours) {
      _engine = v.engine;
    } else if (v.natural != null) {
      _online = false;
      _model = _modelOf(v);
    } else {
      _online = true;
      _provider = _Provider.values.firstWhere((p) => p.kinds.contains(v.kind));
      if (_provider == _Provider.google) _pack = v.kind;
    }
  }

  /// To another engine on the phone, when it has a voice for this language
  /// and nothing else does.
  Future<void> _lookElsewhere() async {
    final language = _language;
    final other = await VoiceCatalog.instance.otherEngineFor(language);
    if (!mounted || other == null || _settled || language != _language || _all.isNotEmpty) return;
    _toEngine(other.id);
  }

  /// Whether the phone is on any network, asked again while it is not.
  Future<void> _connected() async {
    final offline = await SourcesBridge.connected() == false;
    if (!mounted) return;
    _asking?.cancel();
    _asking = offline ? Timer(const Duration(seconds: 5), () => unawaited(_connected())) : null;
    if (offline != _offline) setState(() => _offline = offline);
  }

  void _filter(VoidCallback change) => setState(() {
        _settled = true;
        change();
        _drawUp();
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  /// Another way at one of the choices. The accent and the sex are kept where
  /// the voices there have them too.
  void _go(VoidCallback change) => _filter(() {
        change();
        if (!_models.contains(_model)) {
          _model = _models.where((m) => _all.any((v) => v.here && v.natural != null && _modelOf(v) == m)).firstOrNull ??
              _models.firstOrNull ??
              _piper;
        }
        if (!_packs.contains(_pack)) _pack = _packs.firstOrNull ?? VoiceKind.newest;
        _keepFilters();
      });

  void _keepFilters() {
    if (!_regions.contains(_accent)) _accent = '';
    if (_sexes.length < 2) _sex = '';
  }

  void _toEngine(String id) {
    _go(() {
      _ours = false;
      _engine = id;
      _lent = null;
    });
    if (id == _current) return;
    unawaited(VoiceCatalog.instance.voicesOfEngine(id).then((voices) {
      if (!mounted || _engine != id) return;
      setState(() {
        _lent = voices;
        _keepFilters();
      });
    }));
  }

  void _speak(String language) {
    if (language == _language) return;
    _changes.removeListener(_changed);
    _samples.dispose();
    setState(() {
      _c = language == widget.controller.language ? widget.controller : usualVoiceOf(language, _prefs);
      _chosen = null;
      _undo = null;
      _lent = null;
      _query = '';
      _find.clear();
      _begin();
    });
  }

  // -------------------------------------------------------------- voices

  /// The speech engine in use.
  static String get _current => VoiceCatalog.instance.engineId ?? '';

  static String _modelOf(VoiceOffer v) => v.natural?.pack?.id ?? _piper;

  /// The models with a voice for this language, here or to download.
  List<String> get _models {
    final there = {
      for (final v in _all)
        if (v.natural != null) _modelOf(v),
    };
    return [
      for (final id in NeuralVoices.instance.catalog?.packs.keys ?? const <String>[])
        if (there.contains(id)) id,
      if (there.contains(_piper)) _piper,
    ];
  }

  /// "Pocket TTS", of one called that and the language it is for.
  String _modelName(String id) =>
      (NeuralVoices.instance.catalog?.packs[id]?.name ?? 'Piper').replaceFirst(' ${languageName(_language)}', '');

  /// Google's packs with a voice for this language.
  List<VoiceKind> get _packs {
    final there = {for (final v in _all) v.kind};
    return [
      for (final k in _Provider.google.kinds)
        if (there.contains(k)) k,
    ];
  }

  static String _packName(VoiceKind kind) => switch (kind) {
        VoiceKind.newest => 'Newest',
        VoiceKind.wavenet => 'WaveNet',
        _ => 'Older',
      };

  /// The voices where the choices lead, before the filters.
  List<VoiceOffer> get _there {
    if (!_ours) {
      final own = _engine == _current;
      final among = own ? VoiceCatalog.instance.voices : _lent;
      return among == null ? const [] : engineVoices(_language, _engine, among, keep: own ? _c.voiceName : null);
    }
    return [
      for (final v in _all)
        if (!_online
            ? v.natural != null && _modelOf(v) == _model
            : _provider == _Provider.google
                ? v.kind == _pack
                : _provider.kinds.contains(v.kind))
          v,
    ];
  }

  List<String> get _regions => {
        for (final v in _there)
          if (v.region.isNotEmpty) v.region,
      }.toList()
        ..sort((a, b) => accentName(a).compareTo(accentName(b)));

  Set<bool> get _sexes => {
        for (final v in _there)
          if (v.woman case final woman?) woman,
      };

  /// Whether [v] can be starred: not one of an engine that is not in use.
  bool _keeps(VoiceOffer v) => v.engine.isEmpty || v.engine == _current;

  bool _inUse(VoiceOffer v) =>
      !_c.narrated && v.voiceName == _c.voiceName && (v.engine.isEmpty || v.engine == _current);

  /// The voices listed: those there that pass the filters, with the ones on
  /// the phone before those to download, and the voice in use and the starred
  /// before their fellows.
  List<VoiceOffer> get _listed {
    int top(VoiceOffer v) =>
        (v.here ? 4 : 0) + (v.voiceName == _first ? 2 : 0) + (_stars.contains(v.voiceName) ? 1 : 0);
    final voices = [
      for (final v in _there)
        if ((_accent.isEmpty || v.region == _accent) && (_sex.isEmpty || v.woman == (_sex == 'w'))) v,
    ];
    // (Kept in their order where neither is raised: List.sort is not stable.)
    final at = {for (var i = 0; i < voices.length; i++) voices[i]: i};
    return voices
      ..sort((a, b) {
        final t = top(b) - top(a);
        return t != 0 ? t : at[a]! - at[b]!;
      });
  }

  bool _off(VoiceOffer v) => _offline && (v.online || !v.here);

  double get _speed => _prefs.speedFor(_c.bookId, language: _language);

  String _words(VoiceOffer v, {bool full = false}) => voiceWords([
        v.word,
        // (Not "Greek" of a Greek voice: that is said of the others.)
        if ((full || (_accent.isEmpty && _regions.length > 1)) &&
            v.region.isNotEmpty &&
            accentName(v.region) != languageName(_language))
          accentName(v.region),
        if ((full || _sex.isEmpty) && v.woman != null) v.woman! ? 'woman' : 'man',
        if (v.asks && !full) 'online',
      ]);

  // ---------------------------------------------------------------- acts

  void _hear(VoiceOffer v, {bool wide = false}) {
    if (_samples.isPlaying(v)) {
      unawaited(_samples.stop());
      return;
    }
    setState(() {
      _chosen = null;
      _settled = true;
      if (wide) _open = v.voiceName;
    });
    unawaited(_samples.hear(v, line: sampleLine(_language)));
  }

  void _try(VoiceOffer v) {
    final passage = _c.passage?.call().trim() ?? '';
    setState(() => _chosen = null);
    unawaited(_samples.tryOn(v, passage.isEmpty ? sampleLine(_language) : passage));
  }

  Future<void> _use(VoiceOffer v) async {
    final catalog = VoiceCatalog.instance;
    final put = _c.rememberVoice();
    var back = put;
    // One engine is in use at a time: its voice brings it.
    if (v.engine.isNotEmpty && v.engine != _current) {
      final (chosen, was) = (_prefs.engineId, _current);
      back = () {
        _prefs.engineId = chosen;
        unawaited(catalog.switchEngine(was).then((_) => put()));
      };
      _prefs.engineId = v.engine;
      await catalog.switchEngine(v.engine);
    }
    _c.chooseVoice(v.voiceName);
    if (!mounted) return;
    setState(() {
      _chosen = v.name;
      _undo = back;
      if (!_wide) _open = null;
    });
    // The reading goes on, in the new voice.
    unawaited(_samples.stop());
  }

  void _star(VoiceOffer v) => setState(() => starVoice(_prefs, v));

  Future<void> _to(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) setState(_list);
  }

  bool _wide = false;

  // -------------------------------------------------------------- the page

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(
                  title: 'Find a voice',
                  onBack: () => Navigator.of(context).maybePop(),
                  actions: [_languages(context)],
                ),
                Expanded(
                  child: LayoutBuilder(builder: (context, box) {
                    _wide = box.maxWidth >= 600;
                    final list = _left(context);
                    if (!_wide) return list;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 23, child: list),
                        Expanded(flex: 20, child: _pane(context)),
                      ],
                    );
                  }),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _languages(BuildContext context) {
    final used = [
      widget.controller.language,
      for (final l in _prefs.voiceByLanguage.keys)
        if (l != widget.controller.language) l,
    ];
    return _Choice<String>(
      label: languageName(_language),
      tooltip: 'Language',
      value: _language,
      options: () => [
        for (final l in used) (l, languageName(l)),
        for (final l in voiceLanguages(downloads: _downloads))
          if (!used.map(sameLanguage).contains(l)) (l, languageName(l)),
      ],
      onChanged: _speak,
    );
  }

  Widget _left(BuildContext context) {
    final foot = _foot(context);
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.page),
          child: SearchField(
            controller: _find,
            hint: 'Name or description',
            onChanged: (q) => setState(() {
              _query = q.trim();
              _open = null;
            }),
            onClear: _query.isEmpty
                ? null
                : () {
                    _find.clear();
                    setState(() => _query = '');
                  },
          ),
        ),
        const SizedBox(height: Gap.s),
        Expanded(
          child: ListView(
            key: const Key('voices'),
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, foot == null ? Gap.xl + safe : Gap.m),
            children: _query.isEmpty ? _choices(context) : _hits(context),
          ),
        ),
        if (foot != null) Padding(padding: EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m + safe), child: foot),
      ],
    );
  }

  // ------------------------------------------------------------ the choices

  /// One choice after another, each only where it leads somewhere, and the
  /// voices at the end of them.
  List<Widget> _choices(BuildContext context) {
    final catalog = VoiceCatalog.instance;
    final (models, packs) = (_models, _packs);
    return [
      _level<bool>(context, 'From', const [(true, 'Anagnost'), (false, 'Speech engine')], _ours,
          (ours) => ours ? _go(() => _ours = true) : _toEngine(_engine.isEmpty ? _current : _engine)),
      if (!_ours) ...[
        if (catalog.engines.length > 1)
          _level<String>(context, 'Engine', [for (final e in catalog.engines) (e['name']!, catalog.engineName(e['name']))],
              _engine, _toEngine),
      ] else ...[
        _level<bool>(context, 'Where', const [(false, 'On this phone'), (true, 'Online')], _online,
            (online) => _go(() => _online = online)),
        if (_online) ...[
          _level<_Provider>(context, 'Provider', [for (final p in _Provider.values) (p, p.label)], _provider,
              (p) => _go(() => _provider = p)),
          if (_provider == _Provider.google && packs.length > 1)
            _level<VoiceKind>(
                context, 'Pack', [for (final k in packs) (k, _packName(k))], _pack, (k) => _go(() => _pack = k)),
        ] else if (models.length > 1)
          _level<String>(
              context, 'Model', [for (final m in models) (m, _modelName(m))], _model, (m) => _go(() => _model = m)),
      ],
      ..._end(context),
    ];
  }

  Widget _level<T>(
          BuildContext context, String label, List<(T, String)> options, T value, ValueChanged<T> onChanged) =>
      Padding(
        key: ValueKey(label),
        padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.s, Gap.s),
        child: Row(
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(60),
              child: Text(label, style: Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.inkSoftOn(context))),
            ),
            Expanded(
              child: ChoiceRow<T>(
                options: options,
                value: value,
                minSegment: 44,
                inset: Gap.s,
                onChanged: (v) {
                  if (v != value) onChanged(v);
                },
              ),
            ),
          ],
        ),
      );

  /// Where the choices end: what these voices cost, and the voices; or why
  /// there are none, and what would bring some.
  List<Widget> _end(BuildContext context) {
    final there = _there;
    if (!_ours) {
      final asked = _engine == _current ? VoiceCatalog.instance.loaded : _lent != null;
      if (!asked && there.isEmpty) return [_say(context, 'Looking for voices…')];
      if (there.isEmpty) return _none(context);
    } else if (_online && !_provider.hasKey) {
      return [
        _say(context, '${_provider.label}’s voices need a key of your own.'
            '${_provider == _Provider.google ? ' Some hours are free each month.' : ''}'),
        _Quiet(
          'Add a key',
          onTap: () => unawaited(_to(switch (_provider.service) {
            null => const ElevenLabsScreen(),
            final s => CloudVoicesScreen(service: s),
          })),
        ),
      ];
    } else if (there.isEmpty) {
      return [
        _say(
            context,
            !_online && !_downloads
                ? 'Voices made on your phone are turned off.'
                : 'No ${languageName(_language)} voice here.'),
        if (!_online && !_downloads)
          _Quiet('Natural voices', onTap: () => unawaited(_to(const NeuralVoicesScreen()))),
      ];
    }
    final note = _note(there.first);
    final voices = _listed;
    final here = voices.where((v) => v.here).length;
    final pack = there.first.natural?.pack;
    return [
      if (note.isNotEmpty) _say(context, note),
      // One download brings all of a model's voices.
      if (pack != null && !there.any((v) => v.here))
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.xs, Gap.m, Gap.m),
          child: VoiceDownload(voice: there.first.natural!, offline: _offline),
        ),
      _filters(context),
      for (final (i, v) in voices.indexed) ...[
        // Of Piper's, each is a download of its own.
        if (pack == null && i == here) _say(context, 'To download'),
        _row(context, v),
      ],
      if (voices.isEmpty) _say(context, 'No voices here. Try another accent.'),
    ];
  }

  /// What is worth knowing of these voices before choosing one, if anything:
  /// what they cost, or that they are heavy on the battery.
  String _note(VoiceOffer v) {
    if (v.online && _offline) return 'Needs the internet.';
    final line = switch (v.kind) {
      VoiceKind.phone || VoiceKind.download => voiceHeavy(v) ? heavyLine : '',
      VoiceKind.eleven => 'Paid from the credits of your plan',
      _ => VoiceUse.instance.leftLine(v.pot!, v.perMillion, speed: _speed),
    };
    return line.isEmpty ? '' : '${line[0].toUpperCase()}${line.substring(1)}.';
  }

  Widget _filters(BuildContext context) {
    final regions = _regions;
    if (regions.length < 2 && _sexes.length < 2) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
      child: Wrap(
        spacing: 6,
        runSpacing: Gap.s,
        children: [
          if (regions.length > 1)
            _Choice<String>(
              label: _accent.isEmpty ? 'Any accent' : accentName(_accent),
              tooltip: 'Accent',
              value: _accent,
              options: () => [for (final r in regions) (r, accentName(r)), ('', 'Any accent')],
              onChanged: (r) => _filter(() => _accent = r),
            ),
          if (_sexes.length > 1)
            _Choice<String>(
              label: switch (_sex) { 'm' => 'Men', 'w' => 'Women', _ => 'Anyone' },
              tooltip: 'Men or women',
              value: _sex,
              options: () => const [('m', 'Men'), ('w', 'Women'), ('', 'Anyone')],
              onChanged: (s) => _filter(() => _sex = s),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- the list

  List<Widget> _hits(BuildContext context) {
    final hits = _all.where((v) => v.matches(_query)).toList();
    return [
      const SizedBox(height: Gap.s),
      for (final v in hits.take(_found)) _row(context, v, full: true),
      if (hits.length > _found) _say(context, 'Add a word to narrow this down.'),
      if (hits.isEmpty) _say(context, 'No ${languageName(_language)} voice matches that.'),
    ];
  }

  Widget _say(BuildContext context, String words) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, Gap.xs, Gap.m, Gap.m),
        child: Text(words, style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
      );

  Widget _row(BuildContext context, VoiceOffer v, {bool full = false}) {
    final using = _inUse(v);
    final open = _open == v.voiceName;
    final words = _words(v, full: full);
    return VoiceRow(
      key: ValueKey(v.voiceName),
      voice: v,
      words: voiceWords([
        if (words.isNotEmpty) words,
        if (full) voicePlace(v),
        if (using) 'in use',
      ]),
      playing: _samples.isPlaying(v),
      coming: _samples.coming,
      inUse: using,
      open: open,
      starred: _prefs.starredVoices.contains(v.voiceName),
      onStar: _keeps(v) ? () => _star(v) : null,
      onPlay: _off(v) ? null : () => _hear(v, wide: _wide),
      onTap: () => setState(() {
        _settled = true;
        _open = open && !_wide ? null : v.voiceName;
      }),
      below: open && !_wide ? _acts(context, v) : null,
    );
  }

  /// What can be done with [v]: use it, try it on what is being read, or
  /// fetch it first; or why not.
  Widget _acts(BuildContext context, VoiceOffer v) {
    final soft = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context));
    if (v.kind == VoiceKind.download) return VoiceDownload(voice: v.natural!, offline: _offline);
    if (_off(v)) return Text('Needs the internet', style: soft);
    if (voiceStopped(v)) {
      final limited = (VoiceUse.instance.limitOf(v.service!) ?? 0) > 0;
      final gone = limited ? 'This month’s limit is reached' : 'No free hours left this month';
      return Wrap(
        spacing: Gap.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _inUse(v)
                ? '$gone, so a voice on your phone reads instead.'
                : '$gone.${v.sample == null ? '' : ' The sample still plays.'}',
            style: soft,
          ),
          TextButton(
            // In line with the words above it.
            style: const ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.zero)),
            onPressed: () => unawaited(_to(const VoiceSettingsScreen())),
            child: const Text('Change the limit'),
          ),
        ],
      );
    }
    // Slimmer than elsewhere: both in one line on a cover screen.
    const slim = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m)),
    );
    return Wrap(
      spacing: Gap.s,
      runSpacing: Gap.xs,
      children: [
        if (!_inUse(v)) FilledButton(style: slim, onPressed: () => unawaited(_use(v)), child: const Text('Use this voice')),
        if (_c.passage != null)
          OutlinedButton(
            style: slim,
            onPressed: () => _try(v),
            child: Text('Try it on this ${_c.article ? 'article' : 'book'}'),
          )
        else if (_inUse(v) && !_wide)
          Text(_reads(), style: soft),
      ],
    );
  }

  /// What the voice in use reads.
  String _reads() => _c.bookId != null && !_c.article
      ? 'Reads this book now.'
      : 'Reads all your ${languageName(_language)} articles now.';

  /// The voice looked at, beside the list: the one in use until another is.
  Widget _pane(BuildContext context) {
    final v = _there.followedBy(_all).where((v) => v.voiceName == _open).firstOrNull ??
        _all.followedBy(_there).where(_inUse).firstOrNull ??
        // None of these is in use: another language's reads for this one.
        _listed.firstOrNull;
    if (v == null) return const SizedBox.shrink();
    final soft = Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4);
    final playing = _samples.isPlaying(v);
    final next = _next(v);
    final words = _words(v, full: true);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Gap.s, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
      child: Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.card),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.m, Gap.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(v.name, style: Skin.heading(context, size: 28))),
                  if (_keeps(v))
                    StarButton(
                      name: v.name,
                      starred: _prefs.starredVoices.contains(v.voiceName),
                      onTap: () => _star(v),
                    ),
                ],
              ),
              if (words.isNotEmpty)
                Text(words, style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
              const SizedBox(height: Gap.s),
              Text(voiceCost(v, speed: _speed), style: soft),
              if (_inUse(v) && !voiceStopped(v)) ...[const SizedBox(height: Gap.xs), Text(_reads(), style: soft)],
              const SizedBox(height: Gap.l),
              if (!_off(v)) ...[
                Row(
                  children: [
                    Flexible(
                      child: OutlinedButton.icon(
                        onPressed: () => _hear(v, wide: true),
                        icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 20),
                        label: Text(playing ? 'Stop' : 'Hear a sample'),
                      ),
                    ),
                    if (next != null)
                      IconButton(
                        tooltip: 'Hear the next voice',
                        color: Skin.accentInkOf(context),
                        onPressed: () => _hear(next, wide: true),
                        icon: const Icon(Icons.skip_next_rounded, size: 26),
                      ),
                  ],
                ),
                if (playing && _samples.waiting) ...[
                  const SizedBox(height: Gap.xs),
                  Text(_waits, style: soft),
                ],
                const SizedBox(height: Gap.m),
              ],
              _acts(context, v),
            ],
          ),
        ),
      ),
    );
  }

  String get _waits => 'Your ${_c.bookId != null && !_c.article ? 'book' : 'article'} is waiting';

  /// The voice after [v] in what is shown, that can be heard now.
  VoiceOffer? _next(VoiceOffer v) {
    final shown = _query.isNotEmpty ? _all.where((v) => v.matches(_query)).take(_found).toList() : _listed;
    final at = shown.indexWhere((x) => x.voiceName == v.voiceName);
    return shown.skip(at + 1).where((x) => !_off(x)).firstOrNull;
  }

  /// Under the list: the sample being heard, or the voice just chosen.
  Widget? _foot(BuildContext context) {
    final v = _wide ? null : _samples.playing;
    final Widget row;
    if (v != null) {
      final next = _next(v);
      row = Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(v.name, style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                if (_samples.waiting)
                  Text(_waits, style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Stop',
            color: Skin.accentInkOf(context),
            onPressed: () => unawaited(_samples.stop()),
            icon: const Icon(Icons.stop_rounded, size: 26),
          ),
          if (next != null)
            IconButton(
              tooltip: 'Hear the next voice',
              color: Skin.accentInkOf(context),
              onPressed: () => _hear(next),
              icon: const Icon(Icons.skip_next_rounded, size: 26),
            ),
          if (_keeps(v))
            StarButton(
              name: v.name, starred: _prefs.starredVoices.contains(v.voiceName), onTap: () => _star(v)),
        ],
      );
    } else if (_chosen case final name?) {
      row = Row(
        children: [
          Expanded(
            child: Text(
              _c.bookId != null && !_c.article
                  ? '$name reads this book now'
                  : '$name is now your ${languageName(_language)} voice',
              style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context)),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              _undo?.call();
              _undo = null;
              _chosen = null;
            }),
            child: const Text('Undo'),
          ),
        ],
      );
    } else {
      return null;
    }
    return Semantics(
      liveRegion: true,
      child: Material(
        color: Color.alphaBlend(Skin.accentOf(context).withValues(alpha: 0.16), Skin.capsuleOn(context)),
        borderRadius: BorderRadius.circular(Radii.row),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.xs, Gap.xs),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: row),
        ),
      ),
    );
  }

  /// With no voice for this language in the engine: where to get one.
  List<Widget> _none(BuildContext context) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No ${languageName(_language)} voice in this speech engine.',
                  style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
              const SizedBox(height: Gap.s),
              Text(
                'Install one in the phone’s speech settings (Speech Services by Google, then Install voice data).',
                style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)),
              ),
              TextButton(
                onPressed: () => unawaited(const SpeechService().openTtsSettings()),
                child: const Text('Open speech settings'),
              ),
            ],
          ),
        ),
      ];
}

/// A line that leads elsewhere.
class _Quiet extends StatelessWidget {
  const _Quiet(this.label, {required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child:
                    Text(label, style: Skin.ui(size: 14.5, weight: FontWeight.w600, color: Skin.accentInkOf(context))),
              ),
            ),
          ),
        ),
      );
}

/// One of a few things, in a pill that opens the others.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.tooltip,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String tooltip;
  final T value;
  final List<(T, String)> Function() options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
        tooltip: tooltip,
        clipBehavior: Clip.antiAlias,
        onSelected: onChanged,
        position: PopupMenuPosition.under,
        constraints: BoxConstraints(minWidth: 160, maxHeight: MediaQuery.sizeOf(context).height * 0.6),
        itemBuilder: (_) => [
          for (final (v, name) in options())
            PopupMenuItem<T>(
              value: v,
              child: Semantics(
                selected: v == value,
                child: Row(
                  children: [
                    Expanded(child: Text(name)),
                    if (v == value) Icon(Icons.check_rounded, size: 20, color: Skin.accentInkOf(context)),
                  ],
                ),
              ),
            ),
        ],
        child: Material(
          color: Skin.capsuleOn(context),
          shape: const StadiumBorder(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.m, 10, 6, 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: Skin.ui(size: 14, weight: FontWeight.w500, color: Skin.inkOn(context))),
                const SizedBox(width: 2),
                Icon(Icons.expand_more_rounded, size: 18, color: Skin.inkSoftOn(context)),
              ],
            ),
          ),
        ),
      );
}
