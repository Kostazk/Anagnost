import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'error_log.dart';
import 'note_log.dart';
import 'our_app.dart';
import 'problem_notes.dart';
import 'speech_service.dart';
import 'store_build.dart';
import 'ui.dart';
import 'work_log.dart';

/// Where a report can be filed: a new issue on the project's GitHub, once it
/// takes them. Until then a report is shared from the phone, and this only
/// measures it (see [reportLinkMax]).
const issuesUrl = '$repositoryUrl/issues/new';

/// Where a report goes from the Play version: an email to the developer,
/// which the reader sends from their own email app.
const reportEmail = 'nofilterr.agency@gmail.com';

/// The longest link a report is put in: GitHub turns away a new issue's
/// address much past 8,000 characters, so the oldest errors give way first.
const reportLinkMax = 7000;

/// The most errors a report holds, newest first, and the lines of each
/// one's stack it shows.
const reportErrors = 5;
const reportFrames = 8;

/// A problem report: the issue's title and the text it opens with.
typedef ProblemReport = ({String title, String body});

/// "Nothing A059", "Google Pixel 8": the maker, unless the model already
/// says it.
String deviceName(DeviceInfo d) {
  final maker = d.maker.trim();
  final model = d.model.trim();
  if (maker.isEmpty || model.toLowerCase().startsWith(maker.toLowerCase())) return model;
  return '${maker[0].toUpperCase()}${maker.substring(1)} $model'.trim();
}

/// Every word a report says: what happened (the reader's to write), this
/// app and phone, and the last errors from the log, newest first, as many
/// as keep the link that opens it on GitHub within [maxLink] characters.
/// [errors] are the log's, oldest first. Only this version's errors are sent:
/// those an older version met were fixed since or not met again, and sent
/// again they read as new (issues #24, #25 and #28 were one 1.4.1 error).
/// They are counted, and stay on the phone.
ProblemReport problemReport({
  required String version,
  DeviceInfo? device,
  required List<ErrorEntry> errors,
  int maxLink = reportLinkMax,
}) {
  bool older(ErrorEntry e) => version.isNotEmpty && e.version.isNotEmpty && e.version != version;
  final earlier = errors.where(older).toList();
  final current = errors.where((e) => !older(e)).toList();
  final versions = {for (final e in earlier.reversed) e.version}.toList();
  final olderLine = earlier.isEmpty
      ? null
      : '${earlier.length == 1 ? 'One error' : '${earlier.length} errors'} from '
          '${versions.length == 1 ? 'Anagnost ${versions.single}' : 'older versions (${versions.join(', ')})'} '
          '${earlier.length == 1 ? 'is' : 'are'} kept on the phone, left out here: '
          'fixed since, or not met again in $version.';
  final app = version.isEmpty ? 'Anagnost' : 'Anagnost $version';
  final title = 'Problem in $app';
  final name = device == null ? '' : deviceName(device);
  final phone = [
    '- $app',
    if (device != null && device.android.isNotEmpty)
      '- Android ${device.android}${device.sdk > 0 ? ' (API ${device.sdk})' : ''}',
    if (name.isNotEmpty) '- $name',
  ];
  String body(List<ErrorEntry> shown) {
    final left = current.length - shown.length;
    return [
      '### What happened',
      '',
      _sayWhat,
      '',
      '### This phone',
      '',
      ...phone,
      '',
      '### Last errors',
      '',
      if (current.isEmpty && earlier.isEmpty)
        'None: the error log on this phone is empty.'
      else if (current.isEmpty)
        'None from this version.'
      else if (shown.isEmpty)
        'The log on the phone holds ${current.length == 1 ? 'one error' : '${current.length} errors'}, '
            'but even the newest is too long to send this way.'
      else ...[
        "From the error log Anagnost keeps on the phone, newest first. It never holds a book's title or text.",
        '',
        '```',
        for (final (i, e) in shown.indexed) ...[
          if (i > 0) '',
          ..._lines(e),
        ],
        '```',
        if (left > 0) ...[
          '',
          '${left == 1 ? 'One older error is' : '$left older errors are'} kept on the phone, '
              'left out here to keep this short.',
        ],
      ],
      if (olderLine != null) ...['', olderLine],
    ].join('\n');
  }

  final newest = current.reversed.take(reportErrors).toList();
  for (var n = newest.length; n > 0; n--) {
    final report = (title: title, body: body(newest.sublist(0, n)));
    if (reportLink(report).toString().length <= maxLink) return report;
  }
  return (title: title, body: body(const []));
}

