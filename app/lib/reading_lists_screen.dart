import 'dart:async';

import 'package:flutter/material.dart';

import 'article_browser.dart' show openArticleBrowser, showArticlePreview;
import 'book_actions.dart';
import 'book_screen.dart';
import 'book_tint.dart';
import 'library_store.dart';
import 'reading_list.dart';
import 'reading_lists.dart';
import 'shared_text.dart' show ArticleAction;
import 'theme.dart';
import 'ui.dart';

/// The reader's reading lists, one at a time, by their sections: the part
/// that is new open, or the first, the others a tap away. A piece is added to
/// the library from here, or opened in the browser.
class ReadingListsScreen extends StatefulWidget {
  const ReadingListsScreen({super.key, required this.store, this.at, this.lists});

  final LibraryStore store;

  /// The list to show; the first with something new, or the first, without.
  final Uri? at;

  /// A test's own.
  final ReadingLists? lists;

  @override
  State<ReadingListsScreen> createState() => _ReadingListsScreenState();
}

class _ReadingListsScreenState extends State<ReadingListsScreen> {
  late final _lists = widget.lists ?? ReadingLists.instance;
  late Uri? _at = widget.at;
  bool _opened = false;

  /// What was new on each list when it was shown: marked while the page is
  /// open, though it has been seen.
  final _new = <Uri, Set<String>>{};

  /// The sections opened or shut by hand.
  final _open = <(Uri, String), bool>{};

  /// The first section with something new, to come to.
  final _toCome = GlobalKey();

  /// The library, by id: what is in it already is marked.
  Map<String, LibraryEntry> _books = const {};

  @override
  void initState() {
    super.initState();
    _lists.addListener(_changed);
    widget.store.changes.addListener(_readShelf);
    unawaited(_begin());
  }

  @override
  void dispose() {
    _lists.removeListener(_changed);
    widget.store.changes.removeListener(_readShelf);
    super.dispose();
  }

