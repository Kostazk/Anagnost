import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'neural_screen.dart' show downloadNaturalVoice;
import 'neural_voices.dart';
import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_offers.dart';
import 'voice_use.dart';
import 'voices.dart';

/// Where [v] is, in the few words a row has for it.
String voicePlace(VoiceOffer v) => switch (v.kind) {
      VoiceKind.phone when v.engine.isNotEmpty => switch (VoiceCatalog.instance.engineName(v.engine)) {
          // Not its online voices, which are paid for.
          'Google' => 'Google on this phone',
          final name => name,
        },
      VoiceKind.phone => 'on this phone',
      VoiceKind.newest || VoiceKind.wavenet || VoiceKind.older => 'Google',
      VoiceKind.openai => 'OpenAI',
      VoiceKind.azure => 'Azure',
      VoiceKind.eleven => 'ElevenLabs',
      VoiceKind.download => 'to download',
    };

/// [parts] in a line, begun with a capital: "Gravelly, British, in use".
String voiceWords(Iterable<String> parts) {
  final s = parts.where((p) => p.isNotEmpty).join(', ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

/// How much of [v] is left this month at [speed], or what it costs: "11 free
/// hours left this month". Only for a voice whose use is counted.
String voiceLeft(VoiceOffer v, {double speed = 1}) {
  final line = VoiceUse.instance.leftLine(v.pot!, v.perMillion, speed: speed);
  return '${line[0].toUpperCase()}${line.substring(1)}${line.startsWith('about') ? '' : ' this month'}';
}

/// Whose [v] is, and what it costs at [speed].
String voiceCost(VoiceOffer v, {double speed = 1}) {
  // (That its free hours are gone is said beside what can be done about it.)
  String left(String whose) => voiceStopped(v) ? '$whose.' : '$whose. ${voiceLeft(v, speed: speed)}.';

  return switch (v.kind) {
    VoiceKind.phone when v.asks => 'Free, and needs the internet.',
    VoiceKind.phone => 'Free, and works without the internet.${voiceHeavy(v) ? ' $heavyLine.' : ''}',
    VoiceKind.newest => left("Google's newest"),
    VoiceKind.wavenet => left('Google WaveNet'),
    VoiceKind.older => left('Google'),
    VoiceKind.openai || VoiceKind.azure =>
      '${v.service!.label}, ${VoiceUse.hourLine(v.perMillion, speed: speed)}, paid to them.',
    VoiceKind.eleven => 'ElevenLabs, paid from the credits of your plan.',
    VoiceKind.download => 'Free, once downloaded.',
  };
}

/// Whether [v] is heavy on the battery, where that is known: one made by a
/// model of this app's.
bool voiceHeavy(VoiceOffer v) => v.natural != null && NeuralVoices.instance.heavy(v.natural!);

/// What is said of one that is.
const heavyLine = 'Uses more battery than most';

/// Whether [v] is stopped for the month (voice_use.dart).
bool voiceStopped(VoiceOffer v) => v.pot != null && VoiceUse.instance.stopped(v.pot!, v.perMillion);

/// A voice in a list: a button to hear it, its name and a few words, and a
/// star. Hearing it and starring it never choose it; [onTap] is on the name.
class VoiceRow extends StatelessWidget {
  const VoiceRow({
    super.key,
    required this.voice,
    required this.words,
    required this.onPlay,
    required this.onTap,
    required this.onStar,
    required this.starred,
    this.playing = false,
    this.coming = false,
    this.inUse = false,
    this.open = false,
    this.below,
    this.handle,
  });

  final VoiceOffer voice;
  final String words;

  /// Null where it cannot be heard now: no internet.
  final VoidCallback? onPlay;
  final VoidCallback onTap;

  /// Null for a voice of a speech engine not in use: it is known here only
  /// once its engine is.
  final VoidCallback? onStar;
  final bool starred;
  final bool playing;
  final bool coming;
  final bool inUse;

  /// Its own buttons are shown, in [below] or beside the list.
  final bool open;
  final Widget? below;

  /// What it is dragged by, in a list with an order.
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final fill = open
        ? Skin.capsuleOn(context)
        : inUse
            ? Skin.accentOf(context).withValues(alpha: 0.14)
            : Colors.transparent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(Radii.row),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                HearButton(name: voice.name, playing: playing, coming: coming, onTap: onPlay),
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: inUse,
                    child: InkWell(
                      onTap: onTap,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 50),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(voice.name,
                                  style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
                              if (words.isNotEmpty)
                                Text(words,
                                    style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (onStar case final onStar?) StarButton(name: voice.name, starred: starred, onTap: onStar),
                if (handle case final handle?) handle,
              ],
            ),
            if (below case final below?)
              Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.m), child: below),
          ],
        ),
      ),
    );
  }
}

