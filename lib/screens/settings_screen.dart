import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../agent/gmail.dart';
import '../background.dart';
import '../agent/tools.dart';
import '../ai/ai_service.dart';
import '../ai/cloud_ai.dart';
import '../ai/gemini_ai.dart';
import '../ai/model_catalog.dart';
import '../app.dart';
import '../widgets/common.dart';
import 'today_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool testing = false;
  String? testResult;

  Future<void> _test() async {
    if (!ai.isReady) {
      setState(() => testResult = 'No AI is set up yet.');
      return;
    }
    setState(() {
      testing = true;
      testResult = null;
    });
    try {
      final out = await ai.complete(
        system: 'Reply in one short sentence.',
        turns: const [AiTurn(true, 'Say hello and name yourself.')],
      );
      testResult = '${ai.activeLabel}: $out';
    } catch (e) {
      testResult = 'Error: $e';
    }
    if (mounted) setState(() => testing = false);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (context, dark, _) => AppBuilder(builder: (context) {
      return Scaffold(
        key: ValueKey(dark),
        backgroundColor: C.bg,
        appBar: AppBar(title: const Text('Settings'), backgroundColor: C.bg, foregroundColor: C.text),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          _Fold(
            icon: Icons.auto_awesome_outlined,
            title: 'AI Mode',
            summary: ai.activeLabel,
            open: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<AiProvider>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: AiProvider.auto, label: Text('Auto')),
                    ButtonSegment(value: AiProvider.local, label: Text('On-device')),
                    ButtonSegment(value: AiProvider.gemini, label: Text('API Key')),
                  ],
                  selected: {ai.provider},
                  onSelectionChanged: (s) => ai.setProvider(s.first),
                ),
              ),
              const SizedBox(height: 6),
              Text('Auto uses your API key (${cloudProvider(ai.cloud).name}) when you have added one, otherwise the on-device model.',
                  style: TextStyle(fontSize: 12, color: C.muted)),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: testing ? null : _test,
                child: testing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Test The AI'),
              ),
              if (testResult != null) ...[
                const SizedBox(height: 8),
                SelectableText(testResult!, style: const TextStyle(fontSize: 13, height: 1.4)),
              ],
            ]),
          ),
          const _Fold(
            icon: Icons.memory_outlined,
            title: 'On-device AI',
            summary: 'Private, free, works offline',
            child: ModelSection(),
          ),
          const _Fold(
            icon: Icons.key_outlined,
            title: 'API Keys',
            summary: 'Gemini, Groq, OpenRouter (free) · OpenAI, Claude',
            child: GeminiSection(),
          ),
          _Fold(
            icon: Icons.mail_outline,
            title: 'Email',
            summary: gmail.connected ? 'Gmail: ${gmail.email}' : 'For the "Read email" skill',
            child: const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              GmailSection(),
              SizedBox(height: 10),
              EmailSection(),
            ]),
          ),
          const _Fold(
            icon: Icons.rocket_launch_outlined,
            title: 'Daily Use',
            summary: 'Brief, notifications, widget, tile, permissions',
            child: DailySetupCard(),
          ),
          _Fold(
            icon: Icons.schedule_outlined,
            title: 'Background Runs',
            summary: !Background.supported ? 'iPhone: coming soon' : (Background.enabled.value ? 'On' : 'Off'),
            child: const BackgroundSection(),
          ),
          _Fold(
            icon: dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
            title: 'Appearance',
            summary: dark ? 'Dark' : 'Light',
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                ButtonSegment(value: true, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
              ],
              selected: {dark},
              onSelectionChanged: (v) => setDark(v.first),
            ),
          ),
          _Fold(
            icon: Icons.storage_outlined,
            title: 'Data',
            summary: 'Everything stays on this phone',
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Load the demo tasks, skills and past runs to try every feature.',
                  style: TextStyle(fontSize: 13, color: C.muted)),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () async {
                  final ok = await _confirm(context, 'Load demo data?', 'This replaces your thoughts, tasks and own skills with the demo set.');
                  if (!ok) return;
                  store.loadDemo();
                  if (context.mounted) toast(context, 'Demo data loaded.');
                },
                child: const Text('Load Demo Data'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  final ok = await _confirm(context, 'Clear all data?', 'Deletes all thoughts, tasks and your own skills.');
                  if (!ok) return;
                  store.clearAll();
                  if (context.mounted) toast(context, 'All data cleared.');
                },
                child: Text('Clear All Data', style: TextStyle(color: C.bad)),
              ),
            ]),
          ),
        ]),
      );
    }));
  }
}

