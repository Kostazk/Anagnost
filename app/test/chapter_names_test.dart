// A chapter's own number, set apart from its name.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'package:tomevoice_spike/chapter_finder.dart';
import 'package:tomevoice_spike/chapter_names.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  const paper = ['Abstract', '1 What a gate is', '2 Keeping gates', '2.1 By day', '2.2 By night', '3 What about the wall?', 'References'];

  test('numbers that count the chapters are taken apart from the names', () {
    final names = chapterNames(paper)!;
    expect([for (final n in names) n.number], [null, '1', '2', '2.1', '2.2', '3', null]);
    expect(names[5].name, 'What about the wall?');
    expect([for (final n in names) chapterLineOf(n)].sublist(3, 6), ['2.1. By day', '2.2. By night', '3. What about the wall?']);
    expect(chapterNames(['1. Gates', '2) Walls', '3 – Doors', '5: Roofs'])!.map((n) => '${n.number} ${n.name}'),
        ['1 Gates', '2 Walls', '3 Doors', '5 Roofs']);
  });

  test('a number that is a part of the name stays in it', () {
    for (final titles in [
      ['10 Downing Street', '20 Gates'],
      ['The gate', '1 wall', 'The garden'],
      ['1984', '1985'],
      ['2 Gates', '1 Wall'],
      ['1 Gate', '100 Walls'],
      ['Chapter 1: The gate', 'Chapter 2: The wall'],
      const <String>[],
    ]) {
      expect(chapterNames(titles), isNull, reason: '$titles');
    }
  });

  testWidgets('in Contents the number has the column to itself, and is found by it', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: Skin.theme(Brightness.light),
      home: const Scaffold(body: ChapterFinder(titles: paper, current: 5, parts: true, numberWidth: 40)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('What about the wall?'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('3 What about the wall?'), findsNothing);
    // The row's own count is not shown beside one without a number, nor anywhere.
    expect(find.text('7'), findsNothing);
    expect(find.text('6'), findsNothing);
    await tester.enterText(find.byType(TextField), '2.1');
    await tester.pumpAndSettle();
    expect(find.text('By day'), findsOneWidget);
    expect(find.text('By night'), findsNothing);
  });

  test('beside the count the name stands without the number the count says', () {
    final book = ingestString(
      [for (final t in paper) '# $t\n\n${List.filled(40, 'Some words about it, enough to read.').join(' ')}'].join('\n\n'),
      filename: 'n.md',
    );
    final layout = ReadingLayout.build(book);
    expect(layout.chapters.length, greaterThan(1), reason: 'made into chapters');
    final c = [for (var i = 0; i < layout.chapters.length; i++) layout.chapterTitle(i)].indexOf('1 What a gate is');
    expect(layout.chapterLine(c), '1. What a gate is');
    expect(layout.chapterLineBeside(c, '1'), 'What a gate is');
    expect(layout.chapterLineBeside(c, '2'), '1. What a gate is');
  });
}
