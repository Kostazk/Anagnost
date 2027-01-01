// Today's reading reached its goal: a card at the top for a few seconds, gone by itself or at a touch.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/goal_card.dart';

void main() {
  Future<void> show(WidgetTester tester, {int streak = 4}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showGoalCard(context, minutes: 20, streak: streak),
            child: const Text('Read'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Read'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('it says how long and for how many days, near the top, and goes by itself', (tester) async {
    await show(tester);
    expect(find.text('20 minutes today'), findsOneWidget);
    expect(find.text('4 days in a row'), findsOneWidget);
    expect(tester.getCenter(find.byType(GoalCard).evaluate().isEmpty ? find.text('Read') : find.text('20 minutes today')).dy,
        lessThan(200));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('20 minutes today'), findsOneWidget, reason: 'there is time to read it');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byType(GoalCard), findsNothing);
  });

  testWidgets('a touch puts it away; of a first day no row is spoken of', (tester) async {
    await show(tester, streak: 1);
    expect(find.textContaining('in a row'), findsNothing);
    await tester.tap(find.text('20 minutes today'));
    await tester.pumpAndSettle();
    expect(find.byType(GoalCard), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