/// A collapsible settings section: icon, title and a one-line summary;
/// tap to open. Remembers which ones you opened while the app runs.
class _Fold extends StatefulWidget {
  final IconData icon;
  final String title;
  final String summary;
  final bool open;
  final Widget child;
  const _Fold({required this.icon, required this.title, required this.summary, required this.child, this.open = false});

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  static final Map<String, bool> _remembered = {};
  late bool open = _remembered[widget.title] ?? widget.open;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.border)),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => setState(() => _remembered[widget.title] = open = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(children: [
                Icon(widget.icon, size: 20, color: C.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(widget.title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.text)),
                    Text(widget.summary,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
                  ]),
                ),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(Icons.expand_more, color: C.muted),
                ),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: FlatCards(child: widget.child))
                : const SizedBox(width: double.infinity),
          ),
        ]),
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK')),
      ],
    ),
  );
  return r == true;
}

String _gb(double bytes) => (bytes / 1e9).toStringAsFixed(1);

// =====================================================================
// On-device model: download / import / delete (like LifePilot)
// =====================================================================

class ModelSection extends StatelessWidget {
  const ModelSection({super.key});

  Future<void> _import(BuildContext context) async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    final f = files.firstOrNull;
    if (f == null || f.path == null) return;
    await ai.importFile(f.path!, f.name);
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      final d = ai.device;
      return Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (d.known)
            Text('This phone: ${d.ramGb.toStringAsFixed(0)} GB memory · ${d.freeGb.toStringAsFixed(1)} GB free',
                style: TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 10),
          ..._body(context),
          if (ai.localError != null) ...[
            const SizedBox(height: 8),
            Text(ai.localError!, style: TextStyle(color: C.bad, fontSize: 12)),
          ],
        ]),
      );
    });
  }

  List<Widget> _body(BuildContext context) {
    switch (ai.localState) {
      case LocalState.ready:
        return [
          Row(children: [
            Icon(Icons.check_circle, color: C.ok, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${ai.readyName ?? 'Model'} is ready on this phone',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 4),
          Text('Runs offline. Nothing you type leaves the phone.', style: TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () async {
              final ok = await _confirm(context, 'Delete ${ai.readyName}?',
                  'Frees the space on this phone. You can download a different model afterwards.');
              if (ok) await ai.deleteLocal();
            },
            child: const Text('Delete Model'),
          ),
        ];
      case LocalState.downloading:
        final m = ai.downloading!;
        final done = m.sizeBytes * ai.downloadPercent / 100;
        return [
          Text('Downloading ${m.name}…', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: ai.downloadPercent <= 0 ? null : ai.downloadPercent / 100, color: C.accent),
          const SizedBox(height: 6),
          Text('${ai.downloadPercent}% · ${_gb(done)} of ${_gb(m.sizeBytes.toDouble())} GB',
              style: TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 4),
          Text('You can leave the app; Android keeps downloading in the background.',
              style: TextStyle(fontSize: 12, color: C.muted)),
          TextButton(onPressed: ai.cancelDownload, child: const Text('Cancel Download')),
        ];
      case LocalState.none:
      case LocalState.failed:
        final rec = ai.device.recommended();
        return [
          const Text('Pick a model to download. Bigger models give better answers and plans.',
              style: TextStyle(fontSize: 13)),
          const SizedBox(height: 10),
          for (final m in LocalModels.all) _ModelRow(m, recommended: m == rec),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Download on Wi‑Fi only'),
            value: ai.wifiOnly,
            onChanged: ai.setWifiOnly,
          ),
          TextButton(
            onPressed: ai.importing ? null : () => _import(context),
            child: Text(ai.importing ? 'Copying The Model…' : 'Import A File (.litertlm) Instead'),
          ),
        ];
    }
  }
}

class _ModelRow extends StatelessWidget {
  final LocalModelInfo m;
  final bool recommended;
  const _ModelRow(this.m, {required this.recommended});

  @override
  Widget build(BuildContext context) {
    final fits = ai.device.fits(m);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: recommended ? C.accent : C.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${m.name} · ${m.sizeLabel}', style: const TextStyle(fontWeight: FontWeight.w600))),
          if (recommended) Pill('Recommended', color: C.accent, border: C.accent),
        ]),
        const SizedBox(height: 4),
        Text(m.blurb, style: TextStyle(fontSize: 12, color: C.muted)),
        const SizedBox(height: 8),
        if (!fits)
          Text('Needs about ${m.minRamGb} GB memory and ${m.sizeLabel} free space.',
              style: TextStyle(fontSize: 12, color: C.muted))
        else if (m.url == null)
          Text('Not downloadable yet (Gemma licence). Use "Import a file" below.',
              style: TextStyle(fontSize: 12, color: C.muted))
        else
          FilledButton.tonal(
            onPressed: ai.downloading != null ? null : () => ai.download(m),
            child: Text('Download (${m.sizeLabel})'),
          ),
      ]),
    );
  }
}

