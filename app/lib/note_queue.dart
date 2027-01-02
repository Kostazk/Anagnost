import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'problem_notes.dart';
import 'secrets.dart';

// The reader's notes on the app, sent on as issues of a project of their own
// on GitHub: one they name, with a key they made for it. Notes and pictures
// show what they read, so a project anyone can see is refused, each time
// anew. What cannot go now waits on the phone. With no key nothing is sent.

/// Why a note could not go, in words for the reader.
class NoteQueueProblem implements Exception {
  const NoteQueueProblem(this.message, {this.passing = false, this.after, this.status});
  final String message;

  /// Whether it may be over in a while, and when it is to be tried again, if
  /// that was said.
  final bool passing;
  final Duration? after;
  final int? status;

  @override
  String toString() => message;
}

class NoteQueue extends ChangeNotifier {
  /// [home] and [rest] are a test's own: where it is asked, and how long it
  /// waits before the next try.
  NoteQueue({Uri? home, Duration Function(int again)? rest, ProblemNotes? notes})
      : _home = home ?? Uri.parse('https://api.github.com/'),
        _rest = rest ?? ((again) => Duration(minutes: const [2, 10, 30][again.clamp(0, 2)])),
        _notes = notes ?? ProblemNotes.instance;

  static final instance = NoteQueue();

  static const _keyName = 'notes-key', _projectName = 'notes-project';

  final Uri _home;
  final Duration Function(int again) _rest;
  final ProblemNotes _notes;
  Directory? _root;
  String? _key;

  /// "owner/name"; empty when there is none.
  String project = '';

  bool get connected => _key != null && project.isNotEmpty;

  /// What kept the last one from going.
  NoteQueueProblem? problem;

  bool _sending = false;
  bool get sending => _sending;

  Timer? _again;
  int _tries = 0;
  AppLifecycleListener? _life;

  /// The address of issue [number] there.
  String issueAt(int number) => 'https://github.com/$project/issues/$number';

  Future<void> open(Directory root) async {
    if (_root?.path == root.path) return;
    final secrets = await Secrets.of(root);
    _root = root;
    _key = secrets[_keyName];
    project = secrets[_projectName] ?? '';
    notifyListeners();
  }

  /// With the library at [root] open: what waits goes, now and whenever the
  /// reader comes back to the app.
  Future<void> start(Directory root) async {
    await open(root);
    _life ??= AppLifecycleListener(onResume: () {
      if (waiting > 0) unawaited(send());
    });
    await _notes.ready;
    await send();
  }

  /// "owner/name" from that, or from the address of its page.
  static String? projectOf(String said) =>
      RegExp(r'^(?:(?:https?://)?(?:www\.)?github\.com/)?([\w-]+/[\w.-]+?)(?:\.git)?(?:/.*)?$').firstMatch(said.trim())?[1];

  /// Send to [named] with [key], made for it by the reader. Both are kept once
  /// the project has answered to them.
  Future<void> connect(Directory root, String named, String key) async {
    final name = projectOf(named);
    if (name == null) throw const NoteQueueProblem('The project is written as owner/name.');
    final k = key.trim();
    if (!RegExp(r'^[\w-]{20,}$').hasMatch(k)) throw const NoteQueueProblem('That does not look like a GitHub key.');
    await _projectFor(k, name);
    // What the key may do cannot be asked; what it may see can.
    for (final (path, what) in const [('issues?per_page=1', 'Issues'), ('contents/', 'Contents')]) {
      try {
        await _ask(k, 'GET', 'repos/$name/$path');
      } on NoteQueueProblem catch (e) {
        // With nothing in it yet it says 404 to the second.
        if (e.status == 404 && what == 'Contents') continue;
        if (e.status != 403 && e.status != 404) rethrow;
        throw NoteQueueProblem('The key is not let into “$what” there. On GitHub, set that to “Read and write” for it.');
      }
    }
    final secrets = await Secrets.of(root);
    await secrets.set(_projectName, name);
    await secrets.set(_keyName, k);
    _root = root;
    _key = k;
    project = name;
    problem = null;
    notifyListeners();
  }

