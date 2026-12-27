import 'dart:async';

import 'package:flutter/material.dart';

import 'cloud_voices.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

/// One online voice service (OpenAI, Google Cloud or Microsoft Azure): the
/// reader's key to it, what it costs, and how it is told to read. Its voices
/// are among all the others in Find a voice (find_voice_screen.dart), and
/// what it has been used for in Voices (voice_settings_screen.dart).
class CloudVoicesScreen extends StatefulWidget {
  const CloudVoicesScreen({super.key, required this.service});

  final CloudService service;

  @override
  State<CloudVoicesScreen> createState() => _CloudVoicesScreenState();
}

class _CloudVoicesScreenState extends State<CloudVoicesScreen> {
  final _cloud = CloudVoices.instance;
  final _key = TextEditingController();
  final _region = TextEditingController();
  late final _style = TextEditingController(text: _cloud.openAiStyle);
  CloudService get _service => widget.service;
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _cloud.addListener(_refresh);
  }

  @override
  void dispose() {
    _cloud.removeListener(_refresh);
    _key.dispose();
    _region.dispose();
    _style.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  static const _sites = {
    CloudService.openai: 'https://platform.openai.com/api-keys',
    CloudService.google: 'https://console.cloud.google.com/apis/credentials',
    CloudService.azure: 'https://portal.azure.com/#create/Microsoft.CognitiveServicesSpeechServices',
  };

  static const _how = {
    CloudService.openai: 'On platform.openai.com: API keys, Create new secret key. OpenAI bills the account it belongs to, '
        'so it needs a payment method or credit there.',
    CloudService.google: 'In the Google Cloud console: turn on the Cloud Text-to-Speech API for a project, then Credentials, '
        'Create credentials, API key (best restricted to that API). Each month the first million or more characters are free.',
    CloudService.azure: 'On portal.azure.com: create a Speech resource (the free F0 tier gives half a million characters a month), '
        'then Keys and Endpoint: copy Key 1 and the Location, as "westeurope".',
  };

  static const _price = {
    CloudService.openai: 'About \$0.85 for an hour of reading, twice that with TTS-1 HD.',
    CloudService.google: 'Free each month: about 70 hours of its WaveNet voices and 18 of its newest. '
        'Past that Google charges, about \$0.22 an hour for WaveNet and \$1.70 for the newest, so Anagnost '
        'stops there unless you raise the limit in Voices.',
    CloudService.azure: 'About \$0.85 for an hour of reading; its free tier covers about 9 hours a month.',
  };

  Future<void> _saveKey() async {
    final key = _key.text.trim();
    if (key.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _cloud.setKey(_service, key, region: _region.text);
      _key.clear();
    } on CloudError catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgetKey() async {
    final s = _service;
    final sure = await showDialog<bool>(
      context: context,
      animationStyle: sheetMotion(context),
      builder: (ctx) => AlertDialog(
        title: Text('Remove the ${s.label} key?'),
        content: const Text("Its voices leave Find a voice, and a book read in one goes back to the phone's voice. "
            'What is kept on the phone stays until you finish what it is in, or clear it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure == true) await _cloud.setKey(s, null);
  }

  Future<void> _refreshVoices() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _cloud.refreshVoices(_service);
    } on CloudError catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4);
    final s = _service;
    final has = _cloud.hasKey(s);
    final voices = _cloud.voicesOf(s).length;
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: s.label, onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'With one of its voices, what is read goes from your phone straight to ${s.label}, with your '
                      'key, and nowhere else: the first sentence or two as you open something, and a minute ahead as '
                      'you listen. Each sentence is made once and kept on the phone until you finish what it is in, '
                      'so hearing it again, at any speed, costs nothing more.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.m),
                    Text(_price[s]!, style: faint),
                    const SizedBox(height: Gap.l),
                    SectionTitle('Your ${s.label} key'),
                    if (has)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Key ${_cloud.keyHint(s)} is set${s == CloudService.azure ? ' · ${_cloud.azureRegion}' : ''}',
                              style: Skin.label(context, size: 15),
                            ),
                          ),
                          TextButton(onPressed: _forgetKey, child: const Text('Remove')),
                        ],
                      )
                    else ...[
                      TextField(
                        controller: _key,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(hintText: 'Paste your ${s.label} API key'),
                        onSubmitted: (_) => unawaited(_saveKey()),
                      ),
                      if (s == CloudService.azure) ...[
                        const SizedBox(height: Gap.s),
                        TextField(
                          autofillHints: null, // nothing to autofill (it offered a phone number)
                          controller: _region,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(hintText: 'Region, as westeurope or eastus'),
                        ),
                      ],
                      const SizedBox(height: Gap.s),
                      Text(_how[s]!, style: faint),
                      const SizedBox(height: Gap.s),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => unawaited(const SpeechService().openUrl(_sites[s]!)),
                            child: Text('Open ${s == CloudService.openai ? 'OpenAI' : s == CloudService.google ? 'Google Cloud' : 'Azure'}'),
                          ),
                          const Spacer(),
                          FilledButton(
                            onPressed: _busy ? null : () => unawaited(_saveKey()),
                            child: Text(_busy ? 'Checking…' : 'Save'),
                          ),
                        ],
                      ),
                    ],
                    if (_problem != null) ...[
                      const SizedBox(height: Gap.s),
                      Text(_problem!, style: faint.copyWith(color: Skin.dangerOn(context))),
                    ],
                    if (has && s == CloudService.openai) ..._openAi(context, faint),
                    if (has) ...[
                      const SizedBox(height: Gap.xl),
                      Row(
                        children: [
                          Expanded(child: Text('$voices voices, in Find a voice', style: Skin.label(context, size: 15))),
                          if (s != CloudService.openai)
                            TextButton(
                              onPressed: _busy ? null : () => unawaited(_refreshVoices()),
                              child: const Text('Refresh'),
                            ),
                        ],
                      ),
                      if (s == CloudService.openai)
                        Text(
                            'They read every language, and sound most at home in English. The words are lit as '
                            'measured from the speech, a little less exactly than with other voices.',
                            style: faint),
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

  List<Widget> _openAi(BuildContext context, TextStyle faint) {
    final m = _cloud.openAiModel;
    return [
      const SizedBox(height: Gap.xl),
      const SectionTitle('Model'),
      ChoiceRow<OpenAiModel>(
        options: [for (final x in OpenAiModel.all) (x, x.label)],
        value: m,
        onChanged: (x) => unawaited(_cloud.setOpenAiModel(x)),
      ),
      const SizedBox(height: Gap.s),
      Text('${m.note}.', style: faint),
      if (m == OpenAiModel.mini) ...[
        const SizedBox(height: Gap.l),
        const SectionTitle('Narration style'),
        TextField(
          autofillHints: null, // nothing to autofill (it offered a phone number)
          controller: _style,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(hintText: 'How the voice reads'),
          onChanged: (v) => unawaited(_cloud.setOpenAiStyle(v)),
        ),
        const SizedBox(height: Gap.s),
        Text('Told to the voice with each sentence. A sentence already made keeps its first reading until the style changes.',
            style: faint),
      ],
    ];
  }
}
