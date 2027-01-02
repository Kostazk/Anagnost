import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show PdfColumns;

import 'auto_scroll.dart';
import 'book_tint.dart';
import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'look_rows.dart';
import 'neural_voices.dart';
import 'own_fonts.dart';
import 'page_light.dart';
import 'page_style.dart' show PageStyle;
import 'page_tone.dart';
import 'paged_view.dart' show PageTurn;
import 'pdf_look_sheet.dart';
import 'prefs.dart';
import 'premium.dart';
import 'reading_rules.dart';
import 'recordings.dart';
import 'rules_screen.dart';
import 'scroll_swipe.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_offers.dart';
import 'voice_rows.dart';
import 'voice_sheet.dart';
import 'voices.dart';

enum ListenFocus { all, speed, read }

/// When reading should stop on its own.
enum SleepChoice { off, min15, min30, min60, chapterEnd }

/// What the sheet edits, and how the reader hears about it.
class ListenController {
  ListenController({
    required this.prefs,
    required this.language,
    required this.onChanged,
    this.bookId,
    this.bookTitle,
    this.article = false,
    this.sleep = SleepChoice.off,
    this.onSleep,
    this.onPreview,
    this.passage,
    this.isPlaying,
    this.isPdf = false,
    this.pdfPath,
    this.pdfPage,
    this.scanned = false,
    this.pdfColumns,
    this.onColumns,
    this.notesAloud,
    this.onNotesAloud,
    this.pagesAlways = false,
    this.narration = false,
    this.recording,
    this.light,
    this.autoScroll,
    this.characters,
    this.onCharacters,
    this.onLook,
    this.foot,
  });

  final ListeningPrefs prefs;

  /// The book's language; voices are offered for this first.
  final String language;

  /// The book whose voice this is, if a book is open.
  final String? bookId;

  /// Its title, where the one who opens the sheet knows it (for its
  /// reading rules).
  final String? bookTitle;

  /// It is an article, and is called one.
  final bool article;

  /// The Read tab is open over the page (true), or no longer (false): what
  /// is being read is kept in the part that still shows.
  final ValueChanged<bool>? onLook;

  /// How much of the page's foot its player covers now: tall when it is
  /// opened up, a bar when it is not, nothing when it is out of sight.
  final double Function()? foot;

  /// Settings changed. [restart] is true when the change should be audible
  /// now (voice, speed, style), false while a slider is still being dragged.
  final void Function({required bool restart}) onChanged;

  /// The sleep timer as it is now, and how to change it.
  final SleepChoice sleep;
  final ValueChanged<SleepChoice>? onSleep;

  /// Say a short sample in the named voice.
  final Future<void> Function(String voiceName)? onPreview;

  /// The words at the place in the book, for a voice to be tried on.
  final String Function()? passage;

  /// Whether the book is being read aloud right now. A change is then heard
  /// in the book itself, so no sample is played over it.
  final bool Function()? isPlaying;

  /// The book is a PDF, so the page view can be offered.
  final bool isPdf;

  /// The PDF's file and the page shown now, where a book's real pages are
  /// open: its own margins are set over a page of it.
  final String? pdfPath;
  final int Function()? pdfPage;

  /// Its pages are a scan's (read by OCR, or not yet): its text is not the
  /// PDF's own, so its columns are not offered.
  final bool scanned;

  /// How a PDF's lines side by side are read now, and its text read again
  /// in other columns (the sheet closed first): offered where its page
  /// offers Columns, for a PDF whose text is its own.
  final PdfColumns? pdfColumns;
  final Future<void> Function(PdfColumns columns)? onColumns;

  /// Whether this book's footnotes and endnotes are read aloud, and the choice
  /// made for it alone (the sheet closed first); null where it has none.
  final bool? notesAloud;
  final Future<void> Function(bool on)? onNotesAloud;

  /// Its pages are shown whatever Show the real pages says: a scan not read
  /// by OCR yet, which has no text to show instead. One read by OCR shows
  /// its text unless its real pages are asked for.
  final bool pagesAlways;

  /// The book has its own recorded narration (an EPUB's media overlays),
  /// so it can be read in that instead of a voice.
  final bool narration;

  /// The recording its site has made of this article, when it has one: the
  /// article is read in it, unless a voice is chosen.
  final SiteRecording? recording;

  /// Whether this book is read in its own narration, or this article in its
  /// site's recording.
  bool get narrated => switch (bookId) {
        null => false,
        final id when recording != null => prefs.inRecording(id),
        final id => narration && prefs.narratedBooks.contains(id),
      };

  /// Read this book in its own narration; choosing a voice reads it in
  /// that voice again.
  void chooseNarration() {
    final id = bookId;
    if (id == null) return;
    prefs.narratedBooks.add(id);
    prefs.save();
    onChanged(restart: true);
  }

  /// The page's light, moved by the Read tab's sliders as they move, and
  /// auto-scroll, started there: only an open book's page has them.
  final ValueNotifier<PageLight>? light;
  final AutoScroll? autoScroll;

  /// The book's characters, where they are offered (the reader, once it
  /// has found anyone speaking in the book): how their lines are read now,
  /// and the sheet that gives them voices of their own, done when it closes.
  final String Function()? characters;
  final Future<void> Function()? onCharacters;

  Timer? _sampleTimer;

  /// The book's own voice, else the one for its language, else the best
  /// installed voice for that language.
  String? get voiceName {
    final catalog = VoiceCatalog.instance;
    final own = bookId == null ? null : prefs.voiceByBook[bookId];
    if (own != null && catalog.byName(own) != null) return own;
    // Only a voice of this language: a Bengali voice chosen for a Bengali
    // novel once taken for English was saved as English's default.
    final chosen = prefs.voiceByLanguage[language] ?? prefs.voiceByLanguage[sameLanguage(language)];
    final usual = catalog.byName(chosen);
    if (usual != null && _speaksIt(usual.name)) return usual.name;
    // It is there no more (its key taken away, its engine removed): the
    // reader's next favourite.
    if (chosen != null && usual == null && catalog.loaded) {
      if (standInsFor(prefs, language).firstOrNull case final next?) return next;
    }
    final here = catalog.downloadedFor(language);
    if (here != null) return here.name;
    // None of its own on the phone: the usual voice of the language read
    // in its place (a Ukrainian book in the reader's Russian voice).
    final near = catalog.voiceLanguageFor(language);
    if (near != language) {
      final stand = catalog.byName(prefs.voiceByLanguage[near]);
      if (stand != null && stand.language == near) return stand.name;
    }
    return catalog.bestFor(language)?.name;
  }

  /// Whether [name] reads this language, so that it can be its usual voice.
  bool _speaksIt(String name) {
    final v = VoiceCatalog.instance.byName(name);
    return v != null && sameLanguage(v.language) == sameLanguage(language) || readsAnyLanguage(name);
  }

  /// Use [name] for this book, and as the usual voice of its language when it
  /// speaks that language (another language's voice stays this book's own).
  /// An article keeps none of its own: they are all read in the usual one, so
  /// a voice chosen on one is heard in every other, started before or not.
  void chooseVoice(String name) {
    // The natural voice an online one takes over from: it reads while that is
    // out of reach.
    for (final v in [voiceName, name]) {
      if (isNeural(v) && VoiceCatalog.instance.byName(v)?.language == language) prefs.standbyByLanguage[language] = v!;
    }
    final usual = _speaksIt(name);
    if (bookId != null) {
      prefs.voiceByBook[bookId!] = article && usual ? '' : name;
      prefs.narratedBooks.remove(bookId);
    }
    if (usual) prefs.voiceByLanguage[language] = name;
    prefs.save();
    onChanged(restart: true);
  }

