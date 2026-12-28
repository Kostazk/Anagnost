import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/transcript.dart';
import 'package:tomevoice_spike/youtube_voice_trial.dart';

/// The page over a player that does as it is told here.
class _Player {
  _Player(this.tester);

  final WidgetTester tester;
  final asked = <(String, Object?)>[];
  VideoVoiceResult? result;
  int? _view;

  static const _said =
      '<h2 data-at="0:2">The river</h2>'
      '<p data-at="0:2 5:6 14:20">The river still flows. It never stops. It never sleeps. '
      'And the boats go down to the sea before the night.</p>'
      '<h2 data-at="0:40">The town</h2>'
      '<p data-at="0:40">The town wakes early.</p>';
  static const _sentences = [
    'A walk by the water',
    'By Ada Field',
    'The river',
    'The river still flows.',
    'It never stops.',
    'It never sleeps.',
    'And the boats go down to the sea before the night.',
    'The town',
    'The town wakes early.',
  ];

  Future<void> open({int unit = 3}) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      final data = call.arguments;
      if (call.method == 'create') {
        _view = (data as Map)['id'] as int;
        messenger.setMockMethodCallHandler(MethodChannel('anagnost/youtube/$_view'), (call) async {
          asked.add((call.method, call.arguments));
          return null;
        });
        return 0;
      }
      if (call.method == 'resize') return {'width': (data as Map)['width'], 'height': data['height']};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform_views, null));
    const headings = {0, 2, 7};
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context).push<VideoVoiceResult>(MaterialPageRoute(
            builder: (_) => YoutubeVoiceTrial(
              videoId: 'abcdefghijk',
              sentences: _sentences,
              ranges: SaidTimes.of(_said)!.ranges(_sentences).where((r) => !headings.contains(r.unit)).toList(),
              paragraphs: const {0, 1, 2, 3, 7, 8},
              headings: headings,
              initialUnit: unit,
              style: const TextStyle(fontSize: 20),
              onPlace: (_) {},
            ),
          )),
          child: const Text('Open'),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    asked.clear();
  }

  /// What the player says of itself.
  Future<void> says(double time, {int state = 1, int still = 0, bool lost = false}) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'anagnost/youtube/$_view',
      const StandardMethodCodec().encodeMethodCall(MethodCall(
        'snapshot',
        jsonEncode({
          'ready': true, 'error': null, 'blocked': false, 'still': still, 'lost': lost, //
          'state': state, 'time': time, 'duration': 60, 'rate': 1, 'rates': [0.5, 1, 1.5],
        }),
      )),
      (_) {},
    );
    await tester.pump();
  }

  /// The words that are lit.
  String get lit {
    final out = <String>[];
    for (final line in tester.widgetList<RichText>(find.byType(RichText))) {
      line.text.visitChildren((span) {
        if (span is TextSpan && span.text != null && span.style?.backgroundColor != null) out.add(span.text!.trim());
        return true;
      });
    }
    return out.join(' ');
  }
}

