import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart' show Motion, Skin;
import 'transcript.dart' show CaptionClock, VideoRange;
import 'video.dart' show clockTime;

/// Where the listener is as the page closes; whether Anagnost's voice goes on
/// from there; and whether that is because the video [failed].
typedef VideoVoiceResult = ({int unit, bool useVoice, bool failed});

/// A deliberately separate reading mode for a captioned video. The normal
/// reader owns the place, and takes its voice back if the embed fails.
class YoutubeVoiceTrial extends StatefulWidget {
  const YoutubeVoiceTrial({
    super.key,
    required this.videoId,
    required this.sentences,
    required this.ranges,
    required this.paragraphs,
    required this.headings,
    required this.initialUnit,
    required this.style,
    required this.onPlace,
  });

  final String videoId;
  final List<String> sentences;
  final List<VideoRange> ranges;

  /// The sentences that begin a paragraph, and those that are a heading.
  final Set<int> paragraphs, headings;
  final int initialUnit;
  final TextStyle style;
  final ValueChanged<int> onPlace;

  @override
  State<YoutubeVoiceTrial> createState() => _YoutubeVoiceTrialState();
}

class _YoutubeVoiceTrialState extends State<YoutubeVoiceTrial>
    with WidgetsBindingObserver {
  static const _playerSize = 200.0;
  static const _tuckedWidth = 110.0;
  static const _tabWidth = 32.0;
  static const _margin = 18.0;
  static const _column = Color(0xff111113);

  late final _clock = CaptionClock(widget.ranges);
  late int _unit = _clock.forUnit(widget.initialUnit).unit;
  late double _time = _clock.forUnit(widget.initialUnit).seconds.toDouble();
  int? _litAt;
  int _state = -1;
  double _duration = 0;
  double _rate = 1;

  /// The speed asked for last, for the next video too.
  static double _chosenRate = 1;
  List<double> _rates = const [1];
  bool _ready = false;
  bool _tucked = false;
  bool _shown = true;
  bool _foreground = true;
  bool _closing = false;
  bool _started = false;
  bool _wantPlay = true;
  DateTime? _playAsked;
  MethodChannel? _channel;
  Timer? _timeout;
  double? _seekTo;
  DateTime? _seekTime;
  String? _notice;

  List<_CaptionPage> _pages = const [];
  ({Size size, TextStyle style, TextScaler scale, double beside})? _laidOut;
  int _shownPage = 0;

  TextStyle get _style => widget.style.copyWith(
    color: const Color(0xffeeeae3),
    backgroundColor: null,
  );
  TextStyle get _headingStyle => _style.copyWith(
    fontSize: (_style.fontSize ?? 18) * 1.15,
    fontWeight: FontWeight.w600,
  );

  /// The first sentence shown. The article's own title and writer, over what
  /// is said, are no part of it; the name of its first part is.
  late final int _first = () {
    var first = widget.ranges.first.unit;
    while (first > 0 && widget.headings.contains(first - 1)) {
      first--;
    }
    return first;
  }();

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
    if (!_wantPlay || !_foreground) {
      unawaited(_send('pause'));
    }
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
    final ready = data['ready'] == true;
    if (!ready) return;
    _timeout?.cancel();
    if (!_ready && _chosenRate != 1) unawaited(_send('rate', _chosenRate));
    final state = (data['state'] as num?)?.toInt() ?? -1;
    final time = (data['time'] as num?)?.toDouble() ?? _time;
    final duration = (data['duration'] as num?)?.toDouble() ?? _duration;
    final rate = (data['rate'] as num?)?.toDouble() ?? 1;
    final rates =
        (data['rates'] as List?)
            ?.whereType<num>()
            .map((n) => n.toDouble())
            .toList() ??
        const <double>[];
    if ((state == 1 || state == 3) && (!_foreground || !_shown)) {
      unawaited(_send('pause'));
      return;
    }
    if (!_foreground) return;
    final starting =
        _playAsked != null &&
        DateTime.now().difference(_playAsked!) < const Duration(seconds: 3);
    var follow = state == 1 || state == 2 || state == 0;
    if (_seekTo case final target?) {
      if ((time - target).abs() <= 2 ||
          DateTime.now().difference(_seekTime!) > const Duration(seconds: 4)) {
        _seekTo = null;
      } else {
        follow = false;
      }
    }
    final cue = follow ? _clock.at(time, preferUnit: _unit) : null;
    // This comes four times a second: the page is made again only when
    // something on it is another than it was.
    final before = _look;
    void take() {
      _ready = true;
      _state = state;
      if (follow) _time = time;
      _duration = duration;
      _rate = rate;
      if (rates.isNotEmpty) _rates = rates;
      if (state == 1) {
        _started = true;
        _wantPlay = true;
        _playAsked = null;
        _shown = true;
        _notice = null;
      }
      // An ad stands still as well, and is not to be passed over.
      if (((data['still'] as num?) ?? 0) >= 20) {
        _notice =
            'The video is waiting, or showing an ad. '
            '“Anagnost’s voice” would go on from here.';
      }
      if ((state == 2 && !starting) || state == 0) {
        if (_started) _shown = false;
        _wantPlay = false;
      }
      if (data['blocked'] == true && !_started) {
        _wantPlay = false;
        _notice = 'Tap Play in the video to begin.';
      }
      if (cue != null) _place(cue, at: time);
    }

    take();
    if (_look != before) setState(() {});
  }

  /// All that the page shows of the player's state.
  Object get _look => (
    (_ready, _state, _time.floor(), _duration.floor(), _rate, _rates.length),
    (_wantPlay, _shown, _notice, _litAt, _unit, _shownPage),
  );

  void _place(VideoRange cue, {double? at}) {
    _litAt = cue.seconds;
    if (_unit != cue.unit) {
      _unit = cue.unit;
      widget.onPlace(_unit);
    }
    _shownPage = _pageAt(cue, at);
  }

  /// The page to show while [cue] is said. One that goes on over the page's
  /// end is followed there once the share of its words before it has been said,
  /// as near as its length in time tells.
  int _pageAt(VideoRange cue, double? at) {
    final first = _pageOf(cue);
    final next = _clock.after(cue.seconds);
    if (at == null || next == null || first + 1 >= _pages.length) return first;
    int lit(int page) =>
        _pages[page].words
            .where((w) => _clock.lights(w.unit, w.start, w.end, cue.seconds))
            .length;
    final over = lit(first + 1);
    if (over == 0) return first;
    final here = lit(first);
    final said = (at - cue.seconds) / (next - cue.seconds);
    return said < here / (here + over) ? first : first + 1;
  }

  int _pageOf(VideoRange cue) {
    final page = _pages.indexWhere(
      (page) => page.words.any(
        (word) =>
            word.unit == cue.unit &&
            word.end > cue.start &&
            word.start < cue.end,
      ),
    );
    return page < 0 ? _shownPage : page;
  }

  Future<void> _pause() async {
    if (!mounted || _closing) return;
    setState(() {
      _shown = false;
      _wantPlay = false;
      _playAsked = null;
      _state = 2;
    });
    await _send('pause');
  }

  void _play() {
    setState(() {
      _shown = true;
      _wantPlay = true;
      _state = 3;
      _playAsked = DateTime.now();
      _notice = null;
    });
    // Let the platform view be visible before the player starts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _foreground && !_closing) unawaited(_send('play'));
    });
  }

  void _seek(VideoRange cue, {bool play = true}) {
    setState(() {
      _seekTo = _time = cue.seconds.toDouble();
      _seekTime = DateTime.now();
      _place(cue);
    });
    unawaited(_send('seek', cue.seconds));
    if (play && !_playing) _play();
  }

  void _step(int delta) {
    final cue = _clock.step(_unit, delta);
    if (cue != null) _seek(cue, play: _playing);
  }

  void _fallback() =>
      unawaited(_leave(useVoice: _foreground && _playing, failed: true));

  void _useVoice() => unawaited(_leave(useVoice: true));

  Future<void> _leave({required bool useVoice, bool failed = false}) async {
    if (_closing || !mounted) return;
    _closing = true;
    _timeout?.cancel();
    await _send('pause');
    if (!mounted) return;
    widget.onPlace(_unit);
    Navigator.of(
      context,
    ).pop<VideoVoiceResult>((unit: _unit, useVoice: useVoice, failed: failed));
  }

  void _layOut(Size size, TextScaler scale) {
    final beside = 12 + _tabWidth + (_tucked ? _tuckedWidth : _playerSize);
    final asked = (size: size, style: _style, scale: scale, beside: beside);
    if (_laidOut == asked) return;
    _laidOut = asked;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scale,
    );
    final plain = _Ruler(painter, _style);
    final large = _Ruler(painter, _headingStyle);
    final pages = <_CaptionPage>[];
    var lines = <_CaptionLine>[];
    var line = <_CaptionWord>[];
    var top = 0.0;
    var gap = 0.0;
    var used = 0.0;
    void endPage() {
      if (lines.isEmpty) return;
      pages.add(_CaptionPage(lines));
      lines = [];
      top = gap = 0;
    }

    void endLine(_Ruler ruler) {
      if (line.isEmpty) return;
      if (top + gap + ruler.height > size.height) endPage();
      lines.add(_CaptionLine(line, ruler.style, gap, ruler.height));
      top += gap + ruler.height;
      line = [];
      used = gap = 0;
    }

    // A line is as long as the page is wide, but for the player beside it.
    double room(_Ruler ruler) {
      final over = lines.isNotEmpty && top + gap + ruler.height > size.height;
      final at = over ? 0.0 : top + gap;
      return math.max(1, size.width - (at < _playerSize ? beside : _margin));
    }

    var ruler = plain;
    for (var unit = _first; unit < widget.sentences.length; unit++) {
      if (widget.paragraphs.contains(unit)) {
        endLine(ruler);
        final heading = widget.headings.contains(unit);
        ruler = heading ? large : plain;
        if (lines.isNotEmpty) gap = plain.height * (heading ? 1 : .5);
        // Not left alone at the foot of a page.
        if (heading &&
            top + gap + large.height + 2 * plain.height > size.height) {
          endPage();
        }
      }
      for (final match in RegExp(r'\S+').allMatches(widget.sentences[unit])) {
        final width = ruler.widthOf(match[0]!);
        if (line.isNotEmpty && used + ruler.space + width > room(ruler)) {
          endLine(ruler);
        }
        if (line.isNotEmpty) used += ruler.space;
        line.add(_CaptionWord(unit, match.start, match.end, match[0]!, used));
        used += width;
      }
    }
    endLine(ruler);
    endPage();
    painter.dispose();
    _pages = pages;
    final here = _clock.at(_time, preferUnit: _unit) ?? _clock.forUnit(_unit);
    _shownPage = _pageAt(here, _time).clamp(0, math.max(0, pages.length - 1));
  }

  Widget _line(_CaptionLine line, TextScaler scale) {
    // The words in runs, lit or not; the space between two lit ones is lit.
    final spans = <TextSpan>[];
    var run = '';
    var lit = false;
    void end() {
      if (run.isEmpty) return;
      spans.add(
        TextSpan(
          text: run,
          style:
              lit ? const TextStyle(backgroundColor: Color(0xff775c2f)) : null,
        ),
      );
    }

    for (final word in line.words) {
      final now = _clock.lights(word.unit, word.start, word.end, _litAt);
      if (run.isNotEmpty && now == lit) {
        run += ' ${word.text}';
        continue;
      }
      if (run.isNotEmpty && !lit) run += ' ';
      final spaced = run.isNotEmpty && lit;
      end();
      lit = now;
      run = spaced ? ' ${word.text}' : word.text;
    }
    end();
    return Padding(
      padding: EdgeInsets.only(top: line.gap),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (tap) {
          final word = line.words.lastWhere(
            (word) => word.left <= tap.localPosition.dx,
            orElse: () => line.words.first,
          );
          _seek(_clock.forUnit(word.unit));
        },
        child: SizedBox(
          height: line.height,
          child: Text.rich(
            TextSpan(children: spans),
            style: line.style,
            textScaler: scale,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          ),
        ),
      ),
    );
  }

  void _turnPage(int delta) {
    final to = _shownPage + delta;
    if (to < 0 || to >= _pages.length) return;
    // The first words of the page whose time is known. Its first sentence may
    // have begun on the page before, and going there turned the page back.
    for (final word in _pages[to].words) {
      final cue = _clock.covering(word.unit, word.start);
      if (cue != null && _pageOf(cue) == to) {
        _seek(cue, play: _playing);
        return;
      }
    }
  }

  static String _times(double rate) =>
      '${rate == rate.roundToDouble() ? rate.toInt() : rate}×';

  Widget _controls() => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      if (_notice case final notice?)
        Expanded(
          child: Text(
            notice,
            maxLines: 2,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      Text(
        '${clockTime(_time.floor())} / ${clockTime(_duration.floor())}',
        style: const TextStyle(color: Colors.white70),
      ),
      const SizedBox(width: 8),
      PopupMenuButton<double>(
        tooltip: 'Video speed',
        onSelected: (rate) {
          _chosenRate = rate;
          unawaited(_send('rate', rate));
        },
        itemBuilder:
            (_) => [
              for (final rate in _rates)
                PopupMenuItem(value: rate, child: Text(_times(rate))),
            ],
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            _times(_rate),
            style: const TextStyle(color: Colors.white),
          ),
        ),
      ),
      IconButton(
        tooltip: 'Previous sentence',
        onPressed: () => _step(-1),
        icon: const Icon(Icons.skip_previous_rounded),
      ),
      IconButton(
        tooltip: 'Next sentence',
        onPressed: () => _step(1),
        icon: const Icon(Icons.skip_next_rounded),
      ),
      IconButton(
        tooltip: _playing ? 'Pause' : 'Play',
        onPressed: _playing ? () => unawaited(_pause()) : _play,
        icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope<VideoVoiceResult>(
    onPopInvokedWithResult: (popped, _) {
      if (popped) {
        _closing = true;
        _timeout?.cancel();
        widget.onPlace(_unit);
        unawaited(_send('pause'));
      }
    },
    // Dark whatever the app is: its buttons, menu and the phone's own bar too.
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: Skin.themeFor(Skin.paletteOf(context), Brightness.dark),
        child: _page(),
      ),
    ),
  );

  Widget _page() => Scaffold(
    backgroundColor: _column,
    body: SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Back to reading',
                onPressed: () => _leave(useVoice: false),
                icon: const Icon(Icons.arrow_back, color: Colors.white),
              ),
              const Expanded(
                child: Text(
                  'Video voice',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
              TextButton.icon(
                onPressed: _useVoice,
                icon: const Icon(Icons.record_voice_over_outlined),
                label: const Text('Anagnost’s voice'),
              ),
            ],
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxWidth < 600) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && !_closing) _leave(useVoice: false);
                  });
                  return const SizedBox.shrink();
                }
                final scale = MediaQuery.textScalerOf(context);
                _layOut(Size(box.maxWidth - _margin, box.maxHeight), scale);
                final page = _pages[_shownPage];
                return ClipRect(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          onHorizontalDragEnd:
                              (details) => _turnPage(
                                (details.primaryVelocity ?? 0) < 0 ? 1 : -1,
                              ),
                          child: Padding(
                            padding: const EdgeInsets.only(left: _margin),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final line in page.lines)
                                  _line(line, scale),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // The WebView always has a 200x200 viewport. Only its position
                      // changes, and the tab sits to its left outside the player.
                      AnimatedPositioned(
                        duration: Motion.of(context, Motion.standard),
                        curve: Curves.easeOut,
                        top: 0,
                        right: _tucked ? -(_playerSize - _tuckedWidth) : 0,
                        child: Visibility(
                          visible: _shown,
                          maintainState: true,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: _tabWidth,
                                height: 64,
                                child: Tooltip(
                                  message:
                                      _tucked
                                          ? 'Show the full player'
                                          : 'Tuck the player',
                                  child: Material(
                                    color: const Color(0xff343437),
                                    child: InkWell(
                                      onTap:
                                          () => setState(
                                            () => _tucked = !_tucked,
                                          ),
                                      child: Icon(
                                        _tucked
                                            ? Icons.chevron_left
                                            : Icons.chevron_right,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: _playerSize,
                                height: _playerSize,
                                child: AndroidView(
                                  viewType: 'anagnost/youtube',
                                  creationParams: {
                                    'videoId': widget.videoId,
                                    'start':
                                        _clock
                                            .forUnit(widget.initialUnit)
                                            .seconds,
                                  },
                                  creationParamsCodec:
                                      const StandardMessageCodec(),
                                  onPlatformViewCreated: _connected,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _controls(),
          ),
        ],
      ),
    ),
  );
}

/// How wide words are in one style. A long talk says the same few thousand of
/// them over and over, and measuring is the slow part.
class _Ruler {
  _Ruler(this._painter, this.style) {
    space = widthOf(' ');
    height = _painter.height + 2;
  }

  final TextPainter _painter;
  final TextStyle style;
  final _widths = <String, double>{};
  late final double space, height;

  double widthOf(String text) =>
      _widths[text] ??= () {
        _painter.text = TextSpan(text: text, style: style);
        _painter.layout();
        return _painter.width;
      }();
}

class _CaptionWord {
  const _CaptionWord(this.unit, this.start, this.end, this.text, this.left);
  final int unit, start, end;
  final String text;

  /// How far along its line it begins.
  final double left;
}

class _CaptionLine {
  const _CaptionLine(this.words, this.style, this.gap, this.height);
  final List<_CaptionWord> words;
  final TextStyle style;

  /// The space over it.
  final double gap;
  final double height;
}

class _CaptionPage {
  const _CaptionPage(this.lines);
  final List<_CaptionLine> lines;
  Iterable<_CaptionWord> get words => lines.expand((line) => line.words);
}
