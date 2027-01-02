import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'highlights.dart' show QuotesOn;
import 'hyphenation.dart';
import 'listen_sheet.dart' show trimSpeed;
import 'page_light.dart';
import 'page_style.dart';
import 'page_tone.dart';
import 'paged_view.dart';
import 'player_controls.dart';
import 'prefs.dart';
import 'reader_chrome.dart' show BackToReadingPill;
import 'scheduler.dart' show WordMark;
import 'theme.dart' show Motion;
import 'transcript.dart' show CaptionClock, VideoRange;
import 'video.dart' show clockTime;

/// Where the listener is as the page closes; whether Anagnost's voice goes on
/// from there; and whether that is because the video [failed].
typedef VideoVoiceResult = ({int unit, bool useVoice, bool failed});

/// A captioned video read in its own voice: the reader's pages, set as the
/// reader sets them, with the video playing in their top corner. The reader
/// keeps the place, and takes its voice back if the video fails.
class YoutubeVoicePage extends StatefulWidget {
  const YoutubeVoicePage({
    super.key,
    required this.videoId,
    required this.layout,
    required this.ranges,
    required this.initialUnit,
    required this.prefs,
    required this.language,
    required this.light,
    required this.onPlace,
    this.hyphenator,
    this.highlights,
    this.chapterLabel,
  });

  final String videoId;
  final ReadingLayout layout;
  final List<VideoRange> ranges;
  final int initialUnit;
  final ListeningPrefs prefs;
  final String language;
  final ValueListenable<PageLight> light;
  final ValueChanged<int> onPlace;
  final Hyphenator? hyphenator;
  final ValueListenable<QuotesOn>? highlights;
  final String? Function(int chapter)? chapterLabel;

  /// As when the app has just been opened.
  @visibleForTesting
  static void forget() => _YoutubeVoicePageState._leftTucked = null;

  @override
  State<YoutubeVoicePage> createState() => _YoutubeVoicePageState();
}

class _YoutubeVoicePageState extends State<YoutubeVoicePage> with WidgetsBindingObserver {
  /// The least YouTube lets its player be, and how much of it is left on the
  /// screen tucked away: over half, or it may not go on by itself.
  static const _playerSize = 200.0;
  static const _tuckedWidth = 110.0;
  static const _tabWidth = 32.0;

  /// What the page's lines keep clear of: the player as it is tucked, and its
  /// tab. Slid out it covers their ends for the while, and no line moves.
  static const _corner = Size(_tabWidth + _tuckedWidth + 12, _playerSize + 6);

  /// The room the reader's own pages keep at their foot for its player.
  static double _footOf(PageStyle style) => style.look.tight ? tightFoot : 92;

  late final _clock = CaptionClock(widget.ranges);
  late int _unit = _clock.forUnit(widget.initialUnit).unit;
  late double _time = _clock.begins(_clock.forUnit(widget.initialUnit));
  int _state = -1;
  double _duration = 0;
  double _rate = 1;

  /// The speed asked for last, for the next video too.
  static double _chosenRate = 1;
  List<double> _rates = const [1];
  bool _ready = false;

  /// Whole at first, for an advert at the start, and tucked away by itself once
  /// the video plays; from when the listener moves it, as they left it.
  static bool? _leftTucked;
  bool _tucked = _leftTucked ?? false;

  /// How much of the video has played here, in seconds. (An advert's time
  /// stands still, and a jump to another place is none of it.)
  double _played = 0;
  bool _foreground = true;
  bool _closing = false;
  bool _started = false;
  bool _wantPlay = true;
  DateTime? _playAsked, _pauseAsked;
  MethodChannel? _channel;
  Timer? _timeout;
  double? _seekTo;
  DateTime? _seekTime;

  /// The time last gone to. The captions' times are cut to whole seconds, half
  /// a second early as a rule, so they are read half a second late; but not
  /// earlier than this, or the light fell back a sentence as it began.
  late double _from = _time;

  /// The time to light at [time]. (The player may come down a little short of
  /// where it was sent; well before it, the listener went back in the video.)
  double _heard(double time) => time < _from - 1 ? time - 0.5 : math.max(time - 0.5, _from);
  String? _notice;

  /// What the page shows: the sentence being said and, when it is longer than
  /// its caption, the words of it in that, washed as the reader washes a
  /// sentence and its word; and whether the reader has turned to another page
  /// to look.
  final _pages = PagedController();
  final _marked = ValueNotifier<int>(-1);
  final _word = ValueNotifier<WordMark>(WordMark.none);
  final _detached = ValueNotifier<bool>(false);

  /// The letter of the sentence reached.
  int _letter = 0;

