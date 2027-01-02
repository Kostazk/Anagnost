import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:tomevoice_document/tomevoice_document.dart'
    show ParseException, UnsupportedDocumentException, titleFromFilename;

import 'article.dart' show ArticleProblem;
import 'article_browser.dart' show articleOnWifi;
import 'article_metadata.dart';
import 'library_store.dart';
import 'ocr.dart' show ScannedPdf;
import 'picture_words.dart';
import 'prefs.dart';
import 'reading_list.dart';
import 'reading_next.dart';
import 'safe_file.dart';
import 'same_work.dart';
import 'shared_text.dart';
import 'sources/net.dart';
import 'speech_service.dart' show PickedFile;
import 'x_thread.dart' show xPostOf;

// The reader's reading lists: one address, of an OPML file that names some
// or of a single list, looked at as the app is opened. The last good copy of
// each is kept, for when there is no connection or its file is broken. None
// of it goes in the library by itself: the reader adds what they want.

/// One of the lists as it was last read.
class KeptList {
  KeptList(this.address, this.list,
      {this.body, this.etag, this.fresh = const {}, this.problem, this.given, Uri? file})
      : file = file ?? address;

  final Uri address;

  /// The file it is in, where that has more than one (see [listsIn]).
  final Uri file;
  final ReadingList list;

  /// Its file; null when it could not be read yet.
  final String? body;
  final String? etag;

  /// The ids of those that came since the reader last looked at it.
  final Set<String> fresh;

  /// Why it could not be read again, the last time.
  final String? problem;

  /// What its file calls it, when the reader calls it something else.
  final String? given;

  /// This one under the reader's [name] for it.
  KeptList _called(String? name) => name == null
      ? this
      : KeptList(address, ReadingList(title: name, description: list.description, sections: list.sections),
          body: body, etag: etag, fresh: fresh, problem: problem, given: list.title, file: file);

  KeptList _but({Set<String>? fresh, String? Function()? problem}) => KeptList(address, list,
      body: body, etag: etag, fresh: fresh ?? this.fresh, problem: problem == null ? this.problem : problem());
}

/// The lists in the file [f]. A digest kept in a list of something else, as a
/// part of it, is a list of its own: what came out this month is not read as a
/// syllabus is. The file stays as its keeper has it.
List<KeptList> listsIn(KeptList f) {
  bool digest(ReadingSection s) => _digest.hasMatch(s.title) || _digest.hasMatch(s.id);
  final all = f.list.sections;
  final apart = all.where(digest).toList();
  if (apart.isEmpty || apart.length == all.length || _digest.hasMatch(f.list.title)) return [f];

  // "Town planning digest, March 2026": what it is called, and its month.
  (String, String) named(ReadingSection s) {
    final end = _digest.firstMatch(s.title)?.end;
    if (end == null) return ('', s.title);
    final month = s.title.substring(end).replaceFirst(RegExp(r'^[\s,:;.–—-]+(?:(?:for|of)\s+)?'), '');
    return (s.title.substring(0, end), month.isEmpty ? '' : month[0].toUpperCase() + month.substring(1));
  }

  KeptList part(Uri address, String title, String? short, String description, List<ReadingSection> sections) {
    final ids = {for (final s in sections) for (final p in s.pieces) p.id};
    return KeptList(
      address,
      ReadingList(title: title, shortTitle: short, description: description, sections: sections),
      body: f.body,
      etag: f.etag,
      fresh: f.fresh.intersection(ids),
      problem: f.problem,
      file: f.address,
    );
  }

  final name = apart.map((s) => named(s).$1).firstWhere((n) => n.isNotEmpty, orElse: () => '');
  return [
    part(f.address, f.list.title, f.list.shortTitle, f.list.description, [for (final s in all) if (!digest(s)) s]),
    part(f.address.replace(fragment: 'digest'), name.isEmpty ? '${f.list.title}: digest' : name, null, '', [
      for (final s in apart)
        ReadingSection(
          id: s.id,
          // Alone and with no month, it needs no name under the list's own.
          title: named(s).$2.isNotEmpty || apart.length == 1 ? named(s).$2 : s.title,
          shortTitle: named(s).$2.isEmpty ? s.shortTitle : null,
          note: s.note,
          pieces: s.pieces,
        ),
    ]),
  ];
}

