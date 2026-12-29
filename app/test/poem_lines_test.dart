// A poem keeps its lines: from the page it was saved from, or as it was
// pasted, to the page it is read on, in whichever way that is turned; in its
// translation, and in what is made of it. One saved before the lines were
// kept has them when it is next opened.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/epub_export.dart';
import 'package:tomevoice_spike/formed_text.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_links.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/reader_text.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/set_apart.dart';
import 'package:tomevoice_spike/translated_text.dart';

const _channel = MethodChannel('tomevoice/tts');

const _one = ['The harbour keeps its lamps alight,', 'and nobody comes home tonight;', 'the nets are dry,'];
const _two = ['the gulls are few', 'and what the water said was true.'];
const _about = 'It was found in a drawer of the harbour office, on the back of a tide table, and nobody has ever said '
    'who wrote it; the clerk who had the desk before the war is as good a guess as any other, and she never wrote again.';

String _page(String poem) => '<html><head><title>Low Water</title></head><body><article><h1>Low Water</h1>'
    '<p>$_about</p>$poem<p>$_about It hangs there still, in a frame, over the kettle.</p></article></body></html>';

ReadingLayout _layout() => ReadingLayout.build(
      parseTextString(_page('<p>${_one.join('<br>')}</p><p>${_two.join('<br>')}</p>'),
          id: 'poem', filename: 'poem.html', kind: SourceKind.html),
      displayOnly: true,
    );

