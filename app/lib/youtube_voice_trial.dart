import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart' show Motion;
import 'transcript.dart' show CaptionClock, VideoRange;
import 'video.dart' show clockTime;

typedef VideoVoiceResult = ({int unit, bool useVoice});

/// A deliberately separate reading mode for a captioned video. The normal
/// reader owns the place, and takes its voice back if the embed fails.
class YoutubeVoiceTrial extends StatefulWidget {
  const YoutubeVoiceTrial({
    super.key,
    required this.videoId,
    required this.sentences,
    required this.ranges,
    required this.initialUnit,
    required this.style,
    required this.onPlace,
  });

  final String videoId;
  final List<String> sentences;
  final List<VideoRange> ranges;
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
  Size? _pageSize;
  TextStyle? _pageStyle;
  TextScaler? _pageScale;
  int _shownPage = 0;

  TextStyle get _style => widget.style.copyWith(
    color: const Color(0xffeeeae3),
    backgroundColor: null,
  );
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
    if (data['error'] != null) {
      _fallback();
      return;
    }
    final ready = data['ready'] == true;
    if (!ready) return;
    _timeout?.cancel();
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
    setState(() {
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
      if ((state == 2 && !starting) || state == 0) {
        if (_started) _shown = false;
        _wantPlay = false;
      }
      if (data['blocked'] == true && !_started) {
        _wantPlay = false;
        _notice = 'Tap Play in the video to begin.';
      }
      if (cue != null) _place(cue);
    });
  }

  void _place(VideoRange cue) {
    _litAt = cue.seconds;
    if (_unit != cue.unit) {
      _unit = cue.unit;
      widget.onPlace(_unit);
    }
    _shownPage = _pageOf(cue);
  }

  int _pageOf(VideoRange cue) {
    final page = _pages.indexWhere(
      (page) => page.lines.any(
        (line) => line.any(
          (word) =>
              word.unit == cue.unit &&
              word.end > cue.start &&
              word.start < cue.end,
        ),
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
    final target = (_unit + delta).clamp(0, widget.sentences.length - 1);
    final cue = _clock.forUnit(target);
    _seek(cue, play: _playing);
  }

  void _fallback() => unawaited(_leave(useVoice: _foreground && _playing));

  void _useVoice() => unawaited(_leave(useVoice: true));

  Future<void> _leave({required bool useVoice}) async {
    if (_closing || !mounted) return;
    _closing = true;
    _timeout?.cancel();
    await _send('pause');
    if (!mounted) return;
    widget.onPlace(_unit);
    Navigator.of(context)
        .pop<VideoVoiceResult>((unit: _unit, useVoice: useVoice));
  }

  void _layOut(Size size, TextScaler scale) {
    if (_pageSize == size && _pageStyle == _style && _pageScale == scale) {
      return;
    }
    _pageSize = size;
    _pageStyle = _style;
    _pageScale = scale;
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textScaler: scale,
    );
    double widthOf(String text) {
      painter.text = TextSpan(text: text, style: _style);
      painter.layout();
      return painter.width;
    }

    painter.text = TextSpan(text: 'Ag', style: _style);
    painter.layout();
    final height = painter.height + 2;
    final space = widthOf(' ');
    final maxLines = math.max(1, (size.height / height).floor());
    final pages = <_CaptionPage>[];
    var lines = <List<_CaptionWord>>[];
    var line = <_CaptionWord>[];
    var used = 0.0;
    double limit() => math.max(
      1.0,
      size.width -
          (lines.length * height < _playerSize
              ? _tuckedWidth + _tabWidth
              : _margin),
    );
    void finishLine() {
      if (line.isEmpty) return;
      lines.add(line);
      line = [];
      used = 0;
      if (lines.length == maxLines) {
        pages.add(_CaptionPage(lines, height));
        lines = [];
      }
    }

    for (final (unit, text) in widget.sentences.indexed) {
      for (final match in RegExp(r'\S+').allMatches(text)) {
        final word = match[0]!;
        final width = widthOf(word);
        if (line.isNotEmpty && used + space + width > limit()) finishLine();
        line.add(_CaptionWord(unit, match.start, match.end, word));
        used += (line.length == 1 ? 0 : space) + width;
      }
    }
    finishLine();
    if (lines.isNotEmpty) pages.add(_CaptionPage(lines, height));
    painter.dispose();
    _pages = pages;
    _shownPage = _pageOf(_clock.forUnit(_unit))
        .clamp(0, math.max(0, pages.length - 1));
  }

  Widget _line(List<_CaptionWord> words, double height, TextScaler scale) {
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (final (i, word) in words.indexed) ...[
            if (i > 0) Text(' ', style: _style, textScaler: scale),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _seek(_clock.forUnit(word.unit)),
              child: Text(
                word.text,
                textScaler: scale,
                style: _style.copyWith(
                  backgroundColor:
                      _clock.lights(word.unit, word.start, word.end, _litAt)
                      ? const Color(0xff775c2f)
                      : null,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _turnPage(int delta) {
    final next = (_shownPage + delta).clamp(0, _pages.length - 1);
    if (next == _shownPage) return;
    final target = _pages[next].lines.first.first;
    _seek(_clock.forUnit(target.unit), play: _playing);
  }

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
        onSelected: (rate) => unawaited(_send('rate', rate)),
        itemBuilder: (_) => [
          for (final rate in _rates)
            PopupMenuItem(value: rate, child: Text('$rate×')),
        ],
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text('$_rate×', style: const TextStyle(color: Colors.white)),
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
    child: Scaffold(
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
                            onHorizontalDragEnd: (details) => _turnPage(
                              (details.primaryVelocity ?? 0) < 0 ? 1 : -1,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(left: _margin),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final line in page.lines)
                                    _line(line, page.lineHeight, scale),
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
                                    message: _tucked
                                        ? 'Show the full player'
                                        : 'Tuck the player',
                                    child: Material(
                                      color: const Color(0xff343437),
                                      child: InkWell(
                                        onTap: () =>
                                            setState(() => _tucked = !_tucked),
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
                                      'start': _clock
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
            IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: _controls(),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CaptionWord {
  const _CaptionWord(this.unit, this.start, this.end, this.text);
  final int unit, start, end;
  final String text;
}

class _CaptionPage {
  const _CaptionPage(this.lines, this.lineHeight);
  final List<List<_CaptionWord>> lines;
  final double lineHeight;
}
