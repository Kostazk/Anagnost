import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'ai/ai_client.dart';
import 'ai/ai_keys.dart';
import 'ai/ai_router.dart';
import 'ai/memory/chapter_notes.dart' show NotesFormatException, jsonObjectIn;
import 'local_article_model.dart' show ArticleModelSession;

/// An article's summary written by a model online, on a key of the reader's
/// own (its [AiJob.summariser]), in seconds where the phone's takes minutes.
/// It is asked the same, and has more of the article at a time.
class OnlineArticleSession implements ArticleModelSession {
  OnlineArticleSession(this.router, {this.patience = const Duration(seconds: 75), this.maySend});

  final AiRouter router;

  /// Whether the article may still be sent, asked before each time it is: it
  /// may be put on a secret shelf between two of its parts.
  final bool Function()? maySend;

  /// A key that rests no longer than this is waited for, twice at most: a
  /// free one may be asked so often a minute and no more.
  final Duration patience;

  /// The most of an article it is given at once, in [tokens]: about an hour
  /// and a half of listening. A longer one goes in parts, as on the phone.
  static const room = 20000;

  /// What an answer takes, a model's thinking included: a guess, for a
  /// key's daily limit.
  static const _answer = 1500;

  final _closing = Completer<void>();
  bool get _closed => _closing.isCompleted;

  /// A guess: services count each their own way, about four letters to a
  /// token in Latin script and two in Greek.
  @override
  Future<int> tokens(String text) async {
    var other = 0;
    for (final c in text.codeUnits) {
      if (c > 0x24F && (c < 0x2000 || c > 0x206F)) other++;
    }
    return ((text.length - other) / 4 + other / 2).ceil();
  }

  @override
  Future<Map<String, dynamic>> complete(
    String system,
    String body,
    Map<String, Object?> schema, {
    int most = 384,
    void Function(double part)? progress,
  }) async {
    final messages = [
      // The phone's model can only answer in the schema; these are asked to.
      aiMessage('system', '$system The JSON object is to fit this schema, with nothing before it or after it: ${jsonEncode(schema)}'),
      aiMessage('user', body),
    ];
    final expect = await tokens(body) + _answer;
    progress?.call(0.2);
    for (var again = false;; again = true) {
      final reply = await _ask(messages, expect);
      if (_closed) throw StateError('Stopped.');
      try {
        if (reply.finish == 'length') throw const NotesFormatException('The reply was cut off: it was too long.');
        final answer = fitted(jsonObjectIn(reply.text), schema, last: again);
        progress?.call(1);
        return answer;
      } on NotesFormatException catch (e) {
        if (again) rethrow;
        final said = reply.text;
        messages
          ..add(aiMessage('assistant', said.length > 2000 ? '${said.substring(0, 2000)}…' : said))
          ..add(aiMessage('user', '${e.message} Send the whole JSON object again, as asked, and nothing else.'));
      }
    }
  }

  Future<AiReply> _ask(List<Map<String, Object?>> messages, int expect) async {
    for (var waited = 0;; waited++) {
      try {
        return await router.chat(AiJob.summariser, messages,
            json: true, temperature: 0.2, expect: expect, stopped: () => _closed, maySend: () => !_closed && (maySend?.call() ?? true));
      } on AiResting catch (e) {
        // Too slow: the service most likely read it all, and charges for it.
        if (e.last?.slow ?? false) rethrow;
        final left = e.until?.difference(DateTime.now());
        if (_closed || left == null || left > patience || waited == 2) rethrow;
        final slept = Completer<void>();
        final timer = Timer(left + const Duration(milliseconds: 200), slept.complete);
        await Future.any([slept.future, _closing.future]);
        timer.cancel();
        if (_closed) rethrow;
      }
    }
  }

  @override
  Future<void> close() async {
    if (!_closed) _closing.complete();
  }
}

/// Why no key of the reader's could write a summary now, as they are told it.
String whyNotOnline(AiResting e) {
  final last = e.last;
  if (last == null) return e.until == null ? 'No key of yours can write summaries now.' : 'Your key is resting.';
  if (last.slow) return 'The service took too long to answer.';
  if (last.unpaid) {
    return 'The key has no credit left. Add some where you got the key, or choose another in Settings, Article models.';
  }
  return switch (last.kind) {
    AiFailure.network => 'The service could not be reached.',
    AiFailure.quota => 'The service says the key has used its quota for now: ${last.message}',
    AiFailure.refused => 'The service refused the key: ${last.message}',
    AiFailure.server => 'The service failed: ${last.message}',
    AiFailure.request => 'The service turned it down: ${last.message}',
  };
}

/// What a model online answered, in the shape of [schema], which nothing
/// makes it keep to: a list too long is cut, and a label not offered left
/// out. One that is no answer is thrown out (a [NotesFormatException]), to
/// be asked for again. The headings of parts are each part's own: with one
/// too few it is not known which is missing, and, asked for the [last]
/// time, there are none.
Map<String, dynamic> fitted(Map<String, Object?> answer, Map<String, Object?> schema, {bool last = false}) {
  final out = <String, dynamic>{};
  for (final MapEntry(key: name, value: shape) in (schema['properties']! as Map<String, Object?>).entries) {
    final given = answer[name];
    final of = shape! as Map<String, Object?>;
    if (of['type'] == 'string') {
      final said = given is String ? given.trim() : '';
      if (said.isEmpty && name != 'quoted_from') throw NotesFormatException('"$name" is missing or empty.');
      out[name] = said;
      continue;
    }
    final among = (of['items'] as Map?)?['enum'] as List?;
    final fewest = of['minItems'] as int? ?? 0, most = of['maxItems'] as int?;
    var said = [
      for (final s in given is List ? given : const [])
        if (s is String && (among == null || among.contains(s))) s.trim(),
    ];
    if (said.length < fewest) {
      if (!last) throw NotesFormatException('"$name" has ${said.length} entries and is to have $fewest.');
      said = List.filled(fewest, '');
    }
    out[name] = most == null ? said : said.sublist(0, math.min(most, said.length));
  }
  return out;
}