  Future<void> _begin() async {
    await _lists.open(widget.store);
    await _readShelf();
    if (!mounted) return;
    setState(() => _opened = true);
    _look();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final to = _toCome.currentContext;
      if (to != null && to.mounted) unawaited(Scrollable.ensureVisible(to));
    });
  }

  Future<void> _readShelf() async {
    final idx = await widget.store.index();
    if (mounted) setState(() => _books = {for (final e in idx.entries) e.id: e});
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_opened) _look();
  }

  /// The one shown: the one picked, or one with something new, or the first.
  KeptList? get _shown {
    final all = _lists.lists;
    return all.where((l) => l.address == _at).firstOrNull ??
        all.where((l) => l.fresh.isNotEmpty).firstOrNull ??
        all.firstOrNull;
  }

  /// What is new on the list shown is being looked at.
  void _look() {
    final l = _shown;
    if (l == null) return;
    _at = l.address;
    if (l.fresh.isEmpty) return;
    (_new[l.address] ??= {}).addAll(l.fresh);
    unawaited(_lists.seen(l.address));
  }

  void _pick(Uri at) {
    setState(() => _at = at);
    _look();
  }

  Future<void> _address() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => ReadingAddressScreen(store: widget.store, lists: widget.lists)));

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(
                title: 'Reading lists',
                onBack: () => Navigator.of(context).maybePop(),
                actions: [
                  if (shown != null)
                    _lists.busy
                        ? const SizedBox(
                            width: 44,
                            height: 44,
                            child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2)),
                          )
                        : RoundButton(
                            icon: Icons.refresh_rounded,
                            tooltip: 'Look for new ones',
                            onTap: () => unawaited(_lists.refresh(widget.store)),
                          ),
                ],
              ),
              Expanded(
                child: !_opened
                    ? const SizedBox.shrink()
                    : shown == null
                        ? _none(context)
                        : RefreshIndicator(
                            onRefresh: () => _lists.refresh(widget.store),
                            child: SingleChildScrollView(
                              key: PageStorageKey('reading-list-${shown.address}'),
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                  Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                              child: Center(
                                child: ConstrainedBox(
                                  // Lines no longer than are easy to read.
                                  constraints: const BoxConstraints(maxWidth: 720),
                                  child: _list(context, shown),
                                ),
                              ),
                            ),
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _none(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: EmptyState(
            icon: Icons.checklist_rounded,
            title: 'No lists yet',
            body: 'A reading list is a file someone keeps online: a weekly digest, say, or a syllabus. '
                'With its address, what is on it shows here, and you add what you want to read.',
            action: FilledButton(onPressed: () => unawaited(_address()), child: const Text('Put in an address')),
          ),
        ),
      );

  Widget _list(BuildContext context, KeptList l) {
    final soft = Skin.label(context, size: 14.5).copyWith(height: 1.45);
    final problem = _lists.problem ?? l.problem;
    final fresh = _new[l.address] ?? const <String>{};
    bool isNew(ReadingSection s) => s.pieces.any((p) => fresh.contains(p.id));
    final sections = l.list.sections;
    final first = sections.indexWhere(isNew);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_lists.lists.length > 1) ...[
          // All of them in sight: their names are too long for one row.
          Wrap(
            spacing: 6,
            children: [
              for (final o in _lists.lists)
                _Name(
                  o.fresh.isEmpty ? o.list.title : '${o.list.title} (${o.fresh.length} new)',
                  chosen: o.address == l.address,
                  onTap: () => _pick(o.address),
                ),
            ],
          ),
          const SizedBox(height: Gap.xs),
        ] else ...[
          SectionTitle(l.list.title),
          const SizedBox(height: Gap.xs),
        ],
        if (l.list.description.isNotEmpty) Text(l.list.description, style: soft),
        if (problem != null) ...[
          const SizedBox(height: Gap.s),
          Text(
            // When all of them failed it is known when they last did not; of
            // one that did, only that its copy is older than the others'.
            switch (_lists.checked) {
              _ when l.body == null => problem,
              final then? when _lists.problem != null =>
                '$problem What is here was read on ${MaterialLocalizations.of(context).formatMediumDate(then)}.',
              _ => '$problem What is here is from before.',
            },
            style: soft.copyWith(color: Skin.cautionOn(context)),
          ),
        ],
        const SizedBox(height: Gap.s),
        for (final (i, s) in sections.indexed)
          _Section(
            key: i == first && i > 0 ? _toCome : ValueKey((l.address, s.id)),
            screen: this,
            of: l,
            section: s,
            fresh: fresh,
            open: s.title.isEmpty || (_open[(l.address, s.id)] ?? (first < 0 ? i == 0 : isNew(s))),
            onOpen: (on) => setState(() => _open[(l.address, s.id)] = on),
          ),
        const SizedBox(height: Gap.l),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Read from ${_lists.address?.host ?? ''}',
                style: Skin.label(context, size: 13.5, color: Skin.inkFaintOn(context))),
            TextButton(onPressed: () => unawaited(_address()), child: const Text('Change the address')),
          ],
        ),
      ],
    );
  }

  void _add(KeptList of, Iterable<ReadingPiece> pieces) => unawaited(_lists.add(widget.store, of, pieces));

  /// Shows the page of [p] in the app's own browser, to be saved from there.
  void _seen(KeptList of, ReadingPiece p) => unawaited(_lists.addSeen(
        widget.store,
        of,
        p,
        browser: openArticleBrowser,
        preview: (article, problem, url) =>
            mounted ? showArticlePreview(context, article, problem, url) : Future.value(ArticleAction.cancel),
      ));

  /// The page [entry] has in the library.
  void _show(LibraryEntry entry) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => BookTint(
          bookId: entry.id,
          cover: entry.shownCover,
          child: BookScreen(store: widget.store, entry: entry),
        ),
      )));
}

/// The name of one of the lists, to pick it by.
class _Name extends StatelessWidget {
  const _Name(this.name, {required this.chosen, required this.onTap});

  final String name;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: chosen,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.pill),
          onTap: onTap,
          // Taller to touch than it looks.
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              curve: Motion.out,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
              decoration: BoxDecoration(
                color: chosen ? Skin.accentFillOf(context) : Skin.capsuleOn(context),
                borderRadius: BorderRadius.circular(Radii.pill),
                border: Border.all(color: chosen ? Skin.accentFillOf(context) : Skin.outlineOn(context)),
              ),
              child: Text(
                name,
                style: Skin.ui(
                  size: 13.5,
                  weight: chosen ? FontWeight.w700 : FontWeight.w500,
                  color: chosen ? Skin.onAccentOf(context) : Skin.inkOn(context),
                ),
              ),
            ),
          ),
        ),
      );
}

/// A part of a list under its name, which a tap opens and shuts.
class _Section extends StatelessWidget {
  const _Section({
    super.key,
    required this.screen,
    required this.of,
    required this.section,
    required this.fresh,
    required this.open,
    required this.onOpen,
  });