  /// How the voice is chosen now, to be put back by an Undo.
  void Function() rememberVoice() {
    final id = bookId;
    final own = id == null ? null : prefs.voiceByBook[id];
    final narrated = id != null && prefs.narratedBooks.contains(id);
    final usual = prefs.voiceByLanguage[language];
    final standby = prefs.standbyByLanguage[language];
    void put(Map<String, String> map, String key, String? value) => value == null ? map.remove(key) : map[key] = value;
    return () {
      if (id != null) {
        put(prefs.voiceByBook, id, own);
        narrated ? prefs.narratedBooks.add(id) : prefs.narratedBooks.remove(id);
      }
      put(prefs.voiceByLanguage, language, usual);
      put(prefs.standbyByLanguage, language, standby);
      prefs.save();
      onChanged(restart: true);
    };
  }

  /// The voice dialogue is read in, when this book has its own for it.
  String? get dialogueVoice {
    final chosen = bookId == null ? null : prefs.dialogueByBook[bookId];
    return chosen != null && VoiceCatalog.instance.byName(chosen) != null && chosen != voiceName ? chosen : null;
  }

  /// Read this book's dialogue in [name], or in the narrator's voice (null).
  void chooseDialogueVoice(String? name) {
    final id = bookId;
    if (id == null) return;
    if (name == null) {
      prefs.dialogueByBook.remove(id);
    } else {
      prefs.dialogueByBook[id] = name;
    }
    prefs.save();
    onChanged(restart: true);
  }

  bool get playing => isPlaying?.call() ?? false;

  /// A setting you can hear changed (speed, style, pitch, pauses). While the
  /// book plays it restarts from the current sentence; otherwise a short
  /// sample is said a moment after the last change, so a slider being dragged
  /// is heard once, where it stopped.
  void changedAudibly() {
    onChanged(restart: true);
    final preview = onPreview;
    final voice = voiceName;
    if (playing || preview == null || voice == null) return;
    _sampleTimer?.cancel();
    _sampleTimer = Timer(const Duration(milliseconds: 650), () => preview(voice));
  }
}

/// The reader's settings: a Listen tab (speed, sleep timer, voice, style,
/// fine-tune) and a Read tab (how the page looks).
Future<void> showListenSheet(
  BuildContext context,
  ListenController controller, {
  ListenFocus focus = ListenFocus.all,
}) =>
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      // The full sheet draws its own surface, so that it can fade while a
      // choice is held, and leaves the page undimmed: its colours are among
      // what is set here.
      backgroundColor: focus == ListenFocus.speed ? null : Colors.transparent,
      barrierColor: focus == ListenFocus.speed ? null : Colors.transparent,
      elevation: focus == ListenFocus.speed ? null : 0,
      shape: focus == ListenFocus.speed ? null : const RoundedRectangleBorder(),
      // On a foldable's inside screen from edge to edge: with the page not
      // dimmed, the player's ends stuck out on both sides of it.
      constraints: focus == ListenFocus.speed ? null : const BoxConstraints(maxWidth: 900),
      showDragHandle: focus == ListenFocus.speed,
      builder: (_) => carryTint(context, _ReaderSettingsSheet(controller: controller, focus: focus)),
    );