final _digest = RegExp(r'\bdigest\b', caseSensitive: false);

/// Why an article is worth reading, from the list it was on.
typedef ReadingReason = ({String why, String list, Uri page});

/// How far one that is being added has come; with a [problem], it could not.
typedef Adding = ({bool now, String? problem});

typedef _Names = List<({Uri address, String title})>;

class ReadingLists extends ChangeNotifier {
  ReadingLists._()
      : _onWifi = articleOnWifi,
        _whole = wholeOf;

  @visibleForTesting
  ReadingLists.forTests({List<Uri> Function(Uri page)? whole})
      : _onWifi = (() async => true),
        _whole = whole ?? wholeOf;

  static final instance = ReadingLists._();

  /// Looked at again after this long, as the app comes to the front; sooner
  /// when it could not be.
  static const _often = Duration(hours: 3), _soonest = Duration(minutes: 10);

  /// After this long a site that would not let the app in is tried again.
  static const _shutFor = Duration(days: 30);

  final Future<bool> Function() _onWifi;
  final List<Uri> Function(Uri page) _whole;

  LibraryStore? _store;
  Future<void>? _opened;
  Future<void>? _running;
  AppLifecycleListener? _life;
  Timer? _soon;
  DateTime? _tried;

  /// Where they are; null with none.
  Uri? address;

  /// The files as they were last read, and the lists in them.
  List<KeptList> _files = const [];
  List<KeptList> get lists => _lists;
  List<KeptList> _lists = const [];

  /// When they were last read, and why not since.
  DateTime? checked;
  String? problem;

  /// Whether they are being asked for now.
  bool get busy => _running != null;

  /// The OPML file's, and the lists it named.
  String? _etag;
  _Names _names = const [];

  /// What was added from here, by its address: the id it has in the library,
  /// which a file's, or that of a page which led elsewhere, is not made from
  /// its address.
  final _added = <String, String>{};

  /// Where the reader is on each list: by its address and then by section,
  /// the last piece taken from there, the latest last (see [nextOn]).
  final _places = <String, Map<String, String>>{};

  /// The addresses of those opened in the browser from where the next piece of
  /// a list is offered: they are not to be added, and were taken all the same.
  final _elsewhere = <String>{};

  /// What the reader calls a list, by its address, where that is not what its
  /// file says. The file is its keeper's, and stays as it is.
  final _called = <String, String>{};

  /// The pages and the sites that let only a browser in, and when they said so.
  final _shut = <String, DateTime>{};

  /// Which piece of which list an article of the library is, by its id.
  var _pieces = <String, (KeptList, ReadingPiece)>{};

  File _file(LibraryStore store) => File('${store.root.path}/reading_lists.json');

  /// What was kept of [store], read once.
  Future<void> open(LibraryStore store) {
    if (_opened case final had? when identical(_store, store)) return had;
    _store = store;
    return _opened = _open(store);
  }

