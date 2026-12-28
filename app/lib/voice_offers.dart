import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'neural_voices.dart';
import 'prefs.dart';
import 'voice_use.dart';
import 'voices.dart';

/// Where a voice comes from, which is also what it costs: the groups the
/// voices are listed in, in this order.
enum VoiceKind {
  phone,
  newest,
  wavenet,
  openai,
  azure,
  eleven,
  download,

  /// Google's older makes, folded away: Standard, Neural2, Studio, News and
  /// the first Chirp voices.
  older,
}

/// One voice as the lists show it, whoever makes it: a name people can say,
/// what it sounds like in a word, and where it comes from.
class VoiceOffer {
  const VoiceOffer({
    required this.voiceName,
    required this.name,
    required this.kind,
    this.language = '',
    this.region = '',
    this.woman,
    this.word = '',
    this.sample,
    this.natural,
    this.cloudId,
    this.asks = false,
    this.engine = '',
  });

  /// What the preferences know it by.
  final String voiceName;

  /// "Algenib", "WaveNet D", "Kostas".
  final String name;
  final VoiceKind kind;

  /// "en"; empty for a voice that reads any language.
  final String language;

  /// "GB"; empty when nobody says.
  final String region;

  /// A woman's voice or a man's; null when nobody says.
  final bool? woman;

  /// What it sounds like: "Gravelly".
  final String word;

  /// A recording of it to be had for nothing.
  final String? sample;

  /// The voice to download, or one downloaded already.
  final NeuralVoice? natural;

  /// Its own name at its service ("en-GB-Wavenet-D").
  final String? cloudId;

  /// One of the phone's own that asks its maker for every sentence.
  final bool asks;

  /// The speech engine it is one of; empty for a voice of this app's.
  final String engine;

  CloudService? get service => switch (kind) {
        VoiceKind.newest || VoiceKind.wavenet || VoiceKind.older => CloudService.google,
        VoiceKind.openai => CloudService.openai,
        VoiceKind.azure => CloudService.azure,
        _ => null,
      };

  bool get online => asks || service != null || kind == VoiceKind.eleven;

  /// What it is counted under, for a voice whose use is (voice_use.dart).
  VoicePot? get pot => switch (service) {
        null => null,
        final s => VoicePot.of(s, cloudId ?? ''),
      };

  /// US dollars for a million characters, for a voice that costs any.
  double get perMillion => switch (service) {
        null => 0,
        final s => cloudDollarsPerMillion(s, cloudId ?? '', model: CloudVoices.instance.openAiModel),
      };

  /// Whether it can be chosen as it is: a voice to download cannot yet.
  bool get here => kind != VoiceKind.download;

  /// Whether [query] finds it: every word begins one of its own.
  bool matches(String query) {
    final about = [
      '',
      name,
      word,
      if (language.isNotEmpty) languageName(language),
      if (region.isNotEmpty) ...[accentName(region), regionLabel(region)],
      if (woman != null) woman! ? 'woman women female' : 'man men male',
      if (service != null) service!.label,
      if (kind == VoiceKind.eleven) 'ElevenLabs',
      online ? 'online' : 'offline',
    ].join(' ').toLowerCase().split(_breaks).join(' ');
    final words = query.toLowerCase().split(_breaks).where((w) => w.isNotEmpty);
    return words.every((w) => ' $about '.contains(' $w'));
  }

  static final _breaks = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
}

/// "British", as people name the way a voice from [region] speaks; its
/// country's name where there is no such word here.
String accentName(String region) => _accents[region] ?? regionLabel(region);

const _accents = {
  'US': 'American', 'GB': 'British', 'AU': 'Australian', 'IN': 'Indian', 'IE': 'Irish', 'CA': 'Canadian',
  'NZ': 'New Zealand', 'ZA': 'South African', 'GR': 'Greek', 'CY': 'Cypriot', 'MX': 'Mexican', 'ES': 'Spanish',
  'AR': 'Argentinian', 'CO': 'Colombian', 'BR': 'Brazilian', 'PT': 'Portuguese', 'FR': 'French', 'BE': 'Belgian',
  'CH': 'Swiss', 'DE': 'German', 'AT': 'Austrian', 'NL': 'Dutch', 'IT': 'Italian',
};

