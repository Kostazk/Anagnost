// A summary that comes by itself waits until the phone charges: its tags do
// not, nor one its reader asks for, and one taken off the charger half way
// goes on from there.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/charger.dart';
import 'package:tomevoice_spike/keep_alive.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/local_article_model.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/summaries_panel.dart';

/// The phone's charger, and what Android is told waits for it.
class _Charger extends Charger {
  _Charger(super.value);
  final told = <bool>[];

  /// What the phone says when it is asked, if that is another.
  bool? really;

  @override
  Future<void> look() async => value = really ?? value;

  @override
  Future<void> summariesWait(bool any) async => told.add(any);
}

/// Stands in for the models: "tags of rice", "rice 1", "rice 2"… are what it
/// has answered. An answer in [slow] waits until the model is closed.
class _Model implements ArticleModelSession {
  _Model(this.said, this.slow);
  final List<String> said;
  final Set<String> slow;
  final _closed = Completer<void>()..future.ignore();

  @override
  Future<int> tokens(String text) async => countWords(text) * 3;

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema,
      {int most = 384, void Function(double part)? progress}) async {
    if (!(schema['properties']! as Map).containsKey('summary')) {
      said.add('tags of ${RegExp(r'About (\w+)').firstMatch(body)![1]}');
      return {'tags': <String>['Science']};
    }
    final first = RegExp(r'About (\w+) in paragraph (\d+)').firstMatch(body);
    final what = first == null ? 'all' : '${first[1]} from ${first[2]}';
    if (slow.contains(what)) {
      said.add('$what…');
      await _closed.future;
      throw StateError('Closed.');
    }
    said.add(what);
    return {'title': 'A title', 'summary': 'What it says.', 'tags': <String>[]};
  }

  @override
  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// Android's service, which it starts only with [may].
class _Service implements KeepAlivePlatform {
  _Service(this.may);
  final bool may;
  var stopped = 0;

  @override
  Future<bool> show(KeepAliveNotice notice) async => may;

  @override
  Future<void> stop() async => stopped++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late _Charger charger;
  late List<String> said;
  late Set<String> slow;

  setUp(() {
    ListeningPrefs.reset();
    tmp = Directory.systemTemp.createTempSync('tv_charger');
    store = LibraryStore(tmp);
    charger = _Charger(false);
    said = [];
    slow = {};
  });