class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet({required this.controller, required this.focus});

  final ListenController controller;
  final ListenFocus focus;

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  final _catalog = VoiceCatalog.instance;
  late SleepChoice _sleep = widget.controller.sleep;
  late int _tab = widget.focus == ListenFocus.read ? 1 : 0;

  /// The full sheet's list, under its tabs.
  final _scroll = ScrollController();
  bool _fineTune = false;

  /// The choice held in the Read tab, shown on the whole page meanwhile.
  String? _held;

  ListeningPrefs get _prefs => widget.controller.prefs;
  PipelineSettings get _s => _prefs.settings;

  /// Where the voice is heard now, for Highlight timing (each route keeps
  /// its own).
  String _route = SpeechService.routeOther;

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_refresh);
    unawaited(const SpeechService().highlightRoute().then((r) {
      if (mounted) setState(() => _route = r);
    }));
    if (_tab == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.controller.onLook?.call(true);
      });
    }
  }

  @override
  void dispose() {
    _catalog.removeListener(_refresh);
    widget.controller.onLook?.call(false);
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _set(PipelineSettings next, {required bool restart, bool custom = true}) {
    setState(() {
      _prefs.settings = next;
      if (custom) _prefs.presetId = null;
    });
    _prefs.save();
    if (restart) {
      widget.controller.changedAudibly();
    } else {
      widget.controller.onChanged(restart: false);
    }
  }

  void _speedChanged({required bool restart}) =>
      restart ? widget.controller.changedAudibly() : widget.controller.onChanged(restart: false);

  @override
  Widget build(BuildContext context) {
    final speedOnly = widget.focus == ListenFocus.speed;
    final height = MediaQuery.sizeOf(context).height;
    final children = speedOnly
        ? [
            SectionTitle('Speed', note: languageName(widget.controller.language)),
            const SizedBox(height: Gap.m),
            SpeedControl(
              prefs: _prefs,
              onChanged: _speedChanged,
              bookId: widget.controller.bookId,
              article: widget.controller.article,
              language: widget.controller.language,
            ),
          ]
        : [
            // A fade-through: one tab's settings fade away, then the other's
            // fade in, drifting from the side of the tab that was tapped.
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.page),
              switchInCurve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
              switchOutCurve: const Interval(0.6, 1),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, if (current != null) current],
              ),
              transitionBuilder: (child, animation) {
                final arriving = child.key == ValueKey(_tab);
                final side = _tab == 1 ? 1.0 : -1.0;
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: animation.drive(
                      Tween(begin: Offset((arriving ? side : -side) * 0.06, 0), end: Offset.zero),
                    ),
                    child: child,
                  ),
                );
              },
              child: Column(
                key: ValueKey(_tab),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _tab == 0 ? _listen(context) : _read(context),
              ),
            ),
          ];
    final list = ListView(
      key: const Key('reader-settings'),
      controller: speedOnly ? null : _scroll,
      shrinkWrap: speedOnly,
      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
      children: children,
    );
    if (speedOnly) {
      return ConstrainedBox(constraints: BoxConstraints(maxHeight: height * 0.45), child: list);
    }
    // How the page looks is set with the page in sight, so that tab is a low
    // one: three fifths of the screen at most, and less where its lines
    // stand two abreast. It never stands beside the page, which would then
    // be narrower than it is read. The two tabs stay put above what scrolls,
    // so the long Read tab never takes them out of reach.
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final tall = _tab == 0 ? height * 0.8 : math.min(height * 0.6, wide ? math.max(height * 0.42, 330.0) : height);
    final theme = Theme.of(context).bottomSheetTheme;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        AnimatedOpacity(
          opacity: _held == null ? 1 : 0,
          duration: Motion.of(context, Motion.quick),
          child: Material(
            color: theme.modalBackgroundColor,
            surfaceTintColor: Colors.transparent,
            elevation: 6,
            shape: theme.shape,
            clipBehavior: Clip.antiAlias,
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.standard),
              curve: Motion.out,
              height: tall,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _handle(context, theme),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                    child: ChoiceRow<int>(
                      options: const [(0, 'Listen'), (1, 'Read')],
                      value: _tab,
                      onChanged: (t) {
                        if (t != _tab) widget.controller.onLook?.call(t == 1);
                        setState(() => _tab = t);
                        // The other tab starts at its top.
                        if (_scroll.hasClients) _scroll.jumpTo(0);
                      },
                    ),
                  ),
                  Expanded(child: list),
                ],
              ),
            ),
          ),
        ),
        if (_held case final held?)
          Positioned(
            // Over the player, which is in sight again, not on it.
            bottom: (widget.controller.foot?.call() ?? 0) + MediaQuery.viewPaddingOf(context).bottom + Gap.l,
            child: IgnorePointer(
              child: Material(
                key: const Key('look-held'),
                color: theme.modalBackgroundColor,
                elevation: 3,
                shape: const StadiumBorder(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
                  child: Text(held, style: Skin.ui(size: 14, weight: FontWeight.w500, color: Skin.inkOn(context))),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The sheet's handle, as every sheet has: this one draws its own surface.
  Widget _handle(BuildContext context, BottomSheetThemeData theme) => Semantics(
        label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
        container: true,
        onTap: () => Navigator.pop(context),
        child: SizedBox(
          height: 32,
          child: Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(color: theme.dragHandleColor, shape: const StadiumBorder()),
              child: SizedBox.fromSize(size: theme.dragHandleSize ?? const Size(36, 4)),
            ),
          ),
        ),
      );

  // ---------------------------------------------------------------- listen

  List<Widget> _listen(BuildContext context) => [
        SectionTitle('Speed', note: languageName(widget.controller.language)),
        const SizedBox(height: Gap.m),
        SpeedControl(
          prefs: _prefs,
          onChanged: _speedChanged,
          bookId: widget.controller.bookId,
          article: widget.controller.article,
          language: widget.controller.language,
        ),
        const SizedBox(height: Gap.xl),
        const SectionTitle('Sleep timer'),
        const SizedBox(height: Gap.m),
        ChoiceRow<SleepChoice>(
          options: const [
            (SleepChoice.off, 'Off'),
            (SleepChoice.min15, '15 min'),
            (SleepChoice.min30, '30 min'),
            (SleepChoice.min60, '1 hour'),
            (SleepChoice.chapterEnd, 'Chapter'),
          ],
          value: _sleep,
          minSegment: 60,
          onChanged: (c) {
            setState(() => _sleep = c);
            widget.controller.onSleep?.call(c);
          },
        ),
        const SizedBox(height: Gap.xl),
        SectionTitle('Voice', note: '${widget.controller.article ? 'Article' : 'Book'}: ${languageName(widget.controller.language)}'),
        const SizedBox(height: Gap.m),
        _voiceCard(context),
        // (An article's quotations are its writer's too.)
        if (widget.controller.bookId != null && !widget.controller.article) ...[
          const SizedBox(height: Gap.s),
          _dialogueCard(context),
        ],
        if (widget.controller.onCharacters != null) ...[
          const SizedBox(height: Gap.s),
          _charactersCard(context),
        ],
        const SizedBox(height: Gap.xl),
        const SectionTitle('Style'),
        const SizedBox(height: Gap.m),
        _style(context),
        const SizedBox(height: Gap.l),
        _fineTuneSection(context),
        if (widget.controller.notesAloud case final aloud?) ...[
          const SizedBox(height: Gap.xl),
          const SectionTitle('Notes'),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Read the notes aloud',
            subtitle: widget.controller.article
                ? 'In this article, each where it stands. Off, a tap on its number shows it'
                : 'In this book, each where it stands. Off, a tap on its number shows it',
            value: aloud,
            padding: EdgeInsets.zero,
            onChanged: (v) {
              final choose = widget.controller.onNotesAloud;
              if (choose == null) return;
              Navigator.pop(context);
              unawaited(choose(v));
            },
          ),
        ],
        const SizedBox(height: Gap.xl),
        const SectionTitle('Skip buttons'),
        const SizedBox(height: Gap.m),
        ChoiceRow<SkipBy>(
          options: [for (final s in SkipBy.values) (s, s.label)],
          value: _prefs.skipBy,
          minSegment: 80,
          onChanged: (s) {
            setState(() => _prefs.skipBy = s);
            _prefs.save();
          },
        ),
        const SizedBox(height: Gap.xs),
        Text(
          'What next and previous do on headphones, the lock screen and the notification. '
          'Previous starts the sentence again once it is under way.',
          style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
        ),
        if (widget.controller.bookId != null) ...[
          const SizedBox(height: Gap.xl),
          const SectionTitle('Reading rules'),
          const SizedBox(height: Gap.m),
          _rulesCard(context),
        ],
      ];

  Widget _voiceCard(BuildContext context) => switch (widget.controller.recording) {
        // How far its fetching and lining up are, as they go.
        final r? => ListenableBuilder(listenable: r, builder: (context, _) => _voiceNow(context)),
        null => _voiceNow(context),
      };

  Widget _voiceNow(BuildContext context) {
    final v = offerOf(widget.controller.voiceName);
    final String title;
    final String detail;
    final recording = widget.controller.recording;
    if (widget.controller.narrated) {
      title = recording == null ? "Book's own narration" : recordingTitle;
      detail = recording == null ? 'The recording that came with the book' : recordingLine(recording);
    } else if (!_catalog.loaded) {
      title = 'Loading voices…';
      detail = '';
    } else if (v == null) {
      title = 'No ${languageName(widget.controller.language)} voice';
      detail = 'Tap to choose one or install one';
    } else {
      title = v.name;
      detail = voiceWords([v.word, if (v.region.isNotEmpty) accentName(v.region), voicePlace(v)]);
    }
    return Material(
      color: Skin.raisedOn(context),
      borderRadius: BorderRadius.circular(Radii.row),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () async {
          await showVoiceSheet(context, widget.controller);
          if (mounted) setState(() {});
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.record_voice_over_rounded, color: Skin.accentInkOf(context), size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
                    if (detail.isNotEmpty)
                      Text(detail,
                          style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }

  /// Dialogue in a second voice: what is in quotation marks, read by another.
  Widget _dialogueCard(BuildContext context) {
    final c = widget.controller;
    final v = offerOf(c.dialogueVoice);
    return Material(
      color: Skin.raisedOn(context),
      borderRadius: BorderRadius.circular(Radii.row),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () => _pickDialogue(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.forum_outlined, color: Skin.accentInkOf(context), size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Dialogue', style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                    Text(
                      v == null ? 'In the same voice' : 'Words in quotation marks: ${v.name}',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }

  /// The book's characters, and the voices their lines are read in, as on
  /// the book's page.
  Widget _charactersCard(BuildContext context) {
    final c = widget.controller;
    return Material(
      color: Skin.raisedOn(context),
      borderRadius: BorderRadius.circular(Radii.row),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () async {
          await c.onCharacters!();
          // Who has a voice now, on the card.
          if (mounted) setState(() {});
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.groups_outlined, color: Skin.accentInkOf(context), size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WithPremiumMark(
                      size: 14,
                      child: Text('Characters', style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                    ),
                    Text(
                      c.characters?.call() ?? '',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }

  /// This book's reading rules: the words it says its own way, and what its
  /// voice skips (notes from an author or translator, rows of symbols).
  Widget _rulesCard(BuildContext context) {
    final c = widget.controller;
    final rules = ReadingRules.instance;
    final skips = [
      for (final p in SkipPreset.values)
        if (p != SkipPreset.links && rules.presetOn(p, book: c.bookId)) p.title.toLowerCase(),
    ];
    final words = rules.say.where((r) => r.book == c.bookId).length;
    return Material(
      color: Skin.raisedOn(context),
      borderRadius: BorderRadius.circular(Radii.row),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) =>
                RulesScreen(bookTitles: const {}, bookId: c.bookId, bookTitle: c.bookTitle, article: c.article),
          ));
          // What it skips now, on the card.
          if (mounted) setState(() {});
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.rule_rounded, color: Skin.accentInkOf(context), size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      words == 0
                          ? 'Words said your way'
                          : '${words == 1 ? '1 word' : '$words words'} said your way in this ${widget.controller.article ? 'article' : 'book'}',
                      style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context)),
                    ),
                    Text(
                      skips.isEmpty ? 'The voice skips no notes or symbols' : 'The voice skips ${skips.join(', ')}',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: Skin.inkFaintOn(context)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDialogue(BuildContext context) async {
    final c = widget.controller;
    // A natural narrator on a phone that keeps one natural voice loaded:
    // a second one is loaded again at every quote, a pause of a second or
    // more each time, so the phone's voices come first and it says so.
    final oneAtATime = isNeural(c.voiceName) && !NeuralEngine.instance.holdsTwo;
    final all = [
      for (final v in _catalog.forLanguage(c.language, keep: c.dialogueVoice))
        if (v.name != c.voiceName) v,
    ];
    final voices = oneAtATime
        ? [...all.where((v) => !isNeural(v.name)), ...all.where((v) => isNeural(v.name))]
        : all;
    final picked = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => carryTint(
        context,
        SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
            child: ListView(
              shrinkWrap: true,
              children: [
                const SheetHeader('Dialogue voice', subtitle: 'Who reads the words in quotation marks'),
                if (oneAtATime)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
                    child: Text(
                      'This phone keeps one natural voice loaded at a time, so a second natural voice '
                      'pauses at every quote while it loads. A phone voice switches at once.',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(ctx)),
                    ),
                  ),
                SheetAction(
                  icon: Icons.person_outline_rounded,
                  label: 'The same voice',
                  detail: 'Everything in the narrator\'s voice',
                  onTap: () => Navigator.pop(ctx, ''),
                ),
                for (final v in voices)
                  SheetAction(
                    icon: isNeural(v.name) ? Icons.auto_awesome_rounded : Icons.record_voice_over_outlined,
                    label: offerOf(v.name)?.name ?? _catalog.friendlyName(v),
                    detail: oneAtATime && isNeural(v.name)
                        ? '${v.languageLabel} · pauses at each quote here'
                        : v.languageLabel,
                    onTap: () => Navigator.pop(ctx, v.name),
                  ),
                const SizedBox(height: Gap.s),
              ],
            ),
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    c.chooseDialogueVoice(picked.isEmpty ? null : picked);
    setState(() {});
  }

  Widget _style(BuildContext context) {
    final active = SpeechPreset.all.where((p) => p.id == _prefs.presetId).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChoiceRow<String?>(
          options: [for (final p in SpeechPreset.all) (p.id, p.label)],
          value: _prefs.presetId,
          minSegment: 96,
          onChanged: (id) {
            final p = SpeechPreset.all.firstWhere((x) => x.id == id);
            setState(() {
              final book = widget.controller.bookId;
              _prefs.settings = p.settings.copyWith(speedScale: _prefs.settings.speedScale);
              if (book == null || !_prefs.speedByBook.containsKey(book)) {
                _prefs.setSpeed(p.settings.speedScale, language: widget.controller.language);
              }
              _prefs.presetId = p.id;
            });
            _prefs.save();
            widget.controller.changedAudibly();
          },
        ),
        const SizedBox(height: Gap.s),
        Text(
          active?.description ?? 'Custom: adjusted in Fine-tune.',
          style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
        ),
      ],
    );
  }

  Widget _fineTuneSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(Radii.row),
          onTap: () => setState(() => _fineTune = !_fineTune),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.s),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Fine-tune', style: Skin.title(context, size: 21)),
                      Text('Pitch, word spacing, pauses and loudness',
                          style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                    ],
                  ),
                ),
                AnimatedRotation(
                  turns: _fineTune ? 0.5 : 0,
                  duration: Motion.of(context, Motion.standard),
                  curve: Motion.emphasized,
                  child: Icon(Icons.expand_more_rounded, color: Skin.inkSoftOn(context)),
                ),
              ],
            ),
          ),
        ),
        // Unfolds below its heading, and folds back with its sliders still
        // drawn rather than vanishing first.
        AnimatedSwitcher(
          duration: Motion.of(context, Motion.page),
          switchInCurve: Motion.emphasized,
          switchOutCurve: Motion.emphasized,
          transitionBuilder: revealDown,
          child: _fineTune ? _fineTuneBody(context) : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  /// The pitch of the voice in use, which is that voice's own. Only the
  /// phone's own voices take a pitch: a natural, ElevenLabs or cloud voice
  /// is made elsewhere and the pitch is never sent to it (no pitch shift is
  /// built), so the row says so rather than offering a slider that does
  /// nothing, or leaving a pitch set elsewhere to vanish unexplained.
  Widget? _pitchRow(BuildContext context) {
    final voice = widget.controller.voiceName;
    if (voice == null) return null;
    if (!takesPitch(voice)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: Gap.m),
        child: Text(
          isNeural(voice)
              ? 'Pitch: a natural voice speaks at its own pitch, which cannot be changed.'
              : 'Pitch: this voice speaks at its own pitch, which cannot be changed.',
          style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
        ),
      );
    }
    final pitch = _prefs.pitchOf(voice);
    final google = (_prefs.engineId ?? _catalog.engineId) == 'com.google.android.tts';
    void set(double v) => setState(() => _prefs.setPitch(voice, v));
    return LabeledSlider(
      label: 'Pitch',
      value: pitch,
      min: -12,
      max: 12,
      display: '${pitch.toStringAsFixed(1)} st',
      note: pitch != 0 && google
          ? 'For this voice only. Away from 0, Google reads with an older, rougher model of the voice.'
          : 'For this voice only.',
      onChanged: (v) {
        set(v);
        widget.controller.onChanged(restart: false);
      },
      onChangeEnd: (v) {
        set(v);
        _prefs.save();
        widget.controller.changedAudibly();
      },
    );
  }

  /// How much later than the phone says the highlight (and the page) moves
  /// with the voice, for where it is heard now: Bluetooth headphones play a
  /// moment after the phone sends the sound, and not every one tells the
  /// phone how long (docs/05 section 5.9).
  Widget _highlightTiming() {
    final bluetooth = _route == SpeechService.routeBluetooth;
    final ms = _prefs.highlightOffset(_route);
    void set(double v) => setState(() => _prefs.highlightOffsetMs[_route] = (v / 10).round() * 10);
    return LabeledSlider(
      label: 'Highlight timing',
      value: ms.toDouble(),
      min: -200,
      max: 400,
      display: ms == 0 ? 'As heard' : '${ms > 0 ? '+' : ''}$ms ms',
      note: bluetooth
          ? 'For Bluetooth. Move it right if the highlight runs ahead of the voice.'
          : "For the phone's speaker and wired headphones. Move it right if the highlight runs ahead of the voice.",
      onChanged: set,
      onChangeEnd: (v) {
        set(v);
        _prefs.save();
        unawaited(const SpeechService().setHighlightOffsets(
          bluetoothMs: _prefs.highlightOffset(SpeechService.routeBluetooth),
          otherMs: _prefs.highlightOffset(SpeechService.routeOther),
        ));
      },
    );
  }

  Widget _fineTuneBody(BuildContext context) {
    final p = _s.punctuation;
    Widget row(String label, double value, double min, double max, String unit,
            PipelineSettings Function(double) apply,
            {int decimals = 0}) =>
        LabeledSlider(
          label: label,
          value: value,
          min: min,
          max: max,
          display: '${value.toStringAsFixed(decimals)}$unit',
          onChanged: (v) => _set(apply(v), restart: false),
          onChangeEnd: (v) => _set(apply(v), restart: true),
        );

    return Column(
      key: const ValueKey('fine-tune'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Gap.s),
        if (_pitchRow(context) case final pitch?) pitch,
        _highlightTiming(),
        row('Space between words', _s.wordGapMs.toDouble(), 0, 500, ' ms',
            (v) => _s.copyWith(wordGapMs: v.round())),
        row('Pause at commas', p.commaMs.toDouble(), 0, 800, ' ms',
            (v) => _s.copyWith(punctuation: p.copyWith(commaMs: v.round()))),
        row('Pause between sentences', _s.sentencePauseMs.toDouble(), 0, 2000, ' ms',
            (v) => _s.copyWith(sentencePauseMs: v.round())),
        row('Pause between paragraphs', _s.paragraphPauseMs.toDouble(), 0, 3000, ' ms',
            (v) => _s.copyWith(paragraphPauseMs: v.round())),
        SwitchRow(
          title: 'Shorter pauses when faster',
          subtitle: 'Above 1×, these pauses shrink with the speed, so 2× has no slow gaps. Off: always as set here.',
          value: _s.pausesFollowSpeed,
          padding: EdgeInsets.zero,
          onChanged: (v) => _set(_s.copyWith(pausesFollowSpeed: v), restart: true),
        ),
        row('Volume', _s.volume, 0, 1, '', (v) => _s.copyWith(volume: v), decimals: 2),
        SwitchRow(
          title: 'Even out loudness',
          value: _s.normaliseLoudness,
          padding: EdgeInsets.zero,
          onChanged: (v) => _set(_s.copyWith(normaliseLoudness: v), restart: true),
        ),
        const SizedBox(height: Gap.s),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              final natural = SpeechPreset.all.first;
              final voice = widget.controller.voiceName;
              setState(() {
                _prefs.settings = natural.settings.copyWith(speedScale: _s.speedScale);
                _prefs.presetId = natural.id;
                if (voice != null) _prefs.setPitch(voice, 0);
              });
              _prefs.save();
              widget.controller.changedAudibly();
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset to Natural'),
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ read

  List<Widget> _read(BuildContext context) => [
        LookRows(
          prefs: _prefs,
          language: widget.controller.language,
          onHeld: (held) => setState(() => _held = held),
          onChanged: () {
            setState(() {});
            widget.controller.onChanged(restart: false);
          },
        ),
        LookScope(
          prefs: _prefs,
          language: widget.controller.language,
          onChanged: () {
            setState(() {});
            widget.controller.onChanged(restart: false);
          },
        ),
        const SizedBox(height: Gap.m),
        // The page's colours are chosen by eye too: with it in sight, and not
        // under the layout and all it opens.
        const SectionTitle('Page'),
        const SizedBox(height: Gap.m),
        _PageTones.of(_prefs, widget.controller.language, () {
          setState(() {});
          widget.controller.onChanged(restart: false);
        }),
        const SizedBox(height: Gap.l),
        _WhileItReads(
          prefs: _prefs,
          onChanged: () {
            setState(() {});
            widget.controller.onChanged(restart: false);
          },
        ),
        const SizedBox(height: Gap.xl),
        if (widget.controller.light case final light?) ..._light(context, light),
        ReadingControls(
          prefs: _prefs,
          language: widget.controller.language,
          isPdf: widget.controller.isPdf,
          scanned: widget.controller.pagesAlways,
          // This book's own margins and contrast, under its real pages.
          realPages: switch (widget.controller.bookId) {
            final id? when widget.controller.isPdf => PdfPageControls(
                prefs: _prefs,
                bookId: id,
                path: widget.controller.pdfPath,
                page: widget.controller.pdfPage,
                textPdf: !widget.controller.scanned,
                onChanged: () {
                  setState(() {});
                  widget.controller.onChanged(restart: false);
                },
              ),
            _ => null,
          },
          // The app's light or dark lives in Settings.
          showTheme: false,
          // Set above, by eye.
          showLook: false,
          afterLayout: switch (widget.controller.autoScroll) {
            final auto? => _autoScroll(context, auto),
            null => null,
          },
          onChanged: () {
            setState(() {});
            widget.controller.onChanged(restart: false);
          },
        ),
        if (widget.controller.pdfColumns != null && widget.controller.onColumns != null) ...[
          const SizedBox(height: Gap.xl),
          const SectionTitle('Columns'),
          const SizedBox(height: Gap.m),
          _columnsCard(context),
        ],
      ];

  /// How the PDF's lines side by side are read, as its page's Columns: the
  /// choice made reads its text again, the sheet closed first so the page
  /// shows the book as it is read now.
  Widget _columnsCard(BuildContext context) {
    final c = widget.controller;
    final now = c.pdfColumns!;
    return Material(
      color: Skin.raisedOn(context),
      borderRadius: BorderRadius.circular(Radii.row),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row),
        onTap: () async {
          final to = await showPdfColumns(context, title: c.bookTitle ?? '', current: now);
          if (to == null || !context.mounted) return;
          Navigator.pop(context);
          unawaited(c.onColumns!(to));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.view_column_outlined, color: Skin.accentInkOf(context), size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Columns', style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
                    Text(
                      pdfColumnsLabel(now),
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }

  /// The page's light: how bright (at the left end, darker than the phone
  /// goes) and how warm, and the phone's own again. The page follows the
  /// sliders as they move; they are kept when let go.
  List<Widget> _light(BuildContext context, ValueNotifier<PageLight> light) {
    final now = PageLight.of(_prefs);
    final brightness = now.brightness;
    void set({double? to, double? warmth, bool keep = false}) {
      setState(() {
        if (to != null) _prefs.pageBrightness = to;
        if (warmth != null) _prefs.pageWarmth = warmth;
      });
      light.value = PageLight.of(_prefs);
      if (keep) _prefs.save();
    }

    String bright(double v) => v < PageLight.below
        ? 'Darker than the phone'
        : '${((v - PageLight.below) / (1 - PageLight.below) * 100).round()}%';
    String warm(double v) => v <= 0 ? 'Off' : '${(v * 100).round()}%';
    return [
      const SectionTitle('Light'),
      const SizedBox(height: Gap.m),
      LabeledSlider(
        label: 'Brightness',
        value: brightness ?? PageLight.resting,
        min: 0,
        max: 1,
        display: brightness == null ? 'As the phone is' : bright(brightness),
        note: 'At its left end, darker than the phone goes.',
        spoken: (v) => brightness == null && v == PageLight.resting ? 'As the phone is' : bright(v),
        onChanged: (v) => set(to: v),
        onChangeEnd: (v) => set(to: v, keep: true),
      ),
      LabeledSlider(
        label: 'Warmth',
        value: now.warmth,
        min: 0,
        max: 1,
        display: warm(now.warmth),
        note: 'Amber over the page, for reading at night.',
        spoken: warm,
        onChanged: (v) => set(warmth: v),
        onChangeEnd: (v) => set(warmth: v, keep: true),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: now.isPhone
              ? null
              : () {
                  setState(() {
                    _prefs.pageBrightness = null;
                    _prefs.pageWarmth = 0;
                  });
                  light.value = PageLight.phone;
                  _prefs.save();
                },
          icon: const Icon(Icons.restart_alt_rounded, size: 18),
          label: const Text('As the phone is'),
        ),
      ),
      const SizedBox(height: Gap.xl),
    ];
  }

  /// Auto-scroll, under the layout it moves: how fast (in pages, how long
  /// on each page), and Start, which closes the sheet onto the page moving;
  /// Stop while it runs.
  Widget _autoScroll(BuildContext context, AutoScroll auto) => ListenableBuilder(
        listenable: auto,
        builder: (context, _) {
          final realPages = widget.controller.isPdf && _prefs.pdfPages;
          final pages = _prefs.pages || (!realPages && _prefs.pageLayout == PageLayout.two);
          // A PDF's real pages scroll as pictures; in pages they turn.
          final can = !realPages || pages;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: Gap.xl),
              const SectionTitle('Auto-scroll'),
              const SizedBox(height: Gap.m),
              StepperControl(
                value: auto.label(pages: pages),
                minusTooltip: pages ? 'Longer on each page' : 'Scroll slower',
                plusTooltip: pages ? 'Shorter on each page' : 'Scroll faster',
                valueStyle: Skin.ui(size: 17, weight: FontWeight.w700, color: Skin.inkOn(context), tabular: true),
                onMinus: auto.canSlowDown(pages: pages) ? () => auto.slowDown(pages: pages) : null,
                onPlus: auto.canSpeedUp(pages: pages) ? () => auto.speedUp(pages: pages) : null,
              ),
              const SizedBox(height: Gap.s),
              Text(
                !can
                    ? 'The real pages turn by themselves in pages: choose Pages above.'
                    : '${pages ? 'A page turns by itself' : 'The page moves on by itself'} until the chapter ends, '
                        'and a touch holds it a moment. Starting it stops the voice, and Play stops it.',
                style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
              ),
              const SizedBox(height: Gap.m),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: !can
                      ? null
                      : () {
                          if (auto.on) {
                            auto.stop();
                            return;
                          }
                          auto.start();
                          Navigator.of(context).maybePop();
                        },
                  icon: Icon(auto.on ? Icons.stop_rounded : Icons.play_arrow_rounded),
                  label: Text(auto.on ? 'Stop auto-scroll' : 'Start auto-scroll'),
                ),
              ),
            ],
          );
        },
      );
}