/// What Google says of its newest voices, in its one word for each. (It
/// says it of the voices of the same names in Gemini, which they are.)
const _googleWords = {
  'Achernar': 'Soft', 'Achird': 'Friendly', 'Algenib': 'Gravelly', 'Algieba': 'Smooth', 'Alnilam': 'Firm',
  'Aoede': 'Breezy', 'Autonoe': 'Bright', 'Callirrhoe': 'Easy-going', 'Charon': 'Informative', 'Despina': 'Smooth',
  'Enceladus': 'Breathy', 'Erinome': 'Clear', 'Fenrir': 'Excitable', 'Gacrux': 'Mature', 'Iapetus': 'Clear',
  'Kore': 'Firm', 'Laomedeia': 'Upbeat', 'Leda': 'Youthful', 'Orus': 'Firm', 'Puck': 'Upbeat',
  'Pulcherrima': 'Forward', 'Rasalgethi': 'Informative', 'Sadachbia': 'Lively', 'Sadaltager': 'Knowledgeable',
  'Schedar': 'Even', 'Sulafat': 'Warm', 'Umbriel': 'Easy-going', 'Vindemiatrix': 'Gentle', 'Zephyr': 'Bright',
  'Zubenelgenubi': 'Casual',
};

/// Google's own recording of each of its voices, free to hear.
String googleSample(String voiceId) =>
    'https://docs.cloud.google.com/static/text-to-speech/docs/audio/$voiceId.wav';

/// Kokoro's names for its voices, whichever app they are in: "bf_alice" is
/// a British woman called Alice.
final _kokoroName = RegExp(r'^([a-z])([fm])_([a-z]+)$');

/// The voices whose catalogue does not say whose they are, but whose own
/// names or makers do.
const _women = {
  'rapunzelina', 'alba', 'cori', 'jenny_dioco', 'southern_english_female', 'amy', 'hfc_female', 'kathleen', 'kristin',
  'lessac', 'ljspeech',
};
const _men = {
  'alan', 'northern_english_male', 'southern_english_male', 'danny', 'hfc_male', 'joe', 'john', 'kusal', 'norman',
  'ryan', 'reza_ibrahim',
};

String _capital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// [v] as the lists show it: on the phone already, or to download.
VoiceOffer _ofNatural(NeuralVoice v, {required bool here}) {
  final code = v.id.split('-').elementAtOrNull(1) ?? '';
  final woman = switch (v.gender) {
    'female' => true,
    'male' => false,
    _ => _women.contains(code) ? true : (_men.contains(code) ? false : null),
  };
  // Supertonic's are only numbered: "F1", "M3".
  final numbered = RegExp(r'^([FM])(\d+)$').firstMatch(v.name);
  return VoiceOffer(
    voiceName: v.voiceName,
    name: numbered == null ? v.name : '${numbered[1] == 'F' ? 'Woman' : 'Man'} ${numbered[2]}',
    kind: here ? VoiceKind.phone : VoiceKind.download,
    language: v.language,
    region: v.region,
    woman: woman,
    word: v.blurb,
    sample: v.sampleUrl.isEmpty ? null : v.sampleUrl,
    natural: v,
  );
}

/// [again]: one of the same name is in this app too. [among], for a voice of
/// an engine that is not the one in use, is all of that [engine]'s.
VoiceOffer _ofPhone(VoiceInfo v, VoiceCatalog catalog, {bool again = false, String? engine, List<VoiceInfo>? among}) {
  final kokoro = _kokoroName.firstMatch(v.name);
  if (kokoro != null) {
    return VoiceOffer(
      voiceName: v.name,
      name: _capital(kokoro[3]!),
      kind: VoiceKind.phone,
      language: v.language,
      region: v.region.isNotEmpty ? v.region : (kokoro[1] == 'b' ? 'GB' : (kokoro[1] == 'a' ? 'US' : '')),
      woman: kokoro[2] == 'f',
      word: again ? 'From ${catalog.engineName(engine ?? catalog.engineId)}' : '',
      asks: v.networkRequired,
      engine: engine ?? catalog.engineId ?? '',
    );
  }
  return VoiceOffer(
    voiceName: v.name,
    name: catalog.friendlyName(v, among: among),
    kind: VoiceKind.phone,
    language: v.language,
    region: v.region,
    asks: v.networkRequired,
    engine: engine ?? catalog.engineId ?? '',
  );
}

