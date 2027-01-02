import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'note_queue.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

/// Report a problem > Send them to GitHub: the reader's own project there, and the
/// key they made for it.
class NoteQueueScreen extends StatefulWidget {
  const NoteQueueScreen({super.key, required this.root, this.queue});

  /// The library's folder.
  final Directory root;

  /// One of a test's own.
  final NoteQueue? queue;

  @override
  State<NoteQueueScreen> createState() => _NoteQueueScreenState();
}

class _NoteQueueScreenState extends State<NoteQueueScreen> {
  late final _queue = widget.queue ?? NoteQueue.instance;
  final _project = TextEditingController();
  final _key = TextEditingController();
  bool _asking = false;
  String? _problem;

  @override
  void dispose() {
    _project.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _problem = null;
    });
    try {
      await _queue.connect(widget.root, _project.text, _key.text);
      _key.clear();
    } on NoteQueueProblem catch (e) {
      _problem = e.message;
    }
    if (mounted) setState(() => _asking = false);
  }

  Future<void> _disconnect() async {
    if (!await confirm(
      context,
      title: 'Forget the key?',
      body: 'Notes stay on this phone from then on. What is on GitHub already stays there; '
          'the key itself is deleted there, in its settings.',
      action: 'Forget it',
    )) {
      return;
    }
    await _queue.disconnect();
  }

  /// GitHub's page for a new key, filled in but for which project it is for.
  static const _keysPage = 'https://github.com/settings/personal-access-tokens/new'
      '?name=Anagnost+notes&expires_in=366&issues=write&contents=write';

  @override
  Widget build(BuildContext context) {
    final soft = Skin.label(context, size: 14.5).copyWith(height: 1.5);
    final faint = Skin.label(context, size: 14, color: Skin.inkFaintOn(context));
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: ListenableBuilder(
            listenable: _queue,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: 'Notes on GitHub', onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: ListView(
                    padding:
                        EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                    children: [
                      Text(
                        'Each note you write becomes an issue in a project of yours: your words, the page you were on '
                        'and what you were reading, its picture unless you leave it out, and the app’s log of what '
                        'went wrong. Only a private project is taken.',
                        style: soft,
                      ),
                      const SizedBox(height: Gap.xl),
                      if (_queue.connected)
                        Row(
                          children: [
                            Expanded(child: Text(_queue.project, style: Skin.label(context, size: 15))),
                            TextButton(onPressed: () => unawaited(_disconnect()), child: const Text('Forget the key')),
                          ],
                        )
                      else
                        ..._connecting(soft, faint),
                      if (_problem ?? _queue.problem?.message case final problem?) ...[
                        const SizedBox(height: Gap.s),
                        Text(problem, style: faint.copyWith(color: Skin.dangerOn(context))),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _connecting(TextStyle soft, TextStyle faint) => [
        const SectionTitle('The project'),
        const SizedBox(height: Gap.s),
        TextField(
          key: const Key('notes-project'),
          controller: _project,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(hintText: 'owner/name'),
        ),
        const SizedBox(height: Gap.xl),
        const SectionTitle('A key for it'),
        const SizedBox(height: Gap.xs),
        Text(
          'On GitHub’s page, choose “Only select repositories” and that project. “Issues” and “Contents” are to be '
          '“Read and write”, and nothing else is needed.',
          style: soft,
        ),
        const SizedBox(height: Gap.m),
        TextField(
          key: const Key('notes-key'),
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(hintText: 'Paste the key here'),
          onSubmitted: (_) => unawaited(_connect()),
        ),
        const SizedBox(height: Gap.s),
        Text('It is kept on this phone, and not in backups.', style: faint),
        const SizedBox(height: Gap.s),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Gap.m,
          runSpacing: Gap.s,
          children: [
            TextButton(
              onPressed: () => unawaited(const SpeechService().openUrl(_keysPage)),
              child: const Text('Make a key on GitHub'),
            ),
            FilledButton(
              onPressed: _asking ? null : () => unawaited(_connect()),
              child: Text(_asking ? 'Checking…' : 'Connect'),
            ),
          ],
        ),
      ];
}
