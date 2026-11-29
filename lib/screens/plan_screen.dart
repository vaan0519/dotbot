import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/graph_view.dart';
import 'task_screen.dart';

class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  String? selectedId;

  Future<void> _newBlank() async {
    final name = await askText(context, 'New root task', hint: 'e.g. Weekly job hunt');
    if (name == null || name.trim().isEmpty) return;
    store.newBlankGraph(name.trim());
  }

  void _pickGraph() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => ListView(shrinkWrap: true, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Root tasks', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
        for (final g in store.graphs.reversed)
          ListTile(
            leading: const KindMark(TaskKind.root),
            title: Text(g.title),
            subtitle: Text('${g.nodes.length} tasks${g.schedule?.enabled == true ? ' · ${g.schedule!.repeatLabel}' : ''}',
                style: const TextStyle(color: C.muted)),
            selected: g.id == store.currentGraph?.id,
            onTap: () {
              store.selectGraph(g);
              setState(() => selectedId = null);
              Navigator.pop(c);
            },
          ),
        ListTile(
          leading: const Icon(Icons.add),
          title: const Text('New blank root task'),
          onTap: () {
            Navigator.pop(c);
            _newBlank();
          },
        ),
        const SizedBox(height: 16),
      ]),
    );
  }

  Future<void> _menu(TaskGraph g, String v) async {
    switch (v) {
      case 'rename':
        final name = await askText(context, 'Rename', initial: g.title);
        if (name != null && name.trim().isNotEmpty) {
          g.root.title = name.trim();
          store.changed();
        }
      case 'delete':
        final ok = await confirm(context, 'Delete "${g.title}"?', 'This removes the root task and all its subtasks.');
        if (ok) store.deleteGraph(g);
      case 'new':
        await _newBlank();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      final g = store.currentGraph;
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
          child: Row(children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: store.graphs.isEmpty ? null : _pickGraph,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SectionLabel(g == null ? 'Plan' : 'Root task${agent.isRunning(g) ? ' · running' : ''}'),
                    const SizedBox(height: 2),
                    Row(children: [
                      Flexible(
                        child: Text(g?.title ?? 'No tasks yet',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
                      ),
                      if (store.graphs.length > 1) const Icon(Icons.expand_more, color: C.muted),
                    ]),
                  ]),
                ),
              ),
            ),
            if (g != null)
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) => _menu(g, v),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'new', child: Text('New blank root task')),
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
          ]),
        ),
        if (g == null)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.account_tree_outlined, size: 48, color: C.muted),
                  const SizedBox(height: 12),
                  const Text('No task graphs yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  const Text('Describe a job in Think and tap "Make task", or start a blank one.',
                      textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: () => tabIndex.value = 0, child: const Text('Go to Think')),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: _newBlank, child: const Text('New blank root task')),
                ]),
              ),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ValueListenableBuilder<int>(
              valueListenable: planView,
              builder: (_, v, __) => SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Graph')),
                    ButtonSegment(value: 1, label: Text('List')),
                    ButtonSegment(value: 2, label: Text('Schedule')),
                  ],
                  selected: {v},
                  onSelectionChanged: (s) => planView.value = s.first,
                ),
              ),
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<int>(
              valueListenable: planView,
              builder: (_, v, __) => switch (v) {
                1 => _ListView(g),
                2 => _ScheduleView(g),
                _ => _GraphTab(
                    g: g,
                    selectedId: g.nodes.containsKey(selectedId) ? selectedId : null,
                    onSelect: (id) => setState(() => selectedId = id),
                  ),
              },
            ),
          ),
        ],
      ]);
    });
  }
}

// ---------------- Graph ----------------

class _GraphTab extends StatefulWidget {
  final TaskGraph g;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  const _GraphTab({required this.g, required this.selectedId, required this.onSelect});

  @override
  State<_GraphTab> createState() => _GraphTabState();
}

