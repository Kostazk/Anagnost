import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;

import 'error_log.dart';
import 'prefs.dart';
import 'problem_notes.dart';
import 'secret_shelf.dart';
import 'tap_log.dart';
import 'theme.dart';
import 'ui.dart';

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
/// phone was shaken, or App notes asked for it. What is being read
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
    if (!context.mounted) return;
    unawaited(HapticFeedback.mediumImpact());
    final keep = await showModalBottomSheet<bool>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ProblemNoteSheet(words: words, where: where, picture: picture),
    );
    if (keep == null || words.text.trim().isEmpty) {
      notes.draft = words.text;
      return;
    }
    notes.draft = '';
    await notes.add(words.text, where: where, version: ErrorLog.instance.version, picture: keep ? picture : null);
    if (context.mounted) showSnack(context, 'Note kept, with the others in Settings, About');
  } finally {
    _writing = false;
    // The sheet still shows them as it slides away.
    Timer(const Duration(seconds: 1), words.dispose);
  }
}

/// Gives whether the picture is to be kept with the note, or nothing when it
/// was closed without saving.
class ProblemNoteSheet extends StatefulWidget {
  const ProblemNoteSheet({super.key, required this.words, required this.where, this.picture});

  final TextEditingController words;
  final String where;
  final Uint8List? picture;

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

  static InputBorder? _box(InputBorder? pill) =>
      pill is OutlineInputBorder ? pill.copyWith(borderRadius: BorderRadius.circular(18)) : pill;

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
                    enabledBorder: _box(Theme.of(context).inputDecorationTheme.enabledBorder),
                    focusedBorder: _box(Theme.of(context).inputDecorationTheme.focusedBorder),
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

/// Settings, About, App notes.
class ProblemNotesScreen extends StatelessWidget {
  const ProblemNotesScreen({super.key});

  Future<void> _copy(BuildContext context, List<ProblemNote> notes) async {
    await Clipboard.setData(ClipboardData(text: ProblemNotes.asText(notes)));
    if (context.mounted) showSnack(context, notes.length == 1 ? 'Copied' : '${notes.length} notes copied');
  }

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
            child: ValueListenableBuilder<int>(
              valueListenable: ProblemNotes.instance.changes,
              builder: (context, _, __) {
                final notes = ProblemNotes.instance.notes;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ScreenTopBar(
                      title: 'App notes',
                      onBack: () => Navigator.of(context).maybePop(),
                      actions: [
                        if (notes.isNotEmpty) ...[
                          IconButton(
                            tooltip: 'Copy all',
                            onPressed: () => unawaited(_copy(context, notes)),
                            icon: const Icon(Icons.copy_rounded),
                          ),
                          IconButton(
                            tooltip: 'Delete all',
                            onPressed: () => unawaited(_clear(context, notes.length)),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        ],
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
                              const _ShakeSwitch(),
                              const SizedBox(height: Gap.s),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: () => unawaited(writeProblemNote(context)),
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  label: const Text('Write one now'),
                                ),
                              ),
                              const SizedBox(height: Gap.m),
                              for (final n in notes) _row(context, n),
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
                  [ProblemNotes.day(n.at), if (n.where.isNotEmpty) n.where].join('\n'),
                  style: Skin.ui(size: 12.5, color: Skin.inkSoftOn(context)),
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

class _ShakeSwitch extends StatefulWidget {
  const _ShakeSwitch();

  @override
  State<_ShakeSwitch> createState() => _ShakeSwitchState();
}

class _ShakeSwitchState extends State<_ShakeSwitch> {
  @override
  Widget build(BuildContext context) => SwitchRow(
        title: 'Shake the phone to write one',
        subtitle: 'On any page, with a picture of it. It feels for a shake only while Anagnost is on the screen. '
            'The notes stay on this phone',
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