/// The common speeds: the speed sheet's row, and the steps of the media
/// card's speed button (which has an icon for each).
const speedPresets = [0.75, 1.0, 1.25, 1.5, 2.0];

/// Speed: − value + for fine steps, and one row of common speeds. With a
/// [bookId], the speed that book reads at, and the choice to keep it for
/// that book only (docs/05 section 5.1); without, its language or the default.
/// A book is read carefully or quickly, each at a speed of its own.
class SpeedControl extends StatefulWidget {
  const SpeedControl({super.key, required this.prefs, required this.onChanged, this.bookId, this.language, this.article = false});

  final ListeningPrefs prefs;
  final void Function({required bool restart}) onChanged;
  final String? bookId;
  final String? language;

  /// What it is called: an article, or a book.
  final bool article;

  @override
  State<SpeedControl> createState() => _SpeedControlState();
}

class _SpeedControlState extends State<SpeedControl> {
  double get _speed => widget.prefs.speedFor(widget.bookId, language: widget.language);

  bool get _own => widget.bookId != null && widget.prefs.speedByBook.containsKey(widget.bookId);

  void _setSpeed(double v) {
    final next = ((v * 20).round() / 20).clamp(0.5, 3.0).toDouble(); // Steps of 0.05.
    setState(() => widget.prefs.setSpeed(next, book: widget.bookId, language: widget.language));
    widget.prefs.save();
    widget.onChanged(restart: true);
  }

