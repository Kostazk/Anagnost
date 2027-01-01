import 'dart:async';

import 'package:flutter/material.dart';

import 'ai/ai_screen.dart' show wakeTime;
import 'article_metadata.dart';
import 'article_models_screen.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'theme.dart';
import 'ui.dart';

/// An article's summary, on its page: there once it is written, or being
/// written, or a tap away for one long enough to want it. The models that
/// write it are kept in Settings (see ArticleModelsScreen).
class ArticleMetadataSection extends StatefulWidget {
  const ArticleMetadataSection({
    super.key,
    required this.store,
    required this.entry,
  });
  final LibraryStore store;
  final LibraryEntry entry;

  @override
  State<ArticleMetadataSection> createState() => _ArticleMetadataSectionState();
}

class _ArticleMetadataSectionState extends State<ArticleMetadataSection> {
  final _tagger = LocalArticleModel.tags;
  final _writer = LocalArticleModel.summaries;
  final _jobs = ArticleMetadataJobs.instance;
  ArticleDraft? _draft;
  String? _problem;
  bool _initialised = false;

  @override
  void initState() {
    super.initState();
    _tagger.addListener(_changed);
    _writer.addListener(_changed);
    _jobs.addListener(_jobChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _tagger.removeListener(_changed);
    _writer.removeListener(_changed);
    _jobs.removeListener(_jobChanged);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _tagger.initialise();
      await _writer.initialise();
      final draft = await _jobs.read(widget.store, widget.entry.id);
      if (mounted) {
        setState(() {
          _draft = draft;
          _initialised = true;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _problem = e.toString());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _jobChanged() {
    if (!mounted) return;
    if (_jobs.activeId == null) {
      unawaited(_load());
    } else {
      setState(() {});
    }
  }

  /// The summary put in the reader's own words; its tags are changed where
  /// every book's are, above it on the page.
  Future<void> _edit() async {
    final draft = _draft;
    if (draft == null) return;
    final summary = TextEditingController(text: draft.summary);
    try {
      final saved = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(
            Gap.xl,
            Gap.m,
            Gap.xl,
            Gap.xl + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHeader('Edit summary'),
                TextField(controller: summary, minLines: 3, maxLines: 10),
                const SizedBox(height: Gap.l),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ),
      );
      final text = summary.text.trim();
      if (saved != true || !mounted || text.isEmpty) return;
      final updated = ArticleDraft(draft.title, text, draft.tags, titled: draft.titled, tagged: draft.tagged, edited: true);
      await _jobs.save(widget.store, widget.entry.id, updated);
      if (mounted) setState(() => _draft = updated);
    } on Object catch (e) {
      if (mounted) showSnack(context, 'Could not save the summary: $e');
    } finally {
      summary.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.entry.id;
    final working = _jobs.activeId == id;
    final waiting = _jobs.isWaiting(id);
    final summary = _draft?.summary ?? '';
    final written = summary.isNotEmpty;
    final problem = _problem ?? (_jobs.failedId == id ? _jobs.error : null);
    // Long enough that a new one gets a summary by itself.
    final wanted = !written && widget.entry.wordCount >= articleSummaryWords;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    if (!_initialised && problem == null) return const SizedBox.shrink();
    if (!written && !working && !waiting && !wanted && problem == null) return const SizedBox.shrink();
    Widget quiet(String label, VoidCallback onTap) => Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: onTap, child: Text(label)),
        );
    return Padding(
      padding: const EdgeInsets.only(top: Gap.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (written)
            Row(
              children: [
                const Expanded(child: SectionTitle('Summary')),
                PopupMenuButton<String>(
                  popUpAnimationStyle: sheetMotion(context),
                  tooltip: 'Summary options',
                  position: PopupMenuPosition.under,
                  icon: Icon(Icons.more_horiz_rounded, color: Skin.inkFaintOn(context)),
                  onSelected: (v) => v == 'edit' ? unawaited(_edit()) : _generate(),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    if (_jobs.canWrite(id) && !working && !waiting)
                      const PopupMenuItem(value: 'again', child: Text('Write again')),
                  ],
                ),
              ],
            )
          else ...[
            const SectionTitle('Summary'),
            const SizedBox(height: Gap.s),
          ],
          if (written)
            Text(
              summary,
              style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.45),
            ),
          if (problem != null) ...[
            const SizedBox(height: Gap.xs),
            Text(problem, style: Skin.ui(size: 14, color: Skin.inkFaintOn(context))),
          ],
          if (working) ...[
            const SizedBox(height: Gap.s),
            ValueListenableBuilder(
              valueListenable: _jobs.part,
              builder: (_, part, __) => LinearProgressIndicator(value: part),
            ),
            const SizedBox(height: Gap.s),
            Text(_jobs.phase, style: faint),
            if (_jobs.whyOnPhone(id) case final why?) ...[
              const SizedBox(height: Gap.xs),
              Text('The phone is writing this one. $why', style: faint),
            ],
            quiet('Cancel', _leaveOut),
          ] else if (waiting) ...[
            const SizedBox(height: Gap.xs),
            if (_jobs.whyOnPhone(id) case final why?) ...[
              Text('The phone is to write this one. $why', style: faint),
              const SizedBox(height: Gap.xs),
            ],
            Text(
                _jobs.forCharger(id)
                    ? 'It will be written while the phone charges.'
                    : _jobs.forService(id)
                        ? '${_jobs.serviceProblem ?? 'The online service cannot write it just now.'}'
                            '${_jobs.serviceBack == null ? '' : ' It is asked again at ${wakeTime(_jobs.serviceBack!)}.'}'
                        : 'Waiting for its turn.',
                style: faint),
            Wrap(children: [
              if (_jobs.forCharger(id)) TextButton(onPressed: _generate, child: const Text('Summarise now')),
              TextButton(onPressed: _leaveOut, child: const Text('Cancel')),
            ]),
          ] else if (!written && _initialised && (wanted || problem != null))
            _jobs.canWrite(id)
                ? quiet('Summarise', _generate)
                : quiet(
                    'Set up summaries',
                    () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => ArticleModelsScreen(store: widget.store),
                    ))),
                  ),
        ],
      ),
    );
  }

  void _generate() => unawaited(_jobs.summarise(widget.store, widget.entry));
  void _leaveOut() => unawaited(_jobs.leaveOut(widget.store, widget.entry.id));
}
