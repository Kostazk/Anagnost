// An article begun opens at its title and its picture. Its place is a
// sentence, and those have none: opened at the first one, the page stood a
// screen down, and had to be scrolled back up to begin.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/reader_text.dart';
import 'package:tomevoice_spike/scheduler.dart';

const _channel = MethodChannel('tomevoice/tts');

Block _made(BlockRole role, String text, {String? image}) => Block(
      id: '$role$text$image',
      role: role,
      text: text,
      sentences: text.isEmpty ? const [] : [Sentence(startOffset: 0, endOffset: text.length, words: const [])],
      anchor: ingestString('Words.', filename: 'a.md').sections.first.blocks.first.anchor,
      image: image,
      imageWidth: image == null ? null : 900,
      imageHeight: image == null ? null : 3000,
    );

/// Two parts, each a tall picture and its caption over its words.
ReadingLayout _article() {
  final plain = ingestString('Words.', filename: 'a.md');
  Section part(int n, String title) => Section(id: 's$n', index: n, title: title, blocks: [
        _made(BlockRole.figure, '', image: 'mill$n.jpg'),
        _made(BlockRole.caption, 'A mill, drawn from the $title.'),
        for (var i = 0; i < 14; i++)
          _made(BlockRole.paragraph, 'Paragraph $i of the $title. It goes on for a line or two, as they do. Then it ends.'),
      ]);
  return ReadingLayout.build(
    Book(
      id: 'mill',
      metadata: plain.metadata,
      sections: [part(0, 'sails'), part(1, 'stones')],
      toc: const [],
      source: plain.source,
    ),
    displayOnly: true,
  );
}

void main() {
  late Directory tmp;
  late ReadingLayout layout;

  setUp(() {
    ListeningPrefs.reset();
    tmp = Directory.systemTemp.createTempSync('tv_top');
    layout = _article();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async => switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'listEngines' || 'listVoices' => const <Object?>[],
          'outputDir' => tmp.path,
          _ => null,
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    tmp.deleteSync(recursive: true);
  });

  void phone(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 850);
    addTearDown(tester.view.reset);
  }

  test('its title and picture come before the first sentence', () {
    expect(layout.items.first.isTitle, isTrue);
    expect(layout.items[1].isImage, isTrue);
    expect(layout.unitItem.first, greaterThan(1));
  });

  group('scrolled', () {
    Future<void> open(WidgetTester tester,
        {ReadingCursor at = ReadingCursor.zero, ReadingCursor? look, int? part, bool play = false, ReadingLayout? of}) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(
            layout: of ?? layout,
            initialCursor: at,
            lookAt: look,
            viewSection: part,
            goThere: look != null && !play,
            autoplay: play),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    /// Where the words that begin with [start] are, if they are on screen.
    Rect? at(WidgetTester tester, String start) {
      final found = find.byWidgetPredicate((w) => w is BlockText && (w.item.block?.text.startsWith(start) ?? false));
      if (found.evaluate().isEmpty) return null;
      final r = tester.getRect(found.first);
      return r.bottom > 0 && r.top < 850 ? r : null;
    }

    testWidgets('one not begun opens at its title', (tester) async {
      await open(tester);
      expect(tester.getRect(find.text('sails').last).top, inInclusiveRange(0, 200));
      expect(at(tester, 'Paragraph 5 of the sails'), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('one begun opens at its place', (tester) async {
      final unit = layout.units.indexWhere((u) => u.text.startsWith('Paragraph 5 of the sails'));
      await open(tester, at: cursorOf(layout.units[unit]));
      expect(at(tester, 'Paragraph 5 of the sails')!.top, inInclusiveRange(20, 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    // Played as it opened, the page did not yet know what it showed: it took
    // the first words for far away, and slid a screen past them.
    for (final again in [false, true]) {
      testWidgets('one ${again ? 'listened to again' : 'listened to'} from its first words opens there', (tester) async {
        final plain = ReadingLayout.build(ingestString(
          '# The mill\n\n${[for (var i = 0; i < 40; i++) 'Paragraph $i of the mill. It goes on for a line or two, as they do. Then it ends.'].join('\n\n')}',
          filename: 'mill.md',
        ));
        await open(
          tester,
          of: plain,
          play: true,
          at: again ? cursorOf(plain.units.last) : ReadingCursor.zero,
          look: again ? startOfText(plain) : null,
        );
        expect(at(tester, 'Paragraph 0 of the mill')?.top, inInclusiveRange(0, 300));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });
    }

    testWidgets('one begun and listened to opens at its place', (tester) async {
      final unit = layout.units.indexWhere((u) => u.text.startsWith('Paragraph 5 of the sails'));
      await open(tester, at: cursorOf(layout.units[unit]), play: true);
      expect(at(tester, 'Paragraph 5 of the sails')!.top, inInclusiveRange(20, 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a part picked opens at its own picture', (tester) async {
      await open(tester, look: cursorOf(layout.units[layout.chapterFirstUnit[1]]), part: layout.chapters[1]);
      expect(tester.getRect(find.text('stones').last).top, inInclusiveRange(0, 300));
      expect(at(tester, 'Paragraph 5 of the stones'), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  });

  testWidgets('in pages it opens at the first, and stays there at a new size', (tester) async {
    phone(tester);
    final controller = PagedController();
    PageLook look(double size) => PageLook(
          text: TextStyle(fontSize: size, height: 1.5, color: Colors.black),
          heading: TextStyle(fontSize: size * 1.2, color: Colors.black),
          chapterHeading: TextStyle(fontSize: size * 1.5, color: Colors.brown),
          title: TextStyle(fontSize: size * 1.5, color: Colors.brown),
          label: const TextStyle(fontSize: 11, color: Colors.brown),
          status: const TextStyle(fontSize: 10, color: Colors.grey),
          accent: Colors.brown,
          sentenceWash: Colors.yellow,
          wordWash: Colors.orange,
          textScaler: TextScaler.noScaling,
          justify: false,
          indent: false,
          margin: 24,
        );
    Future<void> pump(double size) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PagedBook(
            layout: layout,
            look: look(size),
            controller: controller,
            startUnit: 0,
            marked: ValueNotifier<int>(-1),
            word: ValueNotifier<WordMark>(WordMark.none),
            chapterName: (c) => 'One',
            onPage: (unit, {required byHand}) {},
            onTapMiddle: () {},
            onHold: (item, offset) {},
            pictureOf: (block, size) => SizedBox.fromSize(key: ValueKey(block.image!), size: size),
            turn: PageTurn.none,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.pump(lookQuiet);
      await tester.pumpAndSettle();
    }

    bool words() => find
        .byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').startsWith('Paragraph 0 of the sails'))
        .evaluate()
        .isNotEmpty;
    List<String?> page() => [
          for (final e in find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '') != '').evaluate())
            (e.widget as Semantics).properties.label,
        ];
    await pump(19);
    expect(find.byKey(const ValueKey('mill0.jpg')), findsOneWidget, reason: '${page()}');
    expect(words(), isFalse, reason: 'the picture has the page');
    await pump(24);
    expect(find.byKey(const ValueKey('mill0.jpg')), findsOneWidget);
    // Read aloud, the page with the words is turned to.
    controller.showUnit(0, at: 0);
    await tester.pumpAndSettle();
    expect(words(), isTrue);
    // Gone to by hand, the opening again.
    controller.showUnit(0, opening: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mill0.jpg')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
  });
}
