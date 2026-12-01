import 'dart:async';

import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/graph_view.dart';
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
        listenable: Listenable.merge([AppFocus.graphId, AppFocus.nodeId]),
        builder: (context, _) => AppBuilder(builder: (context) {
      final running = agent.runningGraphs.toList();
      // Show what the user picked; otherwise a running job; otherwise the current one.
      TaskGraph? g = store.graphOf(graphId);
      if (g == null) {
        final cur = store.currentGraph;
        g = (cur != null && agent.isRunning(cur)) ? cur : (running.isNotEmpty ? running.first : cur);
      }
      if (g == null) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text('Nothing to run yet. Make a task in Think or Plan.',
                textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
          ),
        );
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

      return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (run != null)
                  Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: const BoxDecoration(color: C.amber, shape: BoxShape.circle)),
                Flexible(child: SectionLabel(statusText, color: statusColor)),
              ]),
              const SizedBox(height: 2),
              InkWell(
                onTap: store.graphs.length < 2 ? null : () => _pick(context),
                child: Row(children: [
                  Flexible(
                    child: Text(graph.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                  ),
                  if (store.graphs.length > 1) const Icon(Icons.expand_more, color: C.muted),
                ]),
              ),
            ]),
          ),
          if (run != null) ...[
            SquareIconButton(
              icon: run.paused ? Icons.play_arrow : Icons.pause,
              tooltip: run.paused ? 'Resume run' : 'Pause run',
              onPressed: () => run.paused ? agent.resume(graph) : agent.pause(graph),
            ),
            const SizedBox(width: 8),
            SquareIconButton(icon: Icons.stop, tooltip: 'Stop run', color: C.bad, onPressed: () => agent.stop(graph)),
          ] else
            FilledButton.icon(
              onPressed: () => agent.run(graph),
              icon: const Icon(Icons.play_arrow),
              label: Text(graph.lastRunAt == null ? 'Run' : 'Run again'),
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
          Text('$done / $total tasks', style: const TextStyle(fontSize: 12, color: C.muted)),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          height: 340,
          child: GraphView(
            graph: graph,
            live: true,
            selectedId: nodeId,
            onTap: (n) => AppFocus.nodeId.value = n.id == nodeId ? null : n.id,
          ),
        ),
        if (approvalNode != null) ...[
          const SizedBox(height: 8),
          Card2(
            color: C.amberFill,
            borderColor: const Color(0xFF6B4E14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SectionLabel('Needs your OK', color: C.amberText),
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
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber))
                : const KindMark(TaskKind.root),
            title: Text(x.title),
            subtitle: Text(agent.isRunning(x) ? 'Running' : (x.lastRunResult.isEmpty ? 'Not run yet' : x.lastRunResult),
                style: const TextStyle(color: C.muted)),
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
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Skills')),
                    body: const SafeArea(child: SkillsScreen()),
                  ))),
        ),
      ]),
      if (used.isNotEmpty) ...[
        const Text('This job uses', style: TextStyle(fontSize: 12, color: C.muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final s in used) chip(s)]),
        const SizedBox(height: 10),
      ],
      if (mine.isNotEmpty) ...[
        const Text('Your skills', style: TextStyle(fontSize: 12, color: C.muted)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final s in mine) chip(s)]),
        const SizedBox(height: 10),
      ],
      const Text('Need a new tool? Ask below, e.g. "write a skill that summarises my inbox".',
          style: TextStyle(fontSize: 12, color: C.muted)),
    ]);
  }
}
