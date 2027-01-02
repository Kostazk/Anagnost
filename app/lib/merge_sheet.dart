import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'book_card.dart';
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

/// What [copies] would be as one: the fullest text, and the best title,
/// writers and picture there are, each to be had from another of them
/// instead. Merged, or, when it is the app that thinks them alike ([why]), kept
/// as they are and not asked about again. Null when it was closed with nothing
/// done.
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
  /// The one whose text is kept, and the ones the rest is from.
  late String _keep = fullest(widget.copies).id;
  late final Map<Part, String> _from = bestParts(widget.store, widget.copies, text: _keep);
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

  LibraryEntry _by(String id) => widget.copies.firstWhere((e) => e.id == id);

  /// What they would be.
  LibraryEntry get _result => dressed(
        _by(_keep),
        title: _by(_from[Part.title]!),
        authors: _by(_from[Part.authors]!),
        picture: _from[Part.picture] == _keep ? null : _by(_from[Part.picture]!).shownCover,
      );

  /// What [e] has for [part]; empty for nothing.
  static String _has(Part part, LibraryEntry e) => switch (part) {
        Part.title => e.title.trim(),
        Part.authors => e.authorLine.trim(),
        Part.picture => e.shownCover ?? '',
      };

  /// The copies that differ in [part]: none when there is nothing to choose.
  List<LibraryEntry> _differing(Part part) {
    final each = <String, LibraryEntry>{};
    for (final e in [_by(_from[part]!), ...widget.copies]) {
      final has = _has(part, e);
      if (has.isNotEmpty) each.putIfAbsent(part == Part.picture ? has : has.toLowerCase(), () => e);
    }
    return each.length < 2 ? const [] : [for (final e in widget.copies) if (each.containsValue(e)) e];
  }

  void _take(Part part, String id) {
    if (_busy || id == _from[part]) return;
    HapticFeedback.selectionClick();
    setState(() => _from[part] = id);
  }

  Future<void> _merge() async {
    setState(() => _busy = true);
    final merged = <String>[];
    LibraryEntry? into;
    try {
      for (final e in widget.copies) {
        if (e.id == _keep) continue;
        into = await mergeCopies(widget.store,
            keep: _keep, other: e.id, take: {for (final p in Part.values) if (_from[p] == e.id) p});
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
                  _preview(context),
                  _heading(context, 'Text'),
                  for (final e in copies)
                    _option(
                      context,
                      on: e.id == _keep,
                      onTap: () => _choose(e.id),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_kind(e), style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                          Text(
                            [
                              '${_words(e)} words',
                              _howLong(e),
                              'saved ${relativeDay(e.addedAt)}',
                              if (e.finished) 'finished' else if (e.progress > 0) '${(e.progress * 100).round()}% read',
                            ].join(', '),
                            style: Skin.label(context, size: 13),
                          ),
                        ],
                      ),
                    ),
                  // Where the finger is: at the window's foot they were out of sight.
                  if (shorter)
                    Padding(
                      padding: const EdgeInsets.only(top: Gap.s),
                      child: Text(
                        'You have ticked the short text: ${_words(kept)} words, where the longest has ${_words(longest)}. '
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
                  for (final (part, name) in const [(Part.title, 'Title'), (Part.authors, 'By')])
                    if (_differing(part) case final some when some.isNotEmpty) ...[
                      _heading(context, name),
                      for (final e in some)
                        _option(
                          context,
                          on: e.id == _from[part],
                          onTap: () => _take(part, e.id),
                          child: Text(
                            _has(part, e),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context)).copyWith(height: 1.25),
                          ),
                        ),
                    ],
                  if (_differing(Part.picture) case final some when some.isNotEmpty) ...[
                    _heading(context, 'Picture'),
                    Wrap(spacing: Gap.m, runSpacing: Gap.m, children: [for (final e in some) _picture(context, e)]),
                  ],
                  const SizedBox(height: Gap.l),
                  Text(
                    'The tags, highlights, notes and journal of ${two ? 'both' : 'all'} are kept. You can undo it for 30 days.',
                    style: Skin.label(context, size: 14).copyWith(height: 1.4),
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

  /// What kind of thing [e] is, as the two are told apart.
  String _kind(LibraryEntry e) =>
      e.site ??
      (widget.store.isPasted(e)
          ? 'Pasted text'
          : e.formatLabel == 'HTML'
              ? 'Web page'
              : e.formatLabel);

  /// The article as it would be, as the library shows one.
  Widget _preview(BuildContext context) {
    final e = _result;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BookCover(key: ValueKey(e.shownCover), entry: e, width: 72, shadow: false),
        const SizedBox(width: Gap.l),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                e.title,
                key: const Key('merged-title'),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: Skin.title(context, size: 19).copyWith(height: 1.2),
              ),
              if (e.authorLine.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs),
                  child: Text(e.authorLine,
                      key: const Key('merged-authors'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.label(context, size: 14)),
                ),
              Padding(
                padding: const EdgeInsets.only(top: Gap.xs),
                child: Text(_howLong(e), style: Skin.label(context, size: 14)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _heading(BuildContext context, String name) => Padding(
        padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.xs),
        child: Text(name, style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.inkSoftOn(context))),
      );

  Widget _option(BuildContext context, {required bool on, required VoidCallback onTap, required Widget child}) => Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: Row(
                children: [
                  Icon(
                    on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 22,
                    color: on ? Skin.accentOf(context) : Skin.inkFaintOn(context),
                  ),
                  const SizedBox(width: Gap.m),
                  Expanded(child: child),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _picture(BuildContext context, LibraryEntry e) {
    final on = e.id == _from[Part.picture];
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: on,
      label: 'The picture of ${_kind(e)}',
      child: InkWell(
        key: ValueKey('picture ${e.id}'),
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () => _take(Part.picture, e.id),
        child: Container(
          padding: const EdgeInsets.all(Gap.xs),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.row),
            border: Border.all(color: on ? Skin.accentOf(context) : Colors.transparent, width: 2),
          ),
          child: BookCover(entry: e, width: 64, shadow: false),
        ),
      ),
    );
  }
}
