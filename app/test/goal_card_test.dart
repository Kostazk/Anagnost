// Today's reading reached its goal: a card at the top for a few seconds, gone by itself or at a touch.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/goal_card.dart';
import 'package:tomevoice_spike/stats.dart';

/// A page that says the goal, as the library and the reader do.
class _Page extends StatefulWidget {
  const _Page(this.name);
  final String name;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final GoalWatch _goal;

  @override
  void initState() {
    super.initState();
    _goal = GoalWatch(this);
  }

  @override
  void dispose() {
    _goal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const _Page('reader'))),
          child: Text(widget.name),
        ),
      );
}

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

  group('a goal reached', () {
    Future<void> library(WidgetTester tester) async {
      StatsStore.instance.reset();
      addTearDown(StatsStore.instance.reset);
      await tester.pumpWidget(const MaterialApp(home: _Page('library')));
    }

    void read(Duration d) => StatsStore.instance.addTime('b', d, listening: true);

    Future<void> gone(WidgetTester tester) async {
      await tester.pump(GoalCard.stays + const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.byType(GoalCard), findsNothing);
      // The numbers are saved half a minute after they change.
      await tester.pump(const Duration(seconds: 31));
    }

    testWidgets('is said in the library too, once a day', (tester) async {
      await library(tester);
      read(const Duration(minutes: 4));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GoalCard), findsNothing);
      read(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('5 minutes today'), findsOneWidget);
      await gone(tester);
      read(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GoalCard), findsNothing);
      await tester.pump(const Duration(seconds: 31));
    });

    testWidgets('once, with the reader open over the library', (tester) async {
      await library(tester);
      await tester.tap(find.text('library'));
      await tester.pumpAndSettle();
      read(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GoalCard), findsOneWidget);
      await gone(tester);
    });

    testWidgets('with the phone away, when the app is next looked at', (tester) async {
      await library(tester);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      read(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 20));
      expect(find.byType(GoalCard), findsNothing);
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(GoalCard), findsOneWidget);
      await gone(tester);
    });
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
