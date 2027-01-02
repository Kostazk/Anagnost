import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import 'error_log.dart';
import 'note_queue.dart';
import 'note_queue_screen.dart';
import 'prefs.dart';
import 'problem_notes.dart';
import 'problem_report.dart';
import 'secret_shelf.dart';
import 'speech_service.dart';
import 'store_build.dart';
import 'tap_log.dart';
import 'tap_log_sheet.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_log_sheet.dart';

/// "Reader", "Reading lists", "Listen": a page by its name in the code.
String pageWords(String name) {
  final words = name
      .replaceFirst(RegExp(r'(Screen|Sheet|Page|Shell|View)$'), '')
      .replaceAllMapped(RegExp('(?<=[a-z])[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}')
      .trim();
  return words.isEmpty ? name : words;
}

/// The window is open.
bool _writing = false;

/// The window to note something about the app in, over whatever is shown: the
/// phone was shaken, or Report a problem asked for it. What is being read
/// reads on.
Future<void> writeProblemNote(BuildContext context) async {
  if (_writing) return;
  _writing = true;
  final notes = ProblemNotes.instance;
  final words = TextEditingController(text: notes.draft);
  try {
    // Nothing of a secret shelf goes in, in words or in a picture.
    final secret = SecretShelf.open.value;
    final reading = secret ? '' : notes.nowReading;
    final where = [pageWords(TapLog.instance.screen), if (reading.isNotEmpty) reading].join(', ');
    final picture = secret ? null : await ProblemNotes.picture();
    // What goes with it, when it is sent on: as it is now, not when it goes.
    final queue = NoteQueue.instance;
    final log = queue.connected ? logOf(await currentReport()) : '';
    if (!context.mounted) return;
    unawaited(HapticFeedback.mediumImpact());
    final keep = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ProblemNoteSheet(
        words: words,
        where: where,
        picture: picture,
        goesTo: queue.connected ? queue.project : null,
        log: log,
      ),
    );
    if (keep == null || words.text.trim().isEmpty) {
      notes.draft = words.text;
      return;
    }
    notes.draft = '';
    await notes.add(
      words.text,
      where: where,
      version: ErrorLog.instance.version,
      picture: keep ? picture : null,
      log: log,
      waiting: queue.connected,
    );
    if (queue.connected) unawaited(queue.send());
    if (context.mounted) {
      showSnack(
          context, queue.connected ? 'Kept, and on its way to GitHub' : 'Note kept, in Settings, About, Report a problem');
    }
  } finally {
    _writing = false;
    // The sheet still shows them as it slides away.
    Timer(const Duration(seconds: 1), words.dispose);
  }
}

/// Gives whether the picture is to be kept with the note, or nothing when it
/// was closed without saving.
class ProblemNoteSheet extends StatefulWidget {
  const ProblemNoteSheet({super.key, required this.words, required this.where, this.picture, this.goesTo, this.log = ''});

  final TextEditingController words;
  final String where;
  final Uint8List? picture;

  /// The project it is sent to, and the log that goes with it; null when it
  /// stays on the phone.
  final String? goesTo;
  final String log;

  @override
  State<ProblemNoteSheet> createState() => _ProblemNoteSheetState();
}

class _ProblemNoteSheetState extends State<ProblemNoteSheet> {
  late bool _picture = widget.picture != null;

