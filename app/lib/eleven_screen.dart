import 'dart:async';

import 'package:flutter/material.dart';

import 'eleven_labs.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

/// ElevenLabs on the reader's own key: the key, the model and this month's
/// credits. The account's voices are among all the others in Find a voice
/// (find_voice_screen.dart).
class ElevenLabsScreen extends StatefulWidget {
  const ElevenLabsScreen({super.key});

  @override
  State<ElevenLabsScreen> createState() => _ElevenLabsScreenState();
}

class _ElevenLabsScreenState extends State<ElevenLabsScreen> {
  final _eleven = ElevenLabs.instance;
  final _key = TextEditingController();
  bool _busy = false;
  String? _problem;
  ElevenUsage? _usage;
  bool _usageAsked = false;

  @override
  void initState() {
    super.initState();
    _eleven.addListener(_refresh);
    unawaited(_loadUsage());
  }

  @override
  void dispose() {
    _eleven.removeListener(_refresh);
    _key.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadUsage() async {
    final usage = _eleven.hasKey ? await _eleven.usage() : null;
    if (!mounted) return;
    setState(() {
      _usage = usage;
      _usageAsked = true;
    });
  }

  Future<void> _saveKey() async {
    final key = _key.text.trim();
    if (key.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _eleven.setKey(key);
      _key.clear();
      await _loadUsage();
    } on ElevenError catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgetKey() async {
    final sure = await showDialog<bool>(
      context: context,
      animationStyle: sheetMotion(context),
      builder: (ctx) => AlertDialog(
        title: const Text('Remove the ElevenLabs key?'),
        content: const Text(
            'Its voices leave Find a voice, and a book read in one goes back to the phone\'s voice. '
            'What is kept on the phone stays until you finish what it is in, or clear it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true) return;
    await _eleven.setKey(null);
    if (mounted) setState(() => _usage = null);
  }

  Future<void> _refreshVoices() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await _eleven.refreshVoices();
    } on ElevenError catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _thousands(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  String _usageLine(ElevenUsage u) {
    final resets = u.resets == null ? '' : ' · renews ${u.resets!.day} ${_months[u.resets!.month - 1]}';
    return '${_thousands(u.left)} of ${_thousands(u.limit)} credits left this month$resets';
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4);
    final model = _eleven.model;
    // A chapter of 4,000 words is about 22,000 characters.
    final chapter = (22000 * model.creditsPerChar).round();
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'ElevenLabs', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'Read in the voices of your own ElevenLabs account, paid from its credits. '
                      'Anagnost has no account of its own: what is read goes from your phone straight to '
                      'ElevenLabs, with your key, and nowhere else. That is the first sentence or two as you open '
                      'something, and a minute ahead as you listen. Each sentence is made once and kept on the '
                      'phone until you finish what it is in, so hearing it again, at any speed, costs nothing more.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.l),
                    const SectionTitle('Your key'),
                    if (_eleven.hasKey)
                      Row(
                        children: [
                          Expanded(child: Text('Key ${_eleven.keyHint} is set', style: Skin.label(context, size: 15))),
                          TextButton(onPressed: _forgetKey, child: const Text('Remove')),
                        ],
                      )
                    else ...[
                      TextField(
                        controller: _key,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(hintText: 'Paste your ElevenLabs API key'),
                        onSubmitted: (_) => unawaited(_saveKey()),
                      ),
                      const SizedBox(height: Gap.s),
                      Text(
                        'On elevenlabs.io: your profile, API keys, Create. Give it Text to Speech, and Voices '
                        'and User (read) so the voices and credits can be shown here.',
                        style: faint,
                      ),
                      const SizedBox(height: Gap.s),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => unawaited(const SpeechService().openUrl('https://elevenlabs.io/app/settings/api-keys')),
                            child: const Text('Open elevenlabs.io'),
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
                    if (_eleven.hasKey) ...[
                      const SizedBox(height: Gap.s),
                      Text(
                        _usage != null
                            ? _usageLine(_usage!)
                            : _usageAsked
                                ? 'Credits not shown: this key may not read them (User, read).'
                                : 'Asking ElevenLabs for your credits…',
                        style: Skin.meta(context),
                      ),
                      const SizedBox(height: Gap.xl),
                      const SectionTitle('Model'),
                      ChoiceRow<ElevenModel>(
                        options: [for (final m in ElevenModel.all) (m, m.label)],
                        value: model,
                        onChanged: (m) => unawaited(_eleven.setModel(m)),
                      ),
                      const SizedBox(height: Gap.s),
                      Text(
                        '${model.note}. A chapter of about 4,000 words takes about ${_thousands(chapter)} credits '
                        'the first time it is read.',
                        style: faint,
                      ),
                      const SizedBox(height: Gap.xl),
                      Row(
                        children: [
                          Expanded(
                            child: Text('${_eleven.voices.length} voices, in Find a voice', style: Skin.label(context, size: 15)),
                          ),
                          TextButton(
                            onPressed: _busy ? null : () => unawaited(_refreshVoices()),
                            child: const Text('Refresh'),
                          ),
                        ],
                      ),
                      if (_eleven.voices.isEmpty)
                        Text('No voices yet. Add some in your ElevenLabs account, then Refresh.', style: faint),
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
