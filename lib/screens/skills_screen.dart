import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'skill_screen.dart';

class SkillsScreen extends StatefulWidget {
  const SkillsScreen({super.key});

  @override
  State<SkillsScreen> createState() => _SkillsScreenState();
}

class _SkillsScreenState extends State<SkillsScreen> {
  final _ask = TextEditingController();
  String filter = 'all';
  bool busy = false;
  String? writing;

  @override
  void dispose() {
    _ask.dispose();
    super.dispose();
  }

  Future<void> _write() async {
    final text = _ask.text.trim();
    if (text.isEmpty || busy) return;
    if (!ai.isReady) return toast(context, 'Set up an AI in Think › settings first.');
    setState(() {
      busy = true;
      writing = text;
    });
    try {
      final s = await planner.writeSkill(text);
      _ask.clear();
      if (mounted) {
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => SkillScreen(skill: s)));
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not write the skill: $e');
    }
    if (mounted) {
      setState(() {
        busy = false;
        writing = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      final list = store.skills.where((s) => switch (filter) {
            'mine' => !s.builtIn,
            'AI' || 'Web' || 'Phone' || 'Data' => s.builtIn && s.category == filter,
            'untested' => s.testStatus != 'passed',
            _ => true,
          });
      return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        Text('What your agent can do. Tap a skill to see, edit or test it.', style: TextStyle(fontSize: 13, color: C.muted)),
        const SizedBox(height: 10),
        Card2(
          borderColor: C.borderStrong,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Write a new skill with AI', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            TextField(
              controller: _ask,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _write(),
              decoration: InputDecoration(
                hintText: '"Translate a job post to English"',
                fillColor: C.bg,
                suffixIcon: busy
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(tooltip: 'Write skill', icon: const Icon(Icons.arrow_forward), onPressed: _write),
              ),
            ),
            const SizedBox(height: 8),
            Text('AI writes the instructions and an example input. You test it before tasks use it.',
                style: TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SkillScreen(writeNew: true))),
              child: const Text('Or Write One Yourself'),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final f in const [
              ('all', 'All'),
              ('mine', 'Yours & AI-written'),
              ('Phone', 'Phone'),
              ('Web', 'Web'),
              ('AI', 'AI'),
              ('Data', 'Data'),
              ('untested', 'Needs test'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(f.$1 == 'all' ? 'All ${store.skills.length}' : f.$2),
                  selected: filter == f.$1,
                  onSelected: (_) => setState(() => filter = f.$1),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        if (writing != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card2(
              color: C.amberFill,
              borderColor: C.amberBorder,
              child: Row(children: [
                Expanded(child: Text(writing!, maxLines: 2, overflow: TextOverflow.ellipsis)),
                Text('AI is writing…', style: TextStyle(fontSize: 12, color: C.amberText)),
              ]),
            ),
          ),
        for (final s in list) _SkillTile(s),
      ]);
    });
  }
}

class _SkillTile extends StatelessWidget {
  final Skill s;
  const _SkillTile(this.s);

  @override
  Widget build(BuildContext context) {
    final uses = store.usageCount(s);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SkillScreen(skill: s))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text('${s.name}${s.version > 1 ? ' · v${s.version}' : ''}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                s.builtIn ? const Pill('Built-in') : TestBadge(s.testStatus),
              ]),
              const SizedBox(height: 4),
              Text(
                '${s.builtIn ? 'Built-in · ${s.category}' : (s.aiWritten ? 'AI-written' : 'Yours')} · ${s.permissionLabel} · '
                'used by $uses task${uses == 1 ? '' : 's'}',
                style: TextStyle(fontSize: 12, color: C.muted),
              ),
              if (s.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(s.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Opens the skills list as its own page.
void openSkills(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => Scaffold(
          appBar: AppBar(title: Text('Skills · ${store.skills.length}')),
          body: const SafeArea(child: SkillsScreen()),
        )));