// =====================================================================
// API keys (like ClipChop): pick a provider, open its key page, auto-paste, several keys
// =====================================================================

class GeminiSection extends StatefulWidget {
  const GeminiSection({super.key});

  @override
  State<GeminiSection> createState() => _GeminiSectionState();
}

class _GeminiSectionState extends State<GeminiSection> with WidgetsBindingObserver {
  final _key = TextEditingController();
  bool validating = false;
  bool autoDetected = false;
  String? error;
  String pid = ai.cloud; // the provider shown (and used)

  CloudProvider get prov => cloudProvider(pid);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkClipboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _key.dispose();
    super.dispose();
  }

  // Auto-detects a key when the user comes back from AI Studio.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkClipboard();
  }

  Future<void> _checkClipboard() async {
    await Future.delayed(const Duration(milliseconds: 500));
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      final looksLikeKey = RegExp(r'^\S{30,}$').hasMatch(text);
      if (looksLikeKey && !ai.keysOf(pid).contains(text) && mounted && _key.text != text) {
        setState(() {
          _key.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
          autoDetected = true;
          error = null;
        });
      }
    } catch (_) {}
  }

  Future<void> _openAiStudio() async {
    final uri = Uri.parse(prov.keyUrl);
    try {
      // In-app browser: when it's closed, the copied key is picked up automatically.
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } catch (_) {
      if (mounted) toast(context, 'Could not open the browser. Visit ${prov.keyUrl}');
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    setState(() {
      _key.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
      autoDetected = false;
      error = null;
    });
  }

  Future<void> _add() async {
    setState(() {
      validating = true;
      error = null;
    });
    final err = await ai.addKey(pid, _key.text);
    if (!mounted) return;
    setState(() {
      validating = false;
      error = err;
      if (err == null) {
        _key.clear();
        autoDetected = false;
      }
    });
    if (err == null) toast(context, '${prov.name} connected.');
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      final sel = ai.selectedGeminiModel;
      final keys = ai.keysOf(pid);
      final models = ai.modelsOf(pid);
      final selModel = ai.selectedModelOf(pid);
      return Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'DotBot can use your own API key for smarter plans and skills, with no subscription. '
            'Calls go straight from this phone to the provider. Free keys are marked FREE.',
            style: TextStyle(fontSize: 13, color: C.muted, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in cloudProviders)
              ChoiceChip(
                selected: pid == c.id,
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(c.name),
                  if (c.free) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(color: C.ok, borderRadius: BorderRadius.circular(6)),
                      child: const Text('FREE', style: TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800)),
                    ),
                  ],
                  if (ai.keysOf(c.id).isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.check_circle, size: 14, color: C.ok),
                  ],
                ]),
                onSelected: (_) {
                  setState(() {
                    pid = c.id;
                    error = null;
                    autoDetected = false;
                    _key.clear();
                  });
                  ai.setCloud(c.id);
                },
              ),
          ]),
          const SizedBox(height: 6),
          Text('${prov.blurb} DotBot uses ${prov.name} for API calls.', style: TextStyle(fontSize: 12, color: C.muted, height: 1.35)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: C.surface2, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.border)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Step 1: Get your ${prov.free ? 'free ' : ''}key', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 4),
              Text('Sign in at ${prov.site}, create a key, then tap Copy.',
                  style: TextStyle(fontSize: 12, color: C.muted)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(side: BorderSide(color: C.accent), foregroundColor: C.accent),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(pid == 'gemini' ? 'Open Google AI Studio' : 'Open ${prov.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                onPressed: _openAiStudio,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          const Text('Step 2: Paste API key', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: TextField(
                controller: _key,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                onChanged: (_) {
                  if (autoDetected || error != null) {
                    setState(() {
                      autoDetected = false;
                      error = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Paste ${prov.keyHint} key here',
                  errorText: error,
                  suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Clear',
                      icon: Icon(Icons.close, size: 18, color: C.muted),
                      onPressed: () => setState(() {
                        _key.clear();
                        autoDetected = false;
                        error = null;
                      }),
                    ),
                    IconButton(
                      tooltip: 'Paste',
                      icon: Icon(Icons.content_paste, size: 18, color: C.accent),
                      onPressed: _paste,
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 48,
              width: 48,
              child: IconButton.filledTonal(
                tooltip: 'Add key',
                onPressed: validating ? null : _add,
                icon: validating
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check),
              ),
            ),
          ]),
          if (autoDetected) ...[
            const SizedBox(height: 6),
            Row(children: [
              Icon(Icons.check_circle_outline, color: C.ok, size: 14),
              SizedBox(width: 4),
              Text('Key auto-detected from clipboard!', style: TextStyle(color: C.ok, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ],
          if (keys.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Saved keys (DotBot moves to the next one when a key hits its limit)',
                style: TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in keys)
                InputChip(
                  label: Text(k.length > 15 ? '${k.substring(0, 8)}…${k.substring(k.length - 4)}' : k),
                  onDeleted: () => ai.removeKey(pid, k),
                ),
            ]),
            const SizedBox(height: 14),
            Text('Model (${models.length} available)', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              key: ValueKey('model_$pid'),
              value: selModel?.id,
              isExpanded: true,
              items: [
                for (final m in models)
                  DropdownMenuItem(
                    value: m.id,
                    child: Text(pid == 'gemini' ? m.name : m.label, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) {
                if (v != null) ai.selectModel(pid, v);
              },
            ),
            if (pid == 'gemini')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Thinking mode'),
              subtitle: Text(
                  sel?.supportsThinking == false ? 'Not supported by this model' : 'Better plans and reasoning, slower answers',
                  style: TextStyle(fontSize: 12, color: C.muted)),
              value: ai.thinking && sel?.supportsThinking != false,
              onChanged: sel?.supportsThinking == false ? null : ai.setThinking,
            ),
          ],
        ]),
      );
    });
  }
}