  @override
  void dispose() {
    // Gone however it went, with the page under it too: the next shake is
    // answered.
    _writing = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('What did you notice?', style: Skin.title(context, size: 20)),
                const SizedBox(height: Gap.m),
                TextField(
                  autofillHints: null,
                  controller: widget.words,
                  autofocus: true,
                  minLines: 3,
                  maxLines: 8,
                  textCapitalization: TextCapitalization.sentences,
                  // A box of several lines: the app's pill is for one.
                  decoration: InputDecoration(
                    hintText: 'A fault, a wish, anything about Anagnost',
                    enabledBorder: linesBox(Theme.of(context).inputDecorationTheme.enabledBorder),
                    focusedBorder: linesBox(Theme.of(context).inputDecorationTheme.focusedBorder),
                  ),
                ),
                const SizedBox(height: Gap.m),
                Row(
                  children: [
                    if (widget.picture case final picture? when _picture) ...[
                      _Thumb(image: MemoryImage(picture)),
                      const SizedBox(width: Gap.m),
                    ],
                    Expanded(
                      child: Text(
                        widget.where,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 13.5, color: Skin.inkSoftOn(context)),
                      ),
                    ),
                    if (_picture)
                      IconButton(
                        tooltip: 'Leave the picture out',
                        onPressed: () => setState(() => _picture = false),
                        icon: const Icon(Icons.hide_image_outlined, size: 20),
                      ),
                  ],
                ),
                if (widget.goesTo case final project?) ...[
                  const SizedBox(height: Gap.s),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Goes to $project, with the app’s log',
                          style: Skin.ui(size: 13.5, color: Skin.inkSoftOn(context)),
                        ),
                      ),
                      TextButton(
                        onPressed: () => unawaited(_showLog(context, widget.log)),
                        child: const Text('See the log'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: Gap.m),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: widget.words,
                  builder: (context, v, _) => FilledButton(
                    onPressed: v.text.trim().isEmpty ? null : () => Navigator.pop(context, _picture),
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// Every word of [log], as it goes.
Future<void> _showLog(BuildContext context, String log) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('The app’s log'),
        content: SingleChildScrollView(
          child: SelectableText(
            log,
            style: Skin.ui(size: 12.5, weight: FontWeight.w400, color: Skin.inkOn(ctx), tabular: true).copyWith(height: 1.45),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );

/// A small picture of the screen; a tap shows it whole.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.image});

  final ImageProvider image;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Picture of the screen',
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => unawaited(showDialog<void>(
            context: context,
            builder: (ctx) => GestureDetector(
              onTap: () => Navigator.pop(ctx),
              child: Padding(
                padding: const EdgeInsets.all(Gap.xl),
                child: InteractiveViewer(child: Image(image: image, fit: BoxFit.contain)),
              ),
            ),
          )),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image(
              image: ResizeImage(image, width: 160),
              width: 44,
              height: 60,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              errorBuilder: (_, __, ___) => const SizedBox(width: 44, height: 60),
            ),
          ),
        ),
      );
}

/// Settings, About, Report a problem: what the reader noticed about the app,
/// written here or wherever they were, where it goes, and the logs that help
/// to find out why.
class ProblemNotesScreen extends StatelessWidget {
  const ProblemNotesScreen({super.key});