  final _ReadingListsScreenState screen;
  final KeptList of;
  final ReadingSection section;
  final Set<String> fresh;
  final bool open;
  final ValueChanged<bool> onOpen;

  @override
  Widget build(BuildContext context) {
    final lists = screen._lists;
    final pieces = section.pieces;
    final soft = Skin.inkSoftOn(context);
    // Of a week that is new whole, that is said once.
    final news = pieces.where((p) => fresh.contains(p.id)).length;
    final toCome = pieces.where((p) => lists.adding(p) != null && lists.adding(p)!.problem == null).length;
    final toAdd = [
      for (final p in pieces)
        if (p.readable && !screen._books.containsKey(lists.entryIdOf(p)) && lists.adding(p) == null && !lists.onlyInBrowser(p)) p,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section.title.isNotEmpty)
          Semantics(
            header: true,
            button: true,
            expanded: open,
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.row),
              onTap: () => onOpen(!open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.m),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (news > 0)
                            const Padding(padding: EdgeInsets.only(bottom: 5), child: TagChip('New', accent: true)),
                          Text.rich(titleWithDashes(section.title, Skin.heading(context, size: 22))),
                        ],
                      ),
                    ),
                    const SizedBox(width: Gap.m),
                    if (pieces.isNotEmpty)
                      Text('${pieces.length}', style: Skin.ui(size: 14, weight: FontWeight.w600, color: soft)),
                    const SizedBox(width: Gap.xs),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: Motion.of(context, Motion.standard),
                      curve: Motion.out,
                      child: Icon(Icons.expand_more_rounded, size: 22, color: soft),
                    ),
                  ],
                ),
              ),
            ),
          ),
        growIn(
          context,
          !open
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (section.note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Gap.xs),
                        child: FoldedText(section.note,
                            lines: 4, style: Skin.label(context, size: 14.5).copyWith(height: 1.45)),
                      ),
                    if (toCome > 1)
                      Row(
                        children: [
                          Expanded(child: Text('Adding, $toCome to go…', style: Skin.label(context, size: 14.5))),
                          TextButton(onPressed: lists.stop, child: const Text('Stop')),
                        ],
                      )
                    else if (toAdd.length > 1)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          style: _outlined(context),
                          onPressed: () => screen._add(of, toAdd),
                          icon: const Icon(Icons.playlist_add_rounded, size: 20),
                          label: Text('Add all ${toAdd.length}'),
                        ),
                      ),
                    for (final p in pieces)
                      _Piece(screen: screen, of: of, piece: p, fresh: news < pieces.length && fresh.contains(p.id)),
                    const SizedBox(height: Gap.l),
                  ],
                ),
        ),
        if (!open) Divider(height: 1, thickness: 1, color: Skin.outlineOn(context)),
      ],
    );
  }
}

/// A button that begins where the words over it do.
final _flush = TextButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 4),
  minimumSize: const Size(48, 44),
);

/// A button for something to be done here, by its outline: a list has many,
/// and filled ones would be all one saw of it.
ButtonStyle _outlined(BuildContext context) {
  final accent = Skin.accentInkOf(context);
  return OutlinedButton.styleFrom(
    foregroundColor: accent,
    side: BorderSide(color: accent.withValues(alpha: 0.5)),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    minimumSize: const Size(48, 38),
    textStyle: Skin.ui(size: 14.5, weight: FontWeight.w700),
  );
}

/// One thing to read, on a card of its own: what it is, why it is here, and
/// what can be done.
class _Piece extends StatelessWidget {
  const _Piece({required this.screen, required this.of, required this.piece, required this.fresh});

  final _ReadingListsScreenState screen;
  final KeptList of;
  final ReadingPiece piece;
  final bool fresh;

  /// An article with fewer words than this, of what is said to be longer, may
  /// be no more than what its page says of it.
  static const _few = 400;