  Future<void> _open(LibraryStore store) async {
    try {
      final raw = jsonDecode(await _file(store).readAsString()) as Map;
      address = Uri.parse(raw['address'] as String);
      checked = DateTime.tryParse('${raw['checked']}');
      _etag = raw['etag'] as String?;
      _names = [
        for (final n in (raw['names'] as List).cast<Map<Object?, Object?>>())
          (address: Uri.parse(n['address']! as String), title: n['title']! as String),
      ];
      if (raw['added'] case final Map<Object?, Object?> added) {
        _added.addAll({
          for (final MapEntry(:key, :value) in added.entries)
            if (value is String) '$key': value,
        });
      }
      if (raw['places'] case final Map<Object?, Object?> places) {
        for (final MapEntry(:key, :value) in places.entries) {
          if (value is Map) _places['$key'] = {for (final e in value.entries) '${e.key}': '${e.value}'};
        }
      }
      if (raw['elsewhere'] case final List<Object?> gone) _elsewhere.addAll(gone.whereType<String>());
      if (raw['called'] case final Map<Object?, Object?> called) {
        _called.addAll({
          for (final MapEntry(:key, :value) in called.entries)
            if (value is String) '$key': value,
        });
      }
      if (raw['shut'] case final Map<Object?, Object?> shut) {
        for (final MapEntry(:key, :value) in shut.entries) {
          if (DateTime.tryParse('$value') case final then?) _shut['$key'] = then;
        }
      }
      _files = [
        for (final l in (raw['lists'] as List).whereType<Map<Object?, Object?>>())
          if (_kept(l) case final kept?) kept,
      ];
    } on Object {
      // None yet.
    }
    _index();
    notifyListeners();
  }

  static KeptList? _kept(Map<Object?, Object?> raw) {
    try {
      final at = Uri.parse(raw['address']! as String);
      final body = raw['body']! as String;
      return KeptList(at, readingFile(body, at) as ReadingList,
          body: body, etag: raw['etag'] as String?, fresh: {...(raw['fresh'] as List? ?? const []).whereType<String>()});
    } on Object {
      return null;
    }
  }

  Future<void> _keep() async {
    final store = _store;
    if (store == null || store.readOnly || RestoreGate.shut) return;
    while (_added.length > 5000) {
      _added.remove(_added.keys.first);
    }
    _shut.removeWhere((_, then) => !_lately(then));
    await writeSafely(
      _file(store),
      jsonEncode({
        if (address case final at?) 'address': '$at',
        if (checked case final at?) 'checked': at.toIso8601String(),
        if (_etag case final tag?) 'etag': tag,
        'names': [
          for (final n in _names) {'address': '${n.address}', 'title': n.title},
        ],
        'lists': [
          for (final l in _files)
            if (l.body case final body?)
              {
                'address': '${l.address}',
                if (l.etag case final tag?) 'etag': tag,
                if (l.fresh.isNotEmpty) 'fresh': [...l.fresh],
                'body': body,
              },
        ],
        'added': _added,
        if (_places.isNotEmpty) 'places': _places,
        if (_elsewhere.isNotEmpty) 'elsewhere': [..._elsewhere],
        if (_called.isNotEmpty) 'called': _called,
        if (_shut.isNotEmpty) 'shut': {for (final MapEntry(:key, :value) in _shut.entries) key: value.toIso8601String()},
      }),
    );
  }

  void _index() {
    _lists = [
      for (final f in _files)
        for (final l in listsIn(f)) l._called(_called['${l.address}']),
    ];
    _pieces = {
      for (final l in lists.reversed)
        for (final p in l.list.pieces) entryIdOf(p): (l, p),
    };
  }

  /// Look a moment after the app opens, and when it comes back.
  void start(LibraryStore store) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(open(store));
    void soon(Duration after) {
      _soon?.cancel();
      _soon = Timer(after, () => unawaited(_look()));
    }

