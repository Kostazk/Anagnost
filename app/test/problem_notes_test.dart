// Notes on the app: written in a window over any page (the phone shaken, or
// from Settings), kept with the page's name and a picture of it until copied
// out or deleted; never anything of a secret shelf; and the sensor is asked
// only when that is turned on.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/problem_notes.dart';
import 'package:tomevoice_spike/problem_notes_screen.dart';
import 'package:tomevoice_spike/tap_log.dart';

class MillScreen extends StatelessWidget {
  const MillScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(onPressed: () => writeProblemNote(context), child: const Text('Shaken')),
        ),
      );
}

Widget _app(Widget home) => MaterialApp(
      navigatorObservers: [TapLogScreens()],
      builder: (context, child) => RepaintBoundary(key: ProblemNotes.frame, child: child!),
      home: home,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final notes = ProblemNotes.instance;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('anagnost_notes');
    ListeningPrefs.reset();
    notes.reset();
    await notes.attach(tmp);
  });

  tearDown(() {
    LibraryStore.secretOpen.value = false;
    notes.reset();
    tmp.deleteSync(recursive: true);
  });

  /// Shaken, and the window there: the picture is taken outside the test's
  /// own clock.
  Future<void> shaken(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Shaken'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('What did you notice?'), findsOneWidget);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('a note keeps its words, its page, what was read, and a picture, also after a restart', (tester) async {
    await tester.pumpWidget(_app(const MillScreen()));
    final reader = Object();
    notes.reading(reader, () => 'The mill, at "It burned in the spring"');
    await shaken(tester);
    await tester.enterText(find.byType(TextField), ' The bar covers the last line. ');
    await tester.pump();
    await save(tester);
    notes.closed(reader);
    expect(notes.nowReading, isEmpty);
    final n = notes.notes.single;
    expect(n.words, 'The bar covers the last line.');
    expect(n.where, 'Mill, The mill, at "It burned in the spring"');
    expect(notes.fileOf(n)!.existsSync(), isTrue);
    expect(notes.fileOf(n)!.lengthSync(), greaterThan(100));
    await tester.runAsync(() => notes.attach(tmp));
    expect(notes.notes.single.words, 'The bar covers the last line.');
    expect(ProblemNotes.asText(notes.notes), startsWith('The bar covers the last line.\n('));
    await tester.runAsync(notes.clear);
    expect(notes.notes, isEmpty);
    expect(Directory('${tmp.path}/app-notes').listSync().whereType<File>().where((f) => f.path.endsWith('.png')), isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('closed without saving, the words are there the next time', (tester) async {
    await tester.pumpWidget(_app(const MillScreen()));
    await shaken(tester);
    await tester.enterText(find.byType(TextField), 'Half a thou');
    Navigator.of(tester.element(find.byType(TextField))).pop();
    await tester.pumpAndSettle();
    expect(notes.notes, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    await shaken(tester);
    expect(find.text('Half a thou'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('with the secret shelves open, neither what is read nor a picture goes in', (tester) async {
    LibraryStore.secretOpen.value = true;
    await tester.pumpWidget(_app(const MillScreen()));
    notes.reading(tester, () => 'A secret book');
    await shaken(tester);
    await tester.enterText(find.byType(TextField), 'Too slow');
    await tester.pump();
    await save(tester);
    expect(notes.notes.single.where, 'Mill');
    expect(notes.notes.single.picture, isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the phone feels for a shake only once that is turned on', (tester) async {
    final asked = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('anagnost/shake'), (call) async {
      asked.add(call.arguments);
      return true;
    });
    await tester.runAsync(() => ListeningPrefs.load(tmp.path));
    await tester.pumpWidget(_app(const ProblemNotesScreen()));
    expect(asked, isEmpty);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(asked, [true]);
    expect(ListeningPrefs.loaded!.shakeToNote, isTrue);
    expect(ListeningPrefs.fromJson(ListeningPrefs.loaded!.toJson()).shakeToNote, isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(asked, [true, false]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  test('a page goes by plain words', () {
    expect(pageWords('ReadingListsScreen'), 'Reading lists');
    expect(pageWords('ReaderScreen'), 'Reader');
    expect(pageWords('a menu'), 'a menu');
  });
}