/// [report] with what Anagnost did out of sight lately, [events], after it:
/// in the text that is copied or shared, which a link has no room for.
ProblemReport withWork(ProblemReport report, List<LogEvent> events) {
  if (events.isEmpty) return report;
  final steps = StringBuffer();
  writeSteps(steps, events.length > WorkLog.shown ? events.sublist(events.length - WorkLog.shown) : events);
  return (
    title: report.title,
    body: [
      report.body,
      '',
      '### Lately',
      '',
      'What an AI service answered, and the books read again, oldest first. No title, text or key is in it.',
      '',
      '```',
      '$steps```',
    ].join('\n'),
  );
}

/// One error as a report shows it: when, in which version, from which side
/// and how often; what it said; where.
List<String> _lines(ErrorEntry e) {
  final t = e.time.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  final when = '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)} UTC';
  return [
    [
      when,
      if (e.version.isNotEmpty) e.version,
      e.from == 'android' ? 'Android' : 'app',
      if (e.count > 1) '${e.count} times',
    ].join(' · '),
    e.message,
    ...e.stack.split('\n').where((l) => l.isNotEmpty).take(reportFrames),
  ];
}

/// The address that opens [report] on GitHub as a new issue, filled in.
Uri issueLink(ProblemReport report) =>
    Uri.parse(issuesUrl).replace(queryParameters: {'title': report.title, 'body': report.body});

/// The address that opens [report] as an email to [reportEmail], filled in.
/// Spaces as %20, not +, which email apps would show as it is.
Uri mailLink(ProblemReport report) => Uri.parse(
      'mailto:$reportEmail?subject=${Uri.encodeComponent(report.title)}&body=${Uri.encodeComponent(report.body)}',
    );

/// Where [report] would be opened: GitHub, or an email in the Play version.
Uri reportLink(ProblemReport report) => playBuild ? mailLink(report) : issueLink(report);

/// What a report's own words begin with, until the reader has written some.
const _sayWhat = 'Say what you were doing, and what went wrong.';

/// [report] but for what the reader says in it: the phone, the errors, and
/// what the app did lately.
String logOf(ProblemReport report) => report.body.substring(report.body.indexOf('### This phone'));

/// The report as of now.
Future<ProblemReport> currentReport() async {
  const svc = SpeechService();
  final version = await svc.appVersion() ?? '';
  ErrorLog.instance.version = version;
  final device = await svc.deviceInfo();
  final errors = problemReport(version: version, device: device, errors: ErrorLog.instance.entries);
  return playBuild ? errors : withWork(errors, WorkLog.instance.events);
}

/// [report] with [notes] for what happened, the newest first, as many as are
/// within [most] letters: an email's address holds no more.
ProblemReport withNotes(ProblemReport report, List<ProblemNote> notes, {int? most}) {
  var some = notes;
  var said = ProblemNotes.asText(some);
  while (most != null && said.length > most && some.length > 1) {
    some = some.sublist(0, some.length - 1);
    said = ProblemNotes.asText(some);
  }
  if (most != null && said.length > most) said = '${said.substring(0, most)}…';
  return (title: report.title, body: report.body.replaceFirst(_sayWhat, said.isEmpty ? 'No note was written.' : said));
}

/// Report a problem > Share as a file: the reader's notes and the app's log,
/// to whoever they choose (the Play version opens them as an email). Nothing
/// is sent unless they send it.
Future<void> shareReport(BuildContext context, List<ProblemNote> notes) async {
  const svc = SpeechService();
  final now = await currentReport();
  final report = playBuild && notes.isEmpty ? now : withNotes(now, notes, most: playBuild ? 1500 : null);
  final text = '${report.title}\n\n${report.body}';
  var gone = false;
  try {
    if (playBuild) {
      gone = await svc.openUrl(reportLink(report).toString());
    } else if (await svc.shareDir() case final dir?) {
      final file = File('$dir/${report.title}.txt')..writeAsStringSync(text, flush: true);
      await svc.shareFile(file.path, mime: 'text/plain', text: report.title);
      gone = true;
    }
  } on Object {
    // Said below.
  }
  if (gone) return;
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  showSnack(
    context,
    playBuild
        ? 'No email app on this phone would open it, so it is copied. Send it to $reportEmail.'
        : 'The phone could not share it, so it is copied. Paste it wherever you like.',
    long: true,
  );
}
