// Two copies of one piece made one: a paper's abstract into the paper by
// itself, anything less certain only when asked; and both back with Undo. The
// papers are made up.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/duplicates.dart';
import 'package:tomevoice_spike/journal.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/merge_copies.dart';
import 'package:tomevoice_spike/merge_sheet.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reading_list.dart' show ReadingPiece;
import 'package:tomevoice_spike/same_work.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/speech_service.dart' show PickedFile;

/// Sentences no two of which are alike.
List<String> sentences(String of, int count) => [
      for (var i = 0; i < count; i++) 'The $of$i of harbour $of${i * 3} was ${of}ed twice by $of keeper$i, in ${of}year $i.',
    ];

final abstract = sentences('wall', 9);
final body = sentences('crane', 260);

void main() {
  late Directory tmp;
  late LibraryStore store;

  setUp(() {
    LibraryStore.secretOpen.value = false;
    tmp = Directory.systemTemp.createTempSync('tv_merge');
    store = LibraryStore(tmp);
    MarkStore.instance.reset();
    ListeningPrefs.reset();
  });

  tearDown(() {
    store.hold();
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    tmp.deleteSync(recursive: true);
  });

  /// A page saved from [address].
  Future<LibraryEntry> save(String address, List<String> text, {String title = 'Tall Harbours', List<String> dois = const [], List<String> authors = const ['Ada Reed'], String? site, String? when}) async {
    final url = Uri.parse(address);
    final made = await store.importMade(
      id: articleIdOf(url),
      name: '$title.html',
      bytes: utf8.encode('<html><body><h1>$title</h1>${[for (final s in text) '<p>$s</p>'].join()}</body></html>'),
      details: BookMetadata(title: title, authors: authors, identifier: address, publisher: site, description: 'From ${[site ?? 'Example', if (when != null) when].join(' · ')}\n$address', dois: dois),
    );
    await store.noteWorks();
    return (await store.list(all: true)).firstWhere((e) => e.id == made.id);
  }

  Future<LibraryEntry> page() => save('https://dl.example.org/doi/abs/10.5555/123.456', abstract);
  Future<LibraryEntry> paper() => save('https://www.example.net/tall-harbours', [...abstract, ...body], dois: const ['10.5555/123.456']);
  Future<List<LibraryEntry>> here() => store.list(all: true);

  Future<Mark> quote(LibraryEntry e, String text, {String? note}) async {
    final layout = await store.loadLayout(e.id);
    final u = layout.units.indexWhere((u) => u.text == text);
    return MarkStore.instance.add(
      bookId: e.id, bookTitle: e.title, kind: MarkKind.quote, at: cursorOf(layout.units[u < 0 ? 0 : u]), text: text, note: note);
  }

  String at(ReadingLayout layout, ReadingCursor c) => layout.units[unitAtCursor(layout.units, c)].text;

  group('what is alike', () {
    test('how much of one text is in another', () {
      expect(shareIn(abstract, [...body, ...abstract]), greaterThan(0.95));
      expect(shareIn(abstract, body), 0);
      expect(shareIn(['Too short to say anything by.'], ['Too short to say anything by.']), 0);
    });

    test('a page and a paper are known by their DOI, a preprint by its number', () async {
      expect((await page()).dois, ['10.5555/123.456']);
      expect((await paper()).dois, ['10.5555/123.456']);
      expect((await save('https://arxiv.org/abs/2101.00001v2', abstract, title: 'Low Harbours')).dois, ['10.48550/arxiv.2101.00001']);
      expect((await save('https://www.example.org/news', abstract, title: 'News')).dois, isEmpty);
    });

    test('the same DOI is enough to offer, two different ones to say no', () {
      LibraryEntry e(String id, String title, List<String> dois, {int words = 9000}) => LibraryEntry(
          id: id, title: title, authors: const ['Ada Reed'], source: SourceKind.pdf, wordCount: words, sourcePath: '', addedAt: DateTime(2027), dois: dois);
      expect(whySame(e('a', 'paper_final_2', const ['10.5555/1']), e('b', 'Tall Harbours', const ['10.5555/1'])), 'The same DOI');
      expect(whySame(e('a', 'Editorial Notes', const ['10.5555/1']), e('b', 'Editorial Notes', const ['10.5555/2'])), isNull);
      expect(whySame(e('a', 'Tall Harbours', const ['10.48550/arxiv.2101.00001']), e('b', 'Tall Harbours', const ['10.5555/2'])),
          'The same title and author', reason: 'a preprint has a DOI of its own');
      expect(duplicateGroups([e('a', 'x', const ['10.5555/1']), e('b', 'y', const ['10.5555/1']), e('c', 'z', const [])]), hasLength(1));
    });

    test('a page says its DOI to library catalogues', () {
      final html = '<html><head><title>Tall Harbours</title><meta name="citation_doi" content="doi:10.5555/ABC.1"></head><body><article>'
          '<h1>Tall Harbours</h1>${[for (final s in body.take(40)) '<p>$s</p>'].join()}</article></body></html>';
      expect(extractArticle(html, url: Uri.parse('https://www.example.org/a')).doi, '10.5555/abc.1');
    });
  });

  group('by itself', () {
    test('the paper comes, and its abstract goes into it with all that was its reader\'s', () async {
      var short = await page();
      await store.tagBooks({short.id}, 'Harbours');
      await store.markFinished({short.id});
      await store.setAnthology({short.id}, true);
      final said = await quote(short, abstract[4], note: 'Look this up');
      await JournalStore.instance.put(JournalEntry(
        id: JournalStore.newId(), bookId: short.id, bookTitle: short.title, created: DateTime.utc(2027), page: 'A thought.',
        stamp: JournalStamp(at: said.at, chapter: 0), answers: const []));
      final long = await paper();
      final got = (await mergeCertain(store, long, await here()))!;
      expect([got.entry.id, ...got.merged, got.whole], [long.id, short.id, true]);

      final now = (await here()).single;
      expect([now.id, now.tags, now.anthology, now.also], [long.id, ['Harbours'], true, [short.id]]);
      expect(now.finished, isFalse, reason: 'having read the abstract is not having read the paper');
      expect(now.stoodFor(short.id), isTrue);
      final layout = await store.loadLayout(long.id);
      final mark = MarkStore.instance.forBook(long.id).single;
      expect((at(layout, mark.at), mark.note, mark.left), (abstract[4], 'Look this up', null));
      expect(at(layout, JournalStore.instance.forBook(long.id).single.stamp.at), abstract[4]);
      expect(Directory(store.bookDir(short.id)).existsSync(), isFalse);

      // Saved again, or on a reading list, it is here.
      final again = await readShared(store, 'https://dl.example.org/doi/abs/10.5555/123.456');
      expect(again, isA<SharedBook>().having((b) => b.entry.id, 'the paper', long.id).having((b) => b.existing, 'here', isTrue));
      final list = ReadingPiece(id: 'p', title: 'Another name for it', url: Uri.parse('https://dl.example.org/doi/abs/10.5555/123.456'));
      expect(Shelf(await here()).copyOf(list)?.id, long.id);
    });

    test('the abstract comes after the paper, and goes into it', () async {
      final long = await paper(), short = await page();
      final got = (await mergeCertain(store, short, await here()))!;
      expect([got.entry.id, ...got.merged, got.whole], [long.id, short.id, false]);
      expect((await here()).single.page, 'https://dl.example.org/doi/abs/10.5555/123.456');
    });

    test('nothing less certain is', () async {
      final long = await paper();
      Future<bool> would(LibraryEntry e) async {
        final is_ = await certainly(store, e, long);
        expect(await mergeCertain(store, e, await here()) != null, is_);
        return is_;
      }

      // The whole of it too: a preprint, say.
      expect(await would(await save('https://a.example.org/doi/10.5555/123.456', [...abstract, ...body.take(200)])), isFalse);
      // A page at the same DOI that says something else.
      expect(await would(await save('https://b.example.org/doi/10.5555/123.456', sentences('boat', 9))), isFalse);
      // Its words, and no DOI that says so.
      expect(await would(await save('https://c.example.org/tall', abstract)), isFalse);
      // Another DOI.
      expect(await would(await save('https://d.example.org/doi/10.5555/9.9', abstract)), isFalse);
      // A quote whose words the paper has not.
      final quoted = await save('https://e.example.org/doi/10.5555/123.456', abstract);
      await quote(quoted, 'Words only the page ever had in it.');
      expect(await would(quoted), isFalse);
      // One its reader said is another thing.
      final apart = await save('https://f.example.org/doi/10.5555/123.456', abstract);
      await store.keepApart({for (final e in await here()) e.id});
      expect(await would((await here()).firstWhere((e) => e.id == apart.id)), isFalse);
      expect(whySame((await here()).firstWhere((e) => e.id == apart.id), (await here()).firstWhere((e) => e.id == long.id)), isNull);
      expect(await here(), hasLength(7), reason: 'all still here');
    });

    test('a secret one never is', () async {
      final short = await page(), long = await paper();
      final shelf = await store.addCategory('Secret', secret: true);
      await store.moveBooks({short.id}, shelf.id);
      LibraryStore.secretOpen.value = true;
      expect(canMerge(store, short), isFalse);
      expect(await mergeCertain(store, long, await here()), isNull);
      LibraryStore.secretOpen.value = false;
    });
  });

  group('undone', () {
    test('both are as they were, with what was changed since', () async {
      final short = await page();
      await store.tagBooks({short.id}, 'Harbours');
      final said = await quote(short, abstract[4], note: 'Look this up');
      final gone = await quote(short, abstract[6]);
      final long = await paper();
      await store.tagBooks({long.id}, 'Cranes');
      await quote(long, abstract[6]);
      await mergeCertain(store, (await here()).firstWhere((e) => e.id == long.id), await here());
      expect(MarkStore.instance.forBook(long.id), hasLength(2), reason: 'the same quote is not there twice');
      final moved = MarkStore.instance.forBook(long.id).firstWhere((m) => m.id == said.id);
      await MarkStore.instance.update(moved.withNote('Looked up'));

      final merged = lastMerged(store, (await here()).single)!;
      await undoMerge(store, merged);
      final now = {for (final e in await here()) e.id: e};
      expect(now.keys, unorderedEquals([short.id, long.id]));
      expect([now[short.id]!.tags, now[long.id]!.tags, now[long.id]!.also], [['Harbours'], ['Cranes'], isEmpty]);
      final back = {for (final m in MarkStore.instance.forBook(short.id)) m.id: m};
      expect(back.keys, unorderedEquals([said.id, gone.id]));
      expect(back[said.id]!.note, 'Looked up');
      expect(at(await store.loadLayout(short.id), back[said.id]!.at), abstract[4]);
      expect(MarkStore.instance.forBook(long.id), hasLength(1));
      expect(lastMerged(store, now[long.id]!), isNull);
      // It was not wanted: not done again, nor offered.
      expect(await certainly(store, now[short.id]!, now[long.id]!), isFalse);
    });

    test('for a month; and what it was merged into takes it along', () async {
      final short = await page(), long = await paper();
      await mergeCertain(store, long, await here());
      final aside = Directory('${tmp.path}/merged/${short.id}');
      await store.sweepMerged(now: DateTime.now().add(const Duration(days: 29)));
      expect(aside.existsSync(), isTrue);
      await store.sweepMerged(now: DateTime.now().add(const Duration(days: 31)));
      expect(aside.existsSync(), isFalse);
      expect(lastMerged(store, (await here()).single), isNull);

      await page();
      final again = (await here()).firstWhere((e) => e.id == short.id);
      await mergeCertain(store, again, await here());
      expect(aside.existsSync(), isTrue);
      await store.remove(long.id);
      expect(aside.existsSync(), isFalse);
    });
  });

  test('two whole texts: how far its reader was in the one is how far they are in the other', () async {
    final a = await save('https://a.example.org/tall', [...abstract, ...body]);
    final b = await save('https://b.example.org/tall', ['A line of its own first.', ...abstract, ...body, 'And one last.']);
    final layout = await store.loadLayout(a.id);
    final u = layout.units.indexWhere((u) => u.text == body[120]);
    await store.saveCursor(a.id, cursorOf(layout.units[u]), 0.5);
    final lost = await quote(a, 'Words only this copy ever had in it.');
    expect(fullest(await here()).id, a.id, reason: 'about as long, and the one being read');
    final now = await mergeCopies(store, keep: b.id, other: a.id);
    expect(now.progress, 0.5);
    expect(at(await store.loadLayout(b.id), await store.cursorFor(b.id)), body[120]);
    final left = MarkStore.instance.all.firstWhere((m) => m.id == lost.id);
    expect((left.bookId, left.left != null), (a.id, true), reason: 'on the Saved page, as those of a book that has left');

    await undoMerge(store, lastMerged(store, now)!);
    final back = {for (final e in await here()) e.id: e};
    expect((back[a.id]!.progress, back[b.id]!.progress), (0.5, 0));
    expect(MarkStore.instance.all.firstWhere((m) => m.id == lost.id).left, isNull);
    expect(whySame(back[a.id]!, back[b.id]!), isNotNull, reason: 'merged by hand: it is still offered');
  });

  group('the best of each', () {
    LibraryEntry piece(String title, {String? site, SourceKind source = SourceKind.html, List<String> by = const [], String? own}) => LibraryEntry(
        id: title, title: title, ownTitle: own, authors: by, source: source, wordCount: 9, sourcePath: '', addedAt: DateTime(2027), site: site);
    int title(String t, {String? site, SourceKind source = SourceKind.html, String? own, bool pasted = false}) =>
        titleWorth(piece(t, site: site, source: source, own: own), pasted: pasted);
    int by(List<String> names, {String? site, SourceKind source = SourceKind.html}) =>
        authorsWorth(piece('T', site: site, source: source, by: names), pasted: false);

    test('a title: a file\'s name is none, a page says its own, and the name given to it stands', () {
      for (final none in ['3442188.3445922', 'harbours_final', 'harbours-final-2', 'Microsoft Word - harbours', 'Tall Harbours.pdf', 'Untitled', 'The wall of the harbour was…']) {
        expect(title(none, source: SourceKind.pdf), 0, reason: none);
      }
      expect(title('Tall Harbours', source: SourceKind.pdf), 2);
      expect(title('TALL HARBOURS', source: SourceKind.pdf), 1);
      expect(title('Tall Harbours', site: 'Example'), 3);
      expect(title('My harbours', source: SourceKind.pdf, own: 'x'), 4);
      expect(title('Harbours, perhaps', own: 'x', pasted: true), 2, reason: 'it may only have been suggested');
    });

    test('who wrote it: nobody\'s name is none', () {
      expect(by(const []), 0);
      expect(by(const ['admin']), 0);
      expect(by(const ['Example'], site: 'Example'), 0);
      expect(by(const ['desk@example.org']), 0);
      expect(by(const ['Reed']), 1);
      expect(by(const ['Ada Reed'], source: SourceKind.pdf), 2);
      expect(by(const ['Ada Reed'], site: 'Example'), 3);
    });

    /// The long text with a file's name and nobody's, and the short one with
    /// all that is right about it.
    Future<(LibraryEntry, LibraryEntry)> two() async {
      final short = await save('https://www.example.org/tall', abstract,
          title: 'Tall Harbours', authors: const ['Ada Reed', 'Bo Lind'], site: 'Example Review', when: '9 February 2023');
      final long = await save('https://files.example.net/1', [...abstract, ...body], title: '3442188.3445922', authors: const ['admin']);
      final photo = File('${tmp.path}/photo.png')
        ..writeAsBytesSync(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
      await store.setCover(short.id, CoverMode.custom, picture: PickedFile(path: photo.path, name: 'photo.png'));
      LibraryEntry now(List<LibraryEntry> all, String id) => all.firstWhere((e) => e.id == id);
      final all = await here();
      return (now(all, short.id), now(all, long.id));
    }

    test('the long text, with the title, the writers, the date and the picture of the short one; and back', () async {
      final (short, long) = await two();
      expect(fullest([short, long]).id, long.id);
      expect(bestParts(store, [short, long], text: long.id), {for (final p in Part.values) p: short.id});
      final now = await mergeCopies(store, keep: long.id, other: short.id);
      expect((now.id, now.wordCount, now.title, now.authorLine), (long.id, long.wordCount, 'Tall Harbours', 'Ada Reed, Bo Lind'));
      expect((now.from, now.site), ('Example Review · 9 February 2023', 'Example Review'));
      expect(now.shownCover, startsWith('${store.bookDir(long.id)}/'));
      expect(File(now.shownCover!).existsSync(), isTrue);
      final kept = LibraryEntry.fromJson(Map<String, Object?>.from(jsonDecode(jsonEncode(now.toJson())) as Map));
      expect((kept.authorLine, kept.ownAuthors!.single, kept.from), (now.authorLine, 'admin', now.from));
      final read = (await store.loadLayout(long.id)).book.metadata;
      expect((read.title, read.authorLine), ('Tall Harbours', 'Ada Reed, Bo Lind'));
      // Its file read again, it is called the same.
      final again = long.organisedAs(now);
      expect((again.title, again.authorLine, again.from), (now.title, now.authorLine, now.from));

      await undoMerge(store, lastMerged(store, now)!);
      final back = (await here()).firstWhere((e) => e.id == long.id);
      expect((back.title, back.authorLine, back.ownTitle, back.ownAuthors), ('3442188.3445922', 'admin', null, null));
      expect((back.from, back.site, back.shownCover), (null, long.site, long.shownCover));
      final first = (await here()).firstWhere((e) => e.id == short.id);
      expect((first.title, File(first.shownCover!).existsSync()), ('Tall Harbours', true));
    });

    test('all of its writers, over the first of them alone', () async {
      final page = await save('https://www.example.org/a', abstract, site: 'Example Review');
      final paper = await save('https://files.example.net/2', [...abstract, ...body], authors: const ['Ada Reed', 'Bo Lind', 'Cy Moss']);
      expect(bestParts(store, [page, paper], text: paper.id)[Part.authors], paper.id);
    });

    testWidgets('shown as it will be, and each to be chosen', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      late LibraryEntry short, long;
      await tester.runAsync(() async => (short, long) = await two());
      MergeAnswer? answer;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answer = await askMerge(context, store, [short, long]),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      String shown(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;
      expect((shown('merged-title'), shown('merged-authors')), ('Tall Harbours', 'Ada Reed, Bo Lind'));
      expect(find.text('Example Review'), findsOneWidget);
      expect(find.text('Picture'), findsNothing, reason: 'only one has any');
      // The text, the title and who wrote it, one of each ticked.
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));
      // The wrong one tapped: it says so at once, in sight, and what was
      // best of each stays.
      await tester.tap(find.text('Example Review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('You have ticked the short text').hitTestable(), findsOneWidget);
      expect(shown('merged-title'), 'Tall Harbours');
      await tester.tap(find.textContaining(', saved ').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('You have ticked the short text'), findsNothing);
      await tester.ensureVisible(find.text('admin'));
      await tester.tap(find.text('admin'));
      await tester.pumpAndSettle();
      expect(shown('merged-authors'), 'admin');
      await tester.tap(find.text('Merge'));
      for (var i = 0; i < 200 && answer == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      final into = answer!.into!;
      expect((into.id, into.title, into.authorLine), (long.id, 'Tall Harbours', 'admin'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 12));
    });
  });

  group('the window', () {
    Future<void> io(WidgetTester tester, bool Function() until) async {
      for (var i = 0; i < 200 && !until(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    Future<List<MergeAnswer?>> open(WidgetTester tester, List<LibraryEntry> copies, {String? why}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final answers = <MergeAnswer?>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(await askMerge(context, store, copies, why: why)),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('the fuller is ticked; merged, and undone from the message', (tester) async {
      late LibraryEntry a, b;
      await tester.runAsync(() async {
        a = await page();
        b = await paper();
        await quote(a, 'Words only the page ever had in it.');
      });
      final answers = await open(tester, [a, b]);
      expect(find.text('Merge these?'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      await io(tester, () => find.textContaining('not in that text').evaluate().isNotEmpty);
      expect(find.textContaining('One highlight or bookmark is not in that text'), findsOneWidget);
      await tester.tap(find.text('Merge'));
      await io(tester, () => answers.isNotEmpty);
      expect(answers.single!.into!.id, b.id);
      await tester.runAsync(() async => expect(await here(), hasLength(1)));
      await tester.tap(find.text('Undo'));
      await io(tester, () => find.text('Both are in the library again.').evaluate().isNotEmpty);
      await tester.runAsync(() async => expect(await here(), hasLength(2)));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 12));
    });

    testWidgets('it says so when the short one is ticked', (tester) async {
      late LibraryEntry a, b;
      await tester.runAsync(() async {
        a = await page();
        b = await paper();
      });
      expect(a.wordCount * 2, lessThan(b.wordCount));
      await open(tester, [a, b]);
      expect(find.textContaining('You have ticked the short text'), findsNothing);
      await tester.tap(find.byIcon(Icons.radio_button_unchecked_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('You have ticked the short text: ${a.wordCount} words'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('kept as they are, they are not offered again', (tester) async {
      late LibraryEntry a, b;
      await tester.runAsync(() async {
        a = await page();
        b = await paper();
      });
      final answers = await open(tester, [a, b], why: whySame(a, b));
      expect(find.text('They have the same DOI.'), findsOneWidget);
      await tester.tap(find.text('Keep both'));
      await io(tester, () => answers.isNotEmpty);
      expect(answers.single!.into, isNull);
      await tester.runAsync(() async => expect(duplicateGroups(await here()), isEmpty));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 12));
    });
  });
}
