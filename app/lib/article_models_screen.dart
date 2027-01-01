import 'dart:async';

import 'package:flutter/material.dart';

import 'ai/ai_consent.dart';
import 'ai/ai_keys.dart';
import 'ai/ai_screen.dart' show KeySheet, keyStatus;
import 'article_metadata.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'prefs.dart';
import 'recordings.dart';
import 'shared_text.dart' show isArticlesShelf;
import 'theme.dart';
import 'ui.dart';

/// Settings > Article models: whether summaries are written on the phone or
/// online, with which key; and the phone's own models, what writes the tags
/// and the summaries and what lines up a site's recording with its article,
/// each with what it is for and takes, to download or remove.
class ArticleModelsScreen extends StatefulWidget {
  const ArticleModelsScreen({super.key, required this.store, this.jobs});
  final LibraryStore store;

  /// Another line of them than the app's own, for a test.
  final ArticleMetadataJobs? jobs;

  @override
  State<ArticleModelsScreen> createState() => _ArticleModelsScreenState();
}

class _ArticleModelsScreenState extends State<ArticleModelsScreen> {
  static final _models = [LocalArticleModel.tags, LocalArticleModel.summaries];
  late final _jobs = widget.jobs ?? ArticleMetadataJobs.instance;
  final _ring = AiRing.instance;
  ListeningPrefs? _prefs;
  bool _known = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final m in _models) {
      m.addListener(_changed);
    }
    _jobs.addListener(_changed);
    _ring.addListener(_changed);
    unawaited(ListeningPrefs.load(widget.store.root.path).then((prefs) {
      if (mounted) setState(() => _prefs = prefs);
    }));
    EarModel.instance
      ..attach(widget.store.root)
      ..addListener(_changed);
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final m in _models) {
      m.removeListener(_changed);
    }
    _jobs.removeListener(_changed);
    _ring.removeListener(_changed);
    EarModel.instance.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      for (final m in _models) {
        await m.initialise();
      }
      if (mounted) setState(() => _known = true);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = e is StateError ? e.message : '$e');
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get _online => _prefs?.summariesOnline ?? false;

  /// Summaries written [online], or on the phone. Online, a key that builds
  /// memories and has no model for summaries does them with that one: much
  /// the same work, and its model can be changed under it.
  Future<void> _write(bool online) async {
    final prefs = _prefs;
    if (prefs == null || online == _online) return;
    if (online) {
      final agreed = _ring.consented;
      if (!await ensureAiConsent(context)) return;
      final waiting = await _jobs.toSend(widget.store);
      if (!mounted) return;
      // Agreed to before there were summaries among it, or with some to go.
      if ((agreed || waiting.articles > 0) &&
          !await confirm(context, title: 'Write summaries online?', body: _before(waiting), action: 'Write online')) {
        return;
      }
    }
    if (online && _ring.forJob(AiJob.summariser).isEmpty) {
      if (_ring.forJob(AiJob.builder).firstOrNull case final key?) {
        await _ring.put(key.copyWith(models: {...key.models, AiJob.summariser: key.models[AiJob.builder]!}));
      }
    }
    prefs
      ..summariesOnline = online
      ..save();
    _jobs.placeChanged();
    if (mounted) setState(() {});
  }

  /// What is said before the first is sent: where to, how much waits, and
  /// that it may cost.
  String _before(({int articles, int words}) waiting) {
    final keys = _ring.forJob(AiJob.summariser);
    final key = keys.firstOrNull ?? _ring.forJob(AiJob.builder).firstOrNull;
    final model = key?.models[AiJob.summariser] ?? key?.models[AiJob.builder];
    final (:articles, :words) = waiting;
    return [
      key == null
          ? 'Nothing is sent until you add a key and a model for it.'
          : 'They are written by $model, with your key "${_named(key)}".',
      if (articles > 0)
        '${articles == 1 ? 'One article that waits is' : '$articles articles that wait are'} sent '
            '${key == null ? 'then' : 'at once'}, about $words words in all.',
      'From then on each long article you add, and text you paste, is sent with its title. The service may charge '
          'your key for it. Nothing on a secret shelf is sent.',
    ].join('\n\n');
  }

  static String _named(AiKey key) => key.label.isEmpty ? key.provider.label : key.label;

  /// A key of the reader's: theirs to type, here, with its model for this.
  Future<void> _key(AiKey? key) async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => KeySheet(ring: _ring, editing: key, only: AiJob.summariser),
    );
    _jobs.placeChanged();
  }

  /// The tag model, once here, goes over the articles that have no tags.
  Future<void> _download(LocalArticleModel model) async {
    final store = widget.store;
    await model.download();
    if (model != LocalArticleModel.tags || !model.ready) return;
    final index = await store.index();
    await _jobs.tagUntagged(store, {for (final c in index.categories) if (isArticlesShelf(c)) c.id});
  }

  Future<void> _removeEar() async {
    if (!await confirm(
      context,
      title: 'Remove what follows recordings?',
      body: 'The next article with a recording of its own fetches it again (${EarModel.size}).',
      action: 'Remove',
    )) {
      return;
    }
    await EarModel.instance.remove();
  }

  Future<void> _remove(LocalArticleModel model) async {
    final tags = model == LocalArticleModel.tags;
    if (!await confirm(
      context,
      title: tags ? 'Remove the tag model?' : 'Remove the summary model?',
      body: 'This frees ${model.size} on the phone. '
          '${tags ? 'Tags already chosen stay; new articles need it downloaded again.' : 'Summaries already written stay; new ones need it downloaded again.'}',
      action: 'Remove',
    )) {
      return;
    }
    await model.remove();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: 'Article models', onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                    children: [
                      if (_prefs != null) ..._place(context),
                      const SectionTitle('On the phone'),
                      const SizedBox(height: Gap.s),
                      Text(
                        'These send nothing anywhere. They come from Hugging Face, under the Apache 2.0 licence.',
                        style: Skin.label(context, size: 14.5),
                      ),
                      const SizedBox(height: Gap.m),
                      if (_problem case final problem?)
                        Text(problem, style: Skin.label(context, size: 14.5))
                      else if (_known) ...[
                        _model(context, LocalArticleModel.tags, 'Tags', 'Tags every article you add, in seconds.'),
                        const SizedBox(height: Gap.m),
                        _model(context, LocalArticleModel.summaries, 'Summaries',
                            'Writes summaries and chapter names for long articles, and titles for pasted text, in minutes.'),
                      ],
                      // Fetched with the first recording that needs it.
                      if (EarModel.instance.here) ...[
                        const SizedBox(height: Gap.m),
                        _tile(
                          context,
                          title: 'Recordings',
                          state: 'On the phone, ${EarModel.size} · ${EarModel.name}',
                          what: "Some sites have their articles read out, but do not say when each sentence comes. "
                              'This listens to such a recording as it plays, so the text can light up with it and a '
                              'tap can go to a sentence.',
                          action: TextButton(onPressed: () => unawaited(_removeEar()), child: const Text('Remove')),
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

  /// Where summaries are written: the choice, what it means, and the key.
  List<Widget> _place(BuildContext context) {
    final keys = _ring.forJob(AiJob.summariser);
    final key = keys.firstOrNull;
    final others = keys.skip(1);
    final ready = LocalArticleModel.summaries.ready;
    return [
      const SectionTitle('Summaries are written'),
      const SizedBox(height: Gap.m),
      ChoiceRow<bool>(
        options: const [(false, 'On the phone'), (true, 'Online')],
        value: _online,
        onChanged: (online) => unawaited(_write(online)),
      ),
      const SizedBox(height: Gap.s),
      Text(
        _online
            ? 'In seconds. Each long article you add, and text you paste, is sent to the service, which may charge '
                'your key for it. Nothing on a secret shelf is. If the service cannot be reached, '
                '${ready ? 'the phone writes them' : 'they wait'}.'
            : 'In minutes each, and no article is sent anywhere. Online takes seconds: the article is sent to an AI '
                'service, on a key of yours.',
        style: Skin.label(context, size: 14.5),
      ),
      if (_online) ...[
        const SizedBox(height: Gap.m),
        if (key == null)
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => unawaited(_key(_ring.keys.firstOrNull)),
              icon: const Icon(Icons.key_rounded, size: 18),
              label: Text(_ring.hasKeys ? 'Choose a model' : 'Add a key'),
            ),
          )
        else
          _tile(
            context,
            title: _named(key),
            state: '${key.models[AiJob.summariser]} · ${keyStatus(context, _ring, key).$1}',
            action: TextButton(onPressed: () => unawaited(_key(key)), child: const Text('Change')),
            error: _jobs.serviceProblem,
          ),
        if (others.isNotEmpty) ...[
          const SizedBox(height: Gap.s),
          Text(
            'When that key cannot be used or its service fails, the article is sent to the next: ${others.map(_named).join(', ')}.',
            style: Skin.label(context, size: 14.5),
          ),
        ],
      ],
      const SizedBox(height: Gap.xl),
    ];
  }

  Widget _model(BuildContext context, LocalArticleModel model, String title, String what) {
    final Widget action;
    if (model.downloading) {
      action = TextButton(onPressed: model.pauseDownload, child: const Text('Pause'));
    } else if (model.ready) {
      // Not from under an article being read by it.
      action = TextButton(
          onPressed: _jobs.activeId != null ? null : () => unawaited(_remove(model)), child: const Text('Remove'));
    } else {
      action = FilledButton(onPressed: () => unawaited(_download(model)), child: const Text('Download'));
    }
    final state = model.downloading
        ? 'Downloading, ${(model.progress * 100).floor()}% of ${model.size}'
        : model.ready
            ? 'On the phone, ${model.size}'
            : model.size;
    return _tile(
      context,
      title: title,
      state: '$state · ${model.name}',
      what: what,
      action: action,
      progress: model.downloading ? model.progress : null,
      error: model.error,
    );
  }

  Widget _tile(
    BuildContext context, {
    required String title,
    required String state,
    required Widget action,
    String? what,
    double? progress,
    String? error,
  }) {
    return Material(
      color: Skin.capsuleOn(context),
      shape: Skin.cardShape(context, Radii.row + 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.m, Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Skin.ui(size: 16, weight: FontWeight.w600, color: Skin.inkOn(context))),
                      const SizedBox(height: 2),
                      Text(state, style: Skin.label(context, size: 13.5)),
                    ],
                  ),
                ),
                const SizedBox(width: Gap.s),
                action,
              ],
            ),
            if (what != null) ...[
              const SizedBox(height: Gap.xs),
              Text(what, style: Skin.label(context, size: 14, color: Skin.inkFaintOn(context))),
            ],
            if (progress != null) ...[
              const SizedBox(height: Gap.m),
              Progress(progress, height: 4),
            ],
            if (error != null) ...[
              const SizedBox(height: Gap.s),
              Text(error, style: Skin.label(context, size: 13.5)),
            ],
          ],
        ),
      ),
    );
  }
}
