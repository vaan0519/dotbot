import 'package:flutter/material.dart';

import '../ai/ai_service.dart';
import '../ai/gemini_ai.dart';
import '../ai/model_catalog.dart';
import '../app.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _key = TextEditingController(text: ai.geminiKey);
  late final _model = TextEditingController(text: ai.geminiModel);
  bool showKey = false;
  bool testing = false;
  String? testResult;

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    await ai.setGemini(key: _key.text, model: _model.text);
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
    return AppBuilder(builder: (context) {
      return Scaffold(
        appBar: AppBar(title: const Text('AI settings')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
          Card2(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SectionLabel('Now answering'),
              const SizedBox(height: 4),
              Text(ai.activeLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ]),
          ),
          const SizedBox(height: 16),
          const SectionLabel('Which AI to use'),
          const SizedBox(height: 6),
          SegmentedButton<AiProvider>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: AiProvider.auto, label: Text('Auto')),
              ButtonSegment(value: AiProvider.local, label: Text('On-device')),
              ButtonSegment(value: AiProvider.gemini, label: Text('Gemini')),
            ],
            selected: {ai.provider},
            onSelectionChanged: (s) => ai.setProvider(s.first),
          ),
          const SizedBox(height: 6),
          const Text('Auto uses Gemini when you have added a key, otherwise the on-device model.',
              style: TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 22),
          const SectionLabel('On-device model (private, free, works offline)'),
          const SizedBox(height: 8),
          for (final m in LocalModels.all) _ModelTile(m),
          if (ai.localError != null) ...[
            const SizedBox(height: 6),
            Text(ai.localError!, style: const TextStyle(color: C.bad, fontSize: 12)),
          ],
          const SizedBox(height: 22),
          const SectionLabel('Gemini API key (bring your own)'),
          const SizedBox(height: 8),
          TextField(
            controller: _key,
            obscureText: !showKey,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: 'Paste your key from Google AI Studio',
              suffixIcon: IconButton(
                tooltip: showKey ? 'Hide key' : 'Show key',
                icon: Icon(showKey ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => showKey = !showKey),
              ),
            ),
            onChanged: (v) => ai.setGemini(key: v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _model,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Model', hintText: 'gemini-flash-latest'),
            onChanged: (v) => ai.setGemini(model: v),
          ),
          const SizedBox(height: 6),
          const Text(
            'The key is stored in the phone\'s secure storage and sent only to Google. Usage is billed to your Google account.',
            style: TextStyle(fontSize: 12, color: C.muted),
          ),
          const SizedBox(height: 18),
          OutlinedButton(
            onPressed: testing ? null : _test,
            child: testing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Test the AI'),
          ),
          if (testResult != null) ...[
            const SizedBox(height: 10),
            Card2(child: SelectableText(testResult!, style: const TextStyle(fontSize: 13, height: 1.4))),
          ],
        ]),
      );
    });
  }
}

class _ModelTile extends StatelessWidget {
  final LocalModelInfo m;
  const _ModelTile(this.m);

  @override
  Widget build(BuildContext context) {
    final downloading = ai.downloadingId == m.id;
    final installed = ai.installed.contains(m.id);
    final active = ai.localModelId == m.id && ai.localReady;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card2(
        borderColor: active ? C.accent : C.border,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('${m.name} · ${m.sizeLabel}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            if (active) const Pill('In use', color: C.accent),
          ]),
          const SizedBox(height: 4),
          Text('${m.blurb} Needs about ${m.minRamGb} GB RAM.', style: const TextStyle(fontSize: 12, color: C.muted)),
          const SizedBox(height: 10),
          if (downloading) ...[
            LinearProgressIndicator(value: ai.downloadPercent <= 0 ? null : ai.downloadPercent / 100, color: C.accent),
            const SizedBox(height: 6),
            Text('Downloading… ${ai.downloadPercent.toStringAsFixed(0)}%. Keep the app open.',
                style: const TextStyle(fontSize: 12, color: C.muted)),
          ] else if (!active)
            FilledButton.tonal(
              onPressed: ai.downloadingId != null ? null : () => installed ? ai.useLocal(m) : ai.downloadLocal(m),
              child: Text(installed ? 'Use this model' : 'Download (${m.sizeLabel})'),
            ),
        ]),
      ),
    );
  }
}
