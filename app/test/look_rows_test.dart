// The Read settings' first lines: a tap chooses; held, a choice is only
// shown and what was comes back, but a size held stays where it is let go.
// And Greek in the default font is set to look the size English is.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/look_rows.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  setUp(ListeningPrefs.reset);

  Finder choice(String label) =>
      find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label, description: label);

  Future<List<String?>> open(WidgetTester tester, ListeningPrefs prefs, {double width = 360, String language = 'en'}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    final held = <String?>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, set) => LookRows(
            prefs: prefs,
            language: language,
            onChanged: () => set(() {}),
            onHeld: (h) => set(() => held.add(h)),
          ),
        ),
      ),
    ));
    return held;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a tap chooses', (tester) async {
    final prefs = ListeningPrefs.memory;
    final held = await open(tester, prefs);
    await tester.tap(choice('Line spacing: Relaxed'));
    await tester.tap(choice('Weight: Medium'));
    await tester.tap(choice('Larger text'));
    await tester.pumpAndSettle();
    expect(prefs.lineHeight, 1.8);
    expect(prefs.textWeight, 500);
    expect(prefs.textSize, 20);
    expect(held, isEmpty);
    expect(tester.takeException(), isNull, reason: 'it all fits a narrow screen');
    await close(tester);
  });

  testWidgets('a wide page offers its line width, and its margins only where they count', (tester) async {
    final prefs = ListeningPrefs.memory;
    await open(tester, prefs, width: 1400);
    // The lines end well short of any margin.
    expect(choice('Line width: Comfortable'), findsOneWidget);
    expect(choice('Margins: Normal'), findsNothing);

    final finger = await tester.startGesture(tester.getCenter(choice('Line width: Full')));
    await tester.pump(const Duration(milliseconds: 700));
    expect(prefs.lineWidth, LineWidth.full);
    expect(choice('Margins: Normal'), findsNothing, reason: 'nothing moves while a choice is held');
    await finger.up();
    await tester.pumpAndSettle();
    expect(prefs.lineWidth, LineWidth.comfortable);
    expect(choice('Margins: Normal'), findsNothing);

    await tester.tap(choice('Line width: Full'));
    await tester.pumpAndSettle();
    expect(choice('Margins: Normal'), findsOneWidget, reason: 'the text goes out to them');
    await tester.tap(choice('Margins: Extra wide'));
    await tester.pumpAndSettle();
    expect(prefs.margin, 72);

    // Two pages side by side are narrow ones.
    prefs
      ..lineWidth = LineWidth.comfortable
      ..margin = 22
      ..pageLayout = PageLayout.two;
    await open(tester, prefs, width: 1400);
    expect(choice('Line width: Comfortable'), findsNothing);
    expect(choice('Margins: Normal'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a choice held is shown, and what was comes back', (tester) async {
    final prefs = ListeningPrefs.memory;
    final held = await open(tester, prefs);
    final finger = await tester.startGesture(tester.getCenter(choice('Font: Sans')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(prefs.bookFont, BookFont.sans);
    expect(held, ['Font: Sans']);
    await finger.up();
    await tester.pump();
    expect(prefs.bookFont, BookFont.newsreader);
    expect(held.last, isNull);
    await close(tester);
  });

  testWidgets('closed with a choice still held, what was comes back', (tester) async {
    final prefs = ListeningPrefs.memory;
    await open(tester, prefs);
    final finger = await tester.startGesture(tester.getCenter(choice('Margins: Wide')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(prefs.margin, 34);
    await close(tester);
    expect(prefs.margin, 22);
    await finger.up();
  });

  testWidgets('the size goes on while held, stops at its end and stays', (tester) async {
    final prefs = ListeningPrefs.memory..textSize = 27;
    final held = await open(tester, prefs);
    final finger = await tester.startGesture(tester.getCenter(choice('Larger text')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(prefs.textSize, LookRows.maxSize);
    expect(held.last, 'Text size: 30');
    await finger.up();
    await tester.pump();
    expect(prefs.textSize, LookRows.maxSize);
    expect(held.last, isNull);
    await close(tester);
  });

  testWidgets('restored to the defaults, and undone, for one language only', (tester) async {
    final prefs = ListeningPrefs.memory
      ..textSize = 25
      ..justify = true
      ..greek.textSize = 23;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: LookScope(prefs: prefs, onChanged: () {})),
    ));
    expect(find.text('For all languages except Greek'), findsOneWidget);
    await tester.tap(find.text('Restore defaults'));
    await tester.pumpAndSettle();
    expect((prefs.textSize, prefs.justify, prefs.greek.textSize), (19, false, 23));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((prefs.textSize, prefs.justify), (25, true));
    await close(tester);
  });

  testWidgets('it says whose settings they are only where there are others', (tester) async {
    Future<void> scope(ListeningPrefs prefs, String language) => tester.pumpWidget(MaterialApp(
          home: Scaffold(body: LookScope(prefs: prefs, language: language, onChanged: () {})),
        ));
    await scope(ListeningPrefs.memory, 'en');
    expect(find.textContaining('For '), findsNothing, reason: 'one screen, and no Greek');
    await scope(ListeningPrefs(voiceByLanguage: {'el': 'a Greek voice'}), 'en');
    expect(find.text('For all languages except Greek'), findsOneWidget);
    final two = ListeningPrefs()
      ..useScreen(ScreenKind.large)
      ..useScreen(ScreenKind.small);
    await scope(two, 'en');
    expect(find.text('For this screen'), findsOneWidget);
    two.greek.textSize = 24;
    await scope(two, 'fr');
    expect(find.text('For this screen, except Greek'), findsOneWidget);
    await scope(two, 'el');
    expect(find.text('For Greek, on this screen'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Greek is not offered the same letters twice', (tester) async {
    await open(tester, ListeningPrefs.memory, language: 'el');
    // Literata stands in for Newsreader, which has no Greek.
    expect(choice('Font: Literata'), findsOneWidget);
    expect(choice('Font: Newsreader'), findsNothing);
    await close(tester);
    await open(tester, ListeningPrefs.memory);
    expect(choice('Font: Literata'), findsOneWidget);
    expect(choice('Font: Newsreader'), findsOneWidget);
    await close(tester);
  });

  test('Greek and the rest are set apart, on each screen', () {
    final prefs = ListeningPrefs(textSize: 22)..useScreen(ScreenKind.large);
    expect(prefs.greek.textSize, 19, reason: 'Greek starts as the app sets it');
    prefs.typeFor('el').textSize = 24;
    prefs.typeFor('en').margin = 34;
    expect((prefs.textSize, prefs.greek.margin), (22, 22));
    prefs.useScreen(ScreenKind.small);
    expect((prefs.greek.textSize, prefs.greek.lineHeight, prefs.greek.margin), (23, 1.45, 14));
    prefs.greek.textSize = 17;
    final again = ListeningPrefs.fromJson(Map<String, Object?>.from(jsonDecode(jsonEncode(prefs.toJson())) as Map));
    expect((again.textSize, again.greek.textSize), (21, 17));
    again.useScreen(ScreenKind.large);
    expect((again.textSize, again.margin, again.greek.textSize), (22, 34, 24));
    again.useScreen(ScreenKind.small);
    expect(again.greek.textSize, 17);
    expect((again.defaultType.textSize, again.defaultType.lineHeight, again.defaultType.margin), (18, 1.45, 14));
  });

  testWidgets('two lines stand side by side where there is room', (tester) async {
    await open(tester, ListeningPrefs.memory, width: 720);
    expect(tester.getCenter(find.text('Text size')).dy, tester.getCenter(find.text('Line spacing')).dy);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('Greek standing in for the default font is smaller, its lines as far apart', (tester) async {
    late TextStyle en, el, chosen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        en = Skin.page(context, size: 20, height: 1.6);
        el = Skin.page(context, size: 20, height: 1.6, language: 'el');
        chosen = Skin.page(context, size: 20, height: 1.6, language: 'el', font: BookFont.literata);
        return const SizedBox();
      }),
    ));
    expect(el.fontFamily, 'Literata');
    expect(el.fontSize, lessThan(en.fontSize!));
    expect(el.fontSize! * el.height!, closeTo(en.fontSize! * en.height!, 0.001));
    expect(chosen.fontSize, 20);
  });
}
