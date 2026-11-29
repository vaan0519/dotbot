import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'plan_screen.dart' show askText, confirm;
import 'skill_screen.dart';

class TaskScreen extends StatefulWidget {
  final TaskGraph graph;
  final TaskNode node;
  const TaskScreen({super.key, required this.graph, required this.node});

  @override
  State<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends State<TaskScreen> {
  late final TextEditingController _title = TextEditingController(text: widget.node.title);
  late final TextEditingController _ins = TextEditingController(text: widget.node.instructions);
  late final TextEditingController _test = TextEditingController(text: widget.node.testInput);
  bool testing = false;
  int tab = 0;

  TaskGraph get g => widget.graph;
  TaskNode get n => widget.node;

  @override
  void dispose() {
    _title.dispose();
    _ins.dispose();
    _test.dispose();
    super.dispose();
  }

  void _save() {
    n.title = _title.text.trim().isEmpty ? 'Task' : _title.text.trim();
    n.instructions = _ins.text;
    store.changed();
  }

  Future<void> _runTest() async {
    _save();
    if (!ai.isReady) return toast(context, 'Set up an AI in Think › settings first.');
    setState(() => testing = true);
    await agent.testTask(g, n, _test.text);
    if (mounted) setState(() => testing = false);
  }

  void _pickSkill() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (c, scroll) => ListView(controller: scroll, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Add a skill', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome, color: C.accent),
            title: const Text('Write a new skill with AI'),
            onTap: () {
              Navigator.pop(c);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SkillScreen(writeNew: true)));
            },
          ),
          for (final s in store.skills)
            ListTile(
              title: Text(s.name),
              subtitle: Text(s.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.muted)),
              trailing: n.skillIds.contains(s.id) ? const Icon(Icons.check, color: C.accent) : null,
              onTap: () {
                if (!n.skillIds.contains(s.id)) n.skillIds.add(s.id);
                store.changed();
                Navigator.pop(c);
              },
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      if (!g.nodes.containsKey(n.id)) {
        return const Scaffold(body: Center(child: Text('This task was deleted.')));
      }
      final parent = g.nodes[n.parentId];
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(parent == null ? 'Root task' : '${g.title}${parent.id == g.rootId ? '' : ' › ${parent.title}'}',
                style: const TextStyle(fontSize: 12, color: C.muted)),
            Text(n.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          ]),
          actions: [
            if (n.parentId != null)
              IconButton(
                tooltip: 'Delete task',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final ok = await confirm(context, 'Delete "${n.title}"?', 'Its subtasks are deleted too.');
                  if (!ok || !context.mounted) return;
                  g.remove(n);
                  store.changed();
                  Navigator.pop(context);
                },
              ),
          ],
        ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 0, label: Text('Setup')),
                  ButtonSegment(value: 1, label: Text('Test')),
                  ButtonSegment(value: 2, label: Text('History')),
                ],
                selected: {tab},
                onSelectionChanged: (s) => setState(() => tab = s.first),
              ),
            ),
          ),
          Expanded(child: switch (tab) { 1 => _testTab(), 2 => _historyTab(), _ => _setupTab(parent) }),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              decoration: const BoxDecoration(color: C.bar, border: Border(top: BorderSide(color: C.border))),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: testing ? null : _runTest,
                    child: testing
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Run test'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      _save();
                      Navigator.pop(context);
                    },
                    child: const Text('Save task'),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      );
    });
  }

  Widget _setupTab(TaskNode? parent) {
    final kids = g.children(n);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      const SectionLabel('Title'),
      const SizedBox(height: 6),
      TextField(controller: _title, onChanged: (_) => _save()),
      const SizedBox(height: 14),
      Row(children: [
        const SectionLabel('Task type'),
        const SizedBox(width: 8),
        KindMark(n.kind),
        const SizedBox(width: 6),
        Text(switch (n.kind) { TaskKind.root => 'Root', TaskKind.node => 'Node', TaskKind.leaf => 'Leaf' },
            style: const TextStyle(fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 4),
      Text(
        switch (n.kind) {
          TaskKind.root => 'The whole job. It runs all subtasks, then combines their results.',
          TaskKind.node => 'Runs its subtasks in order, then combines their results.',
          TaskKind.leaf => 'Does the work with its skills. Add a subtask to turn it into a node.',
        },
        style: const TextStyle(fontSize: 12, color: C.muted),
      ),
      const SizedBox(height: 14),
      const SectionLabel('Instructions for the agent'),
      const SizedBox(height: 6),
      TextField(controller: _ins, minLines: 3, maxLines: 8, onChanged: (_) => _save()),
      if (n.kind == TaskKind.leaf) ...[
        const SizedBox(height: 14),
        const SectionLabel('Skills used (in order)'),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final id in n.skillIds)
            if (store.skillOf(id) != null)
              InputChip(
                label: Text('${store.skillOf(id)!.name}${store.skillOf(id)!.testStatus == 'passed' ? '' : ' · untested'}'),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => SkillScreen(skill: store.skillOf(id)))),
                onDeleted: () {
                  n.skillIds.remove(id);
                  store.changed();
                },
              ),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16, color: C.accent),
            label: const Text('Add or write skill', style: TextStyle(color: C.accent)),
            onPressed: _pickSkill,
          ),
        ]),
      ],
      const SizedBox(height: 14),
      Card2(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Column(children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ask me before it runs'),
            subtitle: const Text('Use for anything that sends, buys or deletes.', style: TextStyle(fontSize: 12, color: C.muted)),
            value: n.needsApproval,
            onChanged: (v) {
              n.needsApproval = v;
              store.changed();
            },
          ),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('On failure'),
            trailing: DropdownButton<int>(
              value: n.retries.clamp(0, 3),
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Stop')),
                DropdownMenuItem(value: 1, child: Text('Retry once')),
                DropdownMenuItem(value: 2, child: Text('Retry 2×')),
                DropdownMenuItem(value: 3, child: Text('Retry 3×')),
              ],
              onChanged: (v) {
                n.retries = v ?? 1;
                store.changed();
              },
            ),
          ),
          const Divider(height: 1),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('AI model'),
            trailing: Text(ai.activeLabel, style: const TextStyle(color: C.muted, fontSize: 12)),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      Row(children: [
        const Expanded(child: SectionLabel('Subtasks')),
        TextButton.icon(
          onPressed: () async {
            final name = await askText(context, 'New subtask');
            if (name == null || name.trim().isEmpty) return;
            final c = g.addChild(n, name.trim());
            c.skillIds.add('builtin_think');
            store.changed();
          },
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add'),
        ),
      ]),
      if (kids.isEmpty)
        const Text('None. This task does the work itself.', style: TextStyle(fontSize: 13, color: C.muted)),
      for (final c in kids)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: KindMark(c.kind),
          title: Text(c.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: g, node: c))),
        ),
    ]);
  }

  Widget _testTab() {
    final preview = agent.inputFor(g, n);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      const Text('Run just this task with a sample input. The rest of the graph is not touched.',
          style: TextStyle(fontSize: 13, color: C.muted)),
      const SizedBox(height: 12),
      const SectionLabel('Test input'),
      const SizedBox(height: 6),
      TextField(
        controller: _test,
        minLines: 3,
        maxLines: 8,
        decoration: InputDecoration(
          hintText: preview.isEmpty ? 'Paste an example input…' : 'Empty = use the input from the last run',
        ),
      ),
      const SizedBox(height: 14),
      if (n.lastTestOutput.isNotEmpty)
        Card2(
          color: n.testStatus == 'passed' ? C.okFill : const Color(0xFF241416),
          borderColor: n.testStatus == 'passed' ? const Color(0xFF2F5A40) : const Color(0xFF5A2A2A),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(n.testStatus == 'passed' ? 'Last test · finished' : 'Last test · failed',
                style: TextStyle(fontWeight: FontWeight.w600, color: n.testStatus == 'passed' ? C.ok : C.bad)),
            const SizedBox(height: 6),
            SelectableText(n.lastTestOutput, style: const TextStyle(fontSize: 13, height: 1.4)),
          ]),
        ),
    ]);
  }

  Widget _historyTab() {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      Row(children: [const SectionLabel('Last run'), const Spacer(), StatusPill(n.status)]),
      const SizedBox(height: 8),
      Card2(
        child: SelectableText(n.output.isEmpty ? 'No output yet.' : n.output,
            style: TextStyle(fontSize: 13, height: 1.4, color: n.output.isEmpty ? C.muted : C.text)),
      ),
      const SizedBox(height: 14),
      const SectionLabel('Log'),
      const SizedBox(height: 8),
      LogList(n.logs.reversed.take(60).toList()),
    ]);
  }
}

class LogList extends StatelessWidget {
  final List<LogLine> lines;
  const LogList(this.lines, {super.key});

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) return const Text('Nothing logged yet.', style: TextStyle(color: C.muted, fontSize: 13));
    return Card2(
      color: C.bar,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${fmtTime(l.at)}:${l.at.second.toString().padLeft(2, '0')}',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFF7E8799))),
              const SizedBox(width: 10),
              Expanded(
                child: Text(l.text,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.45, color: l.error ? C.bad : const Color(0xFFC3C9D4))),
              ),
            ]),
          ),
      ]),
    );
  }
}