// =====================================================================
// Gmail: Sign in with Google (read-only)
// =====================================================================

class GmailSection extends StatefulWidget {
  const GmailSection({super.key});

  @override
  State<GmailSection> createState() => _GmailSectionState();
}

class _GmailSectionState extends State<GmailSection> {
  final _client = TextEditingController();
  bool busy = false;
  bool showSetup = false;
  String? msg;

  @override
  void initState() {
    super.initState();
    gmail.webClientId().then((v) {
      if (v != null && mounted) setState(() => _client.text = v);
    });
  }

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      busy = true;
      msg = null;
    });
    try {
      await gmail.setWebClientId(_client.text);
      await gmail.signIn();
      final test = await gmail.read(1);
      msg = 'Connected. Newest mail:\n${test.split('\n').take(3).join('\n')}';
    } catch (e) {
      msg = 'Google sign-in failed: ${e.toString().replaceFirst('Exception: ', '')}\n'
          'Check the setup steps below (the Android client\'s package name and SHA-1 must match this app).';
      showSetup = true;
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gmail,
      builder: (context, _) => Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            gmail.connected
                ? 'Gmail connected as ${gmail.email} (read-only). No password is stored.'
                : 'Easiest for Gmail: sign in with Google and allow read-only access. No password needed.',
            style: TextStyle(fontSize: 13, color: C.muted, height: 1.4),
          ),
          const SizedBox(height: 10),
          if (!gmail.connected)
            FilledButton.icon(
              onPressed: busy ? null : _signIn,
              icon: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.login),
              label: const Text('Sign In With Google'),
            )
          else
            OutlinedButton(
              onPressed: () async {
                await gmail.signOut();
                setState(() => msg = 'Signed out of Gmail.');
              },
              child: Text('Disconnect Gmail', style: TextStyle(color: C.bad)),
            ),
          TextButton(
            onPressed: () => setState(() => showSetup = !showSetup),
            child: Text(showSetup ? 'Hide Setup' : 'One-Time Setup (Google Cloud)'),
          ),
          if (showSetup) ...[
            Text(
              'Google only lets apps read Gmail after they are registered in a Google Cloud project:\n'
              '1. console.cloud.google.com → new project → enable "Gmail API".\n'
              '2. OAuth consent screen: External, add yourself as a test user, add scope gmail.readonly.\n'
              '3. Credentials → OAuth client → Android: package com.appdev.dotbot, SHA-1 from the DotBot README.\n'
              '4. Credentials → OAuth client → Web application. Paste its client ID below.',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.5),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _client,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Web client ID (…apps.googleusercontent.com)'),
            ),
          ],
          if (msg != null) ...[
            const SizedBox(height: 6),
            Text(msg!, style: const TextStyle(fontSize: 12, height: 1.4)),
          ],
        ]),
      ),
    );
  }
}

