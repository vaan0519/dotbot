import 'dart:async';

import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../agent/executor.dart';
import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/graph_view.dart';
import '../widgets/job_edit_sheet.dart';
import 'skill_screen.dart';
import 'skills_screen.dart';
import 'task_screen.dart';

class DoScreen extends StatefulWidget {
  const DoScreen({super.key});

  @override
  State<DoScreen> createState() => _DoScreenState();
}

class _DoScreenState extends State<DoScreen> {
  Timer? _tick;
  String? get graphId => AppFocus.graphId.value;
  String? get nodeId => AppFocus.nodeId.value;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (agent.runs.isNotEmpty && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _elapsed(DateTime from) {
    final d = DateTime.now().difference(from);
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return m > 0 ? '${m}m ${s}s' : '${s}s';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: Listenable.merge([AppFocus.graphId, AppFocus.nodeId, AppFocus.executeView]),
        builder: (context, _) => AppBuilder(builder: (context) {
      final running = agent.runningGraphs.toList();
      // Show what the user picked; otherwise a running job; otherwise the current one.
      TaskGraph? g = store.graphOf(graphId);
      if (g == null) {
        final cur = store.currentGraph;
        g = (cur != null && agent.isRunning(cur)) ? cur : (running.isNotEmpty ? running.first : cur);
      }
      if (g == null) {
        return Column(children: [
          TabHeader(title: 'Execute', subtitle: AppFocus.executeView.value == 1 ? 'Skills · ${store.skills.length}' : 'Nothing to run yet'),
          const _ViewSwitch(),
          if (AppFocus.executeView.value == 1)
            const Expanded(child: SkillsScreen())
          else
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text('Make a job in Think or Plan, or ask the chat below.',
                    textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
              ),
            ),
          ),
        ]);
      }
      final graph = g;
      final run = agent.runOf(graph);
      final total = graph.nodes.length;
      final done = graph.doneCount;
      final current = graph.nodes[nodeId] ?? graph.nodes[run?.currentNodeId] ?? _lastTouched(graph);
      final approvalNode = graph.nodes[run?.approvalNodeId];

      final String statusText;
      final Color statusColor;
      if (run != null) {
        statusText = run.paused ? 'Paused · ${_elapsed(run.started)}' : 'Running · ${_elapsed(run.started)}';
        statusColor = C.amberText;
      } else if (graph.lastRunAt != null) {
        statusText = switch (graph.lastRunResult) {
          'done' => 'Finished · ${fmtDate(graph.lastRunAt!)} ${fmtTime(graph.lastRunAt!)}',
          'failed' => 'Failed · ${fmtDate(graph.lastRunAt!)} ${fmtTime(graph.lastRunAt!)}',
          'stopped' => 'Stopped · ${fmtDate(graph.lastRunAt!)} ${fmtTime(graph.lastRunAt!)}',
          _ => 'Last run ${fmtDate(graph.lastRunAt!)}',
        };
        statusColor = graph.lastRunResult == 'done' ? C.ok : (graph.lastRunResult == 'failed' ? C.bad : C.muted);
      } else {
        statusText = 'Not run yet';
        statusColor = C.muted;
      }

      final skillsView = AppFocus.executeView.value == 1;
      return Column(children: [
        TabHeader(
          title: 'Execute',
          subtitle: skillsView ? 'Skills · ${store.skills.length}' : graph.title,
          onSubtitleTap: () => _pick(context),
          actions: [
            HeaderButton(icon: Icons.notes, tooltip: 'All jobs', onPressed: () => _pick(context)),
            if (run != null)
              HeaderButton(
                icon: run.paused ? Icons.play_arrow : Icons.pause,
                tooltip: run.paused ? 'Resume run' : 'Pause run',
                onPressed: () => run.paused ? agent.resume(graph) : agent.pause(graph),
              )
            else
              HeaderButton(
                icon: Icons.play_arrow,
                color: C.accent,
                tooltip: graph.lastRunAt == null ? 'Run' : 'Run again',
                onPressed: () => agent.run(graph),
              ),
          ],
        ),
        const _ViewSwitch(),
        if (skillsView)
          const Expanded(child: SkillsScreen())
        else
        Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        Row(children: [
          if (run != null)
            Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(color: C.amber, shape: BoxShape.circle)),
          Expanded(child: SectionLabel(statusText, color: statusColor)),
          if (run != null)
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: C.bad),
              onPressed: () => agent.stop(graph),
              icon: const Icon(Icons.stop, size: 18),
              label: const Text('Stop'),
            ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : done / total,
                minHeight: 6,
                backgroundColor: C.surface2,
                color: C.accent,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Text('$done / $total tasks', style: TextStyle(fontSize: 12, color: C.muted)),
        ]),
        const SizedBox(height: 8),
        GraphView(
          graph: graph,
          live: true,
          maxHeight: MediaQuery.sizeOf(context).height * 0.5, // fixed: half the screen
          selectedId: nodeId,
          onTap: (n) => AppFocus.nodeId.value = n.id == nodeId ? null : n.id,
        ),
        const SizedBox(height: 8),
        _StepCard(graph: graph, run: run),
        if (approvalNode != null) ...[
          const SizedBox(height: 8),
          Card2(
            color: C.amberFill,
            borderColor: C.amberBorder,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SectionLabel('Needs your OK', color: C.amberText),
              const SizedBox(height: 4),
              Text.rich(TextSpan(children: [
                TextSpan(text: approvalNode.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                TextSpan(text: approvalNode.instructions.isEmpty ? ' is ready to run.' : ' wants to: ${approvalNode.instructions}'),
              ]), style: const TextStyle(fontSize: 14, height: 1.4)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => TaskScreen(graph: graph, node: approvalNode))),
                    child: const Text('Review'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(onPressed: () => agent.answerApproval(graph, false), child: const Text('Skip')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: C.amber),
                    onPressed: () => agent.answerApproval(graph, true),
                    child: const Text('Approve'),
                  ),
                ),
              ]),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        if (current != null) ...[
          Row(children: [
            Expanded(child: SectionLabel('Live log · ${current.title}')),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: graph, node: current))),
              child: const Text('Open task'),
            ),
          ]),
          LogList(current.logs.reversed.take(12).toList()),
          if (current.output.isNotEmpty) ...[
            const SizedBox(height: 12),
            const SectionLabel('Output'),
            const SizedBox(height: 6),
            Card2(child: SelectableText(current.output, style: const TextStyle(fontSize: 13, height: 1.4))),
          ],
        ],
        if (run == null && graph.root.output.isNotEmpty && current?.id != graph.rootId) ...[
          const SizedBox(height: 12),
          const SectionLabel('Final result'),
          const SizedBox(height: 6),
          Card2(
              borderColor: C.accent,
              child: SelectableText(graph.root.output, style: const TextStyle(fontSize: 13, height: 1.4))),
        ],
        const SizedBox(height: 18),
        _Toolbox(graph),
      ])),
      ]);
    }));
  }

  TaskNode? _lastTouched(TaskGraph g) {
    TaskNode? best;
    for (final n in g.nodes.values) {
      if (n.logs.isEmpty) continue;
      if (best == null || n.logs.last.at.isAfter(best.logs.last.at)) best = n;
    }
    return best;
  }

  void _pick(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => ListView(shrinkWrap: true, children: [
        for (final x in store.graphs.reversed)
          ListTile(
            leading: agent.isRunning(x)
                ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber))
                : const KindMark(TaskKind.root),
            title: Text(x.title),
            subtitle: Text(agent.isRunning(x) ? 'Running' : (x.lastRunResult.isEmpty ? 'Not run yet' : x.lastRunResult),
                style: TextStyle(color: C.muted)),
            onTap: () {
              AppFocus.graphId.value = x.id;
              AppFocus.nodeId.value = null;
              Navigator.pop(c);
            },
          ),
        const SizedBox(height: 16),
      ]),
    );
  }
}

