import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';

/// View, edit, test and improve one skill. With [writeNew], starts a blank skill.
class SkillScreen extends StatefulWidget {
  final Skill? skill;
  final bool writeNew;
  const SkillScreen({super.key, this.skill, this.writeNew = false});

  @override
  State<SkillScreen> createState() => _SkillScreenState();
}

class _SkillScreenState extends State<SkillScreen> {
  late final Skill s;
  late final TextEditingController _name;
  late final TextEditingController _desc;
  late final TextEditingController _ins;
  late final TextEditingController _test;
  final _improve = TextEditingController();
  bool testing = false;
  bool improving = false;
  bool isNew = false;

  @override
  void initState() {
    super.initState();
    if (widget.skill != null) {
      s = widget.skill!;
    } else {
      s = Skill(name: '');
      isNew = true;
    }
    _name = TextEditingController(text: s.name);
    _desc = TextEditingController(text: s.description);
    _ins = TextEditingController(text: s.instructions);
    _test = TextEditingController(text: s.testInput);
  }

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    _ins.dispose();
    _test.dispose();
    _improve.dispose();
    super.dispose();
  }

  void _sync() {
    if (s.builtIn) return;
    final changedInstructions = s.instructions != _ins.text;
    s.name = _name.text.trim();
    s.description = _desc.text.trim();
    s.instructions = _ins.text;
    if (changedInstructions) s.testStatus = 'untested';
    if (!isNew) store.changed();
  }

  void _save() {
    _sync();
    if (s.name.isEmpty) {
      toast(context, 'Give the skill a name.');
      return;
    }
    if (isNew) {
      store.addSkill(s);
      isNew = false;
    } else {
      store.changed();
    }
    Navigator.pop(context);
  }

  Future<void> _runTest() async {
    _sync();
    if (!ai.isReady) return toast(context, 'Set up an AI in Think › settings first.');
    setState(() => testing = true);
    await agent.testSkill(s, _test.text);
    if (mounted) setState(() => testing = false);
  }

  Future<void> _aiImprove() async {
    final text = _improve.text.trim();
    if (text.isEmpty) return;
    if (!ai.isReady) return toast(context, 'Set up an AI in Think › settings first.');
    _sync();
    setState(() => improving = true);
    try {
      if (isNew) {
        final w = await planner.writeSkill(text);
        if (mounted) {
          Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => SkillScreen(skill: w)));
        }
        return;
      }
      await planner.writeSkill(text, improve: s);
      _name.text = s.name;
      _desc.text = s.description;
      _ins.text = s.instructions;
      _test.text = s.testInput;
      _improve.clear();
    } catch (e) {
      if (mounted) toast(context, 'AI could not change the skill: $e');
    }
    if (mounted) setState(() => improving = false);
  }

  static String _example(String type) => switch (type) {
        'weather' => 'Berlin',
        'web_search' => 'best ramen in Berlin',
        'web_read' => 'https://example.com',
        'wikipedia' => 'Brandenburg Gate',
        'currency' => '100 EUR to INR',
        'rss' => 'https://www.tagesschau.de/index~rss2.xml',
        'open_maps' => 'Museum Island Berlin',
        'directions' => 'walk to Alexanderplatz',
        'compose_email' => 'email anna@example.com about Friday dinner',
        'send_sms' => 'text +491701234567 I am running late',
        'call' => '+49 30 12345678',
        'add_calendar' => 'Dentist next Wednesday 10:00 for 45 minutes',
        'calculator' => '(1299 * 0.19) + 4.5',
        'save_note' => 'Note: buy milk and coffee',
        'read_email' => '5 unread',
        _ => 'example input',
      };

  @override
  Widget build(BuildContext context) {
    final ro = s.builtIn;
    return AppBuilder(builder: (context) {
      return Scaffold(
        appBar: AppBar(
          title: Text(isNew ? 'New skill' : (s.name.isEmpty ? 'Skill' : s.name)),
          actions: [
            if (!isNew && !s.builtIn)
              IconButton(
                tooltip: 'Delete skill',
                icon: const Icon(Icons.delete_outline),
                onPressed: () {
                  store.deleteSkill(s);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          if (!isNew)
            Wrap(spacing: 6, runSpacing: 6, children: [
              s.builtIn ? const Pill('Built-in') : TestBadge(s.testStatus),
              Pill(s.aiWritten ? 'AI-written · v${s.version}' : (s.builtIn ? 'Runs code' : 'Yours · v${s.version}')),
              Pill(s.permissionLabel),
            ]),
          const SizedBox(height: 14),
          Card2(
            borderColor: const Color(0xFF3A4466),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(isNew ? 'Describe it and let AI write it' : 'Change it with AI',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              TextField(
                controller: _improve,
                onSubmitted: (_) => _aiImprove(),
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  hintText: isNew ? '"Score a job post from 1–10 for me"' : '"Also return a short reason"',
                  fillColor: C.bg,
                  suffixIcon: improving
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                      : IconButton(tooltip: 'Send', icon: const Icon(Icons.arrow_forward), onPressed: _aiImprove),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          const SectionLabel('Name'),
          const SizedBox(height: 6),
          TextField(controller: _name, readOnly: ro, onChanged: (_) => _sync()),
          const SizedBox(height: 12),
          const SectionLabel('What it does'),
          const SizedBox(height: 6),
          TextField(controller: _desc, readOnly: ro, maxLines: 2, onChanged: (_) => _sync()),
          const SizedBox(height: 12),
          const SectionLabel('Type'),
          const SizedBox(height: 6),
          if (ro)
            Card2(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(s.type == 'prompt' ? 'AI follows instructions' : 'Built-in tool · ${s.category}'),
            )
          else
            DropdownButtonFormField<String>(
              value: s.type,
              items: [
                const DropdownMenuItem(value: 'prompt', child: Text('AI follows instructions')),
                const DropdownMenuItem(value: 'web_read', child: Text('Read a web page, then AI')),
                if (s.type != 'prompt' && s.type != 'web_read')
                  DropdownMenuItem(value: s.type, child: Text('Tool: ${s.type}')),
              ],
              onChanged: (v) {
                s.type = v ?? 'prompt';
                if (s.type == 'web_read' && s.params.isEmpty) s.params = 'url: the web address';
                s.testStatus = 'untested';
                store.changed();
              },
            ),
          if (s.params.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SectionLabel('Inputs the AI fills in'),
            const SizedBox(height: 6),
            Card2(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(s.params, style: const TextStyle(fontSize: 13, height: 1.5)),
            ),
          ],
          if (!ro || s.instructions.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SectionLabel('Instructions'),
            const SizedBox(height: 6),
            TextField(controller: _ins, readOnly: ro, minLines: ro ? 1 : 4, maxLines: 14, onChanged: (_) => _sync()),
          ],
          const SizedBox(height: 18),
          const SectionLabel('Test'),
          const SizedBox(height: 6),
          TextField(
            controller: _test,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(
              hintText: s.params.isEmpty
                  ? 'Example input…'
                  : 'Describe it, e.g. "${_example(s.type)}"',
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: testing ? null : _runTest,
            child: testing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Run test'),
          ),
          if (s.lastTestOutput.isNotEmpty) ...[
            const SizedBox(height: 10),
            Card2(
              color: s.testStatus == 'passed' ? C.okFill : const Color(0xFF241416),
              borderColor: s.testStatus == 'passed' ? const Color(0xFF2F5A40) : const Color(0xFF5A2A2A),
              child: SelectableText(s.lastTestOutput, style: const TextStyle(fontSize: 13, height: 1.4)),
            ),
            if (!s.builtIn) ...[
              const SizedBox(height: 6),
              Row(children: [
                const Expanded(
                    child: Text('Happy with the result?', style: TextStyle(fontSize: 12, color: C.muted))),
                TextButton(
                  onPressed: () {
                    s.testStatus = 'failed';
                    store.changed();
                  },
                  child: const Text('Mark failed'),
                ),
                TextButton(
                  onPressed: () {
                    s.testStatus = 'passed';
                    store.changed();
                  },
                  child: const Text('Mark tested'),
                ),
              ]),
            ],
          ],
        ]),
        bottomNavigationBar: ro
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: FilledButton(onPressed: _save, child: Text(isNew ? 'Add skill' : 'Save skill')),
                ),
              ),
      );
    });
  }
}