    soon(const Duration(seconds: 6));
    _life ??= AppLifecycleListener(onResume: () => soon(const Duration(seconds: 3)));
  }

  Future<void> _look() async {
    final store = _store;
    if (store == null || address == null) return;
    bool since(DateTime? then, Duration d) => then == null || DateTime.now().difference(then).abs() >= d;
    if (since(checked, _often) && since(_tried, _soonest)) await refresh(store);
  }

  /// Read the lists at [words], an address, from now on, in place of any
  /// others. Throws [ListProblem].
  Future<void> connect(LibraryStore store, String words) async {
    await open(store);
    var s = words.trim();
    if (s.isEmpty) throw const ListProblem('Paste the address of a list, or of a file of them.');
    if (!s.contains('://')) s = 'https://$s';
    final at = Uri.tryParse(s);
    if (at == null || s.contains(RegExp(r'\s')) || !Net.isWebAddress(s) || !(at.host.contains('.') || at.hasPort)) {
      throw const ListProblem('That does not look like an address.');
    }
    final (names: names, etag: etag, lists: got) = await _gather(at);
    if (got.every((l) => l.body == null)) throw ListProblem(got.first.problem ?? 'The lists could not be read.');
    if (RestoreGate.shut) throw const ListProblem('A backup is being restored. Try again when it has finished.');
    address = at;
    _names = names;
    _etag = etag;
    _files = got;
    checked = _tried = DateTime.now();
    problem = null;
    _index();
    await _keep();
    notifyListeners();
  }

  /// Call [l] [name] from now on, wherever it is named. What its file calls
  /// it gives that name back.
  Future<void> rename(KeptList l, String name) async {
    if (name == (l.given ?? l.list.title)) {
      _called.remove('${l.address}');
    } else {
      _called['${l.address}'] = name;
    }
    _index();
    await _keep();
    notifyListeners();
  }

  /// Forget them, and what was taken from them and is gone. What was added
  /// from them stays.
  Future<void> disconnect(LibraryStore store) async {
    await open(store);
    stop();
    final there = {for (final e in (await store.index(all: true)).entries) e.id};
    _added.removeWhere((_, id) => !there.contains(id));
    _places.clear();
    _elsewhere.clear();
    _called.clear();
    address = null;
    _files = const [];
    _names = const [];
    _etag = null;
    checked = null;
    problem = null;
    _index();
    await _keep();
    notifyListeners();
  }

  /// Ask what is new. Never throws: [problem], or a list's own, says what
  /// went wrong, and what was read before stays.
  Future<void> refresh(LibraryStore store) => _running ??= _refresh(store).whenComplete(() {
        _running = null;
        notifyListeners();
      });

  Future<void> _refresh(LibraryStore store) async {
    await open(store);
    final at = address;
    if (at == null || store.readOnly || RestoreGate.shut) return;
    notifyListeners();
    _tried = DateTime.now();
    try {
      final (names: names, etag: etag, lists: got) = await _gather(at, again: true);
      if (address != at) return;
      // Those the reader looked at meanwhile have been looked at.
      final seen = {
        for (final l in _files)
          l.address: {
            for (final p in l.list.pieces)
              if (!l.fresh.contains(p.id)) p.id,
          },
      };
      _names = names;
      _etag = etag;
      _files = [
        for (final l in got) l._but(fresh: l.fresh.difference(seen[l.address] ?? const {})),
      ];
      problem = null;
      checked = DateTime.now();
      _index();
    } on Object catch (e) {
      if (address != at) return;
      problem = words(e);
    }
    await _keep();
  }

  /// The lists at [at] as they are now. [again]: against those there are, to
  /// tell what is new; what has not changed is not sent again. Throws when
  /// [at] itself cannot be read.
  Future<({_Names names, String? etag, List<KeptList> lists})> _gather(Uri at, {bool again = false}) async {
    final had = {if (again) for (final l in _files) l.address: l};
    var names = again ? _names : const <({Uri address, String title})>[];
    // One list by itself, not a file that names some.
    final alone = names.length == 1 && names.single.address == at ? had[at] : null;
    var tag = alone?.etag ?? (again ? _etag : null);
    final got = await _ask(at, tag);
    if (got == null) {
      if (alone != null) return (names: names, etag: null, lists: [alone._but(problem: () => null)]);
    } else {
      tag = got.etag;
      switch (readingFile(got.body, got.url)) {
        case ReadingList():
          return (
            names: [(address: at, title: '')],
            etag: null,
            lists: [_read(got.body, at, got.etag, had[at], known: again)],
          );
        case ReadingIndex(lists: final named):
          names = named;
      }
    }
    return (
      names: names,
      etag: tag,
      lists: await Future.wait([
        for (final n in names)
          () async {
            final kept = had[n.address];
            try {
              final got = await _ask(n.address, kept?.etag);
              return got == null ? kept!._but(problem: () => null) : _read(got.body, n.address, got.etag, kept, known: again);
            } on Object catch (e) {
              return kept?._but(problem: () => words(e)) ??
                  KeptList(n.address, ReadingList(title: n.title), problem: words(e));
            }
          }(),
      ]),
    );
  }

  /// [body] as the list at [at]: what is not in the copy [had] of it is new,
  /// and so is all of one there was none of, when others are [known].
  KeptList _read(String body, Uri at, String? etag, KeptList? had, {required bool known}) {
    final file = readingFile(body, at);
    if (file is! ReadingList) throw const ListProblem('That is a file of lists inside another, which is not read.');
    final before = had?.body == null ? null : {for (final p in had!.list.pieces) p.id};
    return KeptList(at, file, body: body, etag: etag, fresh: {
      if (before != null || known)
        for (final p in file.pieces)
          if ((had?.fresh.contains(p.id) ?? false) || !(before?.contains(p.id) ?? false)) p.id,
    });
  }

  /// The file at [at]; null when it is still the one marked [etag].
  Future<({String body, Uri url, String? etag})?> _ask(Uri at, String? etag) async {
    final res = await Net.instance.request(
      '$at',
      headers: {
        'accept': 'application/feed+json,application/json,text/x-opml,application/xml;q=0.9,*/*;q=0.5',
        if (etag != null) 'if-none-match': etag,
      },
      partition: 'reading lists',
      maxBytes: 8 << 20,
    );
    if (res.status == HttpStatus.notModified && etag != null) return null;
    if (res.status == HttpStatus.notFound || res.status == HttpStatus.gone) {
      throw ListProblem('There is nothing at that address (error ${res.status}).');
    }
    if (!res.ok) throw ListProblem('The site answered with an error (${res.status}).');
    return (body: await res.decode(), url: Uri.parse(res.url), etag: res.headers['etag']);
  }

  /// What went wrong, for the reader.
  static String words(Object e) => switch (e) {
        ListProblem(:final message) => message,
        ArticleProblem(:final message) => message,
        ParseException(:final message) => message,
        UnsupportedDocumentException(:final message) => message,
        _ => friendlyError(e),
      };

  /// What is new on the list at [at], or on every one, has been looked at.
  Future<void> seen([Uri? at]) async {
    bool isOf(KeptList l) => l.fresh.isNotEmpty && (at == null || l.address == at);
    if (!lists.any(isOf)) return;
    final looked = [for (final l in lists) if (isOf(l)) (l.file, l.fresh)];
    _files = [
      for (final f in _files)
        f._but(fresh: f.fresh.difference({for (final (file, ids) in looked) if (file == f.address) ...ids})),
    ];
    _index();
    notifyListeners();
    await _keep();
  }

  // ------------------------------------------------------------ what is next

  /// What to read next from [l]; null when there is nothing left on it. [has]
  /// tells what is in the library by its id, and [shelf] by what it is. One
  /// added and removed since was taken.
  NextPiece? nextOf(KeptList l, bool Function(String id) has, {Shelf? shelf}) =>
      nextOn(l.list, taken: _taken(has, shelf), places: _placesOf(l));

  /// Whether [l] has a week that has not been gone through.
  bool weekWaits(KeptList l, bool Function(String id) has, {Shelf? shelf}) =>
      weekToRead(l.list, taken: _taken(has, shelf), places: _placesOf(l));

  bool Function(ReadingPiece) _taken(bool Function(String id) has, Shelf? shelf) => (p) {
        final at = normalUrl(p.url);
        return _added.containsKey(at) ||
            _elsewhere.contains(at) ||
            has(articleIdOf(p.url)) ||
            shelf?.copyOf(p) != null;
      };

  /// Kept by the file, whichever of its lists a part is in.
  Map<String, String> _placesOf(KeptList l) => {
        for (final e in (_places['${l.file}'] ?? const <String, String>{}).entries)
          if (l.list.sections.any((s) => s.id == e.key)) e.key: e.value,
      };

  /// What [piece] is in the library: what was added for it, or another copy,
  /// and that which is finished before one that is not.
  LibraryEntry? entryOf(ReadingPiece piece, Shelf shelf) => shelf.copyOf(piece, id: entryIdOf(piece));

  void _placeAt(KeptList of, ReadingPiece p) {
    final section = of.list.sections.where((s) => s.pieces.any((o) => o.id == p.id)).firstOrNull;
    if (section == null) return;
    (_places['${of.file}'] ??= {})
      ..remove(section.id)
      ..[section.id] = p.id;
  }

  /// [piece], of [of], was opened in the browser, to be read there: the next is
  /// what comes after it.
  Future<void> readElsewhere(KeptList of, ReadingPiece piece) async {
    _elsewhere.add(normalUrl(piece.url));
    _placeAt(of, piece);
    notifyListeners();
    await _keep();
  }

  // ------------------------------------------------------------ adding

  final _line = <(KeptList, ReadingPiece)>[];
  final _adding = <String, Adding>{};
  bool _working = false;

  /// How far [piece] has come; null when it is not being added.
  Adding? adding(ReadingPiece piece) => _adding[normalUrl(piece.url)];

  /// The id [piece] has in the library, if it is there.
  String entryIdOf(ReadingPiece piece) => _added[normalUrl(piece.url)] ?? articleIdOf(piece.url);

  static bool _lately(DateTime then) => DateTime.now().difference(then).abs() < _shutFor;

  /// Whether the page of [piece], or its whole site, let only a browser in
  /// when it was last tried.
  bool onlyInBrowser(ReadingPiece piece) =>
      [_shut[normalUrl(piece.url)], _shut[piece.site]].nonNulls.any(_lately);

  /// Put [pieces], of [list], in the library one after another, each read
  /// from its own page. What could not be says why where it is on the list.
  Future<void> add(LibraryStore store, KeptList list, Iterable<ReadingPiece> pieces) async {
    for (final p in pieces) {
      final at = normalUrl(p.url);
      if (_adding[at] case (now: _, problem: null)) continue;
      _adding[at] = (now: false, problem: null);
      _line.add((list, p));
    }
    notifyListeners();
    if (_working) return;
    _working = true;
    try {
      while (_line.isNotEmpty) {
        final (of, p) = _line.removeAt(0);
        await _add(store, of, p);
      }
    } finally {
      _working = false;
    }
  }

  /// Leave out those whose turn has not come.
  void stop() {
    _line.clear();
    _adding.removeWhere((_, a) => !a.now && a.problem == null);
    notifyListeners();
  }

  /// Put [piece], of [list], in the library from its page as the reader sees
  /// it in the app's own [browser], for a site that lets nothing else in. They
  /// look over what was found there first ([preview]).
  Future<void> addSeen(LibraryStore store, KeptList list, ReadingPiece piece,
          {required ArticlePreview preview, required ArticleBrowser browser}) =>
      _add(store, list, piece, preview: preview, browser: browser);

  Future<void> _add(LibraryStore store, KeptList of, ReadingPiece p, {ArticlePreview? preview, ArticleBrowser? browser}) async {
    final at = normalUrl(p.url);
    if (_adding[at]?.now ?? false) return;
    _adding[at] = (now: true, problem: null);
    notifyListeners();
    try {
      final got = await _wordsOf(store, p, preview, browser);
      final (entry, had) = switch (got) {
        SharedBook(:final entry, :final existing) => (entry, existing),
        SharedFile(:final file) => (await _import(store, file, p), false),
        SharedCancelled() => (null, false),
      };
      if (entry == null) {
        // Thought better of, in the browser.
        _adding.remove(at);
        notifyListeners();
        return;
      }
      if (browser == null) {
        _shut
          ..remove(at)
          ..remove(p.site);
      }
      _added[at] = entry.id;
      _placeAt(of, p);
      _pieces[entry.id] = (of, p);
      if (p.why.isNotEmpty) await _note(store, entry.id, _reason(of, p));
      _adding.remove(at);
      await _keep();
      if (!had) unawaited(ArticleMetadataJobs.instance.summariseNew(store, entry));
    } on Object catch (e) {
      if (e is ArticleProblem && e.browse && browser == null && xPostOf(p.url) == null) {
        // It is offered from the app's own browser from now on.
        _adding.remove(at);
        _shut[at] = DateTime.now();
        // A page may lead to another's site (a DOI does): that one is not its.
        if (e.shut case final host? when bareHost(host) == p.site) _shut[p.site] = DateTime.now();
        await _keep();
      } else {
        _adding[at] = (now: false, problem: words(e));
      }
    }
    notifyListeners();
  }

  /// The page of [p], or the whole of the paper it is about.
  Future<SharedOutcome> _wordsOf(LibraryStore store, ReadingPiece p, ArticlePreview? preview, ArticleBrowser? browser) async {
    final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
    final images = prefs.articleImages;
    final whole = _whole(p.url);
    final places = browser == null ? whole : [whole.first];
    for (final (i, place) in places.indexed) {
      if (place.host == 'arxiv.org') await _arxivTurn();
      try {
        return await readKept(
          store,
          place,
          title: p.title,
          writers: p.byline,
          downloadImages: images != ArticleImages.off,
          mayDownloadImages: images == ArticleImages.wifi ? _onWifi : null,
          words: PhonePictureReader(store.root),
          preview: preview,
          browser: browser,
        );
      } on ArticleProblem catch (e) {
        // There is no such page of every paper; the file there is.
        if (e.browse || i == places.length - 1) rethrow;
      }
    }
    throw const ListProblem('It is not known where to read it.');
  }

  DateTime? _arxivAsked;

  /// arXiv asks programs to leave three seconds between one page and the next.
  Future<void> _arxivTurn() async {
    const apart = Duration(seconds: 3);
    if (_arxivAsked case final last?) {
      final gone = DateTime.now().difference(last).abs();
      if (gone < apart) await Future<void>.delayed(apart - gone);
    }
    _arxivAsked = DateTime.now();
  }

  /// The file a piece's address led to, a PDF most often, as a book.
  static Future<LibraryEntry> _import(LibraryStore store, PickedFile file, ReadingPiece p) async {
    try {
      final entry = await store.importFile(file);
      // Many a PDF has no title but its file's name, which says nothing.
      return entry.title == titleFromFilename(file.name) && entry.ownTitle == null
          ? await store.renameBook(entry.id, p.title) ?? entry
          : entry;
    } on ScannedPdf {
      await LibraryStore.dropIncoming(File(file.path));
      throw const ListProblem('It is a scan: pictures of pages. Open it in your browser and share it to Anagnost, '
          'which can then read the words in them.');
    }
  }

  // ------------------------------------------------------------ why

  static File _reasonFile(LibraryStore store, String id) => File('${store.bookDir(id)}/why.json');

  static ReadingReason _reason(KeptList of, ReadingPiece p) => (why: p.why, list: of.list.title, page: p.url);

  /// Kept beside the article, as the list may let go of it.
  static Future<void> _note(LibraryStore store, String id, ReadingReason r) async {
    if (store.readOnly || RestoreGate.shut) return;
    await writeSafely(_reasonFile(store, id), jsonEncode({'why': r.why, 'list': r.list, 'page': '${r.page}'}));
  }

  /// Why article [id] is on one of the lists; null when it is on none. One
  /// that came another way (shared from the browser) is known by its address.
  ReadingReason? reasonOf(LibraryStore store, String id) {
    try {
      final note = _reasonFile(store, id);
      if (note.existsSync()) {
        final raw = jsonDecode(note.readAsStringSync()) as Map;
        return (why: raw['why'] as String, list: raw['list'] as String, page: Uri.parse(raw['page'] as String));
      }
    } on Object {
      // As if there were none.
    }
    final (KeptList, ReadingPiece)? on = _pieces[id];
    if (on == null || on.$2.why.isEmpty) return null;
    final reason = _reason(on.$1, on.$2);
    unawaited(_note(store, id, reason).catchError((Object _) {}));
    return reason;
  }
}
