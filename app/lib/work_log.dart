import 'package:flutter/widgets.dart';

import 'ai/ai_client.dart' show AiError, AiReply;
import 'ai/ai_keys.dart' show AiJob, AiKey;
import 'error_log.dart' show scrubLine;
import 'note_log.dart';

/// What Anagnost did out of sight that may need explaining: what an AI
/// service answered, or why it did not; who wrote a summary, and in how
/// long; a book read again by a newer reader, and what of the reader's was
/// moved with it. A few lines a day, so always kept, on the phone only, and
/// shown in "Report a problem" for the reader to share or not.
///
/// Never a title, a text or a key: a book is the first letters of its id,
/// and what a service said goes through [plainly].
class WorkLog extends NoteLog {
  WorkLog._() : super(logFile: fileName, onFlag: '', most: keep, always: true);

  static final instance = WorkLog._();

  static const keep = 200;

  /// The most of them a report shows.
  static const shown = 40;

  /// In the app's private storage, out of every backup as the error log is.
  static const fileName = 'work-log.jsonl';

  /// [key] asked to do [job], and what came of it. Those that worked are
  /// kept for summaries only: a book's memory takes hundreds.
  void aiCall(AiJob job, AiKey key, Duration took, {AiReply? reply, AiError? error}) {
    if (!on || error == null && job != AiJob.summariser) return;
    note('ai call', {
      'for': job.name,
      'provider': key.provider.name,
      'model': key.models[job] ?? '',
      'seconds': tenths(took),
      if (error == null) ...{
        'result': 'answered',
        if (reply != null) ...{'in': reply.usage.input, 'out': reply.usage.output, 'end': reply.finish ?? ''},
      } else ...{
        'result': error.slow ? 'too slow' : error.kind.name,
        if (error.status != null) 'status': error.status,
        if (error.retryAfter != null) 'again': '${error.retryAfter!.inSeconds}s',
        'said': plainly(error.message, secret: key.secret),
      },
      // With the screen off, Android may cut a connection short.
      'app': WidgetsBinding.instance.lifecycleState?.name ?? '',
    });
  }

  static double tenths(Duration d) => (d.inMilliseconds / 100).round() / 10;

  /// Book [id], told from the others and no more.
  static String book(String id) => id.length <= 4 ? id : id.substring(0, 4);
}

// A key, whole or half hidden by stars, by how they begin; or any long run
// of letters and digits. Names of models and quotas have neither.
final _keyLike = RegExp(r'\b(?:sk|gsk|xai|pplx|csk)-[\w*.-]{6,}|\bAIza[\w*-]{6,}|\bAQ\.[\w*-]{6,}|'
    r'\b(?=[A-Za-z_]*\d)(?=\d*[A-Za-z_])[A-Za-z0-9_]{24,}\b');

// An account's or a project's number.
final _longNumber = RegExp(r'\b\d{9,}\b');

/// What a service said, on one line, with every link, anything in quotes,
/// [secret] and whatever else looks like a key or an account taken out.
String plainly(String words, {String secret = ''}) {
  var out = words;
  if (secret.length >= 6) out = out.replaceAll(secret, '<key>');
  return scrubLine(out.replaceAll(_keyLike, '<key>'), max: 600).replaceAll(_longNumber, '<number>');
}
