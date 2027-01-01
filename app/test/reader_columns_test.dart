// A PDF's Columns in the reader's Read settings, as on its page: offered for
// a PDF whose text is its own, said as its page says it, and the choice made
// in the same Columns sheet closes the settings and reads the book again.
// Not offered for a scan's text, nor where the reader cannot read it again.
// And whether its notes are read, on the Listen page beside it.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show PdfColumns;
import 'package:tomevoice_spike/listen_sheet.dart';
import 'package:tomevoice_spike/prefs.dart';

const _channel = MethodChannel('tomevoice/tts');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ListeningPrefs.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  ListenController controller({
    PdfColumns? columns,
    Future<void> Function(PdfColumns)? onColumns,
    bool? notes,
    Future<void> Function(bool)? onNotes,
  }) =>
      ListenController(
        prefs: ListeningPrefs.memory,
        language: 'en',
        bookId: 'gazette',
        bookTitle: 'The Harbour Gazette',
        isPdf: true,
        pdfColumns: columns,
        onColumns: onColumns,
        notesAloud: notes,
        onNotesAloud: onNotes,
        onChanged: ({required bool restart}) {},
      );

  /// The reader's settings opened on their Read tab, as the Aa button does.
  Future<void> openRead(WidgetTester tester, ListenController c) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showListenSheet(context, c, focus: ListenFocus.read),
              child: const Text('Open the settings'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open the settings'));
    await tester.pumpAndSettle();
  }

  testWidgets('a text PDF: Columns is under the Read settings, and the choice made reads it again', (tester) async {
    final asked = <PdfColumns>[];
    await openRead(tester, controller(columns: PdfColumns.auto, onColumns: (to) async => asked.add(to)));
    final row = find.text('Found by Anagnost');
    expect(row, findsOneWidget, reason: 'said as its page says it');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    // The book's page's own Columns sheet: it says first that the text is
    // read again.
    expect(find.textContaining('read again from its file'), findsOneWidget);
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Read it again'));
    await tester.pumpAndSettle();
    expect(asked, [PdfColumns.two]);
    expect(find.byKey(const Key('reader-settings')), findsNothing,
        reason: 'the settings close, so the book shows as it is read now');
  });

  testWidgets('Cancel in the Columns sheet reads nothing again and leaves the settings open', (tester) async {
    final asked = <PdfColumns>[];
    await openRead(tester, controller(columns: PdfColumns.one, onColumns: (to) async => asked.add(to)));
    final row = find.text('One column, read straight across');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    expect(find.byKey(const Key('reader-settings')), findsOneWidget);
  });

  testWidgets('whether the notes are read is on Listen, and choosing closes the settings', (tester) async {
    final asked = <bool>[];
    await openRead(tester, controller(notes: false, onNotes: (on) async => asked.add(on)));
    expect(find.text('Read the notes aloud'), findsNothing, reason: 'it is about the voice, not the page');
    await tester.tap(find.text('Listen'));
    await tester.pumpAndSettle();
    final row = find.text('Read the notes aloud');
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(asked, [true]);
    expect(find.byKey(const Key('reader-settings')), findsNothing);
  });

  testWidgets('not offered for a scan, nor where the book cannot be read again', (tester) async {
    // A scan's text is OCR's: the reader passes no columns for it.
    await openRead(tester, controller(onColumns: (_) async {}));
    expect(find.text('Show the real pages'), findsOneWidget);
    expect(find.text('Found by Anagnost'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // Columns known, but nothing to read it again with.
    await openRead(tester, controller(columns: PdfColumns.auto));
    expect(find.text('Found by Anagnost'), findsNothing);
  });
}