/// Skills live here now: the tools this job uses, plus the whole toolbox.
class _Toolbox extends StatelessWidget {
  final TaskGraph graph;
  const _Toolbox(this.graph);

  @override
  Widget build(BuildContext context) {
    final used = <Skill>[
      for (final id in {for (final n in graph.nodes.values) ...n.skillIds})
        if (store.skillOf(id) != null) store.skillOf(id)!
    ];
    final mine = store.skills.where((s) => !s.builtIn && !used.contains(s)).take(6).toList();
    Widget chip(Skill s) => ActionChip(
          avatar: Text(skillEmoji(s)),
          label: Text(s.name),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SkillScreen(skill: s))),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: SectionLabel('Toolbox · skills')),
        TextButton.icon(
          icon: const Icon(Icons.handyman_outlined, size: 18),
          label: Text('All ${store.skills.length}'),
          onPressed: () => AppFocus.executeView.value = 1,
        ),
      ]),
      if (used.isNotEmpty) ...[
        Text('This job uses', style: TextStyle(fontSize: 12, color: C.muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final s in used) chip(s)]),
        const SizedBox(height: 10),
      ],
      if (mine.isNotEmpty) ...[
        Text('Your skills', style: TextStyle(fontSize: 12, color: C.muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final s in mine) chip(s)]),
        const SizedBox(height: 10),
      ],
      Text('Need a new tool? Ask below, e.g. "write a skill that summarises my inbox".',
          style: TextStyle(fontSize: 12, color: C.muted)),
    ]);
  }
}

