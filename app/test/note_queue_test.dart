// Notes on the app sent on as issues of the reader's own private project: what
// is sent, never to a public one, never twice, waiting while it cannot go; and
// the pages that set it up and send a report. GitHub is a server on this
// machine.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/note_queue.dart';
import 'package:tomevoice_spike/note_queue_screen.dart';
import 'package:tomevoice_spike/problem_notes.dart';
import 'package:tomevoice_spike/problem_report.dart';
import 'package:tomevoice_spike/secrets.dart';

const _madeUp = 'made-up-key-for-tests-0123456789';

/// GitHub, as far as it is asked.
class _Hub {
  late final HttpServer _server;
  final asked = <String>[];
  final issues = <Map<String, Object?>>[];
  final files = <String, Uint8List>{};
  bool private = true, hasIssues = true;

  /// What it answers to a path that has this in it, instead of doing it; or
  /// after having done it, its answer lost.
  final refuses = <String, int>{};
  bool losesAnswer = false;

  Uri get home => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((r) async {
      final body = await utf8.decoder.bind(r).join();
      final path = r.uri.path;
      asked.add('${r.method} $path');
      Future<void> say(int status, Object? what) async {
        r.response.statusCode = status;
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(what));
        await r.response.close();
      }

      if (r.headers.value('authorization') != 'Bearer $_madeUp') return say(401, {});
      for (final e in refuses.entries) {
        if ('${r.method} $path'.contains(e.key)) return say(e.value, {});
      }
      if (path == '/repos/ada/gate-notes') {
        return say(200, {'private': private, 'has_issues': hasIssues, 'default_branch': 'main'});
      }
      if (path == '/repos/ada/gate-notes/issues' && r.method == 'GET') {
        return say(200, issues.reversed.toList());
      }
      if (path == '/repos/ada/gate-notes/issues' && r.method == 'POST') {
        issues.add({...jsonDecode(body) as Map<String, Object?>, 'number': issues.length + 1});
        if (losesAnswer) {
          final socket = await r.response.detachSocket(writeHeaders: false);
          socket.destroy();
          return;
        }
        return say(201, issues.last);
      }
      if (path.startsWith('/repos/ada/gate-notes/contents/') && r.method == 'PUT') {
        if (files.containsKey(path)) return say(422, {});
        files[path] = base64Decode((jsonDecode(body) as Map)['content'] as String);
        return say(201, {});
      }
      return say(404, {});
    });
  }

  Future<void> stop() => _server.close(force: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late _Hub hub;
  late NoteQueue queue;
  final notes = ProblemNotes.instance;

  setUp(() async {
    HttpOverrides.global = null;
    tmp = Directory.systemTemp.createTempSync('anagnost_queue');
    notes.reset();
    await notes.attach(tmp);
    hub = _Hub();
    await hub.start();
    queue = NoteQueue(home: hub.home, rest: (_) => const Duration(days: 1));
  });

  tearDown(() async {
    queue.dispose();
    notes.reset();
    await hub.stop();
    tmp.deleteSync(recursive: true);
  });

  Future<void> connect() => queue.connect(tmp, 'https://github.com/ada/gate-notes', ' $_madeUp ');

  test('a project is named by its owner and name, or by its address', () {
    expect(NoteQueue.projectOf(' ada/gate-notes '), 'ada/gate-notes');
    expect(NoteQueue.projectOf('https://github.com/ada/gate.notes.git'), 'ada/gate.notes');
    expect(NoteQueue.projectOf('github.com/ada/gate-notes/issues/3'), 'ada/gate-notes');
    expect(NoteQueue.projectOf('gate-notes'), isNull);
  });

  test('a note goes as an issue: words, page, picture and log, and is known by its number', () async {
    await connect();
    await notes.add('The bar covers the last line.\nOn every page.',
        where: 'Reader, The mill', version: '1.6.0', picture: Uint8List.fromList([1, 2, 3]), log: 'None.', waiting: true);
    await queue.send();
    final n = notes.notes.single;
    expect((n.waiting, n.issue, n.log), (false, 1, ''));
    final issue = hub.issues.single;
    expect(issue['title'], 'The bar covers the last line.');
    final id = NoteQueue.idOf(n);
    expect(
        issue['body'],
        allOf(contains('On every page.'), contains('- Reader, The mill'), contains('- Anagnost 1.6.0'), contains('None.'),
            contains('https://github.com/ada/gate-notes/blob/main/pictures/$id.png?raw=true')));
    expect(hub.files['/repos/ada/gate-notes/contents/pictures/$id.png'], [1, 2, 3]);
    // Kept, also after a restart, and not sent again.
    await notes.attach(tmp);
    expect(notes.notes.single.issue, 1);
    await queue.send();
    await queue.sendAll();
    expect(hub.issues, hasLength(1));
  });

  test('a public project is refused when it is named, and when it has become one', () async {
    hub.private = false;
    await expectLater(connect(), throwsA(isA<NoteQueueProblem>().having((e) => e.message, 'message', contains('is public'))));
    expect(queue.connected, isFalse);
    hub.private = true;
    await connect();
    await notes.add('Something.', waiting: true);
    hub.private = false;
    hub.asked.clear();
    await queue.send();
    expect(hub.asked, ['GET /repos/ada/gate-notes'], reason: 'nothing is sent there');
    expect(queue.problem!.message, contains('is public'));
    expect(queue.waiting, 1);
  });

  test('with no connection it waits, and goes later, the oldest first', () async {
    await connect();
    hub.refuses['GET /repos/ada/gate-notes'] = 503;
    await notes.add('One.', waiting: true);
    await queue.send();
    await notes.add('Two.', waiting: true);
    expect((queue.waiting, queue.problem!.passing), (2, true));
    hub.refuses.clear();
    await queue.send();
    expect([for (final i in hub.issues) i['title']], ['One.', 'Two.']);
    expect(queue.problem, isNull);
  });

  test('one whose answer was lost is looked for, and not sent twice', () async {
    await connect();
    await notes.add('Once only.', picture: Uint8List.fromList([1]), waiting: true);
    hub.losesAnswer = true;
    await queue.send();
    expect((notes.notes.single.waiting, notes.notes.single.tried), (true, true));
    hub.losesAnswer = false;
    await notes.attach(tmp);
    await queue.send();
    expect(hub.issues, hasLength(1));
    expect((notes.notes.single.issue, notes.notes.single.waiting), (1, false));
  });

  test('without leave to add files it goes without its picture', () async {
    await connect();
    hub.refuses['PUT '] = 403;
    await notes.add('No picture.', picture: Uint8List.fromList([1]), waiting: true);
    await queue.send();
    expect(hub.issues.single['body'], isNot(contains('pictures/')));
  });

  test('a key that is refused, or not let in, is said so and not kept', () async {
    await expectLater(queue.connect(tmp, 'ada/gate-notes', 'another-made-up-key-012345'),
        throwsA(isA<NoteQueueProblem>().having((e) => e.status, 'status', 401)));
    hub.refuses['/issues'] = 403;
    await expectLater(connect(), throwsA(isA<NoteQueueProblem>().having((e) => e.message, 'message', contains('“Issues”'))));
    expect((await Secrets.of(tmp))['notes-key'], isNull);
  });

  test('with no key nothing is sent; those from before go only when asked; forgetting the key keeps them', () async {
    await notes.add('From before.');
    await queue.send();
    await connect();
    await queue.send();
    expect(hub.issues, isEmpty);
    expect(queue.unsent, 1);
    await queue.sendAll();
    expect(hub.issues, hasLength(1));
    await queue.disconnect();
    expect((await Secrets.of(tmp))['notes-key'], isNull);
    await notes.add('After.', waiting: true);
    await queue.send();
    expect((hub.issues.length, queue.waiting), (1, 1));
  });

  test('a long first line is cut at a word', () {
    final title = NoteQueue.titleOf(ProblemNote(at: DateTime(2027), words: 'word ' * 40));
    expect(title.length, lessThan(82));
    expect(title, endsWith('word…'));
  });

  Future<void> io(WidgetTester tester, bool Function() until) async {
    for (var i = 0; i < 150 && !until(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('it is set up on its page, and what is wrong is said there', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: NoteQueueScreen(root: tmp, queue: queue)));
    await tester.enterText(find.byKey(const Key('notes-project')), 'ada/other');
    await tester.enterText(find.byKey(const Key('notes-key')), _madeUp);
    await tester.scrollUntilVisible(find.text('Connect'), 120, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await io(tester, () => find.textContaining('finds no project').evaluate().isNotEmpty);
    expect(find.textContaining('finds no project “ada/other”'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('notes-project')), 'ada/gate-notes');
    await tester.scrollUntilVisible(find.text('Connect'), 120, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await io(tester, () => queue.connected);
    expect(find.text('ada/gate-notes'), findsOneWidget);
    expect(find.byKey(const Key('notes-key')), findsNothing);
  });

  testWidgets('a report is sent from its own page, with the notes from before', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final report = problemReport(version: '1.6.0', errors: const []);
    await tester.runAsync(() async {
      await notes.add('From before.');
      await connect();
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
                context: context, isScrollControlled: true, builder: (_) => ProblemReportSheet(report: report, queue: queue)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Send puts both in ada/gate-notes.'), findsOneWidget);
    expect(find.text('With the app note not sent yet'), findsOneWidget);
    // With the keyboard up there is still room for all of it.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.enterText(find.byKey(const Key('report-words')), 'It closed by itself.');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Send'));
    await io(tester, () => hub.issues.length == 2 && queue.waiting == 0 && !queue.sending);
    expect({for (final i in hub.issues) i['title']}, {'From before.', 'It closed by itself.'});
    final sent = hub.issues.firstWhere((i) => i['title'] == 'It closed by itself.');
    expect(sent['body'], contains('### This phone'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 12));
  });
}