  void _setOwn(bool own) {
    final before = _speed;
    setState(() => widget.prefs.setOwnSpeed(widget.bookId!, own, language: widget.language));
    widget.prefs.save();
    // Returning to the language speed is heard if it differs.
    widget.onChanged(restart: _speed != before);
  }

  bool get _quick => widget.prefs.isQuick(widget.bookId);

  void _setQuick(bool quick) {
    final before = _speed;
    setState(() => widget.prefs.setQuick(widget.bookId!, quick));
    widget.prefs.save();
    widget.onChanged(restart: _speed != before);
  }

  @override
  Widget build(BuildContext context) {
    final preset = speedPresets.where((p) => (p - _speed).abs() < 0.001).firstOrNull;
    // A speed between the common ones (1.35 after + and −) is a segment of
    // its own, in its place and lit, until a common one is picked. Six fit
    // a phone's width without their "×" (the value above has it).
    final own = preset == null;
    final speeds = [...speedPresets, if (own) _speed]..sort();
    final prefs = widget.prefs;
    final only = 'For this ${widget.article ? 'article' : 'book'} only';
    return Column(
      children: [
        // Two speeds to go between: what deserves care, and what does not.
        if (widget.bookId != null) ...[
          ChoiceRow<bool>(
            key: const Key('quick-row'),
            options: [
              (false, 'Careful ${trimSpeed(prefs.carefulSpeedFor(widget.bookId, language: widget.language))}×'),
              (true, 'Quick ${trimSpeed(prefs.quickSpeed(language: widget.language))}×'),
            ],
            value: _quick,
            onChanged: _setQuick,
          ),
          const SizedBox(height: Gap.m),
        ],
        StepperControl(
          value: '${trimSpeed(_speed)}×',
          minusTooltip: 'Slower',
          plusTooltip: 'Faster',
          onMinus: _speed > 0.5 ? () => _setSpeed(_speed - 0.05) : null,
          onPlus: _speed < 3.0 ? () => _setSpeed(_speed + 0.05) : null,
        ),
        const SizedBox(height: Gap.m),
        ChoiceRow<double?>(
          key: const Key('speed-row'),
          options: [for (final p in speeds) (p, own ? trimSpeed(p) : '${trimSpeed(p)}×')],
          value: own ? _speed : preset,
          minSegment: own ? 44 : 54,
          onChanged: (v) => _setSpeed(v!),
        ),
        // The quick speed is every quick one's.
        if (widget.bookId != null && !_quick)
          SwitchRow(
            title: _own
                ? '$only (${languageName(widget.language ?? 'en')} ${trimSpeed(widget.prefs.speedFor(null, language: widget.language))}×)'
                : only,
            value: _own,
            padding: EdgeInsets.zero,
            onChanged: _setOwn,
          ),
      ],
    );
  }
}