class _GraphTabState extends State<_GraphTab> {
  final _ask = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    _ask.dispose();
    super.dispose();
  }

  Future<void> _aiEdit() async {
    final text = _ask.text.trim();
    if (text.isEmpty || busy) return;
    if (!ai.isReady) return toast(context, 'Set up an AI in Think › settings first.');
    setState(() => busy = true);
    try {
      await planner.edit(widget.g, text);
      _ask.clear();
      if (mounted) toast(context, 'Graph updated.');
    } catch (e) {
      if (mounted) toast(context, '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  void _open(TaskNode n) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: widget.g, node: n)));

  @override
  Widget build(BuildContext context) {
    final g = widget.g;
    final sel = widget.selectedId == null ? null : g.nodes[widget.selectedId];
    final legend = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(children: const [
        KindMark(TaskKind.root),
        SizedBox(width: 6),
        Text('Root', style: TextStyle(fontSize: 11, color: C.muted)),
        SizedBox(width: 14),
        KindMark(TaskKind.node),
        SizedBox(width: 6),
        Text('Node', style: TextStyle(fontSize: 11, color: C.muted)),
        SizedBox(width: 14),
        KindMark(TaskKind.leaf),
        SizedBox(width: 6),
        Text('Leaf (does the work)', style: TextStyle(fontSize: 11, color: C.muted)),
      ]),
    );
    return Column(children: [
      legend,
      Expanded(
        child: GraphView(
          graph: g,
          selectedId: sel?.id,
          live: agent.isRunning(g) || g.lastRunAt != null,
          onTap: (n) => widget.onSelect(n.id == sel?.id ? null : n.id),
        ),
      ),
      Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 0),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: const BoxDecoration(
          color: C.surface,
          border: Border(top: BorderSide(color: C.border), left: BorderSide(color: C.border), right: BorderSide(color: C.border)),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (sel == null) ...[
            const Text('Tap a task to edit, test or run it. Pinch to zoom.', style: TextStyle(color: C.muted, fontSize: 13)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: agent.isRunning(g)
                      ? () => tabIndex.value = 2
                      : () {
                          agent.run(g);
                          tabIndex.value = 2;
                        },
                  child: Text(agent.isRunning(g) ? 'Watch run' : 'Run all'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => planView.value = 2, child: const Text('Schedule'))),
            ]),
          ] else ...[
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SectionLabel(switch (sel.kind) {
                    TaskKind.root => 'Root task',
                    TaskKind.node => 'Node · ${sel.childIds.length} subtasks',
                    TaskKind.leaf => 'Leaf${g.nodes[sel.parentId] == null ? '' : ' · under ${g.nodes[sel.parentId]!.title}'}',
                  }),
                  const SizedBox(height: 3),
                  Text(sel.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                ]),
              ),
              TestBadge(sel.testStatus),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final id in sel.skillIds)
                if (store.skillOf(id) != null) SkillChip(store.skillOf(id)!),
              if (sel.needsApproval) const Pill('Asks before running', color: C.amberText),
              StatusPill(sel.status),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _open(sel), child: const Text('Edit'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => _open(sel), child: const Text('Test'))),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: agent.isRunning(g)
                      ? null
                      : () {
                          agent.run(g, from: sel);
                          tabIndex.value = 2;
                        },
                  child: const Text('Run', maxLines: 1),
                ),
              ),
            ]),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _ask,
            onSubmitted: (_) => _aiEdit(),
            textInputAction: TextInputAction.send,
            decoration: InputDecoration(
              hintText: 'Ask AI: "add a step that…"',
              isDense: true,
              suffixIcon: busy
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                  : IconButton(tooltip: 'Send', icon: const Icon(Icons.arrow_forward), onPressed: _aiEdit),
            ),
          ),
        ]),
      ),
    ]);
  }
}

// ---------------- List ----------------

class _ListView extends StatelessWidget {
  final TaskGraph g;
  const _ListView(this.g);

  @override
  Widget build(BuildContext context) {
    final items = g.ordered();
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        for (final n in items)
          Padding(
            padding: EdgeInsets.only(left: 18.0 * g.depthOf(n), bottom: 6),
            child: Material(
              color: n.kind == TaskKind.root ? C.rootFill : C.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: n.kind == TaskKind.root ? C.accent : C.border),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: g, node: n))),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(children: [
                    KindMark(n.kind),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(n.title, style: const TextStyle(fontWeight: FontWeight.w500)),
                        if (n.skillIds.isNotEmpty)
                          Text(n.skillIds.map((id) => store.skillOf(id)?.name ?? '?').join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: C.muted)),
                      ]),
                    ),
                    if (n.status != TaskStatus.idle) StatusPill(n.status),
                    PopupMenuButton<String>(
                      tooltip: 'Task actions',
                      onSelected: (v) async {
                        switch (v) {
                          case 'add':
                            final name = await askText(context, 'New subtask of "${n.title}"');
                            if (name != null && name.trim().isNotEmpty) {
                              final c = g.addChild(n, name.trim());
                              c.skillIds.add('builtin_think');
                              store.changed();
                            }
                          case 'up':
                            g.move(n, -1);
                            store.changed();
                          case 'down':
                            g.move(n, 1);
                            store.changed();
                          case 'delete':
                            g.remove(n);
                            store.changed();
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'add', child: Text('Add subtask')),
                        if (n.parentId != null) ...const [
                          PopupMenuItem(value: 'up', child: Text('Run earlier')),
                          PopupMenuItem(value: 'down', child: Text('Run later')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ],
                    ),
                  ]),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------- Schedule ----------------

