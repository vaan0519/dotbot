import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'plan_screen.dart' show askText, confirm;
import 'skill_screen.dart';

/// Opens a step's Setup / Test / History as a sheet over the current screen
/// (drag it up for more room).
Future<void> showStepSheet(BuildContext context, TaskGraph g, TaskNode n, {int tab = 0}) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: C.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 1,
        builder: (c, scroll) => TaskScreen(graph: g, node: n, scroll: scroll, initialTab: tab),
      ),
    );

/// A step's settings: Setup (what it does, skills, ask first, more), Test, History.
/// Shown as a sheet when [scroll] is given, else as its own page.
class TaskScreen extends StatefulWidget {
  final TaskGraph graph;
  final TaskNode node;
  final ScrollController? scroll;
  final int initialTab;
  const TaskScreen({super.key, required this.graph, required this.node, this.scroll, this.initialTab = 0});

  bool get sheet => scroll != null;

  @override
  State<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends State<TaskScreen> {
  late final TextEditingController _title = TextEditingController(text: widget.node.title);
  late final TextEditingController _ins = TextEditingController(text: widget.node.instructions);
  late final TextEditingController _test = TextEditingController(text: widget.node.testInput);
  bool testing = false;
  late int tab = widget.initialTab;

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
            leading: Icon(Icons.auto_awesome, color: C.accent),
            title: const Text('Write a new skill with AI'),
            onTap: () {
              Navigator.pop(c);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SkillScreen(writeNew: true)));
            },
          ),
          for (final s in store.skills)
            ListTile(
              title: Text(s.name),
              subtitle: Text(s.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: C.muted)),
              trailing: n.skillIds.contains(s.id) ? Icon(Icons.check, color: C.accent) : null,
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
      final where = parent == null ? 'Whole task' : '${g.title}${parent.id == g.rootId ? '' : ' › ${parent.title}'}';
      Future<void> delete() async {
        final ok = await confirm(context, 'Delete "${n.title}"?', 'Its subtasks are deleted too.');
        if (!ok || !context.mounted) return;
        g.remove(n);
        store.changed();
        Navigator.pop(context);
      }

      final tabs = Padding(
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
      );
      final body = switch (tab) { 1 => _testTab(), 2 => _historyTab(), _ => _setupTab(parent) };
      final bottom = SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(color: C.bar, border: Border(top: BorderSide(color: C.border))),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: testing ? null : _runTest,
                child: testing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Run Test'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: () {
                  _save();
                  Navigator.pop(context);
                },
                child: const Text('Done'),
              ),
            ),
          ]),
        ),
      );

      if (widget.sheet) {
        return Column(children: [
          // handle + title row
          Container(
            width: 36,
            height: 4,
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            decoration: BoxDecoration(color: C.borderStrong, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
                  Text(n.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text)),
                ]),
              ),
              if (n.parentId != null)
                IconButton(tooltip: 'Delete step', icon: Icon(Icons.delete_outline, color: C.muted), onPressed: delete),
            ]),
          ),
          tabs,
          Expanded(child: body),
          bottom,
        ]);
      }
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(where, style: TextStyle(fontSize: 12, color: C.muted)),
            Text(n.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600)),
          ]),
          actions: [
            if (n.parentId != null)
              IconButton(tooltip: 'Delete step', icon: const Icon(Icons.delete_outline), onPressed: delete),
          ],
        ),
        body: Column(children: [tabs, Expanded(child: body), bottom]),
      );
    });
  }

  Widget _setupTab(TaskNode? parent) {
    final kids = g.children(n);
    return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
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
          TaskKind.root => 'The whole task. It runs all subtasks, then combines their results.',
          TaskKind.node => 'Runs its subtasks in order, then combines their results.',
          TaskKind.leaf => 'Does the work with its skills. Add a subtask to turn it into a node.',
        },
        style: TextStyle(fontSize: 12, color: C.muted),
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
            avatar: Icon(Icons.add, size: 16, color: C.accent),
            label: Text('Add Or Write Skill', style: TextStyle(color: C.accent)),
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
            subtitle: Text('Use for anything that sends, buys or deletes.', style: TextStyle(fontSize: 12, color: C.muted)),
            value: n.needsApproval,
            onChanged: (v) {
              n.needsApproval = v;
              store.changed();
            },
          ),
          const Divider(height: 1),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: Text('More', style: TextStyle(fontSize: 14, color: C.text)),
              subtitle: Text(
                  '${switch (n.retries.clamp(0, 3)) { 0 => 'Stops on failure', 1 => 'Retries once', _ => 'Retries ${n.retries}×' }} · ${ai.activeLabel}',
                  style: TextStyle(fontSize: 12, color: C.muted)),
              children: [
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
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('AI model'),
                  trailing: Text(ai.activeLabel, style: TextStyle(color: C.muted, fontSize: 12)),
                ),
              ],
            ),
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
        Text('None. This task does the work itself.', style: TextStyle(fontSize: 13, color: C.muted)),
      for (final c in kids)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: KindMark(c.kind),
          title: Text(c.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showStepSheet(context, g, c),
        ),
    ]);
  }

  Widget _testTab() {
    final preview = agent.inputFor(g, n);
    return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      Text('Run just this task with a sample input. The rest of the graph is not touched.',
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
          color: n.testStatus == 'passed' ? C.okFill : C.badFill,
          borderColor: n.testStatus == 'passed' ? C.okBorder : C.badBorder,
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
    return ListView(controller: widget.scroll, padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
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
    if (lines.isEmpty) return Text('Nothing logged yet.', style: TextStyle(color: C.muted, fontSize: 13));
    return Card2(
      color: C.bar,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${fmtTime(l.at)}:${l.at.second.toString().padLeft(2, '0')}',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: C.muted)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(l.text,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.45, color: l.error ? C.bad : C.textSoft)),
              ),
            ]),
          ),
      ]),
    );
  }
}
