import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'book_card.dart';
import 'journal.dart';
import 'library_store.dart';
import 'marks.dart';
import 'merge_copies.dart';
import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';

// Copies of one piece side by side, to be merged or kept as they are. What a
// merge does is in merge_copies.dart.

/// What came of [askMerge]: [into] is what they are now, or null when they
/// were kept apart.
typedef MergeAnswer = ({LibraryEntry? into});

/// [copies] side by side, the fullest ticked as the one to keep: merged, or,
/// when it is the app that thinks them alike ([why]), kept as they are and
/// not asked about again. Null when it was closed with nothing done.
/// [onUndone] is called when a merge was undone from its message.
Future<MergeAnswer?> askMerge(BuildContext context, LibraryStore store, List<LibraryEntry> copies,
    {String? why, VoidCallback? onUndone}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final answer = await showModalBottomSheet<({LibraryEntry? into, List<String> merged})>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _MergeSheet(store: store, copies: copies, why: why),
  );
  if (answer == null) return null;
  if (answer.into case final into?) {
    sayMerged(messenger, store, 'Merged into “${into.title}”.', answer.merged, onUndone: onUndone);
  }
  return (into: answer.into);
}

/// [text] said of a merge, with Undo: [merged] are the copies that went, the
/// last first.
void sayMerged(ScaffoldMessengerState? messenger, LibraryStore store, String text, List<String> merged,
    {VoidCallback? onUndone}) {
  showSnackOn(
    messenger,
    text,
    long: true,
    actionLabel: 'Undo',
    onAction: () async {
      try {
        for (final id in merged) {
          if (MergedCopy.fromJson(store.mergedNote(id)) case final m?) await undoMerge(store, m);
        }
        showSnackOn(messenger, 'Both are in the library again.');
      } on Object catch (e) {
        showSnackOn(messenger, e is RestoreInProgress ? '$e' : 'That could not be undone: ${'$e'.split('\n').first}');
      }
      onUndone?.call();
    },
  );
}

class _MergeSheet extends StatefulWidget {
  const _MergeSheet({required this.store, required this.copies, this.why});

  final LibraryStore store;
  final List<LibraryEntry> copies;
  final String? why;

  @override
  State<_MergeSheet> createState() => _MergeSheetState();
}

class _MergeSheetState extends State<_MergeSheet> {
  late String _keep = fullest(widget.copies).id;
  bool _busy = false;

  /// How much was saved from the others that is not in the text of each, once
  /// it has been looked for.
  final _left = <String, int>{};

  @override
  void initState() {
    super.initState();
    unawaited(_look(_keep));
  }

  Future<void> _look(String keep) async {
    if (_left.containsKey(keep)) return;
    final others = [for (final e in widget.copies) if (e.id != keep && MarkStore.instance.forBook(e.id).isNotEmpty) e];
    var left = 0;
    if (others.isNotEmpty) {
      try {
        final into = await widget.store.loadLayout(keep);
        left = others.fold(0, (n, e) => n + notIn(e, into).length);
      } on Object {
        return;
      }
    }
    if (mounted) setState(() => _left[keep] = left);
  }

  void _choose(String id) {
    if (_busy || id == _keep) return;
    HapticFeedback.selectionClick();
    setState(() => _keep = id);
    unawaited(_look(id));
  }

  Future<void> _merge() async {
    setState(() => _busy = true);
    final merged = <String>[];
    LibraryEntry? into;
    try {
      for (final e in widget.copies) {
        if (e.id == _keep) continue;
        into = await mergeCopies(widget.store, keep: _keep, other: e.id);
        merged.insert(0, e.id);
      }
    } on Object catch (e) {
      if (!mounted) return;
      if (merged.isEmpty) {
        setState(() => _busy = false);
        showSnack(context, e is RestoreInProgress ? '$e' : 'They could not be merged: ${'$e'.split('\n').first}');
        return;
      }
    }
    if (mounted) Navigator.pop(context, (into: into, merged: merged));
  }

  Future<void> _apart() async {
    await widget.store.keepApart({for (final e in widget.copies) e.id});
    if (mounted) Navigator.pop(context, (into: null, merged: const <String>[]));
  }