/// Job | Skills, under the Execute header.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: AppFocus.executeView,
        builder: (context, v, _) => _build(v),
      );

  Widget _build(int v) {
    Widget tab(int i, String label) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => AppFocus.executeView.value = i,
            child: Container(
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: v == i ? C.surface : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                border: v == i ? Border.all(color: C.border) : null,
              ),
              child: Text(label,
                  style: TextStyle(
                      fontSize: 13, fontWeight: v == i ? FontWeight.w600 : FontWeight.w500, color: v == i ? C.text : C.muted)),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: C.surface2, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [tab(0, 'Job'), tab(1, 'Skills')]),
      ),
    );
  }
}

/// Controls for one step: the stuck one first, else the one you tapped, else the running one.
class _StepCard extends StatelessWidget {
  final TaskGraph graph;
  final RunState? run;
  const _StepCard({required this.graph, required this.run});

  @override
  Widget build(BuildContext context) {
    final stuck = agent.stuckNode(graph);
    final sel = graph.nodes[AppFocus.nodeId.value];
    final cur = graph.nodes[run?.currentNodeId];
    final n = stuck ?? sel ?? (run != null && run!.approvalNodeId == null ? cur : null);
    void open(TaskNode x) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: graph, node: x)));

    final jobRow = Row(children: [
      TextButton.icon(
        onPressed: () => showJobEditSheet(context, graph),
        icon: const Icon(Icons.edit_note, size: 18),
        label: const Text('Edit job'),
      ),
      if (planner.canRevert(graph))
        TextButton.icon(
          onPressed: () => planner.revert(graph),
          icon: const Icon(Icons.undo, size: 18),
          label: const Text('Undo change'),
        ),
    ]);
    if (n == null) return jobRow;

    final isStuck = stuck?.id == n.id;
    final running = run != null && n.status == TaskStatus.running && run!.currentNodeId == n.id;
    final secs = n.startedAt == null ? 0 : DateTime.now().difference(n.startedAt!).inSeconds;
    final willSkip = run?.skipIds.contains(n.id) == true;
    final (String line, Color color) = isStuck
        ? ('Stuck: it failed. Retry, skip it, or stop the job.', C.bad)
        : running
            ? (secs > 30 ? 'Working for ${secs}s — skip it if it seems stuck.' : 'Working… ${secs}s', C.amberText)
            : willSkip
                ? ('Will be skipped', C.muted)
                : (C.statusLabel(n.status), n.status == TaskStatus.idle ? C.muted : C.status(n.status));

    final small = ButtonStyle(visualDensity: VisualDensity.compact, minimumSize: WidgetStateProperty.all(const Size(0, 36)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Card2(
        color: isStuck ? C.badFill : null,
        borderColor: isStuck ? C.badBorder : (running ? C.amberBorder : null),
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(nodeEmoji(n), style: const TextStyle(fontSize: 18)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
                Text(line, style: TextStyle(fontSize: 12, color: color)),
              ]),
            ),
            if (sel != null && !isStuck)
              IconButton(
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 18, color: C.muted),
                onPressed: () => AppFocus.nodeId.value = null,
              ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (isStuck) ...[
              FilledButton.icon(style: small, onPressed: () => agent.retry(graph), icon: const Icon(Icons.refresh, size: 18), label: const Text('Retry')),
              OutlinedButton.icon(style: small, onPressed: () => agent.skip(graph, n.id), icon: const Icon(Icons.skip_next, size: 18), label: const Text('Skip')),
            ] else if (running)
              OutlinedButton.icon(style: small, onPressed: () => agent.skip(graph, n.id), icon: const Icon(Icons.skip_next, size: 18), label: const Text('Skip step'))
            else if (run != null && !willSkip && (n.status == TaskStatus.waiting || n.status == TaskStatus.idle))
              OutlinedButton.icon(style: small, onPressed: () => agent.skip(graph, n.id), icon: const Icon(Icons.skip_next, size: 18), label: const Text('Skip when it comes'))
            else if (run == null)
              OutlinedButton.icon(
                  style: small,
                  onPressed: () => agent.run(graph, from: n),
                  icon: const Icon(Icons.play_arrow, size: 18),
                  label: Text(n.kind == TaskKind.root ? 'Run job' : 'Run just this')),
            if (run != null)
              OutlinedButton.icon(
                  style: small.copyWith(foregroundColor: WidgetStateProperty.all(C.bad)),
                  onPressed: () => agent.stop(graph),
                  icon: const Icon(Icons.stop, size: 18),
                  label: const Text('Stop job')),
            OutlinedButton.icon(style: small, onPressed: () => open(n), icon: const Icon(Icons.tune, size: 18), label: const Text('Details & edit')),
          ]),
        ]),
      ),
      jobRow,
    ]);
  }
}