/// How the page looks: size, font, spacing, margins, alignment, theme.
/// Used by the reader's sheet and by Settings, so the two never disagree.
class ReadingControls extends StatelessWidget {
  const ReadingControls({
    super.key,
    required this.prefs,
    required this.onChanged,
    this.language = 'en',
    this.isPdf = false,
    this.scanned = false,
    this.realPages,
    this.showTheme = true,
    this.showLook = true,
    this.afterLayout,
  });

  final ListeningPrefs prefs;
  final VoidCallback onChanged;
  final String language;
  final bool isPdf;

  /// A scan not read by OCR yet: shown as pages whatever Show the real
  /// pages says, so what is set for them is always offered.
  final bool scanned;

  /// Under Show the real pages, where a book is open: its own margins and
  /// contrast (PdfPageControls), in place of Crop margins.
  final Widget? realPages;
  final bool showTheme;

  /// Size, font, weight, line spacing, margins and the page's colours: not
  /// here in the reader's sheet, which has them first (LookRows).
  final bool showLook;

  /// Under the layout's choice, where a book's page is open: its auto-scroll.
  final Widget? afterLayout;

  void _apply(void Function() change) {
    change();
    prefs.save();
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context).width;
    final type = prefs.typeFor(language);
    final page = PageStyle.pageWidth(context, prefs);
    final wide = PageStyle.widthCounts(context, type, page, language: language);
    final twoPages = PageStyle.twoPages(context, prefs);
    // Tight pages have their own line spacing, margins and paragraphs.
    final tight = PageStyle.isTight(context, prefs);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showLook) ...[
            LookScope(prefs: prefs, language: language, onChanged: onChanged),
            const SizedBox(height: Gap.l),
          ],
          // Layout first: Scroll or Pages was seven sections down, and
          // looked missing.
          const SectionTitle('Layout'),
          const SizedBox(height: Gap.m),
          ChoiceRow<bool>(
            options: const [(false, 'Scroll'), (true, 'Pages')],
            value: prefs.pages,
            onChanged: (v) => _apply(() => prefs.pages = v),
          ),
          const SizedBox(height: Gap.l),
          const SectionTitle('Page layout'),
          const SizedBox(height: Gap.m),
          ChoiceRow<PageLayout>(
            options: [for (final mode in PageLayout.values) (mode, mode.label)],
            value: prefs.pageLayout,
            onChanged: (v) => _apply(() => prefs.pageLayout = v),
          ),
          growIn(
            context,
            !twoPages
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: Gap.m),
                    child: ChoiceRow<bool>(
                      options: const [(false, 'Comfortable'), (true, 'Tight')],
                      value: prefs.tightPages,
                      onChanged: (v) => _apply(() => prefs.tightPages = v),
                    ),
                  ),
          ),
          // Only pages are turned: their settings open in under the choice.
          growIn(
            context,
            !prefs.pages
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: Gap.l),
                      ChoiceRow<PageTurn>(
                        options: [for (final t in PageTurn.values) (t, t.label)],
                        value: PageTurn.byName(prefs.pageTurn),
                        onChanged: (t) => _apply(() => prefs.pageTurn = t.name),
                      ),
                      const SizedBox(height: Gap.s),
                      SwitchRow(
                        title: 'Tap the sides to turn',
                        subtitle: 'Left for back, right for on; the middle shows the controls',
                        value: prefs.tapToTurn,
                        padding: EdgeInsets.zero,
                        onChanged: (v) => _apply(() => prefs.tapToTurn = v),
                      ),
                      const SizedBox(height: Gap.s),
                      SwitchRow(
                        title: 'Volume keys turn pages',
                        subtitle: 'Down for on, up for back. While a book is read aloud they change the volume',
                        value: prefs.volumeKeys,
                        padding: EdgeInsets.zero,
                        onChanged: (v) => _apply(() => prefs.volumeKeys = v),
                      ),
                    ],
                  ),
          ),
          // A scroll has no pages to turn: a sideways swipe is free there.
          growIn(
            context,
            prefs.pages || prefs.pageLayout == PageLayout.two
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: Gap.m),
                    child: ScrollSwipeRows(prefs: prefs, apply: _apply),
                  ),
          ),
          if (afterLayout case final after?) after,
          const SizedBox(height: Gap.xl),
          if (showLook) ...[
            const SectionTitle('Page'),
            const SizedBox(height: Gap.m),
            _PageTones.of(prefs, language, onChanged),
            const SizedBox(height: Gap.l),
            _WhileItReads(prefs: prefs, onChanged: onChanged),
            const SizedBox(height: Gap.xl),
            const SectionTitle('Text size'),
            const SizedBox(height: Gap.m),
            StepperControl(
              value: 'Aa',
              minusTooltip: 'Smaller text',
              plusTooltip: 'Larger text',
              valueStyle: Skin.page(context, size: type.textSize, font: type.bookFont, language: language, height: 1.2),
              onMinus: type.textSize > 14 ? () => _apply(() => type.textSize -= 1) : null,
              onPlus: type.textSize < 30 ? () => _apply(() => type.textSize += 1) : null,
            ),
            const SizedBox(height: Gap.xl),
            const SectionTitle('Font'),
            const SizedBox(height: Gap.m),
            ChoiceRow<BookFont>(
              options: [
                for (final f in BookFont.values)
                  if (f != BookFont.own || prefs.ownFont != null) (f, f.label),
              ],
              value: type.bookFont,
              minSegment: 72,
              premium: const {BookFont.own},
              onChanged: (f) async {
                if (f == BookFont.own && !await premiumGate(context, PremiumFeature.ownFont)) return;
                _apply(() => type.bookFont = f);
              },
            ),
            const SizedBox(height: Gap.s),
            Text(
              isGreekLanguage(language) ? 'Μια ήσυχη μέρα το φως έπεφτε ανάμεσα στα δέντρα.' : 'The quick brown fox jumps over the lazy dog.',
              style: Skin.page(context,
                      size: 17,
                      font: type.bookFont,
                      language: language,
                      height: 1.4,
                      spacing: type.letterSpacing,
                      weight: type.textWeight)
                  .copyWith(color: Skin.inkSoftOn(context)),
            ),
            const SizedBox(height: Gap.xs),
          ],
          // Away from the fonts it is one of, it says what it is.
          if (!showLook && prefs.ownFont != null) const SectionTitle('Your own font'),
          OwnFontRow(prefs: prefs, language: language, onChanged: onChanged),
          if (showLook) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Weight'),
            const SizedBox(height: Gap.m),
            ChoiceRow<int>(
              options: const [(300, 'Lighter'), (400, 'Regular'), (500, 'Medium'), (600, 'Bold')],
              value: type.textWeight,
              onChanged: (w) => _apply(() => type.textWeight = w),
            ),
          ],
          const SizedBox(height: Gap.xl),
          const SectionTitle('Letter spacing'),
          const SizedBox(height: Gap.m),
          ChoiceRow<double>(
            options: const [(-0.3, 'Tight'), (0, 'Normal'), (0.6, 'Wide'), (1.2, 'Wider')],
            value: type.letterSpacing,
            onChanged: (v) => _apply(() => type.letterSpacing = v),
          ),
          if (showLook && !tight) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Line spacing'),
            const SizedBox(height: Gap.m),
            ChoiceRow<double>(
              options: const [(1.45, 'Compact'), (1.6, 'Normal'), (1.8, 'Relaxed')],
              value: type.lineHeight,
              onChanged: (v) => _apply(() => type.lineHeight = v),
            ),
          ],
          // On a narrow page the margins alone say how long a line is, and on
          // a wide one its width may leave them nothing to do.
          if (showLook && !tight && wide) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Line width'),
            const SizedBox(height: Gap.m),
            ChoiceRow<LineWidth>(
              options: [for (final width in LineWidth.values) (width, width.label)],
              value: type.lineWidth,
              onChanged: (v) => _apply(() => type.lineWidth = v),
            ),
          ],
          if (showLook && !tight && (!wide || PageStyle.marginCounts(context, type, page, language: language))) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Margins'),
            const SizedBox(height: Gap.m),
            ChoiceRow<double>(
              options: [
                if (screen < 600) ...const [(0.0, 'None'), (7.0, 'Slim')],
                ...const [(14.0, 'Narrow'), (22.0, 'Normal'), (34.0, 'Wide')],
                if (screen >= 600) const (72.0, 'Extra wide'),
              ],
              value: type.margin,
              onChanged: (v) => _apply(() => type.margin = v),
            ),
          ],
          if (!tight) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Paragraphs'),
            const SizedBox(height: Gap.m),
            ChoiceRow<bool>(
              options: const [(false, 'Spaced'), (true, 'Indented')],
              value: type.indent,
              onChanged: (v) => _apply(() => type.indent = v),
            ),
          ],
          if (showTheme) ...[
            const SizedBox(height: Gap.xl),
            const SectionTitle('Theme'),
            const SizedBox(height: Gap.m),
            ChoiceRow<ThemeMode>(
              options: const [(ThemeMode.system, 'Phone'), (ThemeMode.light, 'Light'), (ThemeMode.dark, 'Dark')],
              value: prefs.themeMode,
              onChanged: (m) => _apply(() => prefs.themeMode = m),
            ),
          ],
          const SizedBox(height: Gap.l),
          SwitchRow(
            title: 'Justify text',
            subtitle: 'Straight right edge, like a printed book',
            value: type.justify,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => type.justify = v),
          ),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Full screen',
            subtitle: "Hide the phone's status and navigation bars while reading",
            value: prefs.fullScreen,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => prefs.fullScreen = v),
          ),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Keep screen on',
            subtitle: 'While an article or a book is open. With nothing playing and no touch for five minutes, it may sleep',
            value: prefs.keepScreenOn,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => prefs.keepScreenOn = v),
          ),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Back to reading icon',
            subtitle: 'Beside the small player, when you scroll away from what is read aloud',
            value: prefs.backIcon,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => prefs.backIcon = v),
          ),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Skip back on the small player',
            subtitle: 'A sentence back at each tap, without opening the large one',
            value: prefs.smallSkipBack,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => prefs.smallSkipBack = v),
          ),
          const SizedBox(height: Gap.s),
          SwitchRow(
            title: 'Tap a picture to enlarge it',
            subtitle: 'Off: hold the picture instead, and a tap shows or hides the controls',
            value: prefs.tapPictures,
            padding: EdgeInsets.zero,
            onChanged: (v) => _apply(() => prefs.tapPictures = v),
          ),
          if (isPdf) ...[
            const SizedBox(height: Gap.s),
            SwitchRow(
              title: 'Show the real pages',
              subtitle: 'The PDF as printed, instead of text that reflows',
              value: prefs.pdfPages,
              padding: EdgeInsets.zero,
              onChanged: (v) => _apply(() => prefs.pdfPages = v),
            ),
            // Only the real pages have margins to cut: it opens in under them.
            growIn(
              context,
              !prefs.pdfPages && !scanned
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(top: Gap.s),
                      child: realPages ??
                          SwitchRow(
                            title: 'Crop margins',
                            subtitle: 'The white edges cut away, so the print is larger. Pictures stay whole',
                            value: prefs.pdfCrop,
                            padding: EdgeInsets.zero,
                            onChanged: (v) => _apply(() => prefs.pdfCrop = v),
                          ),
                    ),
            ),
          ],
        ],
      );
  }
}