  @override
  Widget build(BuildContext context) {
    final p = piece;
    final lists = screen._lists;
    final entry = screen._books[lists.entryIdOf(p)];
    final adding = entry == null ? lists.adding(p) : null;
    // Its site lets only a browser in: the app has one.
    final shut = entry == null && p.readable && (adding == null || adding.problem != null) && lists.onlyInBrowser(p);
    final soft = Skin.label(context, size: 14);
    final chips = [
      if (fresh) const TagChip('New', accent: true),
      if (p.label case final label?) TagChip(label),
      if (p.optional) const TagChip('Optional'),
      if (p.paywalled ?? false) const TagChip('Paywalled'),
    ];
    // Who else says so: what it opens on ("Taught, on two courses"), and all
    // of it, with where it is said, beside the rest of why.
    final said = p.endorsed || p.endorsedBy != null ? p.endorsedBy ?? 'Endorsed elsewhere.' : null;
    final words = p.why.isNotEmpty || said == null ? p.why : p.endorsedBy == null ? said : 'Endorsed: $said';
    final brief = p.why.isEmpty ? null : said?.split(_clauseEnd).first;
    final folds = brief != null && (brief.length + 1 < said!.length || p.evidence.isNotEmpty);
    final facts = [p.venue, p.published, if (p.minutes case final m?) '$m min'].nonNulls.join(' · ');
    final short = entry != null &&
        entry.site != null &&
        entry.site != 'X' &&
        entry.video == null &&
        entry.wordCount < _few &&
        (p.minutes ?? 10) * 200 > entry.wordCount * 2;
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chips.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Wrap(spacing: 5, runSpacing: 5, children: chips),
          ),
        Text.rich(titleWithDashes(p.title, Skin.title(context, size: 19).copyWith(height: 1.18))),
        const SizedBox(height: 5),
        if (p.byline case final by?) Text(by, style: soft.copyWith(color: Skin.inkOn(context), height: 1.4)),
        if (facts.isNotEmpty) Text(facts, style: soft.copyWith(height: 1.4)),
        if (words.isNotEmpty || p.evidence.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FoldedText(
              words,
              lines: 3,
              style: Skin.ui(size: 14.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45),
              less: folds ? _Endorsed(brief) : null,
              more: [
                if (folds) _Endorsed(said, whole: true),
                for (final e in p.evidence)
                  _Go(label: e.title, onTap: () => unawaited(openOriginal(context, '${e.url}'))),
              ],
            ),
          ),
        if (brief != null && !folds) _Endorsed(brief),
        if (short || shut || adding?.problem != null)
          Padding(
            padding: const EdgeInsets.only(top: Gap.s),
            child: Text(
              adding?.problem ??
                  (shut
                      ? '${p.site} lets only a browser in. Open the page here, then tap “Extract article”.'
                      : 'Its page gave ${entry!.wordCount} words: perhaps only a summary of it.'),
              style: soft.copyWith(color: shut && adding == null ? null : Skin.cautionOn(context), height: 1.4),
            ),
          ),
        const SizedBox(height: Gap.s),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: Gap.l,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (entry != null)
              TextButton.icon(
                style: _flush,
                onPressed: () => screen._show(entry),
                icon: const Icon(Icons.check_rounded, size: 18),
                label: Text(entry.finished ? 'Finished' : 'In your library'),
              )
            else if (adding != null && adding.problem == null)
              TextButton.icon(
                style: _flush,
                onPressed: null,
                icon: adding.now
                    ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.schedule_rounded, size: 18),
                label: Text(adding.now ? 'Adding…' : 'Waiting'),
              )
            else if (shut)
              OutlinedButton.icon(
                style: _outlined(context),
                onPressed: () => screen._seen(of, p),
                icon: const Icon(Icons.web_rounded, size: 18),
                label: const Text('Open the page'),
              )
            else if (p.readable)
              OutlinedButton.icon(
                style: _outlined(context),
                onPressed: () => screen._add(of, [p]),
                icon: Icon(adding == null ? Icons.add_rounded : Icons.refresh_rounded, size: 18),
                label: Text(adding == null ? 'Add' : 'Try again'),
              ),
            // Always there, and says where it goes: what an article is on
            // the list for may be another's page about it.
            _Go(
              label: entry != null || shut || (p.readable && adding?.problem == null) ? p.site : 'Open ${p.site}',
              strong: !p.readable || (!shut && adding?.problem != null),
              onTap: () => unawaited(openOriginal(context, '${p.url}')),
            ),
          ],
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.row),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 14, Gap.l, 9), child: card),
      ),
    );
  }

  static final _clauseEnd = RegExp(r'(?<=\p{L}{3})[.;:](?=\s|$)', unicode: true);
}

/// Who else says that a piece is worth reading.
class _Endorsed extends StatelessWidget {
  const _Endorsed(this.said, {this.whole = false});