class _ScheduleView extends StatefulWidget {
  final TaskGraph g;
  const _ScheduleView(this.g);

  @override
  State<_ScheduleView> createState() => _ScheduleViewState();
}

class _ScheduleViewState extends State<_ScheduleView> {
  late DateTime day;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    day = DateTime(n.year, n.month, n.day);
  }

  Future<void> _editTime(TaskGraph g) async {
    final s = g.schedule ?? Schedule(next: DateTime.now().add(const Duration(hours: 1)), enabled: true);
    final date = await showDatePicker(
      context: context,
      initialDate: s.next.isBefore(DateTime.now()) ? DateTime.now() : s.next,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(s.next));
    if (time == null) return;
    s.next = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    s.enabled = true;
    g.schedule = s;
    store.changed();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.g;
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final days = List.generate(7, (i) => start.add(Duration(days: i)));
    final onDay = store.graphs.where((x) => x.schedule?.occursOn(day) == true).toList()
      ..sort((a, b) => (a.schedule!.next.hour * 60 + a.schedule!.next.minute)
          .compareTo(b.schedule!.next.hour * 60 + b.schedule!.next.minute));
    final s = g.schedule;

    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      Row(children: [
        for (final d in days)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Material(
                color: d == day ? C.accentDeep : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(() => day = d),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(children: [
                      Text(fmtDate(d).split(' ').first, style: const TextStyle(fontSize: 11, color: C.muted)),
                      const SizedBox(height: 4),
                      Text('${d.day}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: store.graphs.any((x) => x.schedule?.occursOn(d) == true) ? C.accent : Colors.transparent,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 14),
      SectionLabel(fmtDate(day)),
      const SizedBox(height: 8),
      if (onDay.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('Nothing scheduled for this day.', style: TextStyle(color: C.muted)),
        ),
      for (final x in onDay)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 50,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(fmtTime(x.schedule!.next), style: const TextStyle(fontSize: 12, color: C.muted)),
                )),
            Expanded(
              child: Material(
                color: C.rootFill,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: x.id == g.id ? C.accent : const Color(0xFF3A4466), width: x.id == g.id ? 2 : 1),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => store.selectGraph(x),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(x.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        '${x.schedule!.repeatLabel} · ${x.nodes.length} tasks'
                        '${x.nodes.values.any((n) => n.needsApproval) ? ' · asks before some steps' : ''}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFB7C2E0)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      const SizedBox(height: 12),
      Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Schedule · ${g.title}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Run on a schedule'),
            value: s?.enabled == true,
            onChanged: (v) {
              if (v && s == null) {
                _editTime(g);
              } else if (s != null) {
                s.enabled = v;
                store.changed();
              }
            },
          ),
          if (s != null) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Next run'),
              trailing: Text('${fmtDate(s.next)}, ${fmtTime(s.next)} ›', style: const TextStyle(color: C.muted)),
              onTap: () => _editTime(g),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Repeats'),
              trailing: DropdownButton<Repeat>(
                value: s.repeat,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: Repeat.once, child: Text('Once')),
                  DropdownMenuItem(value: Repeat.daily, child: Text('Every day')),
                  DropdownMenuItem(value: Repeat.weekly, child: Text('Every week')),
                ],
                onChanged: (r) {
                  if (r == null) return;
                  s.repeat = r;
                  store.changed();
                },
              ),
            ),
            if (s.lastRun != null)
              Text('Last run: ${fmtDate(s.lastRun!)}, ${fmtTime(s.lastRun!)}',
                  style: const TextStyle(fontSize: 12, color: C.muted)),
          ],
          const SizedBox(height: 6),
          const Text('Scheduled runs start while DotBot is open or the next time you open it.',
              style: TextStyle(fontSize: 12, color: C.muted)),
        ]),
      ),
    ]);
  }
}

// ---------------- dialogs ----------------

Future<String?> askText(BuildContext context, String title, {String? hint, String? initial}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('OK')),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String body) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
      ],
    ),
  );
  return r == true;
}
