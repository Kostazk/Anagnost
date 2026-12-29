/// The library's two sides, Ideas and Literature, each with its own To read,
/// Started and Finished: their names at its top, and what goes from one to
/// the other.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library_groups.dart';
import 'library_store.dart';
import 'theme.dart';
import 'ui.dart';

/// What a side is called.
String sideName(bool literature) => literature ? 'Literature' : 'Ideas';

/// Its sign, beside what moves something there.
IconData sideIcon(bool literature) => literature ? Icons.auto_stories_outlined : Icons.lightbulb_outline_rounded;

/// The two names where the library's own would be, the one on show dark and
/// the other faint: a tap goes to it. Where there is no room for both, the
/// one on show alone, with an arrow to the two of them.
class LibrarySides extends StatelessWidget {
  const LibrarySides({super.key, required this.literature, required this.onPick, this.onHold});

  final bool literature;
  final ValueChanged<bool> onPick;

  /// Held (the quiet way to the secret shelves).
  final VoidCallback? onHold;

  static const _size = 28.0;

  /// What the two names take, side by side.
  static const _both = 270.0;

  void _pick(bool to) {
    if (to == literature) return;
    HapticFeedback.selectionClick();
    onPick(to);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: box.maxWidth >= MediaQuery.textScalerOf(context).scale(_both) ? _two(context) : _one(context),
        ),
      );

  Widget _two(BuildContext context) => Row(
        children: [
          for (final side in const [false, true])
            Semantics(
              button: true,
              selected: side == literature,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pick(side),
                onLongPress: onHold,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: AlignmentDirectional.centerStart,
                  padding: EdgeInsetsDirectional.only(end: side ? Gap.s : Gap.xl),
                  child: AnimatedDefaultTextStyle(
                    duration: Motion.of(context, Motion.standard),
                    curve: Motion.out,
                    style: Skin.heading(context,
                        size: _size, color: side == literature ? Skin.inkOn(context) : Skin.inkFaintOn(context)),
                    child: Text(sideName(side)),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _one(BuildContext context) => PopupMenuButton<bool>(
        popUpAnimationStyle: sheetMotion(context),
        // Held, it is the quiet way in, not a word on what it does.
        tooltip: '',
        position: PopupMenuPosition.under,
        padding: EdgeInsets.zero,
        onSelected: _pick,
        itemBuilder: (context) => [
          for (final side in const [false, true])
            PopupMenuItem<bool>(
              value: side,
              child: Row(
                children: [
                  Expanded(child: Text(sideName(side), style: Skin.heading(context, size: 20))),
                  if (side == literature) ...[
                    const SizedBox(width: Gap.l),
                    Icon(Icons.check_rounded, size: 20, color: Skin.accentMarkOf(context)),
                  ],
                ],
              ),
            ),
        ],
        child: GestureDetector(
          onLongPress: onHold,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                Text(sideName(literature), style: Skin.heading(context, size: _size)),
                const SizedBox(width: Gap.xs),
                Icon(Icons.expand_more_rounded, size: 22, color: Skin.inkSoftOn(context)),
              ],
            ),
          ),
        ),
      );
}

/// [books] to the other side, said with an Undo. True once they are there.
Future<bool> moveToSide(BuildContext context, LibraryStore store, List<LibraryEntry> books, bool literature) async {
  final ids = {for (final e in books) if (e.literature != literature) e.id};
  if (ids.isEmpty) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await store.setLiterature(ids, literature);
  } on Object catch (e) {
    showSnackOn(messenger, 'Could not move it: $e');
    return false;
  }
  showSnackOn(
    messenger,
    '${ids.length == 1 ? 'Moved' : '${ids.length} moved'} to ${sideName(literature)}.',
    actionLabel: 'Undo',
    onAction: () => unawaited(store.setLiterature(ids, !literature)),
  );
  return true;
}

/// Which of [perhaps] are literature, by their reader's word, with [likely]
/// ticked to begin with; empty when none is, null when the list is closed.
Future<List<LibraryEntry>?> pickLiterature(BuildContext context, Map<LiteraryKind, List<LibraryEntry>> perhaps,
        {Set<String> likely = const {}}) =>
    showModalBottomSheet<List<LibraryEntry>>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PickLiterature(perhaps, likely),
    );

class _PickLiterature extends StatefulWidget {
  const _PickLiterature(this.perhaps, this.likely);

  final Map<LiteraryKind, List<LibraryEntry>> perhaps;
  final Set<String> likely;

  @override
  State<_PickLiterature> createState() => _PickLiteratureState();
}

class _PickLiteratureState extends State<_PickLiterature> {
  late final _ticked = {...widget.likely};

  @override
  Widget build(BuildContext context) {
    final faint = Skin.label(context, size: 13, color: Skin.inkFaintOn(context));
    final n = _ticked.length;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader('What is literature?',
              note: widget.likely.isEmpty
                  ? 'Tick what goes there. The rest stays in Ideas.'
                  : 'The books that say so are ticked. Tick what else goes there; the rest stays in Ideas.'),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final MapEntry(key: kind, value: books) in widget.perhaps.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, Gap.xs),
                    child: SectionTitle(kind.label),
                  ),
                  for (final e in books)
                    CheckboxListTile(
                      key: ValueKey(e.id),
                      value: _ticked.contains(e.id),
                      activeColor: Skin.accentMarkOf(context),
                      contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                      title: Text(e.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
                      subtitle: switch (e.authorLine.isEmpty ? e.site : e.authorLine) {
                        final by? => Text(by, maxLines: 1, overflow: TextOverflow.ellipsis, style: faint),
                        null => null,
                      },
                      onChanged: (on) => setState(() => on == true ? _ticked.add(e.id) : _ticked.remove(e.id)),
                    ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, Gap.m),
            child: FilledButton(
              onPressed: () => Navigator.pop(context, [
                for (final books in widget.perhaps.values)
                  for (final e in books)
                    if (_ticked.contains(e.id)) e,
              ]),
              child: Text(n == 0 ? 'None of these' : 'Move $n to Literature'),
            ),
          ),
        ],
      ),
    );
  }
}