  /// A finger on the pages, and when the last one left: a page being turned by
  /// hand is not turned back under it.
  int _touches = 0;
  DateTime _touched = DateTime(0);
  bool get _held => _touches > 0 || DateTime.now().difference(_touched) < const Duration(milliseconds: 700);

  void _touch(int by) {
    _touches += by;
    _touched = DateTime.now();
  }

  /// What the buttons show: the player tells of itself four times a second,
  /// and they are drawn again only when something on them is another.
  final _shown = ValueNotifier<Object?>(null);
  final _playingNow = ValueNotifier<bool>(true);

  /// The video's still and the line under it: it is playing beside them.
  late final Set<int> _leftOut = {
    for (final (i, item) in widget.layout.items.indexed)
      if (item.isImage || item.block?.role == BlockRole.caption) i,
  };

  bool get _playing => _wantPlay || _state == 1 || _state == 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _seekTo = _time;
    _seekTime = DateTime.now();
    _timeout = Timer(const Duration(seconds: 25), _fallback);
  }

  @override
  void dispose() {
    _closing = true;
    WidgetsBinding.instance.removeObserver(this);
    _timeout?.cancel();
    unawaited(_send('pause'));
    _channel?.setMethodCallHandler(null);
    for (final told in [_marked, _word, _detached, _shown, _playingNow]) {
      told.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && mounted && !_closing) {
      unawaited(_pause());
      _timeout?.cancel();
    } else if (_foreground && !_ready && !_closing) {
      _timeout?.cancel();
      _timeout = Timer(const Duration(seconds: 25), _fallback);
    }
  }

  void _connected(int id) {
    if (_closing) return;
    final channel = _channel = MethodChannel('anagnost/youtube/$id');
    channel.setMethodCallHandler((call) async {
      if (call.method != 'snapshot' || _closing || !mounted) return;
      final raw = call.arguments;
      if (raw is String) _snapshot(jsonDecode(raw) as Map<String, dynamic>);
    });
    if (!_wantPlay || !_foreground) unawaited(_send('pause'));
  }

  Future<void> _send(String command, [num? value]) async {
    try {
      await _channel?.invokeMethod<void>(command, value);
    } on PlatformException {
      if (mounted && !_closing) _fallback();
    } on MissingPluginException {
      if (mounted && !_closing) _fallback();
    }
  }

  void _snapshot(Map<String, dynamic> data) {
    if (data['error'] != null || data['lost'] == true) {
      _fallback();
      return;
    }
    if (data['ready'] != true) return;
    _timeout?.cancel();
    if (!_ready && _chosenRate != 1) unawaited(_send('rate', _chosenRate));
    _ready = true;
    final state = (data['state'] as num?)?.toInt() ?? -1;
    final time = (data['time'] as num?)?.toDouble() ?? _time;
    if (!_foreground) {
      if (state == 1 || state == 3) unawaited(_send('pause'));
      return;
    }
    bool lately(DateTime? asked, int ms) =>
        asked != null && DateTime.now().difference(asked) < Duration(milliseconds: ms);
    // Told before it heard of the pause.
    if (state == 1 && lately(_pauseAsked, 600)) return;
    final starting = lately(_playAsked, 3000);
    var follow = state == 1 || state == 2 || state == 0;
    if (_seekTo case final target?) {
      if ((time - target).abs() <= 2 || DateTime.now().difference(_seekTime!) > const Duration(seconds: 4)) {
        _seekTo = null;
      } else {
        follow = false;
      }
    }
    if (_state == 1 && state == 1 && time > _time && time - _time < 3) _played += time - _time;
    if (mounted && !_closing && _leftTucked == null && !_tucked && _played >= 2) setState(() => _tucked = true);
    _state = state;
    if (follow) _time = time;
    _duration = (data['duration'] as num?)?.toDouble() ?? _duration;
    _rate = (data['rate'] as num?)?.toDouble() ?? 1;
    if (data['rates'] case final List<Object?> rates when rates.isNotEmpty) {
      _rates = [for (final rate in rates.whereType<num>()) rate.toDouble()];
    }
    if (state == 1) {
      _started = _wantPlay = true;
      _playAsked = null;
      _notice = null;
    }
    // An ad stands still as well, and is not to be passed over.
    if (((data['still'] as num?) ?? 0) >= 20) {
      _notice = 'The video is waiting, or showing an ad. “Anagnost’s voice” would go on from here.';
    }
    if ((state == 2 && !starting) || state == 0) _wantPlay = false;
    if (data['blocked'] == true && !_started) {
      _wantPlay = false;
      _notice = 'Tap Play in the video to begin.';
    }
    if (follow) {
      if (_clock.said(_heard(time)) case final said?) _place(said.range, at: said.at);
    }
    _tell();
  }

  void _tell() {
    if (_closing || !mounted) return;
    _playingNow.value = _playing;
    _shown.value = (_time.floor(), _duration.floor(), _rate, _rates.length, _notice);
  }

  /// [part] of a caption is being said, and the letter [at] of its sentence:
  /// the page turns to that, unless the reader has turned away from it.
  void _place(VideoRange part, {int? at}) {
    _letter = at ?? part.start;
    _marked.value = part.unit;
    final whole = part.end - part.start >= widget.layout.units[part.unit].text.trim().length;
    _word.value = whole ? WordMark.none : WordMark(part.unit, part.start, part.end);
    if (_unit != part.unit) {
      _unit = part.unit;
      widget.onPlace(_unit);
    }
    // (With no letter it was asked for, by a tap or a button, and is shown.)
    if (at == null || !_detached.value && !_held) _pages.showUnit(_unit, at: _letter);
  }

  /// A page turned by hand is a look around, as in the reader: the video says
  /// on, and the page follows it again once it is back on what is said.
  void _onPage(int unit, {required bool byHand}) {
    if (!byHand) return;
    final shown = _pages.range;
    _detached.value = shown == null || _unit < shown.$1 || _unit >= shown.$2;
  }

  void _backToReading() {
    _detached.value = false;
    _pages.showUnit(_unit, at: _letter);
  }

  Future<void> _pause() async {
    if (!mounted || _closing) return;
    _wantPlay = false;
    _playAsked = null;
    _pauseAsked = DateTime.now();
    _state = 2;
    _tell();
    await _send('pause');
  }

  void _play() {
    _wantPlay = true;
    _state = 3;
    _playAsked = DateTime.now();
    _pauseAsked = null;
    _notice = null;
    if (_detached.value) _backToReading();
    _tell();
    unawaited(_send('play'));
  }

  void _seek(VideoRange to, {bool play = true}) {
    _seekTo = _time = _from = _clock.begins(to);
    _seekTime = DateTime.now();
    _detached.value = false;
    _place(to);
    _tell();
    unawaited(_send('seek', _time));
    if (play && !_playing) _play();
  }

  void _step(int delta) {
    final to = _clock.step(_unit, delta);
    if (to != null) _seek(to, play: _playing);
  }

  void _tapped(int item, int letter) {
    final l = widget.layout;
    final it = l.items[item];
    var unit = it.firstUnit;
    for (var u = it.firstUnit; u < it.firstUnit + it.unitCount; u++) {
      if (l.unitOffset[u] <= letter) unit = u;
    }
    _seek(_clock.forUnit(unit));
  }

  void _fallback() => unawaited(_leave(useVoice: _foreground && _playing, failed: true));

  Future<void> _leave({required bool useVoice, bool failed = false}) async {
    if (_closing || !mounted) return;
    _closing = true;
    _timeout?.cancel();
    await _send('pause');
    if (!mounted) return;
    widget.onPlace(_unit);
    Navigator.of(context).pop<VideoVoiceResult>((unit: _unit, useVoice: useVoice, failed: failed));
  }

  @override
  Widget build(BuildContext context) {
    final style = PageStyle.of(context, widget.prefs, language: widget.language);
    return PopScope<VideoVoiceResult>(
      onPopInvokedWithResult: (popped, _) {
        if (!popped) return;
        _closing = true;
        _timeout?.cancel();
        widget.onPlace(_unit);
        unawaited(_send('pause'));
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: style.bars,
        child: Scaffold(
          body: PageGround(
            tone: style.tone,
            vignette: false,
            child: Stack(
              children: [
                Positioned.fill(child: SafeArea(child: LayoutBuilder(builder: (context, box) => _book(context, style, box)))),
                // The page's light, over the page alone: the reader's bars are
                // not under it, and nothing may lie over YouTube's player.
                Positioned.fill(child: LightVeil(light: widget.light)),
                Positioned.fill(child: SafeArea(child: toned(context, style.tone, _over(context, style)))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The reader's pages, as the reader has them.
  Widget _book(BuildContext context, PageStyle style, BoxConstraints box) {
    if (box.maxWidth < 600) {
      // Folded shut: no room for the player beside the text.
      WidgetsBinding.instance.addPostFrameCallback((_) => _leave(useVoice: false));
      return const SizedBox.shrink();
    }
    final prefs = widget.prefs;
    final spread = prefs.pageLayout == PageLayout.two || (prefs.pages && prefs.pageLayout != PageLayout.one);
    final tight = style.look.tight;
    return toned(
      context,
      style.tone,
      Listener(
        onPointerDown: (_) => _touch(1),
        onPointerUp: (_) => _touch(-1),
        onPointerCancel: (_) => _touch(-1),
        child: PagedBook(
          layout: widget.layout,
          look: style.look.withHyphenator(widget.hyphenator),
          controller: _pages,
          startUnit: _unit,
          marked: _marked,
          word: _word,
          chapterName: widget.layout.chapterTitle,
          chapterLabel: widget.chapterLabel,
          onPage: _onPage,
          onTapMiddle: () {},
          onHold: (_, __) {},
          pictureOf: (_, __) => const SizedBox.shrink(),
          turn: prefs.pages ? PageTurn.byName(prefs.pageTurn) : PageTurn.slide,
          bottomInset: _footOf(style),
          // The buttons fill that line here, with the video's time in it.
          footNumbers: !tight,
          gutter: spread ? foldGutter(context, MediaQuery.paddingOf(context)) : 0,
          spread: spread,
          paper: style.paper,
          scene: style.scene,
          sceneWash: style.sceneWash,
          oneSheet: tight ? MediaQuery.paddingOf(context) : null,
          crease: tight ? null : style.crease,
          spiral: tight ? null : style.spiral,
          tapToTurn: prefs.tapToTurn,
          highlights: widget.highlights,
          onTapText: _tapped,
          corner: _corner,
          leaveOut: _leftOut,
        ),
      ),
    );
  }

  /// What lies over the page: the player with its tab, and the buttons at the
  /// foot, where the reader's own player is.
  Widget _over(BuildContext context, PageStyle style) => Stack(
        children: [
          // YouTube's player keeps its size, of which less is on the screen when
          // it is tucked; the tab is beside it, never over it.
          AnimatedPositioned(
            duration: Motion.of(context, Motion.standard),
            curve: Curves.easeOut,
            top: 0,
            right: _tucked ? _tuckedWidth - _playerSize : 0,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _tab(style),
                SizedBox.square(
                  dimension: _playerSize,
                  child: AndroidView(
                    viewType: 'anagnost/youtube',
                    creationParams: {
                      'videoId': widget.videoId,
                      'start': _clock.begins(_clock.forUnit(widget.initialUnit)).floor(),
                    },
                    creationParamsCodec: const StandardMessageCodec(),
                    onPlatformViewCreated: _connected,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: _footOf(style) - 8,
            child: Center(child: BackToReadingPill(detached: _detached, onTap: _backToReading)),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 0,
            height: style.look.tight ? tightFoot : 80,
            child: ListenableBuilder(listenable: _shown, builder: (context, _) => _buttons(context, style)),
          ),
        ],
      );

  Widget _tab(PageStyle style) => Tooltip(
        message: _tucked ? 'Show the full player' : 'Tuck the player',
        child: Material(
          // Not to be seen through: the player slid out, it is over the lines.
          color: Color.alphaBlend(style.ink.withValues(alpha: 0.12), style.paperTop),
          borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(() => _leftTucked = _tucked = !_tucked),
            child: SizedBox(
              width: _tabWidth,
              height: 64,
              child: Icon(_tucked ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: style.ink),
            ),
          ),
        ),
      );

  Widget _buttons(BuildContext context, PageStyle style) {
    // In one line on tight pages, as the reader's player is.
    final tight = style.look.tight;
    final small = style.look.status.copyWith(fontSize: 13, letterSpacing: 0, height: tight ? 1.25 : null);
    Widget button(IconData icon, String what, VoidCallback onTap) =>
        IconButton(tooltip: what, onPressed: onTap, color: style.ink, icon: Icon(icon));
    return Row(
      children: [
        button(Icons.arrow_back_rounded, 'Back to the article', () => _leave(useVoice: false)),
        TextButton.icon(
          onPressed: () => _leave(useVoice: true),
          style: TextButton.styleFrom(foregroundColor: style.ink),
          icon: const Icon(Icons.record_voice_over_rounded),
          label: const Text('Anagnost’s voice'),
        ),
        const SizedBox(width: 6),
        // What the video is played with is by the right edge, under the thumb.
        Expanded(
          child: Text(
            _notice ?? '${clockTime(_time.floor())} / ${clockTime(_duration.floor())}',
            maxLines: tight ? 3 : 4,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: small,
          ),
        ),
        PopupMenuButton<double>(
          tooltip: 'Video speed',
          onSelected: (rate) {
            _chosenRate = rate;
            unawaited(_send('rate', rate));
          },
          itemBuilder: (_) => [
            for (final rate in _rates) PopupMenuItem(value: rate, child: Text('${trimSpeed(rate)}×')),
          ],
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text('${trimSpeed(_rate)}×', style: small.copyWith(color: style.ink)),
          ),
        ),
        button(Icons.fast_rewind_rounded, 'Previous sentence', () => _step(-1)),
        PlayButton(
          voice: _playingNow,
          disc: tight ? 40 : 54,
          onTap: () => _playing ? unawaited(_pause()) : _play(),
        ),
        button(Icons.fast_forward_rounded, 'Next sentence', () => _step(1)),
      ],
    );
  }
}
