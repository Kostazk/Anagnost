// Summaries written online, on the reader's own key: at once, charger or not,
// and by the phone when the service cannot do it. What is on a secret shelf
// is never sent, nor anything unless they chose it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/ai/ai_client.dart';
import 'package:tomevoice_spike/ai/ai_keys.dart';
import 'package:tomevoice_spike/ai/ai_router.dart';
import 'package:tomevoice_spike/ai/memory/chapter_notes.dart' show NotesFormatException;
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/article_models_screen.dart';
import 'package:tomevoice_spike/charger.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/local_article_model.dart';
import 'package:tomevoice_spike/online_article_model.dart';
import 'package:tomevoice_spike/prefs.dart';

/// Stands in for the phone's models. With [slow] set its summaries wait
/// until the model is closed.
class _Phone implements ArticleModelSession {
  _Phone(this.said, this.slow);
  final List<String> said;
  final bool Function() slow;
  final _closed = Completer<void>()..future.ignore();

  @override
  Future<int> tokens(String text) async => countWords(text) * 3;

  @override
  Future<Map<String, dynamic>> complete(String system, String body, Map<String, Object?> schema,
      {int most = 384, void Function(double part)? progress}) async {
    if (!(schema['properties']! as Map).containsKey('summary')) {
      said.add('tags');
      return {'tags': <String>['Science']};
    }
    said.add('summary');
    if (slow()) {
      await _closed.future;
      throw StateError('Closed.');
    }
    return {'title': 'A title', 'summary': 'The phone says.', 'tags': <String>[]};
  }

  @override
  Future<void> close() async {
    if (!_closed.isCompleted) _closed.complete();
  }
}

/// Stands in for a service: what it was sent, and what it answers.
class _Service extends AiClient {
  final sent = <String>[];

  /// The model each of them was for.
  final to = <String>[];
  late FutureOr<String> Function(String body) answer = summary;

  /// With a heading for each of the parts [body] is marked in, if it is.
  static String summary(String body) => jsonEncode({
        'title': 'A title',
        'summary': 'The service says.',
        'tags': <String>[],
        if (RegExp(r'\[Part (\d+)\]').allMatches(body) case final parts when parts.isNotEmpty)
          'headings': [for (final p in parts) 'What part ${p[1]} says'],
      });