/// Hear a voice, or stop it.
class HearButton extends StatelessWidget {
  const HearButton({super.key, required this.name, required this.playing, this.coming = false, required this.onTap});

  final String name;
  final bool playing;
  final bool coming;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: playing ? 'Stop $name' : 'Hear $name',
        onPressed: onTap,
        color: Skin.accentInkOf(context),
        disabledColor: Skin.inkFaintOn(context),
        icon: playing && coming
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 26),
      );
}

/// Keep a voice in the short list, or let it go.
class StarButton extends StatelessWidget {
  const StarButton({super.key, required this.name, required this.starred, required this.onTap});

  final String name;
  final bool starred;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: starred ? 'Take the star from $name' : 'Star $name',
        isSelected: starred,
        onPressed: onTap,
        color: starred ? Skin.accentInkOf(context) : Skin.inkFaintOn(context),
        icon: Icon(starred ? Icons.star_rounded : Icons.star_border_rounded, size: 24),
      );
}

/// Star [v], or take its star away.
void starVoice(ListeningPrefs prefs, VoiceOffer v) {
  if (!prefs.starredVoices.remove(v.voiceName)) prefs.starredVoices.add(v.voiceName);
  prefs.save();
}

/// Bringing a voice to the phone: what it weighs, how far it is, or why it
/// is not offered though it came.
class VoiceDownload extends StatelessWidget {
  const VoiceDownload({super.key, required this.voice, this.offline = false});

  final NeuralVoice voice;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    final voices = NeuralVoices.instance;
    final soft = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkSoftOn(context));
    return ListenableBuilder(
      listenable: voices,
      builder: (context, _) {
        final got = voices.downloading[voice.modelId];
        if (got != null) {
          final mb = (got / 0.9 * voice.sizeMb).floor().clamp(0, voice.sizeMb);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                      child: Text(got >= 0.9 ? 'Unpacking it…' : 'Downloading, $mb of ${voice.sizeMb} MB', style: soft)),
                  TextButton(onPressed: () => voices.cancel(voice), child: const Text('Stop')),
                ],
              ),
              Progress(got, height: 4),
            ],
          );
        }
        if (voices.installed(voice)) {
          return Text(
            voices.testing == voice.modelId
                ? 'On the phone. Testing whether this phone keeps up with it…'
                : 'On the phone, but too slow for it to read with.',
            style: soft,
          );
        }
        if (offline) return Text('Needs the internet', style: soft);
        final together = switch (voice.pack) {
          null => 0,
          final pack => voices.catalog?.speakersOf(pack).where((v) => v.language == voice.language).length ?? 0,
        };
        return Wrap(
          spacing: Gap.m,
          runSpacing: Gap.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              onPressed: () => unawaited(downloadNaturalVoice(context, voice)),
              child: Text('Download, ${voice.sizeMb} MB'),
            ),
            if (together > 1) Text('$together voices come together', style: soft),
          ],
        );
      },
    );
  }
}

/// Everything a list of voices shows changes with: the phone's voices, those
/// downloaded, those of the reader's keys, and what is left of the month.
Listenable voiceChanges(Listenable more) => Listenable.merge(
    [VoiceCatalog.instance, NeuralVoices.instance, CloudVoices.instance, ElevenLabs.instance, VoiceUse.instance, more]);