  final String said;
  final bool whole;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Gap.s),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.workspace_premium_outlined,
                  size: 17, color: Skin.accentInkOf(context), semanticLabel: 'Endorsed'),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(said,
                  maxLines: whole ? null : 2,
                  overflow: whole ? null : TextOverflow.ellipsis,
                  style: Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.inkOn(context)).copyWith(height: 1.4)),
            ),
          ],
        ),
      );
}

/// A page that opens in the browser. [strong]: that is what there is to do.
class _Go extends StatelessWidget {
  const _Go({required this.label, required this.onTap, this.strong = false});

  final String label;
  final VoidCallback onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final color = Skin.inkSoftOn(context);
    if (strong) {
      return Tooltip(
        message: 'Open in your browser',
        child: OutlinedButton.icon(
          style: _outlined(context),
          onPressed: onTap,
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      );
    }
    return Tooltip(
      message: 'Open in your browser',
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.pill),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.ui(size: 13.5, weight: FontWeight.w500, color: color)),
                ),
                const SizedBox(width: 5),
                Icon(Icons.open_in_new_rounded, size: 15, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The first [lines] of [text]; a tap shows the rest, and [more], for which
/// [less] stands till then.
class FoldedText extends StatefulWidget {
  const FoldedText(this.text, {super.key, required this.lines, required this.style, this.more = const [], this.less});

  final String text;
  final int lines;
  final TextStyle style;
  final List<Widget> more;
  final Widget? less;

  @override
  State<FoldedText> createState() => _FoldedTextState();
}

class _FoldedTextState extends State<FoldedText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        TextPainter lay(TextSpan span, int? lines) => TextPainter(
              text: span,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: lines,
            )..layout(maxWidth: box.maxWidth);
        final tap = Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context));
        final painter = lay(TextSpan(text: widget.text, style: widget.style), widget.lines);
        final long = painter.didExceedMaxLines;
        // What is shown ends in time to say, on its last line, that there is
        // more.
        var shown = widget.text;
        if (long && !_open) {
          final said = lay(TextSpan(text: '…  More', style: tap), 1);
          final last = painter.computeLineMetrics().last;
          final end = painter.getPositionForOffset(Offset(box.maxWidth - said.width - 4, last.baseline - 2)).offset;
          said.dispose();
          final words = shown.substring(0, end);
          shown = '${words.substring(0, words.lastIndexOf(' ').clamp(0, end)).replaceAll(RegExp(r'[\s,;:–—-]+$'), '')}…';
        }
        painter.dispose();
        if (!long && widget.more.isEmpty) return Text(widget.text, style: widget.style);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(Radii.chip),
              onTap: () => setState(() => _open = !_open),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text.rich(TextSpan(
                    text: shown,
                    style: widget.style,
                    children: [if (shown.isNotEmpty) const TextSpan(text: ' '), TextSpan(text: _open ? 'Less' : 'More', style: tap)],
                  )),
                  if (widget.less case final less? when !_open) less,
                ],
              ),
            ),
            if (_open)
              for (final m in widget.more) Align(alignment: Alignment.centerLeft, child: m),
          ],
        );
      });
}

/// Over what is to read: a new week has come, or a new list. A tap shows it;
/// it goes once it has been looked at, or is put away.
class NewOnListsLine extends StatelessWidget {
  const NewOnListsLine({super.key, required this.store, this.lists});

  final LibraryStore store;
  final ReadingLists? lists;

