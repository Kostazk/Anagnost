import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/page_light.dart';
import 'package:tomevoice_spike/page_style.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_chrome.dart' show BackToReadingPill;
import 'package:tomevoice_spike/scheduler.dart' show WordMark;
import 'package:tomevoice_spike/transcript.dart';
import 'package:tomevoice_spike/youtube_voice.dart';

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
  static final _long = List.filled(120, 'The sea is wide and it is cold.').join(' ');
  final layout = ReadingLayout.build(ingestString(
    '<html lang="en"><body><h1>A walk by the water</h1><p>By Ada Field</p>'
    '${_said.replaceAll(RegExp(' data-at="[^"]*"'), '')}<p>$_long</p></body></html>',
    filename: 'talk.html',
  ));

  int unit(String said) => layout.units.indexWhere((u) => u.text == said);

  Future<void> open({ListeningPrefs? prefs}) async {
    YoutubeVoicePage.forget();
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
    final light = ValueNotifier(PageLight.phone);
    addTearDown(light.dispose);
    final ranges = [
      for (final range in SaidTimes.of('$_said<p data-at="0:60">$_long</p>')!
          .ranges([for (final u in layout.units) u.text]))
        if (layout.items[layout.unitItem[range.unit]].block?.role != BlockRole.heading) range,
    ];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context).push<VideoVoiceResult>(MaterialPageRoute(
            builder: (_) => YoutubeVoicePage(
              videoId: 'abcdefghijk',
              layout: layout,
              ranges: ranges,
              initialUnit: 0,
              prefs: prefs ?? ListeningPrefs(pages: true, pageLayout: PageLayout.one, pageTurn: 'none', textSize: 11),
              language: 'en',
              light: light,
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

  PagedBook get book => tester.widget<PagedBook>(find.byType(PagedBook));

  /// The sentence that is lit, and which words of it are when not all are being said.
  (String, String) get lit {
    final said = layout.units[book.marked.value].text;
    final word = book.word.value;
    return (said, word == WordMark.none ? '' : said.substring(word.start, word.end));
  }

  /// The text on the page, and where each piece of it is.
  Iterable<(String, Rect)> get text => find
      .descendant(
          of: find.byType(PagedBook),
          matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').isNotEmpty))
      .evaluate()
      .map((e) => ((e.widget as Semantics).properties.label!, tester.getRect(find.byWidget(e.widget))));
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
    expect(clock.said(1.9), isNull);
    expect(clock.said(2)?.range.unit, 0);
    expect(clock.said(12)?.range.unit, 3);
    expect(clock.forUnit(1).seconds, 5);
    expect(clock.forUnit(3).seconds, 12);
  });

  test('sentences of one caption are said one after the other', () {
    final times = SaidTimes.of('<p data-at="0:2 2:5 6:9 8:30">Yes again. Not now. Not here. Then when? Soon enough.</p>')!;
    final clock = CaptionClock(times.ranges(['Yes again.', 'Not now.', 'Not here.', 'Then when?', 'Soon enough.']));
    expect(clock.said(5)?.range.unit, 1);
    expect(clock.said(6)?.range.unit, 1);
    expect(clock.said(7.5)?.range.unit, 2);
    // A silence after "Then when?" is no part of it.
    expect(clock.said(29), (range: clock.forUnit(3), at: 'Then when?'.length - 1));
    for (final range in clock.ranges) {
      expect(clock.said(clock.begins(range))?.range, range);
    }
    expect(clock.step(1, 1)?.unit, 2);
    expect(clock.step(3, -1)?.unit, 2);
    expect(clock.step(0, -1), isNull);
    expect(clock.step(4, 1), isNull);
  });

  testWidgets('lights the sentence being said, and the words of its caption', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    expect(player.lit, ('The river still flows.', ''));
    await player.says(6.6);
    expect(player.lit, ('It never stops.', 'never stops.'));
    await player.says(9);
    expect(player.lit, ('It never sleeps.', ''));
    await player.says(40.5);
    expect(player.lit, ('The town wakes early.', ''));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the page is set as the reader sets it', (tester) async {
    final player = _Player(tester);
    final prefs = ListeningPrefs(
        pages: true, pageLayout: PageLayout.one, pageTurn: 'none', textSize: 13, margin: 40, lineHeight: 1.9,
        justify: true, indent: true, pageTone: 'papyrus');
    await player.open(prefs: prefs);
    final style = PageStyle.of(tester.element(find.byType(YoutubeVoicePage)), prefs);
    expect(player.book.look.key, style.look.key);
    expect(player.book.paper, style.paper);
    expect(player.book.look.margin, 40);
  });

  testWidgets('tight pages keep the buttons in the one line under the text', (tester) async {
    final player = _Player(tester);
    await player.open(prefs: ListeningPrefs(pageLayout: PageLayout.two, tightPages: true, textSize: 14));
    await player.says(2.4);
    expect(player.book.look.tight, isTrue);
    expect(player.book.bottomInset, tightFoot);
    final play = tester.getRect(find.byTooltip('Pause'));
    expect(play.bottom, lessThanOrEqualTo(900));
    for (final (said, at) in player.text) {
      expect(at.bottom, lessThanOrEqualTo(900 - tightFoot), reason: said);
    }
    expect(play.top, greaterThanOrEqualTo(900 - tightFoot));
    // The right hand column goes round the video, tucked away.
    final right = player.text.where((t) => t.$2.left > 400).toList();
    expect(right.first.$2.right, lessThanOrEqualTo(800 - 142));
    expect(right.last.$2.right, 794);
    // Its time is where the pages' numbers would be.
    expect(find.text('2 / 2'), findsNothing);
    expect(find.text('0:02 / 1:00'), findsOneWidget);
    // Told that the video waits, it all still fits.
    await player.says(2.4, still: 30);
    expect(find.textContaining('The video is waiting'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap and the buttons go to a sentence', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    final town = player.text.firstWhere((t) => t.$1 == 'The town wakes early.').$2;
    await tester.tapAt(town.topLeft + const Offset(5, 5));
    await tester.pump();
    expect(player.asked, contains(('seek', 40)));
    // It may come down a little before where it was sent.
    for (final time in [39.8, 40.0, 40.3]) {
      await player.says(time);
      expect(player.lit.$1, 'The town wakes early.');
    }
    player.asked.clear();
    await tester.tap(find.byTooltip('Previous sentence'));
    await tester.pump();
    // The last of the three sentences its caption has.
    expect(player.asked.single.$1, 'seek');
    expect(player.asked.single.$2, closeTo(10.1, 0.1));
    expect(player.lit.$1, startsWith('And the boats go'));
  });

  testWidgets('the player tucks itself away once the video plays, until it is moved by hand', (tester) async {
    final player = _Player(tester);
    await player.open();
    Finder whole() => find.byTooltip('Tuck the player');
    // An advert: the video's own time stands still.
    for (var i = 0; i < 12; i++) {
      await player.says(2, state: i.isEven ? 1 : 3);
    }
    // A jump is not playing.
    await player.says(9);
    expect(whole(), findsOneWidget);
    for (var i = 1; i <= 5; i++) {
      await player.says(9 + i * 0.5);
    }
    await tester.pumpAndSettle();
    expect(whole(), findsNothing);
    await tester.tap(find.byTooltip('Show the full player'));
    for (var i = 1; i <= 10; i++) {
      await player.says(12 + i * 0.5);
    }
    await tester.pumpAndSettle();
    expect(whole(), findsOneWidget, reason: 'slid out by hand, it stays');
  });

  testWidgets('text keeps clear of the tucked player, and stays as it is when that slides out', (tester) async {
    final player = _Player(tester);
    await player.open();
    final whole = player.text.toList();
    await tester.tap(find.byTooltip('Tuck the player'));
    await tester.pumpAndSettle();
    final left = tester.getTopLeft(find.byTooltip('Show the full player')).dx;
    final beside = player.text.where((t) => t.$2.top < 200).toList();
    expect(beside.length, greaterThan(2));
    for (final (text, at) in beside) {
      expect(at.right, lessThanOrEqualTo(left), reason: text);
    }
    expect(player.text.toList(), whole);
    await tester.tap(find.byTooltip('Show the full player'));
    await tester.pumpAndSettle();
    expect(player.text.toList(), whole);
  });

  testWidgets('what plays the video is by the right edge', (tester) async {
    final player = _Player(tester);
    await player.open();
    double at(String what) => tester.getCenter(find.byTooltip(what)).dx;
    expect([at('Previous sentence'), at('Pause'), at('Next sentence')], everyElement(greaterThan(800 * 0.75)));
    expect(at('Next sentence'), greaterThan(800 - 50));
    expect(at('Back to the article'), lessThan(60));
  });

  testWidgets('a page turned by hand is a look around', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    bool away() => tester.widget<BackToReadingPill>(find.byType(BackToReadingPill)).detached.value;
    final said = player.text.first.$1;
    player.asked.clear();
    await tester.fling(find.byType(PagedBook), const Offset(-300, 0), 1200);
    await tester.pumpAndSettle();
    expect(away(), isTrue);
    expect(player.asked, isEmpty);
    await player.says(9);
    await tester.pumpAndSettle();
    expect(player.text.first.$1, isNot(said));
    await tester.tap(find.text('Back to reading'));
    await tester.pumpAndSettle();
    expect(away(), isFalse);
    expect(player.text.first.$1, said);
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
    expect(player.result, (unit: player.unit('It never stops.'), useVoice: true, failed: true));
  });

  testWidgets('closed while paused, nothing is read', (tester) async {
    final player = _Player(tester);
    await player.open();
    await player.says(2.4);
    await player.says(6.5);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(player.asked, contains(('pause', null)));
    await tester.tap(find.byTooltip('Back to the article'));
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
