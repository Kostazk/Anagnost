// The groups of To read and Started: what each save is, and what the reader
// says it is instead.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/academic.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/library_groups.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/video.dart';

LibraryEntry _entry({
  String id = 'a',
  SourceKind source = SourceKind.html,
  int words = 3000,
  String? site = 'Aeon',
  bool? paper,
  SaveKind? kind,
  SavedVideo? video,
}) =>
    LibraryEntry(
      id: id,
      title: id,
      authors: const [],
      source: source,
      wordCount: words,
      sourcePath: '',
      addedAt: DateTime(2026, 12),
      site: site,
      paper: paper,
      kind: kind,
      video: video,
    );

/// Text enough to be more than a stub, with nothing academic about it.
String _talk(int words) => List.filled(words ~/ 10, 'She walked to the harbour and watched the boats come.').join(' ');

Book _text(String text, {String? address}) {
  final book = parseTextString(text, id: 'a', filename: 'a.txt', kind: SourceKind.text);
  return address == null
      ? book
      : book.copyWith(metadata: BookMetadata(title: 'A page', identifier: address, description: 'From somewhere'));
}

void main() {
  group('what kind a save is', () {
    test('an article goes by its length, a thread is short, a file as long as a book is one', () {
      expect(kindOf(_entry(words: shortWords - 1)), SaveKind.short);
      expect(kindOf(_entry(words: shortWords)), SaveKind.essay);
      expect(kindOf(_entry(words: 90000)), SaveKind.essay, reason: 'a page is not a book, however long');
      expect(kindOf(_entry(site: 'X', words: 3000)), SaveKind.short);
      expect(kindOf(_entry(site: 'X', words: 6000)), SaveKind.essay);
      expect(kindOf(_entry(site: null, source: SourceKind.pdf, words: 9000)), SaveKind.essay);
      expect(kindOf(_entry(site: null, source: SourceKind.pdf, words: 90000)), SaveKind.book);
      expect(kindOf(_entry(site: null, source: SourceKind.pdf, words: 0)), SaveKind.book, reason: 'a scan not read yet');
      expect(kindOf(_entry(site: null, source: SourceKind.epub, words: 900)), SaveKind.book);
      expect(kindOf(_entry(source: SourceKind.epub, words: 900)), SaveKind.short, reason: 'a page packed with its pictures');
      expect(kindOf(_entry(site: null, source: SourceKind.epub, words: 900), article: true), SaveKind.short, reason: 'pasted');
    });

    test('a paper is one at any length; what its reader said comes first, then what they said of its site', () {
      expect(kindOf(_entry(paper: true, words: 900)), SaveKind.paper);
      expect(kindOf(_entry(paper: true), papers: {'Aeon': false}), SaveKind.essay);
      expect(kindOf(_entry(), papers: {'Aeon': true}), SaveKind.paper);
      expect(kindOf(_entry(site: 'The Baffler'), papers: {'Aeon': true}), SaveKind.essay);
      expect(kindOf(_entry(kind: SaveKind.short), papers: {'Aeon': true}), SaveKind.short);
    });

    test('it can be changed until it is finished, but not for what is a book in any case', () {
      expect(groupable(_entry()), isTrue);
      expect(groupable(_entry().copyWith(progress: 0.2)), isTrue);
      expect(groupable(_entry().copyWith(progress: 1)), isFalse);
      expect(groupable(_entry(source: SourceKind.audiobook)), isFalse);
    });

    test('only a move to or from the papers says something of the site', () {
      expect(tellsOfSite(_entry(), SaveKind.essay, SaveKind.paper), isTrue);
      expect(tellsOfSite(_entry(), SaveKind.paper, SaveKind.short), isTrue);
      expect(tellsOfSite(_entry(), SaveKind.essay, SaveKind.short), isFalse);
      expect(tellsOfSite(_entry(), SaveKind.paper, SaveKind.book), isFalse);
      expect(tellsOfSite(_entry(site: 'X'), SaveKind.short, SaveKind.paper), isFalse);
      expect(tellsOfSite(_entry(site: null), SaveKind.essay, SaveKind.paper), isFalse);
    });
  });

  group('the groups of a page', () {
    test('by kind, in one order and each as it came; none for one kind alone', () {
      final books = [
        _entry(id: 'essay one'),
        _entry(id: 'paper', paper: true),
        _entry(id: 'thread', site: 'X', words: 300),
        _entry(id: 'essay two'),
      ];
      final groups = groupsByKind(books, kindOf);
      expect([for (final g in groups) g.name], ['Short', 'Essays', 'Papers']);
      expect([for (final e in groups[1].books) e.id], ['essay one', 'essay two']);
      expect(groupsByKind([books.first, books.last], kindOf), isEmpty);
      expect(groupsByKind(const [], kindOf), isEmpty);
    });

    test('Literature has its own: recordings, poems and stories of any length, books', () {
      final books = [
        _entry(id: 'novel', site: null, source: SourceKind.epub).copyWith(literature: true),
        _entry(id: 'poem', words: 100).copyWith(literature: true),
        _entry(id: 'reading', site: 'YouTube').copyWith(literature: true),
        _entry(id: 'long story', words: 9000).copyWith(literature: true),
      ];
      final groups = groupsByKind(books, kindOf, literature: true);
      expect([for (final g in groups) g.name], ['Recordings', 'Poems and stories', 'Books']);
      expect([for (final e in groups[1].books) e.id], ['poem', 'long story']);
      expect(groupsByKind([books[1], books[3]], kindOf, literature: true), isEmpty);
      expect(groupNameOf(books[1], SaveKind.short), 'Poems and stories');
      expect(groupNameOf(_entry(), SaveKind.short), 'Short');
      for (final k in LiteraryKind.values) {
        expect(LiteraryKind.of(k.kept), k, reason: 'moved there, it is there');
      }
    });

    test('what may be literature: recordings, books, and what is called a poem or a story', () {
      LibraryEntry called(String title, {List<String> tags = const []}) => _entry(id: title).copyWith(tags: tags);
      final perhaps = perhapsLiterature([
        called('Against the tidy desk'),
        called('Three poems for winter'),
        called('The river', tags: ['Short stories']),
        called('Ένα διήγημα για τη θάλασσα'),
        called('Novelty and its critics'),
        called('A year in books', tags: ['Non-fiction']),
        called('A sonnet').copyWith(literature: true),
        _entry(id: 'talk', site: 'YouTube'),
        _entry(id: 'book', site: null, source: SourceKind.epub),
      ], kindOf);
      expect({for (final MapEntry(:key, :value) in perhaps.entries) key: [for (final e in value) e.id]}, {
        LiteraryKind.recording: ['talk'],
        LiteraryKind.piece: ['Three poems for winter', 'The river', 'Ένα διήγημα για τη θάλασσα'],
        LiteraryKind.book: ['book'],
      });
      expect(perhapsLiterature([called('An essay')], kindOf), isEmpty);
    });
  });

  group('a paper is known', () {
    test('by the site it is from', () {
      for (final (url, yes) in [
        ('https://www.jstor.org/stable/2024924', true),
        ('https://daily.jstor.org/the-crossfit-ideology/', false),
        ('https://link.springer.com/article/10.1007/s1', true),
        ('https://www.cambridge.org/core/journals/hegel-bulletin/article/x', true),
        ('https://www.cambridge.org/news/x', false),
        ('https://notjstor.org/x', false),
        ('https://www.viewpointmag.com/2016/08/18/x', false),
      ]) {
        expect(academicSite(Uri.parse(url)), yes, reason: url);
      }
      expect(readsAcademic(_text(_talk(400), address: 'https://www.jstor.org/stable/1')), isTrue);
      expect(readsAcademic(_text(_talk(400), address: 'https://aeon.co/essays/x')), isFalse);
    });

    test('by an abstract and a list of works, in Greek too', () {
      expect(readsAcademic(_text('A Title\n\nAbstract\n\n${_talk(200)}\n\n${_talk(900)}\n\nReferences\n\nRose, G. 1981.')), isTrue);
      expect(
        readsAcademic(_text('Ένας τίτλος\n\nΠερίληψη\n\n${_talk(200)}\n\n${_talk(900)}\n\nΒιβλιογραφία\n\nΡόουζ, Γ. 1981.')),
        isTrue,
      );
      expect(readsAcademic(_text('A Title\n\n${_talk(900)}\n\nReferences\n\nRose, G. 1981.')), isFalse,
          reason: 'a list of works alone is an essay’s too');
    });

    test('by the way it cites', () {
      const cites = 'As was argued (Rose 1981: 45), and again (Adorno and Horkheimer, 1972), it is not so. ';
      expect(readsAcademic(_text('A Title\n\n${_talk(600)}\n\n${cites * 5}\n\nBibliography\n\nRose, G.')), isTrue);
      expect(readsAcademic(_text('A Title\n\n${_talk(600)}\n\n${cites * 5}')), isFalse);
    });

    test('a file by the DOI or the journal it opens with, a page not by one it speaks of', () {
      final opens = 'A Title\n\nhttps://doi.org/10.1093/mind/fzx001\n\n${_talk(900)}';
      expect(readsAcademic(_text(opens)), isTrue);
      expect(readsAcademic(_text(opens, address: 'https://aeon.co/essays/x')), isFalse);
      expect(readsAcademic(_text('Is It?\n\nStable URL: http://www.jstor.org/stable/3326922\n\n${_talk(900)}')), isTrue);
      expect(readsAcademic(_text('${_talk(1500)}\n\nhttps://doi.org/10.1093/mind/fzx001')), isFalse, reason: 'in a note at its end');
    });

    test('as long as a book, only as a thesis', () {
      final long = _talk(bookWords + 500);
      expect(readsAcademic(_text('A Book\n\nISSN 1234-5678\n\n$long')), isFalse);
      expect(
        readsAcademic(_text('Fetishism\n\nA thesis submitted for the degree of Doctor of Philosophy\n\n$long')),
        isTrue,
      );
    });

    test('by what its page says of itself', () {
      String page(String head) => '<html><head><title>On Labour</title>$head</head><body><article><h1>On Labour</h1>'
          '${[for (var i = 0; i < 12; i++) '<p>${_talk(80)}</p>'].join()}</article></body></html>';
      final url = Uri.parse('https://journal.example.org/on-labour');
      expect(extractArticle(page('<meta name="citation_journal_title" content="Labour">'), url: url).scholarly, isTrue);
      expect(
        extractArticle(page('<script type="application/ld+json">{"@type":"ScholarlyArticle","headline":"On Labour"}</script>'),
                url: url)
            .scholarly,
        isTrue,
      );
      expect(extractArticle(page(''), url: url).scholarly, isFalse);
    });
  });

  group('in the library', () {
    late Directory dir;
    late LibraryStore store;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('tv_groups');
      store = LibraryStore(dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<LibraryEntry> save(String id, String text, {bool? paper}) => store.importMade(
          id: id,
          name: 'It.txt',
          bytes: Uint8List.fromList(utf8.encode(text)),
          paper: paper,
        );
    Future<LibraryEntry> kept(String id) async => (await LibraryStore(dir).list()).firstWhere((e) => e.id == id);

    test('what has come is looked at once, and what it is and where it was put are kept', () async {
      const one = '00000000000000a1', two = '00000000000000a2';
      await save(one, 'A Title\n\nAbstract\n\n${_talk(200)}\n\n${_talk(900)}\n\nReferences\n\nRose, G. 1981.');
      await save(two, 'A Walk\n\n${_talk(900)}');
      expect((await kept(one)).paper, isNull);
      await store.notePapers();
      expect((await kept(one)).paper, isTrue);
      expect((await kept(two)).paper, isFalse);

      await store.setKind(two, SaveKind.paper);
      expect((await kept(two)).kind, SaveKind.paper);
      // Saved again, it stays where it was put.
      await save(two, 'A Walk\n\n${_talk(950)}');
      expect((await kept(two)).kind, SaveKind.paper);
      await store.setKind(two, null);
      expect((await kept(two)).kind, isNull);
    });

    test('one whose page calls itself a paper is not looked at again', () async {
      const id = '00000000000000a3';
      await save(id, 'A Walk\n\n${_talk(900)}', paper: true);
      await store.notePapers();
      expect((await kept(id)).paper, isTrue);
    });
  });

  test('what was said of a site is kept with the settings', () {
    final prefs = ListeningPrefs(papersBySite: {'Aeon': false, 'Hegel Bulletin': true});
    expect(ListeningPrefs.fromJson(prefs.toJson()).papersBySite, {'Aeon': false, 'Hegel Bulletin': true});
    expect(ListeningPrefs.fromJson(const {'papersBySite': 'spoiled'}).papersBySite, isEmpty);
  });
}