// =====================================================================
// Email (IMAP) for the Read email skill
// =====================================================================

class EmailSection extends StatefulWidget {
  const EmailSection({super.key});

  @override
  State<EmailSection> createState() => _EmailSectionState();
}

class _EmailSectionState extends State<EmailSection> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '993');
  bool saved = false;
  bool busy = false;
  String? msg;

  @override
  void initState() {
    super.initState();
    EmailAccount.load().then((a) {
      if (a == null || !mounted) return;
      setState(() {
        saved = true;
        _user.text = a.user;
        _host.text = a.host;
        _port.text = '${a.port}';
      });
    });
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final user = _user.text.trim();
    if (user.isEmpty || _pass.text.isEmpty) {
      setState(() => msg = 'Enter your email address and app password.');
      return;
    }
    final host = _host.text.trim().isEmpty ? EmailAccount.guessHost(user) : _host.text.trim();
    final acc = EmailAccount(host, int.tryParse(_port.text) ?? 993, user, _pass.text);
    setState(() {
      busy = true;
      msg = null;
    });
    try {
      await acc.test();
      await acc.save();
      setState(() {
        saved = true;
        _host.text = host;
        _pass.clear();
        msg = 'Connected. The "Read email" skill can now read your inbox.';
      });
    } catch (e) {
      setState(() => msg = 'Could not log in: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Card2(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          saved
              ? 'Connected as ${_user.text}. Enter a new password to change it.'
              : 'Or use IMAP (any provider). For Gmail: turn on 2-step verification, create an app password and paste it here — spaces are fine.',
          style: TextStyle(fontSize: 13, color: C.muted, height: 1.4),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Create A Gmail App Password'),
            onPressed: () => launchUrl(Uri.parse('https://myaccount.google.com/apppasswords'), mode: LaunchMode.inAppBrowserView),
          ),
        ),
        TextField(
          controller: _user,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Email address'),
          onChanged: (v) {
            if (v.contains('@')) _host.text = EmailAccount.guessHost(v);
          },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _pass,
          obscureText: true,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'App password'),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(flex: 3, child: TextField(controller: _host, decoration: const InputDecoration(labelText: 'IMAP server'))),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
                controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port')),
          ),
        ]),
        const SizedBox(height: 10),
        FilledButton.tonal(
          onPressed: busy ? null : _save,
          child: busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(saved ? 'Update & Test' : 'Connect & Test'),
        ),
        if (saved)
          TextButton(
            onPressed: () async {
              await EmailAccount.clear();
              setState(() {
                saved = false;
                _user.clear();
                _host.clear();
                msg = 'Email account removed.';
              });
            },
            child: Text('Remove account', style: TextStyle(color: C.bad)),
          ),
        if (msg != null) ...[
          const SizedBox(height: 6),
          Text(msg!, style: const TextStyle(fontSize: 12)),
        ],
      ]),
    );
  }
}


