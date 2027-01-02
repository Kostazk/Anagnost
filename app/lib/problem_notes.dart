import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'safe_file.dart';

/// Something the reader noticed about the app, written down where they
/// noticed it.
@immutable
class ProblemNote {
  const ProblemNote({
    required this.at,
    required this.words,
    this.where = '',
    this.version = '',
    this.picture,
    this.log = '',
    this.waiting = false,
    this.tried = false,
    this.issue,
  });

  final DateTime at;
  final String words;

  /// The page it was written on, and what was being read there.
  final String where;

  /// The app's version then.
  final String version;

  /// The name of the picture of the screen kept with it, in
  /// [ProblemNotes.dir].
  final String? picture;

  /// The app's own log as it was then, while the note is still to be sent.
  final String log;

  /// Whether it is to go to the reader's project on GitHub (note_queue.dart)
  /// and has not yet; whether that was tried, and how it ended is not known;
  /// and its number there once it has.
  final bool waiting;
  final bool tried;
  final int? issue;

  ProblemNote copyWith({bool? waiting, bool? tried}) => ProblemNote(
        at: at,
        words: words,
        where: where,
        version: version,
        picture: picture,
        log: log,
        waiting: waiting ?? this.waiting,
        tried: tried ?? this.tried,
        issue: issue,
      );

  /// This, gone as issue [number].
  ProblemNote sent(int number) =>
      ProblemNote(at: at, words: words, where: where, version: version, picture: picture, issue: number);

  Map<String, Object?> toJson() => {
        'at': at.toIso8601String(),
        'words': words,
        if (where.isNotEmpty) 'where': where,
        if (version.isNotEmpty) 'version': version,
        if (picture != null) 'picture': picture,
        if (log.isNotEmpty) 'log': log,
        if (waiting) 'waiting': true,
        if (tried) 'tried': true,
        if (issue != null) 'issue': issue,
      };

  static ProblemNote? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final words = json['words'];
    if (at == null || words is! String) return null;
    return ProblemNote(
      at: at,
      words: words,
      where: json['where'] as String? ?? '',
      version: json['version'] as String? ?? '',
      picture: json['picture'] as String?,
      log: json['log'] as String? ?? '',
      waiting: json['waiting'] == true,
      tried: json['tried'] == true,
      issue: json['issue'] as int?,
    );
  }
}

/// The reader's own notes on the app (Settings, About, Report a problem):
/// kept on the phone, each with a picture of the screen it was written on,
/// until they copy them out or delete them. Nothing is sent from the app
/// unless the reader has named a project of theirs for it (note_queue.dart).
class ProblemNotes {
  ProblemNotes._();

  static final instance = ProblemNotes._();

  static const _channel = MethodChannel('anagnost/shake');

  /// Round the whole app (main.dart), to take its picture by.
  static final frame = GlobalKey();

  Directory? _root;

  /// The library's folder.
  Directory? get root => _root;

  /// Where they are kept: notes.json, and the pictures.
  Directory? get dir => _root == null ? null : Directory('${_root!.path}/app-notes');

  List<ProblemNote> _notes = const [];

  /// Newest first.
  List<ProblemNote> get notes => _notes;

  final changes = ValueNotifier<int>(0);

  /// What was being written when the window was closed without saving: there
  /// again the next time.
  String draft = '';

  /// What is being read, said by each reader that is open (see [reading]),
  /// the one on top last.
  final _reading = <(Object, String Function())>[];

  /// The phone was shaken.
  void Function()? onShake;

  /// Once those of the library opened last have been read.
  Future<void> ready = Future.value();

  Future<void> attach(Directory root) => ready = _attach(root);

  Future<void> _attach(Directory root) async {
    _root = root;
    try {
      final file = File('${dir!.path}/notes.json');
      if (await file.exists()) {
        _notes = [
          for (final n in jsonDecode(await file.readAsString()) as List)
            if (ProblemNote.fromJson(n) case final note?) note,
        ];
      } else {
        _notes = const [];
      }
    } on Object {
      // Unreadable: begun afresh with the next note.
      _notes = const [];
    }
    changes.value++;
  }

