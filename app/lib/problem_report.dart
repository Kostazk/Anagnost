import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'error_log.dart';
import 'note_log.dart';
import 'note_queue.dart';
import 'our_app.dart';
import 'problem_notes.dart';
import 'speech_service.dart';
import 'store_build.dart';
import 'theme.dart';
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

/// About > Report a problem: the whole report, word for word as it would be
/// sent, and a button that shares it, for the reader to send wherever they
/// choose (the Play version opens it as an email), or sends it where their
/// notes on the app go (note_queue.dart). Nothing is sent unless they send it.
Future<void> showProblemReport(BuildContext context) async {
  final report = await currentReport();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ProblemReportSheet(report: report),
  );
}

/// The report as it would be sent, with Copy and Share, and Send for a reader
/// whose notes go to a project of theirs.
class ProblemReportSheet extends StatefulWidget {
  const ProblemReportSheet({super.key, required this.report, this.queue});

  final ProblemReport report;

  /// One of a test's own.
  final NoteQueue? queue;

  @override
  State<ProblemReportSheet> createState() => _ProblemReportSheetState();
}

class _ProblemReportSheetState extends State<ProblemReportSheet> {
  late final _queue = widget.queue ?? NoteQueue.instance;
  final _words = TextEditingController();
  late bool _others = _queue.unsent > 0;

  ProblemReport get report => widget.report;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  String get _text {
    final said = _words.text.trim();
    return '${report.title}\n\n${said.isEmpty ? report.body : report.body.replaceFirst(_sayWhat, said)}';
  }

  Future<void> _send(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final said = _words.text.trim();
    Navigator.of(context).pop();
    await ProblemNotes.instance.add(
      said.isEmpty ? report.title : said,
      version: ErrorLog.instance.version,
      log: logOf(report),
      waiting: true,
    );
    unawaited(_others ? _queue.sendAll() : _queue.send());
    showSnackOn(messenger, 'On its way to GitHub. App notes shows when it is there.');
  }

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: _text));
    if (!context.mounted) return;
    Navigator.of(context).pop();
    showSnackOn(messenger, 'Copied. Paste it wherever you like to send it.');
  }

  Future<void> _share(BuildContext context) async {
    const svc = SpeechService();
    try {
      final dir = await svc.shareDir();
      if (dir == null) throw const FileSystemException('there is nowhere to put the file');
      final file = File('$dir/${report.title}.txt')..writeAsStringSync(_text, flush: true);
      await svc.shareFile(file.path, mime: 'text/plain', text: report.title);
      if (context.mounted) Navigator.of(context).pop();
    } on Object {
      if (context.mounted) showSnack(context, 'The phone could not share it. Copy the report instead.');
    }
  }

  Future<void> _open(BuildContext context) async {
    final opened = await const SpeechService().openUrl(reportLink(report).toString());
    if (!context.mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      showSnack(context, 'No email app on this phone would open it. Copy the report and send it to $reportEmail.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final sends = !playBuild && _queue.connected;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader('Report a problem', subtitle: sends ? null : 'Nothing is sent from here'),
              // All but the buttons scrolls: there is a keyboard under them.
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                        child: Text(
                          playBuild
                              ? 'This is the whole report, word for word. Open it as an email and it is filled '
                                  'in there, for you to read, change and send yourself.'
                              : sends
                                  ? 'What happened, and under it the app’s log, word for word. '
                                      'Send puts both in ${_queue.project}.'
                                  : 'This is the whole report, word for word. Share it with whoever can help, '
                                      'or copy it to change it first.',
                          style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context))
                              .copyWith(height: 1.4),
                        ),
                      ),
                      const SizedBox(height: Gap.m),
                      if (sends)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.m),
                          child: TextField(
                            key: const Key('report-words'),
                            autofillHints: null,
                            controller: _words,
                            minLines: 2,
                            maxLines: 4,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              hintText: 'What were you doing, and what went wrong?',
                              enabledBorder: linesBox(Theme.of(context).inputDecorationTheme.enabledBorder),
                              focusedBorder: linesBox(Theme.of(context).inputDecorationTheme.focusedBorder),
                            ),
                          ),
                        ),
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: Gap.l),
                        padding: const EdgeInsets.all(Gap.m),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Radii.row),
                          border: Border.all(color: Skin.outlineOn(context)),
                        ),
                        child: SelectableText(
                          sends ? logOf(report) : _text,
                          style: Skin.ui(size: 12.5, weight: FontWeight.w400, color: Skin.inkOn(context), tabular: true)
                              .copyWith(height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (sends && _queue.unsent > 0)
                CheckboxListTile(
                  value: _others,
                  onChanged: (on) => setState(() => _others = on ?? false),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(_queue.unsent == 1
                      ? 'With the app note not sent yet'
                      : 'With the ${_queue.unsent} app notes not sent yet'),
                ),
              if (sends)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, 0),
                  child: FilledButton.icon(
                    onPressed: () => unawaited(_send(context)),
                    icon: const Icon(Icons.upload_rounded, size: 18),
                    label: const Text('Send'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.m),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(_copy(context)),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy'),
                      ),
                    ),
                    const SizedBox(width: Gap.m),
                    Expanded(
                      child: sends
                          ? OutlinedButton.icon(
                              onPressed: () => unawaited(_share(context)),
                              icon: const Icon(Icons.share_rounded, size: 18),
                              label: const Text('Share'),
                            )
                          : FilledButton.icon(
                              onPressed: () => unawaited(playBuild ? _open(context) : _share(context)),
                              icon: const Icon(playBuild ? Icons.mail_outline_rounded : Icons.share_rounded, size: 18),
                              label: const Text(playBuild ? 'Open as email' : 'Share'),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