/// The [language] voices of the speech engine [id], out of [among], all it has.
List<VoiceOffer> engineVoices(String language, String id, List<VoiceInfo> among, {String? keep}) {
  final catalog = VoiceCatalog.instance;
  return [
    for (final v in catalog.forLanguage(language, keep: keep, among: among))
      _ofPhone(v, catalog, engine: id, among: among),
  ];
}

VoiceOffer _ofCloud(CloudVoice v) {
  final [language, ...more] = v.language.split('-');
  final region = more.isEmpty ? '' : more.last.toUpperCase();
  final said = v.note.split(', ').where((w) => w.isNotEmpty && !w.contains(r'$')).toList();
  final sexes = {for (final w in said) w.toLowerCase()}.intersection({'female', 'male'});
  final woman = sexes.isEmpty ? null : sexes.first == 'female';
  final word = _capital([
    for (final w in said)
      if (!{'female', 'male'}.contains(w.toLowerCase())) w,
  ].join(', ').toLowerCase().replaceAll('british', 'British').replaceAll(RegExp(r'\bhd\b'), 'HD'));
  VoiceOffer made(String name, VoiceKind kind, {String? sample, String? word_}) => VoiceOffer(
        voiceName: v.voiceName,
        name: name,
        kind: kind,
        // OpenAI's read any language, as Azure's Multilingual ones do.
        language: v.id.contains('Multilingual') ? '' : language.toLowerCase(),
        region: region,
        woman: woman,
        word: word_ ?? word,
        sample: sample,
        cloudId: v.id,
      );
  switch (v.service) {
    case CloudService.openai:
      return made(v.name, VoiceKind.openai);
    case CloudService.azure:
      return made(v.name, VoiceKind.azure);
    case CloudService.google:
      final own = v.id.split('-').skip(2).join(' ');
      final sample = googleSample(v.id);
      if (v.id.contains('Chirp3')) {
        final name = v.id.split('-').last;
        return made(name, VoiceKind.newest, sample: sample, word_: _googleWords[name] ?? '');
      }
      if (v.id.contains('Wavenet')) {
        return made(own.replaceFirst('Wavenet', 'WaveNet'), VoiceKind.wavenet, sample: sample);
      }
      return made(own.isEmpty ? v.name : own, VoiceKind.older, sample: sample);
  }
}

VoiceOffer _ofEleven(ElevenVoice v) {
  final said = v.description.split(', ').where((w) => w.isNotEmpty).toList();
  final sexes = {for (final w in said) w.toLowerCase()}.intersection({'female', 'male'});
  final region = _accents.entries
          .where((e) => said.any((w) => w.toLowerCase() == e.value.toLowerCase()))
          .firstOrNull
          ?.key ??
      '';
  return VoiceOffer(
    voiceName: v.voiceName,
    name: v.name,
    kind: VoiceKind.eleven,
    region: region,
    sample: v.sample.isEmpty ? null : v.sample,
    woman: sexes.isEmpty ? null : sexes.first == 'female',
    word: _capital([
      for (final w in said)
        if (!{'female', 'male'}.contains(w.toLowerCase()) && (region.isEmpty || w.toLowerCase() != accentName(region).toLowerCase())) w,
    ].take(2).join(', ')),
  );
}

/// The voices starred that read [language], in the reader's order.
List<VoiceOffer> favourites(ListeningPrefs prefs, String language) => [
      for (final name in prefs.starredVoices)
        if (offerOf(name) case final v? when v.language.isEmpty || sameLanguage(v.language) == sameLanguage(language)) v,
    ];

/// Those of them that could read it now, for when the voice in use fails: not
/// one to download, too slow for this phone, or stopped for the month.
List<String> standInsFor(ListeningPrefs prefs, String language) => [
      for (final v in favourites(prefs, language))
        if (v.here &&
            (v.natural == null || NeuralVoices.instance.readable(v.natural!)) &&
            !(v.pot != null && VoiceUse.instance.stopped(v.pot!, v.perMillion)))
          v.voiceName,
    ];

/// Puts the stars of [names] in that order, where they are among the others.
void orderFavourites(ListeningPrefs prefs, List<String> names) {
  final stars = [...prefs.starredVoices];
  final moved = names.where(prefs.starredVoices.contains).toList();
  final places = [
    for (var i = 0; i < stars.length; i++)
      if (moved.contains(stars[i])) i,
  ];
  for (final (n, at) in places.indexed) {
    stars[at] = moved[n];
  }
  prefs.starredVoices
    ..clear()
    ..addAll(stars);
  prefs.save();
}