void main() {
  test('caption times survive sentence and caption boundaries', () {
    final times = SaidTimes.of(
      '<p data-at="0:2 2:5 5:8">The river still flows. The river never stops.</p>'
      '<p data-at="0:12">The river still flows.</p>',
    )!;
    final ranges = times.ranges([
      'The river still flows.',
      'The river never stops.',
      'A heading written by the app.',
      'The river still flows.',
    ]);
    expect(ranges.map((r) => (r.unit, r.seconds)), [
      (0, 2),
      (0, 5),
      (1, 5),
      (1, 8),
      (3, 12),
    ]);
    final clock = CaptionClock(ranges);
    expect(clock.at(1.9), isNull);
    expect(clock.at(2.0)?.unit, 0);
    expect(clock.at(5.2)?.unit, 0);
    expect(clock.at(5.2, preferUnit: 1)?.unit, 1);
    expect(clock.at(8.0)?.unit, 1);
    expect(clock.at(12.0)?.unit, 3);
    expect(clock.forUnit(1).seconds, 5);
    expect(clock.forUnit(3).seconds, 12);
    expect(clock.lights(0, 0, 3, 2), isTrue);
    expect(clock.lights(0, 10, 15, 2), isFalse);
    expect(clock.lights(1, 0, 3, 5), isTrue);
  });

  test('two sentences of one caption are one step', () {
    final times = SaidTimes.of('<p data-at="0:2 2:5 6:9 8:9">Yes again. Not now. Not here. Then when? Soon enough.</p>')!;
    final clock = CaptionClock(times.ranges(['Yes again.', 'Not now.', 'Not here.', 'Then when?', 'Soon enough.']));
    expect(clock.step(0, 1)?.unit, 1);
    // "Not now. Not here." is one caption.
    expect(clock.step(1, 1)?.unit, 3);
    expect(clock.step(2, 1)?.unit, 3);
    expect(clock.step(3, -1)?.unit, 1);
    expect(clock.step(0, -1), isNull);
    expect(clock.step(4, 1), isNull);
    expect(clock.after(5), 9);
    expect(clock.after(9), isNull);
    expect(clock.covering(1, 0)?.seconds, 5);
  });

  testWidgets('shows what is said in its paragraphs, and lights it', (tester) async {
    final player = _Player(tester);
    await player.open();
    // The article's own title and writer are not said.
    expect(find.textContaining('A walk by the water', findRichText: true), findsNothing);
    expect(find.textContaining('By Ada Field', findRichText: true), findsNothing);
    // The name of a part is a line of its own, and never lit.
    expect(find.text('The river', findRichText: true), findsOneWidget);
    await player.says(2.4);
    expect(player.lit, 'The river still flows. It');
    await player.says(6.1);
    expect(player.lit, 'never stops. It never sleeps. And the boats go');
    await player.says(40.5);
    expect(player.lit, 'The town wakes early.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap and the buttons go to a sentence', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    await tester.tap(find.text('The town wakes early.', findRichText: true));
    await tester.pump();
    expect(player.asked, contains(('seek', 40)));
    await player.says(40);
    player.asked.clear();
    await tester.tap(find.byTooltip('Previous sentence'));
    await tester.pump();
    expect(player.asked, [('seek', 6)]);
    expect(player.lit, contains('never stops.'));
  });

  testWidgets('text keeps clear of the player, tucked or not', (tester) async {
    final player = _Player(tester);
    await player.open();
    double widest() => tester
        .widgetList<RichText>(find.byType(RichText))
        .where((t) => t.text.toPlainText().startsWith('The river still'))
        .map((t) => tester.getTopRight(find.byWidget(t)).dx)
        .first;
    final tab = find.byTooltip('Tuck the player');
    expect(widest(), lessThanOrEqualTo(tester.getTopLeft(tab).dx + 1));
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(widest(), lessThanOrEqualTo(tester.getTopLeft(find.byTooltip('Show the full player')).dx + 1));
  });

  testWidgets('an ad is waited for, a lost connection is not', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    await player.says(6.5);
    await player.says(6.5, state: 3, still: 25);
    expect(find.textContaining('showing an ad'), findsOneWidget);
    expect(player.result, isNull);
    await player.says(7);
    expect(find.textContaining('showing an ad'), findsNothing);
    await player.says(7, state: 3, still: 14, lost: true);
    await tester.pumpAndSettle();
    expect(player.result, (unit: 4, useVoice: true, failed: true));
  });

  testWidgets('closed while paused, nothing is read', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    await player.says(6.5);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(player.asked, contains(('pause', null)));
    await tester.tap(find.byTooltip('Back to reading'));
    await tester.pumpAndSettle();
    expect(player.result?.useVoice, isFalse);
  });

  test('punctuation is ignored and repeated sentences remain in order', () {
    final times = SaidTimes.of(
      '<p data-at="0:3 2:11">Yes again. Yes again.</p>',
    )!;
    final ranges = times.ranges(['“Yes, again!”', 'Yes again.']);
    expect(ranges.map((r) => r.seconds), [3, 11]);
    expect(ranges.last.unit, 1);
  });
}
