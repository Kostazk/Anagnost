import 'dart:async';

import 'package:flutter/material.dart';

import 'article_metadata.dart';
import 'book_card.dart' show tileTime;
import 'library_store.dart';
import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';

/// [words] as the minutes they take, at the speed articles are listened to:
/// what a tile says of one.
String summaryLength(int words) => tileTime(words, speed: ListeningPrefs.loaded?.speedFor(null) ?? 1);

/// The articles the phone is summarising, in the side menu: the one it is at
/// with how far that is, those that wait their turn, and a way to leave any
/// of them out. Nothing at all while there are none.
class SummariesPanel extends StatefulWidget {
  const SummariesPanel({
    super.key,
    required this.store,
    required this.heading,
    required this.foot,
    required this.onOpen,
    this.jobs,
  });

  final LibraryStore store;

  /// Over the panel and under it, as the menu has them for its groups.
  final Widget heading, foot;

  /// To an article's own page.
  final ValueChanged<LibraryEntry> onOpen;

  /// Another line of them than the app's own, for a test.
  final ArticleMetadataJobs? jobs;

  @override
  State<SummariesPanel> createState() => _SummariesPanelState();
}

class _SummariesPanelState extends State<SummariesPanel> {
  /// So many are named; the others after a tap.
  static const _few = 4;

  late final _jobs = widget.jobs ?? ArticleMetadataJobs.instance;
  Map<String, LibraryEntry> _books = const {};
  bool _all = false;

  @override
  void initState() {
    super.initState();
    _jobs.addListener(_changed);
    unawaited(_look());
  }

  @override
  void dispose() {
    _jobs.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_jobs.line.any((id) => !_books.containsKey(id))) unawaited(_look());
  }

  /// What they are called, and how long they are.
  Future<void> _look() async {
    if (_jobs.line.isEmpty) return;
    final books = {for (final e in (await widget.store.index(all: true)).entries) e.id: e};
    if (mounted) setState(() => _books = books);
  }

  @override
  Widget build(BuildContext context) {
    final line = [
      for (final id in _jobs.line)
        if (_books[id] case final book? when _jobs.writesFor(book)) book,
    ];
    final offer = _jobs.suggested;
    final none = line.isEmpty && offer == null;
    final shown = _all || line.length <= _few + 1 ? line : line.take(_few).toList();
    // Said once, over the first of them: they come after any that do not.
    final held = shown.indexWhere((book) => _waits(book.id));
    return AnimatedSize(
      duration: Motion.of(context, Motion.standard),
      curve: Motion.out,
      alignment: Alignment.topCenter,
      child: none
          ? const SizedBox(width: double.infinity)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.heading,
                for (final (i, book) in shown.indexed) ...[
                  if (i == held)
                    Padding(
                      padding: EdgeInsets.fromLTRB(Gap.m + Gap.l, i == 0 ? Gap.xs : Gap.m, Gap.xl, 0),
                      child: Text('Waiting for the charger', style: _faint(context)),
                    ),
                  _row(context, book),
                ],
                if (shown.length < line.length)
                  _button('${line.length - shown.length} more', () => setState(() => _all = true)),
                if (_jobs.paused && line.isNotEmpty) _button('Go on', () => unawaited(_jobs.resume(widget.store))),
                if (offer != null) _offer(context, offer),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.xl + Gap.s, Gap.s, Gap.xl, Gap.m),
                  child: widget.foot,
                ),
              ],
            ),
    );
  }

  bool _waits(String id) => id != _jobs.activeId && _jobs.forCharger(id);

  TextStyle _faint(BuildContext context) =>
      Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context));

  Widget _button(String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l),
        child: Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: onTap, child: Text(label))),
      );

  Widget _row(BuildContext context, LibraryEntry book) {
    final now = book.id == _jobs.activeId;
    // One on a shut secret shelf is not named.
    final hidden = widget.store.isSecret(book.id) && !LibraryStore.secretOpen.value;
    return Padding(
      key: ValueKey(book.id),
      padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, 0),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.row),
              onTap: hidden ? null : () => widget.onOpen(book),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.s, Gap.s),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      hidden ? 'An article' : book.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context)),
                    ),
                    if (now) ...[
                      const SizedBox(height: Gap.s),
                      ValueListenableBuilder(
                        valueListenable: _jobs.part,
                        builder: (_, part, __) => Progress(part, height: 4),
                      ),
                    ],
                    if (!_waits(book.id)) ...[
                      const SizedBox(height: Gap.xs),
                      Text(
                          now
                              ? _jobs.phase
                              : _jobs.paused
                                  ? 'Stopped'
                                  : _jobs.forService(book.id)
                                      ? 'Waiting for the online service'
                                      : 'Waiting',
                          style: _faint(context)),
                    ],
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Cancel this summary',
            icon: Icon(Icons.close_rounded, size: 20, color: Skin.inkSoftOn(context)),
            onPressed: () => unawaited(_jobs.leaveOut(widget.store, book.id)),
          ),
        ],
      ),
    );
  }

  /// Most of the shorter ones were cancelled: to begin at a longer length.
  Widget _offer(BuildContext context, ({int from, int cancelled, int of}) offer) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.m),
              child: Text(
                'You cancelled ${offer.cancelled} of the last ${offer.of} summaries of articles under '
                '${summaryLength(offer.from)}. Summarise only longer ones?',
                style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.4),
              ),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: () => unawaited(_jobs.beginAt(widget.store, offer.from)),
                  child: const Text('Only longer ones'),
                ),
                TextButton(
                  onPressed: () => unawaited(_jobs.beginAt(widget.store, null)),
                  child: const Text('Keep as is'),
                ),
              ],
            ),
          ],
        ),
      );
}