  Future<void> _clear(BuildContext context, int many) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(many == 1 ? 'Delete this note?' : 'Delete all $many notes?'),
        content: const Text('Their pictures go with them. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes == true) await ProblemNotes.instance.clear();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: ListenableBuilder(
              listenable: Listenable.merge([ProblemNotes.instance.changes, NoteQueue.instance]),
              builder: (context, _) {
                final notes = ProblemNotes.instance.notes;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ScreenTopBar(
                      title: 'Report a problem',
                      onBack: () => Navigator.of(context).maybePop(),
                      actions: [
                        if (notes.isNotEmpty)
                          IconButton(
                            tooltip: 'Delete all',
                            onPressed: () => unawaited(_clear(context, notes.length)),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                      ],
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 640),
                          child: ListView(
                            padding: EdgeInsets.fromLTRB(
                                Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                            children: [
                              const SizedBox(height: Gap.s),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: FilledButton.icon(
                                  onPressed: () => unawaited(writeProblemNote(context)),
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  label: const Text('Write a note'),
                                ),
                              ),
                              const SizedBox(height: Gap.m),
                              const _ShakeSwitch(),
                              if (!playBuild) const _Sending(),
                              _Row(
                                title: playBuild ? 'Open as an email' : 'Share as a file',
                                subtitle: notes.isEmpty
                                    ? 'The app’s log, to whoever you choose'
                                    : 'Your notes and the app’s log, to whoever you choose',
                                onTap: () => unawaited(shareReport(context, notes)),
                              ),
                              if (notes.isNotEmpty) ...[
                                const SizedBox(height: Gap.l),
                                const SectionTitle('Your notes'),
                                for (final n in notes) _row(context, n),
                              ],
                              const SizedBox(height: Gap.l),
                              const SectionTitle('Logs'),
                              _Row(
                                title: 'The app’s log',
                                subtitle: 'Errors, and what it did lately: what goes with your notes',
                                onTap: () => unawaited(_see(context)),
                              ),
                              _Row(
                                title: 'Voice log',
                                subtitle: 'To turn on for a voice that lags or goes wrong',
                                onTap: () => unawaited(showVoiceLog(context)),
                              ),
                              _Row(
                                title: 'Tap log',
                                subtitle: 'To turn on for buttons that need tapping again and again',
                                onTap: () => unawaited(showTapLog(context)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

  Future<void> _see(BuildContext context) async {
    final log = logOf(await currentReport());
    if (context.mounted) await _showLog(context, log);
  }

  Widget _row(BuildContext context, ProblemNote n) {
    final file = ProblemNotes.instance.fileOf(n);
    return Padding(
      key: ValueKey(n.at),
      padding: const EdgeInsets.symmetric(vertical: Gap.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (file != null) ...[_Thumb(image: FileImage(file)), const SizedBox(width: Gap.m)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(n.words, style: Skin.ui(size: 15.5, color: Skin.inkOn(context))),
                const SizedBox(height: Gap.xs),
                Text(
                  [
                    ProblemNotes.day(n.at),
                    if (n.where.isNotEmpty) n.where,
                    if (n.waiting) 'Waiting to go to GitHub',
                  ].join('\n'),
                  style: Skin.ui(size: 12.5, color: Skin.inkSoftOn(context)),
                ),
                if (n.issue case final issue? when NoteQueue.instance.connected)
                  InkWell(
                    onTap: () => unawaited(const SpeechService().openUrl(NoteQueue.instance.issueAt(issue))),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Gap.s),
                      child: Text(
                        'On GitHub, number $issue',
                        style: Skin.ui(size: 12.5, color: Theme.of(context).colorScheme.primary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Delete this note',
            onPressed: () => unawaited(ProblemNotes.instance.remove(n)),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ),
    );
  }
}

/// A line of the page that leads on.
class _Row extends StatelessWidget {
  const _Row({required this.title, required this.subtitle, required this.onTap});

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.m),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Skin.ui(size: 16, color: Skin.inkOn(context))),
                    const SizedBox(height: 2),
                    Text(subtitle, style: Skin.ui(size: 13.5, color: Skin.inkSoftOn(context))),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: Skin.inkSoftOn(context)),
            ],
          ),
        ),
      );
}

/// Where they are sent, and what has not gone; or that they can be.
class _Sending extends StatelessWidget {
  const _Sending();

  @override
  Widget build(BuildContext context) {
    final queue = NoteQueue.instance;
    final root = ProblemNotes.instance.root;
    final waiting = queue.waiting, unsent = queue.unsent;
    final problem = queue.problem?.message;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Row(
          title: 'Send them to GitHub',
          subtitle: queue.connected
              ? [
                  'To ${queue.project}',
                  if (waiting > 0) queue.sending ? 'Sending…' : '$waiting waiting',
                ].join(' · ')
              : 'To a private project of yours, each as an issue',
          onTap: root == null
              ? null
              : () => unawaited(
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NoteQueueScreen(root: root)))),
        ),
        if (queue.connected && problem != null)
          Text(problem, style: Skin.ui(size: 13.5, color: Skin.dangerOn(context))),
        if (queue.connected && !queue.sending && (unsent > 0 || waiting > 0 && problem != null))
          TextButton.icon(
            onPressed: () => unawaited(unsent > 0 ? queue.sendAll() : queue.send()),
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: Text(unsent == 0
                ? 'Try again now'
                : unsent == 1
                    ? 'Send the one from before too'
                    : 'Send the $unsent from before too'),
          ),
      ],
    );
  }
}

class _ShakeSwitch extends StatefulWidget {
  const _ShakeSwitch();

  @override
  State<_ShakeSwitch> createState() => _ShakeSwitchState();
}

class _ShakeSwitchState extends State<_ShakeSwitch> {
  @override
  Widget build(BuildContext context) => SwitchRow(
        title: 'Shake the phone to write one',
        subtitle: 'On any page, with a picture of it. It feels for a shake only while Anagnost is on the screen'
            '${NoteQueue.instance.connected ? '' : '. The notes stay on this phone'}',
        value: ListeningPrefs.loaded?.shakeToNote ?? false,
        padding: EdgeInsets.zero,
        onChanged: (on) {
          final prefs = ListeningPrefs.loaded;
          if (prefs == null) return;
          setState(() => prefs.shakeToNote = on);
          prefs.save();
          unawaited(ProblemNotes.instance.listen(on));
        },
      );
}