  /// Listen for the phone being shaken, or stop.
  Future<void> listen(bool on) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'shaken') onShake?.call();
    });
    try {
      await _channel.invokeMethod<bool>('listen', on);
    } on Object {
      // No sensor, or no Android (tests): written from Settings, then.
    }
  }

  /// [who], a reader just opened, says by [what] what is read in it.
  void reading(Object who, String Function() what) => _reading.add((who, what));

  void closed(Object who) => _reading.removeWhere((r) => identical(r.$1, who));

  /// What is being read now, or nothing.
  String get nowReading {
    try {
      return _reading.lastOrNull?.$2() ?? '';
    } on Object {
      return '';
    }
  }

  /// The screen as it is, as a PNG; null where it cannot be had.
  static Future<Uint8List?> picture() async {
    try {
      final box = frame.currentContext?.findRenderObject();
      if (box is! RenderRepaintBoundary) return null;
      // Sharp enough to read, a few hundred KB.
      final image = await box.toImage(pixelRatio: 1.5);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return bytes?.buffer.asUint8List();
    } on Object {
      return null;
    }
  }

  /// [log]: the app's own, to go with it; [waiting]: it is to be sent.
  Future<void> add(String words,
      {String where = '', String version = '', Uint8List? picture, String log = '', bool waiting = false}) async {
    final at = DateTime.now();
    String? name;
    final to = dir;
    if (to != null) {
      await to.create(recursive: true);
      if (picture != null) {
        name = '${at.millisecondsSinceEpoch}.png';
        try {
          await File('${to.path}/$name').writeAsBytes(picture, flush: true);
        } on FileSystemException {
          name = null;
        }
      }
    }
    _notes = [
      ProblemNote(
          at: at,
          words: words.trim(),
          where: where,
          version: version,
          picture: name,
          log: waiting ? log : '',
          waiting: waiting),
      ..._notes,
    ];
    await _save();
  }

  /// The note of [at], if it is still here, as [now] makes it.
  Future<void> change(DateTime at, ProblemNote Function(ProblemNote) now) async {
    _notes = [for (final n in _notes) n.at == at ? now(n) : n];
    await _save();
  }

  /// [note] gone, its picture with it.
  Future<void> remove(ProblemNote note) => _removeAll([note]);

  Future<void> clear() => _removeAll(_notes);

  Future<void> _removeAll(List<ProblemNote> gone) async {
    final at = {for (final n in gone) n.at};
    _notes = [
      for (final n in _notes)
        if (!at.contains(n.at)) n,
    ];
    await _save();
    for (final n in gone) {
      final picture = fileOf(n);
      try {
        if (picture != null && await picture.exists()) await picture.delete();
      } on FileSystemException {
        // Left behind: a small file, in no list.
      }
    }
  }

  File? fileOf(ProblemNote n) => n.picture == null || dir == null ? null : File('${dir!.path}/${n.picture}');

  Future<void> _save() async {
    changes.value++;
    final to = dir;
    if (to == null) return;
    await to.create(recursive: true);
    await writeSafely(File('${to.path}/notes.json'), jsonEncode([for (final n in _notes) n.toJson()]));
  }

  /// All of them as text, oldest first, to paste somewhere.
  static String asText(List<ProblemNote> notes) => [
        for (final n in notes.reversed)
          [
            n.words,
            '(${[day(n.at), if (n.where.isNotEmpty) n.where, if (n.version.isNotEmpty) 'Anagnost ${n.version}'].join('; ')})',
          ].join('\n'),
      ].join('\n\n');

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "1 Jan 2027, 09:05".
  static String day(DateTime t) =>
      '${t.day} ${_months[t.month - 1]} ${t.year}, ${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';

  @visibleForTesting
  void reset() {
    _root = null;
    _notes = const [];
    _reading.clear();
    draft = '';
    onShake = null;
  }
}