  /// Forget the key, and where to. What was sent stays there, and what waits
  /// stays here.
  Future<void> disconnect() async {
    _again?.cancel();
    if (_root case final root?) {
      final secrets = await Secrets.of(root);
      await secrets.set(_keyName, null);
      await secrets.set(_projectName, null);
    }
    _key = null;
    project = '';
    problem = null;
    notifyListeners();
  }

  /// How many are to go and have not yet; and how many were never asked to.
  int get waiting => _notes.notes.where((n) => n.waiting).length;
  int get unsent => _notes.notes.where((n) => !n.waiting && n.issue == null).length;

  /// All that have not gone are to go.
  Future<void> sendAll() async {
    for (final n in [..._notes.notes]) {
      if (n.issue == null && !n.waiting) await _notes.change(n.at, (n) => n.copyWith(waiting: true));
    }
    await send();
  }

  /// Sends what waits, oldest first, one at a time.
  Future<void> send() async {
    final key = _key;
    if (_sending || key == null || project.isEmpty || waiting == 0) return;
    _again?.cancel();
    _sending = true;
    problem = null;
    notifyListeners();
    try {
      final branch = await _projectFor(key, project);
      while (_key == key) {
        final next = _notes.notes.where((n) => n.waiting).lastOrNull;
        if (next == null) break;
        await _post(key, next, branch);
      }
      _tries = 0;
    } on NoteQueueProblem catch (e) {
      problem = e;
      if (e.passing && _key != null) {
        _again = Timer(e.after ?? _rest(_tries++), () => unawaited(send()));
      }
    } finally {
      _sending = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    _life?.dispose();
    super.dispose();
  }

  Future<void> _post(String key, ProblemNote note, String branch) async {
    final id = idOf(note);
    String? picture;
    if (_notes.fileOf(note) case final file? when await file.exists()) {
      final path = 'pictures/$id.png';
      picture = 'https://github.com/$project/blob/$branch/$path?raw=true';
      try {
        await _ask(key, 'PUT', 'repos/$project/contents/$path',
            body: {'message': 'The picture of note $id', 'content': base64Encode(await file.readAsBytes())});
      } on NoteQueueProblem catch (e) {
        if (e.passing || e.status == 401) rethrow;
        // There already, from a try that was cut short; or the note goes
        // without it.
        if (e.status != 422) picture = null;
      }
    }
    // Tried before, and what came of it never heard: it may be there.
    if (note.tried) {
      final had = await _find(key, note);
      if (had != null) {
        await _notes.change(note.at, (n) => n.sent(had));
        return;
      }
    }
    await _notes.change(note.at, (n) => n.copyWith(tried: true));
    final got = await _ask(key, 'POST', 'repos/$project/issues',
        body: {'title': titleOf(note), 'body': bodyOf(note, picture: picture)});
    final number = got is Map ? got['number'] : null;
    if (number is! int) throw const NoteQueueProblem('GitHub’s answer could not be read.', passing: true);
    await _notes.change(note.at, (n) => n.sent(number));
  }

  Future<int?> _find(String key, ProblemNote note) async {
    final since = note.at.toUtc().subtract(const Duration(days: 1)).toIso8601String().split('.').first;
    for (var page = 1; page <= 10; page++) {
      final got = await _ask(key, 'GET', 'repos/$project/issues?state=all&per_page=100&page=$page&since=${since}Z');
      if (got is! List) return null;
      for (final i in got) {
        if (i is Map && '${i['body']}'.contains(_markOf(note)) && i['number'] is int) return i['number'] as int;
      }
      if (got.length < 100) return null;
    }
    return null;
  }

  static String idOf(ProblemNote n) => '${n.at.millisecondsSinceEpoch}';
  static String _markOf(ProblemNote n) => '<!-- anagnost-note ${idOf(n)} -->';

  /// The first line of it, or as much as a list shows.
  static String titleOf(ProblemNote n) {
    final line = n.words.split('\n').map((l) => l.trim()).firstWhere((l) => l.isNotEmpty, orElse: () => 'A note');
    if (line.length <= 80) return line;
    final cut = line.substring(0, 80);
    final space = cut.lastIndexOf(' ');
    return '${cut.substring(0, space > 40 ? space : 80).trimRight()}…';
  }

  /// All that is sent of [n], with the address of its [picture].
  static String bodyOf(ProblemNote n, {String? picture}) => [
        n.words,
        '',
        if (picture != null) ...['![The screen]($picture)', ''],
        if (n.where.isNotEmpty) '- ${n.where}',
        '- ${ProblemNotes.day(n.at)}',
        if (n.version.isNotEmpty) '- Anagnost ${n.version}',
        if (n.log.isNotEmpty) ...['', '<details><summary>The app’s log</summary>', '', n.log, '', '</details>'],
        '',
        _markOf(n),
      ].join('\n');

  /// That project [name] is there and nobody else's to see; the name of its
  /// main branch.
  Future<String> _projectFor(String key, String name) async {
    final Object? got;
    try {
      got = await _ask(key, 'GET', 'repos/$name');
    } on NoteQueueProblem catch (e) {
      if (e.status != 404) rethrow;
      throw NoteQueueProblem('The key finds no project “$name”. It has to be made for that one, by whoever owns it.');
    }
    if (got is! Map) throw const NoteQueueProblem('GitHub’s answer could not be read.', passing: true);
    if (got['private'] != true) {
      throw NoteQueueProblem('“$name” is public: anyone could read your notes there. Make it private, or use another.');
    }
    if (got['has_issues'] == false) {
      throw NoteQueueProblem('Issues are turned off in “$name”. They are turned on in its settings on GitHub.');
    }
    return got['default_branch'] as String? ?? 'main';
  }

  /// What GitHub answers; otherwise throws [NoteQueueProblem].
  Future<Object?> _ask(String key, String method, String path, {Map<String, Object?>? body}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(method, _home.resolve(path));
      // The key goes to GitHub alone, wherever it would send this.
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $key')
        ..set(HttpHeaders.userAgentHeader, 'Anagnost')
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set('X-GitHub-Api-Version', '2022-11-28');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(const Duration(seconds: 90));
      final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 90));
      final status = response.statusCode;
      if (status == 200 || status == 201) return jsonDecode(text);
      int? header(String name) => int.tryParse(response.headers.value(name) ?? '');
      final wait = header(HttpHeaders.retryAfterHeader);
      if (status == 429 || status == 403 && (wait != null || header('x-ratelimit-remaining') == 0)) {
        throw NoteQueueProblem('GitHub asks to wait a little.',
            passing: true, status: status, after: Duration(seconds: (wait ?? 60).clamp(60, 3600)));
      }
      throw switch (status) {
        401 => NoteQueueProblem('GitHub does not take that key, or not any more. Make a new one there.', status: status),
        403 => NoteQueueProblem(
            'The key may not write there. On GitHub, set “Issues” and “Contents” to “Read and write” for it.',
            status: status),
        301 || 302 || 307 || 308 => NoteQueueProblem('That project has another name now. Write the new one.', status: status),
        410 => NoteQueueProblem('Issues are turned off in that project.', status: status),
        >= 500 => NoteQueueProblem('GitHub is not answering as it should ($status).', passing: true, status: status),
        _ => NoteQueueProblem('GitHub answered with an error ($status).', status: status),
      };
    } on NoteQueueProblem {
      rethrow;
    } on FormatException {
      throw const NoteQueueProblem('GitHub’s answer could not be read.', passing: true);
    } on Exception {
      throw const NoteQueueProblem('No connection to GitHub just now.', passing: true);
    } finally {
      client.close(force: true);
    }
  }
}