  @override
  Future<AiReply> chat(AiEndpoint at, List<Map<String, Object?>> messages,
      {List<AiTool> tools = const [],
      bool json = false,
      int? maxTokens,
      double? temperature,
      void Function(String piece)? onText,
      bool Function()? stopped}) async {
    final body = messages[1]['content']! as String;
    sent.add(body);
    to.add(at.model);
    return AiReply(text: await answer(body), usage: const AiUsage(input: 4000, output: 90), finish: 'stop');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late LibraryStore store;
  late Charger charger;
  late _Service service;
  late List<String> phone;
  var slow = false;
  final ring = AiRing.instance;

  AiKey key({Map<AiJob, String> models = const {AiJob.summariser: 'small'}}) => AiKey(
      id: 'k', provider: AiProvider.custom, label: 'Mine', baseUrl: 'https://ai.test/v1', secret: 'made-up', models: models);

  setUp(() async {
    ListeningPrefs.reset();
    ring.reset();
    tmp = Directory.systemTemp.createTempSync('tv_online');
    store = LibraryStore(tmp);
    charger = Charger(false);
    service = _Service();
    phone = [];
    slow = false;
    (await ListeningPrefs.load(tmp.path)).summariesOnline = true;
    await ring.put(key());
  });

  tearDown(() {
    ListeningPrefs.reset();
    ring.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  ArticleMetadataJobs made({bool writes = true}) => ArticleMetadataJobs.forTests(
        ({required bool tags}) async => _Phone(phone, () => slow),
        charger: charger,
        writes: writes,
        router: AiRouter(client: service, pause: Duration.zero),
      );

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

  Future<String> summaryOf(ArticleMetadataJobs jobs, LibraryEntry e) async => (await jobs.read(store, e.id))?.summary ?? '';

  test('a long article is summarised at once, off the charger, in one go, and its tags stay with the phone', () async {
    final jobs = made();
    final rice = await article('rice', paragraphs: 150);
    await jobs.summariseNew(store, rice);
    expect(await summaryOf(jobs, rice), 'The service says.');
    expect((await jobs.read(store, rice.id))!.tags, ['Science']);
    expect(phone, ['tags']);
    expect(service.sent, hasLength(1));
    expect(store.hasArticleParts(rice.id), isTrue, reason: 'its chapters are called what the service called them');
    expect(service.sent.single, allOf(contains('On rice'), contains('paragraph 0.'), contains('paragraph 149.')));
    expect(jobs.line, isEmpty);
    final log = ring.log.single;
    expect((log.job, log.about, log.model, log.input), (AiJob.summariser, 'On rice', 'small', 4000));
    expect(ring.today('k').total, 4090);
  });

  test('a short one is not sent: its tags are all it gets', () async {
    final jobs = made();
    await jobs.summariseNew(store, await article('notes', paragraphs: 5));
    expect(phone, ['tags']);
    expect(service.sent, isEmpty);
  });

  test('nothing is sent unless it was chosen, or without a key for it', () async {
    final rice = await article('rice'), mills = await article('mills');
    ListeningPrefs.loaded!.summariesOnline = false;
    final jobs = made();
    await jobs.summariseNew(store, rice);
    expect(jobs.forCharger(rice.id), isTrue);
    ListeningPrefs.loaded!.summariesOnline = true;
    await ring.put(key(models: const {AiJob.talker: 'big'}));
    await jobs.summariseNew(store, mills);
    expect(jobs.forCharger(mills.id), isTrue);
    expect(service.sent, isEmpty);
    charger.value = true;
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(await summaryOf(jobs, rice), 'The phone says.');
    expect(service.sent, isEmpty);
  });

  test('what is on a secret shelf is never sent: the phone writes it, or nobody', () async {
    final rice = await article('rice');
    final shelf = await store.addCategory('Locked', secret: true);
    await store.moveBooks({rice.id}, shelf.id);
    LibraryStore.secretOpen.value = true;
    addTearDown(() => LibraryStore.secretOpen.value = false);
    final entry = (await store.index(all: true)).entries.single;
    expect(store.isSecret(rice.id), isTrue);

    final jobs = made();
    await jobs.summariseNew(store, entry);
    expect(jobs.forCharger(rice.id), isTrue);
    await jobs.summarise(store, entry);
    expect(await summaryOf(jobs, rice), 'The phone says.');

    final bare = made(writes: false);
    await bare.read(store, rice.id);
    expect(bare.canWrite(rice.id), isFalse);
    await bare.summarise(store, entry);
    expect(service.sent, isEmpty);
  });

  test('a key that is refused leaves it to the phone, as before, and says why', () async {
    service.answer = (_) => throw const AiError(AiFailure.refused, 'No such key', status: 401);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(jobs.forCharger(rice.id), isTrue);
    expect(jobs.failedId, isNull);
    expect(jobs.serviceProblem, contains('No such key'));
    charger.value = true;
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(await summaryOf(jobs, rice), 'The phone says.');
    expect(service.sent, hasLength(1));
  });

  test('a key whose quota is spent leaves it to the phone, and its page says why', () async {
    service.answer = (_) =>
        throw const AiError(AiFailure.quota, 'Enough for now', status: 429, retryAfter: Duration(hours: 1));
    slow = true;
    final jobs = made();
    final rice = await article('rice');
    unawaited(jobs.summarise(store, rice));
    await until(() => phone.contains('summary'));
    expect(jobs.whyOnPhone(rice.id), contains('Enough for now'));
    expect(jobs.serviceProblem, contains('quota'));
    await jobs.leaveOut(store, rice.id);
    await until(() => jobs.activeId == null);

    // The next finds the key resting: what put it to rest is still said.
    slow = false;
    final maize = await article('maize');
    await jobs.summarise(store, maize);
    expect(await summaryOf(jobs, maize), 'The phone says.');
    expect(service.sent, hasLength(1));
    expect(jobs.serviceProblem, contains('Enough for now'));
  });

  test('a key with no credit left is not waited for', () async {
    service.answer = (_) => throw const AiError(AiFailure.quota, 'Nothing left',
        status: 429, retryAfter: Duration(minutes: 30), unpaid: true);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summarise(store, rice);
    expect(await summaryOf(jobs, rice), 'The phone says.');
    expect(service.sent, hasLength(1));
    expect(jobs.serviceProblem, contains('no credit left'));
  });

  test('why a service did not write it, in words', () {
    String why(AiError? last, [DateTime? until]) => whyNotOnline(AiResting(AiJob.summariser, until, last: last));
    expect(why(const AiError(AiFailure.network, 'errno 7')), 'The service could not be reached.');
    expect(why(const AiError(AiFailure.server, 'Late', slow: true)), 'The service took too long to answer.');
    expect(why(const AiError(AiFailure.server, 'Overloaded')), 'The service failed: Overloaded');
    expect(why(const AiError(AiFailure.request, 'No such model')), contains('No such model'));
    expect(why(const AiError(AiFailure.quota, 'Go to https://ai.test', unpaid: true)),
        allOf(contains('no credit left'), isNot(contains('http'))));
    expect(why(null), contains('No key'));
    expect(why(null, DateTime(2027)), contains('resting'));
  });

  test('an answer that is none is asked for again, and then it is the phone that writes', () async {
    service.answer = (_) => 'I would rather talk about something else.';
    final jobs = made();
    final rice = await article('rice');
    await jobs.summarise(store, rice);
    expect(service.sent, hasLength(2));
    expect(await summaryOf(jobs, rice), 'The phone says.');
  });

  test('with no model on the phone it waits for the service, and is written when that can be asked', () async {
    service.answer = (_) =>
        throw const AiError(AiFailure.quota, 'Enough for now', status: 429, retryAfter: Duration(hours: 1));
    final jobs = made(writes: false);
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(jobs.line, [rice.id]);
    expect(jobs.forService(rice.id), isTrue);
    expect(jobs.forCharger(rice.id), isFalse);
    expect(jobs.serviceBack!.isAfter(DateTime.now().add(const Duration(minutes: 55))), isTrue);
    expect(jobs.failedId, isNull);
    expect((await jobs.read(store, rice.id))!.tags, ['Science']);

    service.answer = _Service.summary;
    ring.cleared('k');
    jobs.placeChanged();
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(await summaryOf(jobs, rice), 'The service says.');
    expect(phone, ['tags'], reason: 'chosen once');
  });

  test('a key that rests a moment is waited for', () async {
    var asked = 0;
    service.answer = (body) => ++asked == 1
        ? throw const AiError(AiFailure.quota, 'So many a minute', status: 429, retryAfter: Duration(milliseconds: 300))
        : _Service.summary(body);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(await summaryOf(jobs, rice), 'The service says.');
    expect(phone, ['tags']);
  });

  test('Online chosen while the phone is minutes into one: it is written online instead', () async {
    ListeningPrefs.loaded!.summariesOnline = false;
    charger.value = true;
    slow = true;
    final jobs = made();
    final rice = await article('rice');
    unawaited(jobs.summariseNew(store, rice));
    await until(() => phone.contains('summary'));
    ListeningPrefs.loaded!.summariesOnline = true;
    jobs.placeChanged();
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(await summaryOf(jobs, rice), 'The service says.');
    expect(service.sent, hasLength(1));
  });

  test('cancelled while the service writes, nothing is kept of it', () async {
    final held = Completer<String>();
    service.answer = (_) => held.future;
    final jobs = made();
    final rice = await article('rice');
    unawaited(jobs.summariseNew(store, rice));
    await until(() => service.sent.isNotEmpty);
    expect(jobs.phase, 'Writing the summary online…');
    expect(jobs.forCharger(rice.id), isFalse);
    await jobs.leaveOut(store, rice.id);
    held.complete(_Service.summary(service.sent.single));
    await until(() => jobs.activeId == null);
    expect(await summaryOf(jobs, rice), isEmpty);
    expect(phone, ['tags']);
  });

  /// So long that it goes in parts.
  Future<LibraryEntry> longOne(String what) => article(what, paragraphs: 700);

  test('back to the phone while the service writes: no more of it is sent', () async {
    final held = Completer<String>();
    service.answer = (_) => held.future;
    final jobs = made();
    final rice = await longOne('rice');
    unawaited(jobs.summariseNew(store, rice));
    await until(() => service.sent.isNotEmpty);
    ListeningPrefs.loaded!.summariesOnline = false;
    jobs.placeChanged();
    held.complete(_Service.summary(service.sent.single));
    await until(() => jobs.activeId == null && jobs.forCharger(rice.id));
    expect(service.sent, hasLength(1));
    expect(jobs.whyOnPhone(rice.id), isNull, reason: 'it was their wish');
    charger.value = true;
    await until(() => jobs.line.isEmpty && jobs.activeId == null);
    expect(await summaryOf(jobs, rice), 'The phone says.');
    expect(service.sent, hasLength(1));
  });

  test('a long one goes in parts, and none after it is put on a secret shelf', () async {
    final jobs = made();
    final maize = await longOne('maize');
    await jobs.summariseNew(store, maize);
    expect(service.sent.length, greaterThan(1));
    service.sent.clear();

    final held = Completer<String>();
    service.answer = (_) => held.future;
    final rice = await longOne('rice');
    unawaited(jobs.summariseNew(store, rice));
    await until(() => service.sent.isNotEmpty);
    final shelf = await store.addCategory('Locked', secret: true);
    await store.moveBooks({rice.id}, shelf.id);
    held.complete(_Service.summary(service.sent.single));
    await until(() => jobs.activeId == null && !jobs.line.contains(rice.id) || jobs.forCharger(rice.id));
    expect(service.sent, hasLength(1));
    expect(await summaryOf(jobs, rice), isEmpty);
  });

  test('a router sends nothing it may not, to the next key either', () async {
    await ring.put(const AiKey(
        id: 'k2', provider: AiProvider.custom, label: 'Other', baseUrl: 'https://b.test/v1', secret: 'made-up',
        models: {AiJob.summariser: 'other'}));
    var may = true;
    service.answer = (_) {
      may = false;
      throw const AiError(AiFailure.server, 'Down', status: 500);
    };
    final router = AiRouter(client: service, pause: Duration.zero);
    await expectLater(
        router.chat(AiJob.summariser, [aiMessage('system', 'x'), aiMessage('user', 'y')], maySend: () => may),
        throwsA(isA<AiHeldBack>()));
    expect(service.to, ['small']);
  });

  test('a service that is too slow is asked three times at most, and then it is the phone that writes', () async {
    service.answer = (_) => throw const AiError(AiFailure.server, 'Late', slow: true);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(service.sent, hasLength(1), reason: 'not again at once');
    for (var i = 0; i < 4; i++) {
      ring.cleared('k');
      await jobs.resume(store);
    }
    expect(service.sent, hasLength(3));
    expect(jobs.forCharger(rice.id), isTrue);
    expect(jobs.whyOnPhone(rice.id), contains('too long'));
  });

  test('and with no model on the phone it is let go, and says why', () async {
    service.answer = (_) => throw const AiError(AiFailure.server, 'Late', slow: true);
    final jobs = made(writes: false);
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    for (var i = 0; i < 4; i++) {
      ring.cleared('k');
      await jobs.resume(store);
    }
    expect(service.sent, hasLength(3));
    expect(jobs.line, isEmpty);
    expect(jobs.failedId, rice.id);
    expect(jobs.error, contains('too long'));
  });

  test('why the phone is to write it is said of one that waits for the charger', () async {
    service.answer = (_) => throw const AiError(AiFailure.refused, 'No such key', status: 401);
    final jobs = made();
    final rice = await article('rice');
    await jobs.summariseNew(store, rice);
    expect(jobs.whyOnPhone(rice.id), contains('No such key'));

    // A model it has not got: the key is not at fault, and stays.
    await ring.put(key());
    service.answer = (_) => throw const AiError(AiFailure.request, 'No such model', status: 404);
    final maize = await article('maize');
    await jobs.summariseNew(store, maize);
    expect(jobs.whyOnPhone(maize.id), contains('No such model'));

    // The app opened again: the key is still refused.
    await ring.refuse('k', 'Not yours');
    final again = made();
    await again.resume(store);
    expect(again.whyOnPhone(rice.id), contains('Not yours'));
  });

  test('what waits and would be sent is counted, but for what never is', () async {
    ListeningPrefs.loaded!.summariesOnline = false;
    final jobs = made();
    final rice = await article('rice'), maize = await article('maize');
    await jobs.summariseNew(store, rice);
    await jobs.summariseNew(store, maize);
    expect(await jobs.toSend(store), (articles: 2, words: rice.wordCount + maize.wordCount));
    final shelf = await store.addCategory('Locked', secret: true);
    await store.moveBooks({maize.id}, shelf.id);
    expect(await jobs.toSend(store), (articles: 1, words: rice.wordCount));
    expect(service.sent, isEmpty);
  });

  group('what a service answers', () {
    final schema = articleMetadataSchema(const ['Science', 'Law'], parts: 3);

    test('is held to the shape it was asked in', () {
      final out = fitted({
        'title': ' A title ',
        'summary': 'It says so.',
        'tags': ['Science', 'Made up', 7],
        'headings': ['One', 'Two', 'Three', 'Four'],
        'more': 'of it',
      }, schema);
      expect(out, {
        'title': 'A title',
        'summary': 'It says so.',
        'tags': ['Science'],
        'headings': ['One', 'Two', 'Three'],
      });
      expect(() => fitted({'title': 'A title', 'tags': <String>[]}, schema), throwsA(isA<NotesFormatException>()));
    });

    test('with a heading too few is asked for again, and then goes without them', () {
      final short = {
        'title': 'A title',
        'summary': 'It says so.',
        'tags': <String>[],
        'headings': ['One', 'Three'],
      };
      expect(() => fitted(short, schema), throwsA(isA<NotesFormatException>()));
      expect(fitted(short, schema, last: true)['headings'], ['', '', '']);
    });

    test('Greek counts for more than English of the same length', () async {
      final session = OnlineArticleSession(AiRouter(client: service));
      expect(await session.tokens('word ' * 40), 50);
      expect(await session.tokens('λέξη ' * 40), greaterThan(80));
    });
  });

  test('the choice is kept', () {
    final prefs = ListeningPrefs();
    expect(prefs.summariesOnline, isFalse);
    prefs.summariesOnline = true;
    expect(ListeningPrefs.fromJson(prefs.toJson()).summariesOnline, isTrue);
  });

  testWidgets('Online is chosen in Settings, with the model a key has for memories', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      ListeningPrefs.loaded!.summariesOnline = false;
      await ring.put(key(models: const {AiJob.builder: 'cheap-one'}));
    });
    // What waits is read from the library first, and what comes after it
    // needs real time too.
    Future<void> tapAndWait(Finder what) async {
      await tester.runAsync(() async {
        await tester.tap(what);
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(MaterialApp(home: ArticleModelsScreen(store: store, jobs: made())));
    await tester.pumpAndSettle();
    expect(find.textContaining('no article is sent anywhere'), findsOneWidget);
    expect(find.text('Mine'), findsNothing);
    await tapAndWait(find.text('Online').first);
    expect(find.textContaining('written by cheap-one, with your key "Mine"'), findsOneWidget);
    await tapAndWait(find.text('Cancel'));
    expect(ListeningPrefs.loaded!.summariesOnline, isFalse);
    await tapAndWait(find.text('Online').first);
    await tapAndWait(find.text('Write online'));
    expect(ListeningPrefs.loaded!.summariesOnline, isTrue);
    expect(find.textContaining('is sent to the next'), findsNothing);
    expect(find.text('Mine'), findsOneWidget);
    expect(find.textContaining('cheap-one'), findsOneWidget);
    expect(find.textContaining('is sent to the service'), findsOneWidget);
    expect(ring.forJob(AiJob.builder).single.models[AiJob.builder], 'cheap-one');

    // Its sheet has the one model.
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.text('Summaries'), findsWidgets);
    expect(find.text('Talking'), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(ring.keys.single.models, {AiJob.builder: 'cheap-one', AiJob.summariser: 'cheap-one'});

    await tester.runAsync(() => ring.put(const AiKey(
        id: 'k2', provider: AiProvider.custom, label: 'Second', baseUrl: 'https://b.test/v1', secret: 'made-up',
        models: {AiJob.summariser: 'other'})));
    await tester.pumpAndSettle();
    expect(find.textContaining('is sent to the next: Second'), findsOneWidget);

    await tester.tap(find.text('On the phone').first);
    await tester.pumpAndSettle();
    expect(ListeningPrefs.loaded!.summariesOnline, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