// =====================================================================
// Background runs (Android; iOS coming soon)
// =====================================================================

class BackgroundSection extends StatefulWidget {
  const BackgroundSection({super.key});

  @override
  State<BackgroundSection> createState() => _BackgroundSectionState();
}

class _BackgroundSectionState extends State<BackgroundSection> {
  String? note;
  String status = '';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final s = await Background.status();
    if (mounted) setState(() => status = s);
  }

  @override
  Widget build(BuildContext context) {
    if (!Background.supported) {
      return Card2(
        child: Row(children: [
          Expanded(
            child: Text('Run scheduled jobs while the app is closed.',
                style: TextStyle(fontSize: 13, color: C.muted, height: 1.4)),
          ),
          const SizedBox(width: 8),
          Pill('Coming soon', color: C.accent),
        ]),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: Background.enabled,
      builder: (context, on, _) => Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Run Jobs In The Background'),
            subtitle: Text(
              'Android wakes DotBot at each job\'s time, even when the app is closed. While a job runs, '
              'a notification shows it with Pause, Stop, Approve, Skip and Retry.',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.4),
            ),
            value: on,
            onChanged: busy
                ? null
                : (v) async {
                    setState(() => busy = true);
                    final n = await Background.setEnabled(v);
                    await _refresh();
                    if (mounted) {
                      setState(() {
                        busy = false;
                        note = n;
                      });
                    }
                  },
          ),
          if (on && status.isNotEmpty) Text(status, style: TextStyle(fontSize: 12, color: C.ok)),
          if (note != null) ...[
            const SizedBox(height: 4),
            Text(note!, style: TextStyle(fontSize: 12, color: C.amberText)),
          ],
          if (on) ...[
            const SizedBox(height: 6),
            Text(
              'Works best with Gemini (the on-device model may be closed by Android to save memory). '
              'On Xiaomi, Samsung or Huawei phones also allow DotBot to "auto-start" / set battery to "Unrestricted".',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.4),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => Background.setEnabled(true).then((n) {
                    _refresh();
                    if (mounted) setState(() => note = n);
                  }), child: const Text('Check Permissions Again')),
            ),
          ],
        ]),
      ),
    );
  }
}