  @override
  Widget build(BuildContext context) {
    final from = lists ?? ReadingLists.instance;
    return ListenableBuilder(
      listenable: from,
      builder: (context, _) => growIn(context, switch (from.news) {
        null => null,
        (:final title, :final about, :final list) => Padding(
            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.s),
            child: Material(
              color: Skin.capsuleOn(context),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Radii.row),
                side: BorderSide(color: Skin.outlineOn(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ReadingListsScreen(store: store, at: list, lists: lists),
                ))),
                child: Padding(
                  padding: const EdgeInsets.only(left: Gap.l),
                  child: Row(
                    children: [
                      Icon(Icons.checklist_rounded, size: 22, color: Skin.accentInkOf(context)),
                      const SizedBox(width: Gap.m),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                              Text(about, style: Skin.label(context, size: 13.5)),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Put away',
                        icon: Icon(Icons.close_rounded, size: 20, color: Skin.inkSoftOn(context)),
                        onPressed: () => unawaited(from.seen()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      }),
    );
  }
}

/// On the page of an article that is on one of the lists: why it is.
class WhyReadSection extends StatelessWidget {
  const WhyReadSection({super.key, required this.store, required this.entry, this.lists});

  final LibraryStore store;
  final LibraryEntry entry;
  final ReadingLists? lists;

  @override
  Widget build(BuildContext context) {
    final from = lists ?? ReadingLists.instance;
    return ListenableBuilder(
      listenable: from,
      builder: (context, _) {
        final reason = from.reasonOf(store, entry.id);
        if (reason == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: Gap.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Why read it'),
              const SizedBox(height: Gap.s),
              FoldedText(
                reason.why,
                lines: 6,
                style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.45),
              ),
              const SizedBox(height: Gap.xs),
              Text('From “${reason.list}”', style: Skin.label(context, size: 13.5, color: Skin.inkFaintOn(context))),
              // An article says where it is from itself; a file does not.
              if (entry.site == null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: _Go(
                    label: reason.page.host.replaceFirst(RegExp(r'^www\.'), ''),
                    onTap: () => unawaited(openOriginal(context, '${reason.page}')),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Settings > Reading lists: the address they are read from.
class ReadingAddressScreen extends StatefulWidget {
  const ReadingAddressScreen({super.key, required this.store, this.lists});

  final LibraryStore store;
  final ReadingLists? lists;

  @override
  State<ReadingAddressScreen> createState() => _ReadingAddressScreenState();
}

class _ReadingAddressScreenState extends State<ReadingAddressScreen> {
  late final _lists = widget.lists ?? ReadingLists.instance;
  final _address = TextEditingController();
  bool _asking = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _lists.addListener(_changed);
    unawaited(_begin());
  }

  @override
  void dispose() {
    _lists.removeListener(_changed);
    _address.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    await _lists.open(widget.store);
    if (mounted && _address.text.isEmpty) _address.text = '${_lists.address ?? ''}';
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _connect() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _problem = null;
    });
    try {
      await _lists.connect(widget.store, _address.text);
    } on ListProblem catch (e) {
      _problem = e.message;
    } on Object catch (e) {
      _problem = ReadingLists.words(e);
    }
    if (mounted) setState(() => _asking = false);
  }

  Future<void> _forget() async {
    if (!await confirm(
      context,
      title: 'Forget these lists?',
      body: 'What you added from them stays in your library.',
      action: 'Forget them',
    )) {
      return;
    }
    await _lists.disconnect(widget.store);
    _address.clear();
    if (mounted) setState(() => _problem = null);
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.label(context, size: 14.5).copyWith(height: 1.5);
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Reading lists', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'A file someone keeps online with things to read: one list (a JSON feed), or an OPML file that names '
                      'several. It is looked at as you open Anagnost, every few hours. Nothing on it is added until you add it.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.xl),
                    const SectionTitle('Their address'),
                    const SizedBox(height: Gap.s),
                    TextField(
                      key: const Key('lists-address'),
                      controller: _address,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(hintText: 'https://…'),
                      onSubmitted: (_) => unawaited(_connect()),
                    ),
                    if (_problem case final problem?) ...[
                      const SizedBox(height: Gap.s),
                      Text(problem, style: soft.copyWith(color: Skin.dangerOn(context))),
                    ],
                    const SizedBox(height: Gap.m),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: Gap.m,
                      runSpacing: Gap.s,
                      children: [
                        if (_lists.address != null)
                          TextButton(onPressed: () => unawaited(_forget()), child: const Text('Forget them')),
                        FilledButton(
                          onPressed: _asking ? null : () => unawaited(_connect()),
                          child: Text(_asking ? 'Reading…' : 'Read it'),
                        ),
                      ],
                    ),
                    if (_lists.lists.isNotEmpty) ...[
                      const SizedBox(height: Gap.xl),
                      const SectionTitle('What is there'),
                      const SizedBox(height: Gap.s),
                      for (final l in _lists.lists)
                        InkWell(
                          borderRadius: BorderRadius.circular(Radii.row),
                          onTap: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => ReadingListsScreen(store: widget.store, at: l.address, lists: widget.lists),
                          ))),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: Gap.m),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(l.list.title,
                                          style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context))),
                                      Text(
                                        l.body == null ? l.problem ?? '' : '${l.list.pieces.length} to read',
                                        style: Skin.label(context, size: 13.5),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded, color: Skin.inkSoftOn(context)),
                              ],
                            ),
                          ),
                        ),
                    ],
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