/// The voice the preferences call [voiceName], as the lists show it; null
/// when it is not to be had here now.
VoiceOffer? offerOf(String? voiceName) {
  if (voiceName == null || voiceName.isEmpty) return null;
  final cloud = CloudVoices.instance.byVoiceName(voiceName);
  if (cloud != null) return _ofCloud(cloud);
  final eleven = ElevenLabs.instance.byVoiceName(voiceName);
  if (eleven != null) return _ofEleven(eleven);
  final catalog = VoiceCatalog.instance;
  final info = catalog.byName(voiceName);
  final natural = neuralVoiceFor(voiceName);
  if (natural != null) return _ofNatural(natural, here: info != null);
  return info == null ? null : _ofPhone(info, catalog);
}

/// Every voice there is for [language], in no more than the order each
/// source lists its own in: on the phone, on the reader's keys, and to
/// download. [keep], the voice in use, is listed whatever else is left out.
///
/// The same voice is listed once: Kokoro's are in this app and in Speech
/// Central, which lends the phone its own copy.
List<VoiceOffer> voicesFor(String language, {String? keep, bool downloads = true}) {
  final catalog = VoiceCatalog.instance;
  final natural = NeuralVoices.instance;
  final phone = catalog.forLanguage(language, keep: keep);
  final own = <String>{
    for (final v in phone)
      if (neuralVoiceFor(v.name) case final n? when n.kind == NeuralKind.kokoro) n.id.split(':').last,
  };
  final lent = <String>{
    for (final v in phone)
      if (_kokoroName.hasMatch(v.name)) v.name,
  };
  bool speaks(String spoken) => spoken.isEmpty || sameLanguage(spoken) == sameLanguage(language);
  final eleven = ElevenLabs.instance;
  final all = [
    for (final v in phone)
      if (neuralVoiceFor(v.name) case final n?)
        _ofNatural(n, here: true)
      else if (!own.contains(v.name) || v.name == keep)
        _ofPhone(v, catalog, again: own.contains(v.name)),
    for (final s in CloudService.values)
      for (final v in CloudVoices.instance.voicesOf(s))
        if (_listed(v))
          if (_ofCloud(v) case final o when speaks(o.language)) o,
    if (eleven.hasKey)
      for (final v in eleven.voices) _ofEleven(v),
    if (downloads)
      for (final v in natural.offeredFor(language))
        if (!natural.readable(v) && !(v.kind == NeuralKind.kokoro && lent.contains(v.id.split(':').last)))
          _ofNatural(v, here: false),
  ];
  return _apart(all);
}

/// Two of the same name in one group are told apart by who made them, or by
/// how they were made: Kokoro's Bella and Kitten's, a voice at two sizes.
List<VoiceOffer> _apart(List<VoiceOffer> all) {
  final times = <String, int>{};
  String key(VoiceOffer v) => '${v.kind.name}/${v.region}/${v.name}';
  for (final v in all) {
    times[key(v)] = (times[key(v)] ?? 0) + 1;
  }
  return [
    for (final v in all)
      if (times[key(v)]! > 1 && v.natural != null && v.word.isEmpty)
        VoiceOffer(
          voiceName: v.voiceName,
          name: v.name,
          kind: v.kind,
          language: v.language,
          region: v.region,
          woman: v.woman,
          word: v.natural!.pack?.name ??
              switch (v.natural!.quality) {
                'high' => 'Fullest sound',
                'low' || 'x_low' => 'Lightest',
                _ => '',
              },
          sample: v.sample,
          natural: v.natural,
        )
      else
        v,
  ];
}

/// Not one of Google's with no language in its name: those are Gemini's, at
/// another price, and none of it free.
bool _listed(CloudVoice v) => v.service != CloudService.google || v.id.split('-').length > 2;

/// Every language with a voice of its own, here or to be had, by name.
List<String> voiceLanguages({bool downloads = true}) {
  final all = <String>{
    ...VoiceCatalog.instance.languages(),
    for (final s in CloudService.values)
      for (final v in CloudVoices.instance.voicesOf(s))
        if (_listed(v) && v.language.isNotEmpty) v.language.split('-').first.toLowerCase(),
    if (downloads) ...?NeuralVoices.instance.catalog?.languages,
  };
  return {for (final l in all) sameLanguage(l)}.toList()..sort((a, b) => languageName(a).compareTo(languageName(b)));
}