  tearDown(() {
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  ArticleMetadataJobs made({LongJobs? keep}) =>
      ArticleMetadataJobs.forTests(({required bool tags}) async => _Model(said, slow), charger: charger, keep: keep);

  /// An article about [what], in [paragraphs] of about 40 words.
  Future<LibraryEntry> article(String what, {int paragraphs = 35}) async {
    final page = [
      for (var p = 0; p < paragraphs; p++) '<p>About $what in paragraph $p. ${'It says what it has to say here. ' * 5}</p>',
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

  Map<String, Object?> queue() =>
      Map<String, Object?>.from(jsonDecode(File('${tmp.path}/article-queue.json').readAsStringSync()) as Map);

  test('literature gets its tags and no summary, unless one is asked for', () async {
    final jobs = made();
    charger.value = true;
    final story = await article('harbour');
    await store.setLiterature({story.id}, true);
    await jobs.summariseNew(store, story.copyWith(literature: true));
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(said, ['tags of harbour']);
    expect((await jobs.read(store, story.id))!.summary, isEmpty);
    await jobs.summarise(store, story.copyWith(literature: true));
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect((await jobs.read(store, story.id))!.summary, 'What it says.');
  });

  test('off the charger an article gets its tags, and on it its summary', () async {
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(said, ['tags of rice']);
    expect((await jobs.read(store, rice.id))!.tags, ['Science']);
    expect(jobs.forCharger(rice.id), isTrue);
    expect(jobs.activeId, isNull);
    expect(jobs.paused, isFalse);
    expect(queue(), {rice.id: 0});
    expect(charger.told, [true]);

    // Another, and one too short for a summary; the first is not read again.
    await jobs.summariseNew(store, await article('mills'));
    await jobs.summariseNew(store, await article('notes', paragraphs: 5));
    expect(said, ['tags of rice', 'tags of mills', 'tags of notes']);
    expect(jobs.line, hasLength(2));

    charger.value = true;
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(said.where((s) => s.startsWith('tags')), hasLength(3), reason: 'chosen once');
    expect(said, containsAll(['rice from 0', 'mills from 0']));
    expect((await jobs.read(store, rice.id))!.summary, 'What it says.');
    expect(charger.told, [true, false]);
  });

  test('one its reader asks for is written at once, and the others wait on', () async {
    final jobs = made();
    final rice = await article('rice'), mills = await article('mills');
    await jobs.summariseNew(store, rice);
    await jobs.summariseNew(store, mills);
    expect(jobs.line, [rice.id, mills.id]);
    await jobs.summarise(store, mills);
    expect((await jobs.read(store, mills.id))!.summary, 'What it says.');
    expect(jobs.line, [rice.id]);
    expect(jobs.forCharger(rice.id), isTrue);
    expect(said.where((s) => s.startsWith('rice')), isEmpty);
  });

  test('taken off the charger half way, it stops, and goes on from there', () async {
    final jobs = made();
    final long = await article('rice', paragraphs: 150);
    charger.value = true;
    slow.add('rice from 100');
    // Its parts, by the paragraphs they begin at, as far as the slow one.
    unawaited(jobs.summariseNew(store, long));
    await until(() => said.length >= 2 && jobs.part.value > 0.2);
    final before = [...said];
    charger.value = false;
    await until(() => jobs.activeId == null);
    expect(jobs.forCharger(long.id), isTrue);
    expect(jobs.failedId, isNull);
    expect((await jobs.read(store, long.id))?.summary ?? '', isEmpty);
    final kept = jsonDecode(File('${store.bookDir(long.id)}/article-progress.json').readAsStringSync()) as Map;
    expect(kept['summaries'], isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(jobs.activeId, isNull, reason: 'it is not begun again');

    slow.clear();
    charger.value = true;
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect((await jobs.read(store, long.id))!.summary, 'What it says.');
    final parts = [for (final s in said) if (s.startsWith('rice') && !s.endsWith('…')) s];
    expect(parts.toSet(), hasLength(parts.length), reason: 'no part was read twice');
    expect(before.length, lessThan(said.length));
  });

  test('its reader may have them at any time instead', () async {
    final prefs = await ListeningPrefs.load(tmp.path);
    expect(prefs.summariesOnCharger, isTrue);
    expect(ListeningPrefs.fromJson(prefs.toJson()).summariesOnCharger, isTrue);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(jobs.forCharger(rice.id), isTrue);

    prefs.summariesOnCharger = false;
    expect(ListeningPrefs.fromJson(prefs.toJson()).summariesOnCharger, isFalse);
    jobs.powerChanged();
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect((await jobs.read(store, rice.id))!.summary, 'What it says.');
    expect(charger.told.last, isFalse);
  });

  test('closed and opened off the charger, Android still knows that one waits', () async {
    final rice = await article('rice');
    await made().summariseNew(store, rice);
    charger.told.clear();
    // On it, as far as is known, until the phone is asked.
    charger = _Charger(true)..really = false;
    final jobs = made();
    await jobs.resume(store);
    expect(jobs.forCharger(rice.id), isTrue);
    expect(charger.told, [true], reason: 'and never that none does');
    expect(said, ['tags of rice']);
  });

  test('tags for older articles are chosen while a summary waits', () async {
    final jobs = made();
    final rice = await article('rice'), mills = await article('mills');
    await jobs.summariseNew(store, rice);
    await jobs.tagUntagged(store, {(await store.index()).entries.firstWhere((e) => e.id == mills.id).category!});
    expect(said, ['tags of rice', 'tags of mills']);
    expect(jobs.line, [rice.id]);
  });

  test('left out while it waits, it is not written on the charger either', () async {
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    await jobs.leaveOut(store, rice.id);
    expect(charger.told, [true, false]);
    charger.value = true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(said, ['tags of rice']);
  });

  group('a run Android gives them', () {
    test('ends with none left once they are written, from the start of the app', () async {
      final rice = await article('rice');
      await made().summariseNew(store, rice);
      charger.value = true;
      // The app was closed meanwhile.
      final jobs = made(keep: LongJobs.forTests(_Service(false), inFront: () => false));
      expect(await jobs.onCharger(store), isFalse);
      expect((await jobs.read(store, rice.id))!.summary, 'What it says.');
    });

    test('told it is ending, stops what only it keeps going, for the next', () async {
      final rice = await article('rice');
      charger.value = true;
      slow.add('rice from 0');
      File('${tmp.path}/article-queue.json').writeAsStringSync(jsonEncode({rice.id: 0}));
      final jobs = made(keep: LongJobs.forTests(_Service(false), inFront: () => false));
      final run = jobs.onCharger(store);
      await until(() => said.contains('rice from 0…'));
      jobs.rest();
      expect(await run, isTrue);
      expect(jobs.activeId, isNull);
      expect(queue(), {rice.id: 0}, reason: 'not counted against it');
      slow.clear();
      expect(await jobs.onCharger(store), isFalse);
      expect((await jobs.read(store, rice.id))!.summary, 'What it says.');
    });

    test('ends without stopping them while the app is in front', () async {
      final rice = await article('rice');
      charger.value = true;
      slow.add('rice from 0');
      File('${tmp.path}/article-queue.json').writeAsStringSync(jsonEncode({rice.id: 0}));
      final jobs = made(keep: LongJobs.forTests(_Service(true), inFront: () => true, exempt: () async => true));
      final run = jobs.onCharger(store);
      await until(() => said.contains('rice from 0…'));
      jobs.rest();
      expect(await run, isTrue);
      expect(jobs.activeId, rice.id);
      await jobs.leaveOut(store, rice.id);
      await until(() => jobs.activeId == null);
    });
  });

  testWidgets('the menu says once that they wait for the charger', (tester) async {
    final jobs = made();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          SummariesPanel(store: store, jobs: jobs, heading: const Text('Summaries'), foot: const Divider(), onOpen: (_) {}),
        ]),
      ),
    ));
    late List<LibraryEntry> all;
    await tester.runAsync(() async {
      all = [for (final what in ['rice', 'mills']) await article(what)];
      for (final e in all) {
        await jobs.summariseNew(store, e);
      }
    });
    Future<void> settle(bool Function() ready) async {
      for (var i = 0; i < 300 && !ready(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(ready(), isTrue);
    }

    await settle(() => find.text('On mills').evaluate().isNotEmpty);
    expect(find.text('Waiting for the charger'), findsOneWidget);
    expect(find.text('Waiting'), findsNothing);
    final said = tester.getTopLeft(find.text('Waiting for the charger'));
    expect(said.dy, lessThan(tester.getTopLeft(find.text('On rice')).dy));
    expect(said.dx, tester.getTopLeft(find.text('On rice')).dx);
    await tester.runAsync(() async => charger.value = true);
    await settle(() => find.text('Summaries').evaluate().isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
