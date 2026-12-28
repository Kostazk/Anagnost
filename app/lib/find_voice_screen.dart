import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_screen.dart';
import 'cloud_voices.dart';
import 'listen_sheet.dart';
import 'listening_session.dart';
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

/// Where voices are looked at, in the filters.
enum _Place { anywhere, phone, google, others, download }

/// Every voice there is for a language, whoever makes it, on one page: each
/// with a sample, a star and a word on how it sounds, grouped by what it
/// costs. It opens on the accent and the sex of the voice in use, with that
/// voice first; the filters and the search reach the rest.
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

  /// The filters: a region, "w" or "m", a place; each empty for all.
  String _accent = '';
  String _sex = '';
  _Place _place = _Place.anywhere;
  String _query = '';

  /// The voice looked at.
  String? _open;

  /// Groups shown whole.
  final _whole = <VoiceKind>{};
  bool _older = false;

  /// The voice just chosen, and what puts the last one back.
  String? _chosen;
  VoidCallback? _undo;

  bool _offline = false;
  Timer? _asking;

  /// Another speech engine on the phone with a voice for this language.
  Future<({String id, String label})?>? _otherEngine;

  /// A list longer than [_long] shows its first [_few].
  static const _long = 6;
  static const _few = 4;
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
    final had = _all.isNotEmpty;
    setState(() {
      _list();
      // The voices came after the page did.
      if (!had && _all.isNotEmpty) {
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
    _whole.clear();
    _open = null;
    _list();
  }

  void _openOnInUse() {
    final now = offerOf(_c.voiceName);
    final here = now != null && _all.any((v) => v.voiceName == now.voiceName);
    _accent = here && _regions.length > 1 ? now.region : '';
    _sex = !here || now.woman == null ? '' : (now.woman! ? 'w' : 'm');
    _place = _Place.anywhere;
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
        change();
        _drawUp();
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  void _speak(String language) {
    if (language == _language) return;
    _changes.removeListener(_changed);
    _samples.dispose();
    setState(() {
      _c = language == widget.controller.language ? widget.controller : usualVoiceOf(language, _prefs);
      _chosen = null;
      _undo = null;
      _older = false;
      _otherEngine = null;
      _query = '';
      _find.clear();
      _begin();
    });
  }

  // -------------------------------------------------------------- voices

  List<String> get _regions => {
        for (final v in _all)
          if (v.region.isNotEmpty) v.region,
      }.toList()
        ..sort((a, b) => accentName(a).compareTo(accentName(b)));

  bool _inUse(VoiceOffer v) => !_c.narrated && v.voiceName == _c.voiceName;

  static _Place _placeOf(VoiceOffer v) => switch (v.kind) {
        VoiceKind.phone => _Place.phone,
        VoiceKind.newest || VoiceKind.wavenet || VoiceKind.older => _Place.google,
        VoiceKind.openai || VoiceKind.azure || VoiceKind.eleven => _Place.others,
        VoiceKind.download => _Place.download,
      };

  bool _passes(VoiceOffer v) =>
      (_accent.isEmpty || v.region == _accent) &&
      (_sex.isEmpty || v.woman == (_sex == 'w')) &&
      (_place == _Place.anywhere || _placeOf(v) == _place);

  List<VoiceOffer> _of(VoiceKind kind) {
    int top(VoiceOffer v) => (v.voiceName == _first ? 2 : 0) + (_stars.contains(v.voiceName) ? 1 : 0);
    final voices = [
      for (final v in _all)
        if (v.kind == kind && _passes(v)) v,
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
      if (wide) _open = v.voiceName;
    });
    unawaited(_samples.hear(v, line: sampleLine(_language)));
  }

  void _try(VoiceOffer v) {
    final passage = _c.passage?.call().trim() ?? '';
    setState(() => _chosen = null);
    unawaited(_samples.tryOn(v, passage.isEmpty ? sampleLine(_language) : passage));
  }

  void _use(VoiceOffer v) {
    final back = _c.rememberVoice();
    setState(() {
      _c.chooseVoice(v.voiceName);
      _chosen = v.name;
      _undo = back;
      if (!_wide) _open = null;
    });
    // The reading goes on, in the new voice.
    unawaited(_samples.stop());
  }

  void _star(VoiceOffer v) => setState(() => starVoice(_prefs, v));

  Future<void> _settings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoiceSettingsScreen()));
    if (mounted) setState(_list);
  }

  Future<void> _addKey() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const CloudVoicesScreen(service: CloudService.google)));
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
        if (_query.isEmpty) _filters(context),
        Expanded(
          child: ListView(
            key: const Key('voices'),
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, foot == null ? Gap.xl + safe : Gap.m),
            children: _query.isEmpty ? _groups(context) : _hits(context),
          ),
        ),
        if (foot != null) Padding(padding: EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m + safe), child: foot),
      ],
    );
  }

  Widget _filters(BuildContext context) {
    final regions = _regions;
    final sexes = {for (final v in _all) v.woman}..remove(null);
    final places = {for (final v in _all) _placeOf(v)};
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.s),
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
          if (sexes.length > 1 || _sex.isNotEmpty)
            _Choice<String>(
              label: switch (_sex) { 'm' => 'Men', 'w' => 'Women', _ => 'Anyone' },
              tooltip: 'Men or women',
              value: _sex,
              options: () => const [('m', 'Men'), ('w', 'Women'), ('', 'Anyone')],
              onChanged: (s) => _filter(() => _sex = s),
            ),
          if (places.length > 1 || _place != _Place.anywhere)
            _Choice<_Place>(
              label: _placeName(_place),
              tooltip: 'Where from',
              value: _place,
              options: () => [
                for (final p in _Place.values)
                  if (p == _Place.anywhere || places.contains(p)) (p, _placeName(p)),
              ],
              onChanged: (p) => _filter(() => _place = p),
            ),
        ],
      ),
    );
  }

  static String _placeName(_Place p) => switch (p) {
        _Place.anywhere => 'Anywhere',
        _Place.phone => 'On this phone',
        _Place.google => 'Google',
        _Place.others => 'Other keys',
        _Place.download => 'To download',
      };

  // -------------------------------------------------------------- the list

  List<Widget> _groups(BuildContext context) {
    final rows = <Widget>[];
    void group(VoiceKind kind, String title) {
      final voices = _of(kind);
      if (voices.isEmpty) return;
      final whole = voices.length <= _long || _whole.contains(kind);
      rows
        ..add(_heading(context, title, _note(kind, voices.first)))
        ..addAll([for (final v in whole ? voices : voices.take(_few)) _row(context, v)]);
      if (!whole) {
        rows.add(_Quiet(
          'Show ${voices.length - _few} more',
          onTap: () => setState(() => _whole.add(kind)),
        ));
      }
    }

    group(VoiceKind.phone, 'On this phone');
    final google = CloudVoices.instance.hasKey(CloudService.google);
    if (google) {
      group(VoiceKind.newest, 'Google’s newest');
      group(VoiceKind.wavenet, 'Google WaveNet');
    } else if (VoiceCatalog.instance.loaded && _place == _Place.anywhere) {
      rows
        ..add(_heading(context, 'Google', 'needs your own key'))
        ..add(_Quiet('Add a key', onTap: () => unawaited(_addKey())));
    }
    group(VoiceKind.openai, 'OpenAI');
    group(VoiceKind.azure, 'Microsoft Azure');
    group(VoiceKind.eleven, 'ElevenLabs');
    group(VoiceKind.download, 'To download');
    final older = _of(VoiceKind.older);
    if (older.isNotEmpty) {
      rows.add(_Quiet(
        'Google’s older voices',
        icon: _older ? Icons.expand_less_rounded : Icons.expand_more_rounded,
        expanded: _older,
        onTap: () => setState(() => _older = !_older),
      ));
      if (_older) rows.addAll([for (final v in older) _row(context, v)]);
    }

    final catalog = VoiceCatalog.instance;
    if (!catalog.loaded && _all.isEmpty) return [_say(context, 'Looking for voices…')];
    // None here that can read this language now: how to get one.
    if (!_all.any((v) => v.here)) {
      return [..._none(context), ...rows];
    }
    if (!_all.any(_passes)) rows.insert(0, _say(context, 'No voices here. Try another accent or place.'));
    return rows;
  }

  String _note(VoiceKind kind, VoiceOffer v) => switch (kind) {
        VoiceKind.phone => 'free',
        VoiceKind.download => _offline ? 'needs the internet' : 'free',
        _ when _offline => 'needs the internet',
        VoiceKind.eleven => 'from your plan',
        _ => VoiceUse.instance.leftLine(v.pot!, v.perMillion, speed: _speed),
      };

  List<Widget> _hits(BuildContext context) {
    final hits = _all.where((v) => v.matches(_query)).toList();
    return [
      const SizedBox(height: Gap.s),
      for (final v in hits.take(_found)) _row(context, v, full: true),
      if (hits.length > _found) _say(context, 'Add a word to narrow this down.'),
      if (hits.isEmpty) _say(context, 'No ${languageName(_language)} voice matches that.'),
    ];
  }

  Widget _heading(BuildContext context, String title, String note) => Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.l, Gap.m, Gap.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(title, style: Skin.ui(size: 14.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
              ),
              const SizedBox(width: Gap.s),
              Text(note, style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
            ],
          ),
        ),
      );

  Widget _say(BuildContext context, String words) => Padding(
        padding: const EdgeInsets.all(Gap.m),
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
      onStar: () => _star(v),
      onPlay: _off(v) ? null : () => _hear(v, wide: _wide),
      onTap: () => setState(() => _open = open && !_wide ? null : v.voiceName),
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
            onPressed: () => unawaited(_settings()),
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
        if (!_inUse(v)) FilledButton(style: slim, onPressed: () => _use(v), child: const Text('Use this voice')),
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
    final v = _all.where((v) => v.voiceName == _open).firstOrNull ??
        _all.where((v) => v.voiceName == _c.voiceName).firstOrNull ??
        // None of these is in use: another language's reads for this one.
        _all.firstOrNull;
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
    final shown = _query.isNotEmpty
        ? _all.where((v) => v.matches(_query)).take(_found).toList()
        : [
            for (final kind in VoiceKind.values)
              if (kind != VoiceKind.older || _older)
                ...() {
                  final voices = _of(kind);
                  return voices.length <= _long || kind == VoiceKind.older || _whole.contains(kind)
                      ? voices
                      : voices.take(_few);
                }(),
          ];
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

  /// With no voice that reads this language: another speech engine of the
  /// phone's that has one, or where to get one.
  List<Widget> _none(BuildContext context) => [
        Padding(
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('No ${languageName(_language)} voice in this speech engine.',
                  style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
              FutureBuilder<({String id, String label})?>(
                future: _otherEngine ??= VoiceCatalog.instance.otherEngineFor(_language),
                builder: (context, snap) {
                  final other = snap.data;
                  if (other == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: Gap.m),
                    child: FilledButton(
                      onPressed: () async {
                        _prefs.engineId = other.id;
                        _prefs.save();
                        await VoiceCatalog.instance.switchEngine(other.id);
                        _c.onChanged(restart: true);
                        if (mounted) setState(() => _otherEngine = null);
                      },
                      child: Text('Use ${other.label}, which has one'),
                    ),
                  );
                },
              ),
              const SizedBox(height: Gap.s),
              Text(
                'Install one in the phone’s speech settings (Speech Services by Google, then Install voice data)'
                '${_all.isEmpty ? '' : ', or download one below'}.',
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

/// A line that opens more of a list.
class _Quiet extends StatelessWidget {
  const _Quiet(this.label, {required this.onTap, this.icon, this.expanded});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool? expanded;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        expanded: expanded,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
              child: Row(
                children: [
                  Expanded(
                    child: Text(label,
                        style: Skin.ui(size: 14.5, weight: FontWeight.w600, color: Skin.accentInkOf(context))),
                  ),
                  if (icon != null) Icon(icon, size: 22, color: Skin.accentInkOf(context)),
                ],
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