PageLook _look({bool indent = false, bool justify = false}) => PageLook(
      text: const TextStyle(fontSize: 19, height: 1.5, color: Colors.black),
      heading: const TextStyle(fontSize: 22, color: Colors.black),
      chapterHeading: const TextStyle(fontSize: 28, color: Colors.brown),
      title: const TextStyle(fontSize: 28, color: Colors.brown),
      label: const TextStyle(fontSize: 11, color: Colors.brown),
      status: const TextStyle(fontSize: 10, color: Colors.grey),
      accent: Colors.brown,
      sentenceWash: Colors.yellow,
      wordWash: Colors.orange,
      textScaler: TextScaler.noScaling,
      justify: justify,
      indent: indent,
      margin: 24,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('from a page', () {
    List<String> read(String poem) => [
          for (final b in blocksFromHtml(extractArticle(_page(poem), url: Uri.parse('https://harbour.example/low-water')).html))
            if (b.look.lines.isNotEmpty) shownText(b),
        ];

    test('with its line breaks', () {
      expect(read('<div class="body"><p>${_one.join('<br>\n')}</p><p>${_two.join('<br>\n')}</p></div>'),
          [_one.join('\n'), _two.join('\n')]);
    });

    test('with a block to each line', () {
      expect(
          read('<div class="o-poem">${[for (final l in [..._one, '<br>', ..._two]) '<div style="padding-left: 1em">$l</div>'].join()}</div>'),
          [_one.join('\n'), _two.join('\n')]);
    });

    test('not one of its short lines is lost, nor a short paragraph on a page of blocks', () {
      expect(read('<div class="poem">${[for (final l in ['The harbour,', 'so,', 'O', '&nbsp;', 'low tide.', 'Home.']) '<div>$l</div>'].join()}</div>'),
          ['The harbour,\nso,\nO', 'low tide.\nHome.']);
      final page = extractArticle(
          '<html><head><title>Low Water</title></head><body><article><h1>Low Water</h1>'
          '${[_about, 'So what?', _about.replaceAll('drawer', 'box'), 'Share'].map((p) => '<div class="t">$p</div>').join()}'
          '<div class="tools">Print</div></article></body></html>',
          url: Uri.parse('https://harbour.example/low-water'));
      expect([for (final b in blocksFromHtml(page.html)) b.text].skip(2), [_about, 'So what?', _about.replaceAll('drawer', 'box')]);
    });

    test('typed in its lines', () {
      expect(read('<pre class="wp-block-verse">${_one.join('\n')}\n\n${_two.join('\n')}</pre>'),
          [_one.join('\n'), _two.join('\n')]);
      expect(read('<p style="white-space: pre-line">${_one.join('\n')}</p>'), [_one.join('\n')]);
    });
  });

  test('pasted under a name, a poem has its stanzas and prose its paragraphs', () {
    expect(bodyOfText('${_one.join('\n')}\n\n${_two.join('\n')}'),
        '<p>${_one.join('<br/>')}</p>\n<p>${_two.join('<br/>')}</p>\n');
    expect(bodyOfText('$_about\n\n$_about'), '<p>$_about</p>\n<p>$_about</p>\n');
  });

  group('kept in the library', () {
    late Directory tmp;
    late LibraryStore store;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('tv_poem');
      store = LibraryStore(tmp);
    });
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Best effort.
      }
    });

    test('one saved before its lines were kept has them when it is next opened, at the same place', () async {
      final entry = await store.importMade(
        id: 'poem',
        name: 'Low Water.txt',
        bytes: Uint8List.fromList(utf8.encode('$_about\n\n${_one.join('\n')}\n\n${_two.join('\n')}\n')),
      );
      final first = await store.loadLayout(entry.id);
      final at = first.units.indexWhere((u) => u.text.startsWith('the gulls'));
      await store.saveCursor(entry.id, cursorOf(first.units[at]), 0.9);
      // As the version before wrote it.
      final parsed = File('${store.bookDir(entry.id)}/parsed.json');
      final raw = jsonDecode(parsed.readAsStringSync()) as Map;
      for (final s in (raw['book'] as Map)['sections'] as List) {
        for (final b in (s as Map)['blocks'] as List) {
          (b as Map).remove('lk');
        }
      }
      parsed.writeAsStringSync(jsonEncode({...raw, 'v': 11}));

      final again = LibraryStore(tmp);
      final now = await again.loadLayout(entry.id);
      expect([for (final b in now.book.sections.single.blocks) if (b.look.lines.isNotEmpty) shownText(b)],
          [_one.join('\n'), _two.join('\n')]);
      expect(now.units[now.unitForCursor(await again.cursorFor(entry.id), saved: true)].text, startsWith('the gulls'));
    });
  });

  test('a translation goes line for line; one from before stays as it was', () {
    final book = _layout().book;
    expect(textsToTranslate(book), contains(_one.join('\n')));
    final said = ArticleTranslation(from: 'en', to: 'es', said: {
      _one.join('\n'): 'El puerto guarda sus luces,\ny nadie vuelve esta noche;\nlas redes están secas,',
      _two.join(' '): 'las gaviotas son pocas y lo que dijo el agua era verdad.',
    });
    final blocks = [for (final b in said.over(book).sections.single.blocks) shownText(b)];
    expect(blocks, containsAll([said.said.values.first, said.said.values.last]));
    expect(said.left(book).where((t) => t.contains('gulls') || t.contains('lamps')), isEmpty);
    expect(said.original(said.said.values.first.replaceAll('\n', ' ')), _one.join(' '));
  });

  test('a book made of it has its lines', () {
    final page = chapterXhtml(_layout().book.sections.single, title: 'Low Water', language: 'en');
    expect(page, contains('<p>${_one.join('<br/>')}</p>'));
  });

  test('a stanza has room round it, and no indent, when paragraphs are told by theirs', () {
    final layout = _layout(), close = _look(indent: true);
    int item(String start) => layout.items.indexWhere((i) => i.block?.text.startsWith(start) ?? false);
    final first = item('The harbour'), second = item('the gulls');
    expect([indentedAt(layout, first), indentedAt(layout, second), indentedAt(layout, second + 1)], everyElement(isFalse));
    expect(apartOf(layout, first, close, 360)!.gap, greaterThan(paragraphGap(close) * 3));
    expect(apartOf(layout, first, close, 360)!.over, greaterThan(0));
    expect(apartOf(layout, second, close, 360)!.start, 0);
  });

  testWidgets('on pages it is set in its lines, justified or not', (tester) async {
    final layout = _layout();
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (size, look) in [(const Size(740, 1100), _look(justify: true)), (const Size(420, 500), _look(indent: true))]) {
      tester.view.physicalSize = size;
      final controller = PagedController();
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: PagedBook(
            controller: controller,
            layout: layout,
            look: look,
            startUnit: 0,
            marked: ValueNotifier<int>(-1),
            word: ValueNotifier<WordMark>(WordMark.none),
            chapterName: (c) => 'One',
            onPage: (unit, {required byHand}) {},
            onTapMiddle: () {},
            onHold: (item, offset) {},
            pictureOf: (block, size) => SizedBox.fromSize(size: size),
            turn: PageTurn.none,
            textDirection: TextDirection.ltr,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final said = StringBuffer();
      for (var page = 0; page < 8; page++) {
        for (final s in tester.widgetList<Semantics>(find.descendant(of: find.byType(PagedBook), matching: find.byType(Semantics)))) {
          if (s.properties.label case final label?) said.write('$label ');
        }
        controller.turn(1);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      final all = said.toString().replaceAll(RegExp(r'\s+'), ' ');
      expect(all, contains(_one.join(' ')), reason: '$size');
      expect(all, contains(_two.join(' ')), reason: '$size');
    }
    await tester.pump(const Duration(seconds: 1));
    semantics.dispose();
  });

  testWidgets('on the scroll each line begins at the margin, and a finger finds its word', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('tv_poem_scroll');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async => switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'listEngines' || 'listVoices' => const <Object?>[],
          'outputDir' => tmp.path,
          _ => null,
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
      tmp.deleteSync(recursive: true);
    });
    ListeningPrefs.reset();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(740, 3000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: _layout(), initialCursor: ReadingCursor.zero)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final verse = find.byWidgetPredicate((w) => w is BlockText && (w.item.block?.text.startsWith('The harbour') ?? false));
    expect(tester.widget<BlockText>(verse).justify, isFalse);
    final render = paragraphOf(tester.renderObject(find.descendant(of: verse, matching: find.byType(RichText)).first))!;
    final text = render.text.toPlainText();
    expect(text, _one.join('\n'));
    var line = -1.0;
    for (final l in _one) {
      final at = text.indexOf(l);
      final box = render.getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: at + 1)).single;
      expect(box.left, lessThan(1), reason: l);
      expect(box.top, greaterThan(line), reason: l);
      line = box.top;
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