  @override
  Widget build(BuildContext context) {
    final copies = widget.copies;
    final two = copies.length == 2;
    final left = _left[_keep] ?? 0;
    final kept = copies.firstWhere((e) => e.id == _keep), longest = fullest(copies);
    final shorter = kept.wordCount * 2 < longest.wordCount;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            widget.why == null ? 'Merge these?' : 'The same piece?',
            note: switch (widget.why) {
              null => null,
              // “The same DOI”, as the list of lookalikes heads them.
              final why when why.startsWith('The ') => 'They have ${why.replaceFirst('The', 'the')}.',
              final why => '$why.',
            },
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < copies.length; i += 2) ...[
                    if (i > 0) const SizedBox(height: Gap.m),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _card(context, copies[i])),
                          const SizedBox(width: Gap.m),
                          Expanded(child: i + 1 < copies.length ? _card(context, copies[i + 1]) : const SizedBox()),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: Gap.l),
                  Text(
                    'The text you tick is kept, with the tags, highlights, notes and journal of ${two ? 'both' : 'all'}. '
                    'You can undo it for 30 days.',
                    style: Skin.label(context, size: 14).copyWith(height: 1.4),
                  ),
                  if (shorter)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.s),
                      child: Text(
                        'You have ticked the short one: ${_words(kept)} words, where the longest has ${_words(longest)}. '
                        'The long text would go.',
                        style: Skin.label(context, size: 14, color: Skin.dangerOn(context)).copyWith(height: 1.4),
                      ),
                    ),
                  if (left > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.s),
                      child: Text(
                        left == 1
                            ? 'One highlight or bookmark is not in that text. It stays on the Saved page.'
                            : '$left highlights or bookmarks are not in that text. They stay on the Saved page.',
                        style: Skin.label(context, size: 14, color: Skin.inkOn(context)).copyWith(height: 1.4),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.m),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.why == null)
                  TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel'))
                else
                  TextButton(onPressed: _busy ? null : () => unawaited(_apart()), child: Text(two ? 'Keep both' : 'Keep all')),
                const SizedBox(width: Gap.m),
                FilledButton(onPressed: _busy ? null : () => unawaited(_merge()), child: Text(_busy ? 'Merging…' : 'Merge')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 12400 -> 12,400
  String _words(LibraryEntry e) =>
      '${e.wordCount}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  String _howLong(LibraryEntry e) =>
      tileTime(math.max(1, e.wordCount), speed: ListeningPrefs.loaded?.speedFor(null) ?? 1);

  Widget _card(BuildContext context, LibraryEntry e) {
    final on = e.id == _keep;
    final ground = Skin.capsuleOn(context);
    final soft = Skin.label(context, size: 13);
    final saved = MarkStore.instance.forBook(e.id).where((m) => m.kind == MarkKind.quote).length, written = JournalStore.instance.forBook(e.id).length;
    final from = e.site ?? (e.authorLine.isEmpty ? null : e.authorLine);
    return Semantics(
      selected: on,
      button: true,
      label: on ? 'Kept' : 'Keep this one',
      child: Material(
        // A breath of the accent: its words are as plain to read as the other's.
        color: on ? Color.alphaBlend(Skin.accentOf(context).withValues(alpha: 0.1), ground) : ground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.row),
          side: BorderSide(color: on ? Skin.accentOf(context) : Colors.transparent, width: 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _choose(e.id),
          child: Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    BookCover(entry: e, width: 44, shadow: false),
                    const Spacer(),
                    Icon(
                      on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      size: 22,
                      color: on ? Skin.accentOf(context) : Skin.inkFaintOn(context),
                    ),
                  ],
                ),
                const SizedBox(height: Gap.m),
                Text(
                  e.title,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context)).copyWith(height: 1.25),
                ),
                const SizedBox(height: Gap.s),
                Text('${e.formatLabel == 'HTML' ? 'Web page' : e.formatLabel}, ${_howLong(e)}', style: soft),
                if (from != null) Text(from, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft),
                Text('Saved ${relativeDay(e.addedAt)}', style: soft),
                if (e.finished) Text('Finished', style: soft) else if (e.progress > 0) Text('${(e.progress * 100).round()}% read', style: soft),
                if (saved > 0) Text(saved == 1 ? '1 highlight' : '$saved highlights', style: soft),
                if (written > 0) Text(written == 1 ? '1 journal entry' : '$written journal entries', style: soft),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
