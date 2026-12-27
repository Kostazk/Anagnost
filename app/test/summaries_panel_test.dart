// What the phone is summarising is in the side menu, each with a way to
// leave it out; and cancelling the shorter ones offers to begin at longer.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/local_article_model.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/summaries_panel.dart';
import 'package:tomevoice_spike/ui.dart' show Progress;

/// Stands in for the models. A summary waits for [go], or for being closed.
class _Model implements ArticleModelSession {
  _Model(this.asked);

  /// What each summary was asked of, by the first words of its article.
  final List<String> asked;

  /// Every article it was given, for its tags or its summary, in turn.
  static final heard = <String>[];
  var go = Completer<void>();
  final _closed = Completer<void>()..future.ignore();

  @override
  Future<int> tokens(String text) async => 100;

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema,
      {int most = 384, void Function(double part)? progress}) async {
    final of = RegExp(r'About (\w+)').firstMatch(body)![1]!;
    if (!(schema['properties']! as Map).containsKey('summary')) {
      heard.add('tags of $of');
      return {'tags': <String>['Science']};
    }
    heard.add(of);
    asked.add(of);
    progress?.call(0.5);
    await Future.any([go.future, _closed.future]);
    if (_closed.isCompleted) throw StateError('Closed.');
    return {'title': 'A title', 'summary': 'What it says.', 'tags': <String>[]};
  }

  @override
  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late ArticleMetadataJobs jobs;
  late List<String> asked;
  _Model? model;

  setUp(() {
    ListeningPrefs.reset();
    tmp = Directory.systemTemp.createTempSync('tv_summaries');
    store = LibraryStore(tmp);
    asked = [];
    _Model.heard.clear();
    model = null;
    jobs = ArticleMetadataJobs.forTests(({required bool tags}) async => model = _Model(asked));
  });

  tearDown(() {
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  /// An article about [what], of about [words] words.
  Future<LibraryEntry> article(String what, {int words = 1400}) async {
    final page = [
      for (var p = 0; p < words ~/ 40; p++) '<p>About $what in paragraph $p. ${'It says what it has to say here. ' * 5}</p>',
    ].join();
    final entry = await store.importMade(
      id: '${what}0123456789abcdef'.substring(0, 16),
      name: '$what.html',
      bytes: Uint8List.fromList(utf8.encode('<html><body><h2>$what</h2>$page</body></html>')),
      details: BookMetadata(title: 'On $what', identifier: 'https://site.test/$what', publisher: 'Site', description: 'From Site'),
    );
    await store.attached;
    return entry;
  }

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(ready(), isTrue);
  }

  Map<String, Object?> kept(String file) => Map<String, Object?>.from(jsonDecode(File('${tmp.path}/$file').readAsStringSync()) as Map);

  group('left out', () {
    test('the one being written stops, for good, and the next is begun', () async {
      final rice = await article('rice'), mills = await article('mills');
      unawaited(jobs.summariseNew(store, rice));
      await until(() => asked.length == 1);
      unawaited(jobs.summariseNew(store, mills));
      await until(() => jobs.line.length == 2);
      expect(jobs.line, [rice.id, mills.id]);
      await jobs.leaveOut(store, rice.id);
      await until(() => jobs.activeId == mills.id && asked.length == 2);
      expect(jobs.line, [mills.id]);
      expect(jobs.failedId, isNull);
      expect(kept('article-queue.json').keys, [mills.id]);
      model!.go.complete();
      await until(() => jobs.line.isEmpty);
      expect(asked, ['rice', 'mills']);
      expect((await jobs.read(store, rice.id))!.summary, isEmpty);
      expect((await jobs.read(store, rice.id))!.tags, ['Science']);
      expect((await jobs.read(store, mills.id))!.summary, 'What it says.');
      expect(kept('article-summaries.json')['last'], [
        {'words': rice.wordCount, 'cancelled': true},
        {'words': mills.wordCount},
      ]);
    });

    test('one that waits is never read, and has its tags all the same', () async {
      final rice = await article('rice'), mills = await article('mills');
      unawaited(jobs.summariseNew(store, rice));
      await until(() => asked.length == 1);
      unawaited(jobs.summariseNew(store, mills));
      await until(() => jobs.isWaiting(mills.id));
      await jobs.leaveOut(store, mills.id);
      expect(jobs.line, [rice.id]);
      model!.go.complete();
      await until(() => jobs.activeId == null && jobs.line.isEmpty);
      await until(() => store.bookDir(mills.id).isNotEmpty && File('${store.bookDir(mills.id)}/article-metadata.json').existsSync());
      expect(asked, ['rice']);
      final draft = (await jobs.read(store, mills.id))!;
      expect(draft.summary, isEmpty);
      expect(draft.tags, ['Science']);
    });

    test('one its reader asked for is not counted', () async {
      final rice = await article('rice');
      unawaited(jobs.summarise(store, rice));
      await until(() => asked.length == 1);
      await jobs.leaveOut(store, rice.id);
      await until(() => jobs.activeId == null);
      expect(File('${tmp.path}/article-summaries.json').existsSync(), isFalse);
    });
  });

  test('all that wait have their tags before the next summary is begun', () async {
    final rice = await article('rice'), mills = await article('mills'), salt = await article('salt', words: 200);
    File('${tmp.path}/article-queue.json').writeAsStringSync(jsonEncode({for (final e in [rice, mills, salt]) e.id: 0}));
    unawaited(jobs.resume(store));
    await until(() => asked.length == 1);
    expect(_Model.heard, ['tags of rice', 'tags of mills', 'tags of salt', 'rice']);
    expect((await jobs.read(store, mills.id))!.tags, ['Science']);
    expect(jobs.line, [rice.id, mills.id], reason: 'the short one is done with');
    // One saved meanwhile has its own once this summary is written.
    final wool = await article('wool');
    unawaited(jobs.summariseNew(store, wool));
    await until(() => jobs.isWaiting(wool.id));
    final first = model!;
    first.go.complete();
    await until(() => asked.length == 2);
    expect(_Model.heard.skip(4), ['tags of wool', 'mills'], reason: 'and none is chosen twice');
    model!.go.complete();
    await until(() => asked.length == 3);
    model!.go.complete();
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(asked, ['rice', 'mills', 'wool']);
    expect((await jobs.read(store, wool.id))!.summary, 'What it says.');
  });

  test('but one its reader asks for comes first', () async {
    final rice = await article('rice'), mills = await article('mills');
    File('${tmp.path}/article-queue.json').writeAsStringSync(jsonEncode({mills.id: 0}));
    unawaited(jobs.summarise(store, rice));
    await until(() => asked.length == 1);
    expect(_Model.heard, ['tags of rice', 'rice']);
    model!.go.complete();
    await until(() => asked.length == 2);
    expect(_Model.heard.skip(2), ['tags of mills', 'mills']);
    model!.go.complete();
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
  });

  test('from the length its reader has said, and any that is asked for', () async {
    (await ListeningPrefs.load(tmp.path)).summariesFrom = 1650;
    final rice = await article('rice');
    expect(rice.wordCount, inInclusiveRange(1200, 1649));
    await jobs.summariseNew(store, rice);
    expect(asked, isEmpty);
    expect((await jobs.read(store, rice.id))!.tags, ['Science']);
    unawaited(jobs.summarise(store, rice));
    await until(() => asked.length == 1);
    model!.go.complete();
    await until(() => jobs.activeId == null);
    expect((await jobs.read(store, rice.id))!.summary, 'What it says.');
  });

  test('that length is kept, and only one that is offered', () {
    expect(ListeningPrefs.fromJson(ListeningPrefs(summariesFrom: 2475).toJson()).summariesFrom, 2475);
    expect(ListeningPrefs().toJson().containsKey('summariesFrom'), isFalse);
    expect(ListeningPrefs.fromJson({'summariesFrom': 7}).summariesFrom, 1200);
  });

  testWidgets('in the menu: each with how far it is, a way out, and then what to do of short ones', (tester) async {
    Future<void> settle([bool Function()? ready]) async {
      // Ready for a while, not just come: what opens takes a moment to, and a
      // tap on it before that is lost.
      var been = 0;
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
        been = ready == null || ready() ? been + 1 : 0;
        if (been > 8) return;
      }
      fail('never came');
    }

    bool there(String text) => find.text(text).evaluate().isNotEmpty;
    LibraryEntry? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          SummariesPanel(
            store: store,
            jobs: jobs,
            heading: const Text('Summaries'),
            foot: const Divider(),
            onOpen: (e) => opened = e,
          ),
        ]),
      ),
    ));
    await settle();
    expect(there('Summaries'), isFalse, reason: 'nothing is being summarised');

    late List<LibraryEntry> all;
    await tester.runAsync(() async {
      await ListeningPrefs.load(tmp.path);
      all = [for (final what in ['rice', 'mills', 'boats', 'wells', 'looms', 'forges', 'kilns']) await article(what)];
      for (final e in all) {
        unawaited(jobs.summariseNew(store, e));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await settle(() => there('On rice') && there('3 more'));
    expect(there('Summaries'), isTrue);
    expect(find.byType(Progress), findsOneWidget);
    expect(find.text('Waiting'), findsNWidgets(3));
    expect(there('On looms'), isFalse);
    await tester.tap(find.text('3 more'));
    await settle(() => there('On kilns'));
    await tester.tap(find.text('On mills'));
    await tester.pump();
    expect(opened?.id, all[1].id);

    Future<void> cancel(String title) async {
      final row = find.ancestor(of: find.text(title), matching: find.byType(Row)).first;
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Cancel this summary')));
      await settle(() => !there(title));
    }

    // A short one that waits has only its tags to come: not listed.
    await tester.runAsync(() async => unawaited(jobs.summariseNew(store, await article('notes', words: 300))));
    await settle();
    expect(jobs.line, hasLength(8));
    expect(there('On notes'), isFalse);

    await cancel('On mills');
    await cancel('On rice');
    // The next is begun, once all have their tags.
    await settle(() => asked.length == 2);
    expect(find.textContaining('You cancelled'), findsNothing);
    await cancel('On kilns');
    await settle(() => find.textContaining('You cancelled 3 of the last 3').evaluate().isNotEmpty);
    expect(find.textContaining('under 10 min'), findsOneWidget);
    await tester.ensureVisible(find.text('Only longer ones'));
    await tester.tap(find.text('Only longer ones'));
    await settle(() => find.textContaining('You cancelled').evaluate().isEmpty);
    expect(ListeningPrefs.loaded!.summariesFrom, 1650);

    // The one being written ends; those that waited have their tags alone.
    await tester.runAsync(() async => model!.go.complete());
    await settle(() => jobs.line.isEmpty && !there('Summaries'));
    expect(asked.toSet(), {'rice', 'boats'});
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