/// How the sentence being read is told from the rest: washed in colour, or
/// lit on a dimmed page, as on the Now screen.
class _WhileItReads extends StatelessWidget {
  const _WhileItReads({required this.prefs, required this.onChanged});

  final ListeningPrefs prefs;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('As the voice reads', style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context))),
          const SizedBox(height: Gap.s),
          ChoiceRow<bool>(
            options: const [(false, 'Highlighted'), (true, 'Lit')],
            value: prefs.litWords,
            onChanged: (v) {
              prefs.litWords = v;
              prefs.save();
              onChanged();
            },
          ),
          growIn(
            context,
            !prefs.litWords
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: Gap.s),
                    child: Text(
                      'The page dims and the sentence and its word stay bright, as on the Now screen.',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context)),
                    ),
                  ),
          ),
        ],
      );
}

/// The page tones side by side, each a little page of its own paper and
/// ink, the chosen one ringed.
class _PageTones extends StatelessWidget {
  const _PageTones({required this.selected, required this.font, required this.onPick});

  /// Those of [prefs], kept as they are picked.
  static Widget of(ListeningPrefs prefs, String language, VoidCallback onChanged) => Builder(
        builder: (context) => _PageTones(
          selected: openTone(prefs.pageTone),
          font: prefs.typeFor(language).bookFont,
          onPick: (t) async {
            if (premiumTone(t) && !await premiumGate(context, PremiumFeature.pageTones)) return;
            prefs.pageTone = t.id;
            prefs.save();
            onChanged();
          },
        ),
      );

  final PageTone selected;
  final BookFont font;
  final ValueChanged<PageTone> onPick;

  @override
  // A row that scrolls: the tones each a swatch of their own width, the
  // designer ones after the five.
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // Comes to rest on a whole swatch.
        physics: const CardSnapPhysics(extent: 76 + Gap.s),
        child: Row(
        children: [
          for (final t in PageTone.all) ...[
            if (t != PageTone.all.first) const SizedBox(width: Gap.s),
            SizedBox(
              width: 76,
              child: Semantics(
                button: true,
                selected: t == selected,
                label: 'Page: ${t.label}',
                child: GestureDetector(
                  onTap: () => onPick(t),
                  // The designer tones are Premium's: a lock in the corner.
                  child: PremiumCorner(
                    premium: premiumTone(t),
                    inset: 4,
                    size: 16,
                    child: AnimatedContainer(
                      duration: Motion.of(context, Motion.quick),
                      height: 72,
                      decoration: t.paperOf(context).copyWith(
                            borderRadius: BorderRadius.circular(Radii.chip),
                            border: Border.all(
                              color: t == selected ? Skin.accentMarkOf(context) : Skin.outlineOn(context),
                              width: t == selected ? 2.5 : 1,
                            ),
                          ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // A sign: the swatch keeps its height with large text.
                          Text('Aa',
                              textScaler: TextScaler.noScaling,
                              style: Skin.page(context, size: 22, font: font, height: 1.1).copyWith(color: t.inkOf(context))),
                          const SizedBox(height: 2),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(t.label.toUpperCase(),
                                  style: Skin.meta(context, size: 9.5, color: t.ink ?? Skin.inkSoftOn(context))),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      );
}

/// Under the fonts: the reader's own font (BookFont.own), to add from a
/// font file on the phone, change, or remove.
class OwnFontRow extends StatefulWidget {
  const OwnFontRow({super.key, required this.prefs, required this.onChanged, this.language = 'en'});

  /// The language whose page is given the font.
  final String language;

  final ListeningPrefs prefs;
  final VoidCallback onChanged;

  @override
  State<OwnFontRow> createState() => _OwnFontRowState();
}

class _OwnFontRowState extends State<OwnFontRow> {
  bool _busy = false;

  ListeningPrefs get _prefs => widget.prefs;

  Future<void> _add() async {
    final root = ListeningPrefs.libraryDir;
    if (root == null || _busy) return;
    if (!await premiumGate(context, PremiumFeature.ownFont) || !mounted) return;
    setState(() => _busy = true);
    try {
      final picked = await const SpeechService().pickFile();
      if (picked == null || !mounted) return;
      final file = await OwnFonts.add(root, picked.path, picked.name);
      // The picker's copy is not needed once kept (or refused).
      unawaited(File(picked.path).parent.delete(recursive: true).then((_) {}, onError: (_) {}));
      if (!mounted) return;
      if (file == null) {
        showSnack(context, 'That is not a font Anagnost can use. Pick a .ttf or .otf file.');
        return;
      }
      final before = _prefs.ownFont;
      // Changed: the font it replaces is not kept.
      if (await _use(file) && before != null && before != file) await OwnFonts.remove(root, before);
    } on Object {
      if (mounted) showSnack(context, 'The font could not be added.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Put [file] on the page; whether it could be.
  Future<bool> _use(String file) async {
    final root = ListeningPrefs.libraryDir;
    if (root == null) return false;
    final ok = await OwnFonts.use(root, file);
    if (!mounted) return ok;
    if (!ok) {
      showSnack(context, 'That font could not be read.');
      return false;
    }
    _prefs.ownFont = file;
    _prefs.typeFor(widget.language).bookFont = BookFont.own;
    _prefs.save();
    widget.onChanged();
    setState(() {});
    return true;
  }

  Future<void> _remove() async {
    final root = ListeningPrefs.libraryDir;
    final file = _prefs.ownFont;
    if (root == null || file == null) return;
    await OwnFonts.remove(root, file);
    _prefs.ownFont = null;
    for (final type in [_prefs, _prefs.greek]) {
      if (type.bookFont == BookFont.own) type.bookFont = BookFont.newsreader;
    }
    _prefs.save();
    widget.onChanged();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final file = _prefs.ownFont;
    final soft = Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.inkSoftOn(context));
    if (file == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : () => unawaited(_add()),
          icon: const Icon(Icons.font_download_outlined, size: 18),
          label: const WithPremiumMark(size: 14, child: Text('Add your own font (.ttf, .otf)')),
        ),
      );
    }
    return Row(
      children: [
        Icon(Icons.font_download_outlined, size: 18, color: Skin.inkSoftOn(context)),
        const SizedBox(width: Gap.s),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: WithPremiumMark(
              size: 14,
              child: Text('Yours: ${OwnFonts.label(file)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: soft),
            ),
          ),
        ),
        TextButton(onPressed: _busy ? null : () => unawaited(_add()), child: const Text('Change')),
        TextButton(onPressed: _busy ? null : () => unawaited(_remove()), child: const Text('Remove')),
      ],
    );
  }
}

/// A labelled slider whose track lines up with its label.
class LabeledSlider extends StatelessWidget {
  const LabeledSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
    required this.onChangeEnd,
    this.note,
    this.spoken,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  /// A line under the slider about what it does.
  final String? note;

  /// The value as a screen reader says it ("40%"), where the number alone
  /// would not say it.
  final String Function(double value)? spoken;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label,
                      style: Skin.ui(size: 14.5, weight: FontWeight.w500, color: Skin.inkSoftOn(context))),
                ),
                Text(display,
                    style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context), tabular: true)),
              ],
            ),
            // No side padding on the slider, so the track starts and ends
            // where the label does; a glass thumb is wider than the track's
            // end, so there it has room to sit whole at either end.
            SliderTheme(
              data: SliderTheme.of(context)
                  .copyWith(padding: EdgeInsets.symmetric(vertical: 10, horizontal: Skin.sliderEnds(context))),
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                semanticFormatterCallback: (v) => '$label ${spoken?.call(v) ?? v.toStringAsFixed(2)}',
                onChanged: onChanged,
                onChangeEnd: onChangeEnd,
              ),
            ),
            if (note != null)
              Text(note!, style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
          ],
        ),
      );
}

/// Takes from each of [articles] (id to language) the voice of its own that
/// it was given before articles were all read in the usual one. One in a
/// voice of another language keeps it: that was asked for on purpose.
void followUsualVoice(ListeningPrefs prefs, Map<String, String> articles) {
  var changed = false;
  for (final MapEntry(key: id, value: spoken) in articles.entries) {
    final own = prefs.voiceByBook[id];
    if (own == null || own.isEmpty) continue;
    final language = spoken.toLowerCase().split(RegExp('[-_]')).first;
    if (!prefs.voiceByLanguage.containsKey(language)) continue;
    if (!readsAnyLanguage(own) && VoiceCatalog.instance.byName(own)?.language != language) continue;
    prefs.voiceByBook[id] = '';
    changed = true;
  }
  if (changed) prefs.save();
}

/// Whether [voiceName] takes the pitch set in Fine-tune. Only the phone's
/// own voices do: natural, ElevenLabs and cloud voices speak at their own.
bool takesPitch(String voiceName) =>
    !isNeural(voiceName) && !isEleven(voiceName) && !isCloud(voiceName);

/// "1.25", "1.5", "2" for speeds.
String trimSpeed(double v) {
  var s = v.toStringAsFixed(2);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
  return s;
}
