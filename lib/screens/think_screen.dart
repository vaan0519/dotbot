import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'settings_screen.dart';
import 'skill_screen.dart';

class ThinkScreen extends StatefulWidget {
  const ThinkScreen({super.key});

  @override
  State<ThinkScreen> createState() => _ThinkScreenState();
}

class _ThinkScreenState extends State<ThinkScreen> {
  final _scroll = ScrollController();
  int _lastCount = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  void _openSettings() =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  void _showThoughts() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (c) => AppBuilder(builder: (c) {
        final list = [...store.thoughts]..sort((a, b) => b.updated.compareTo(a.updated));
        return ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Thoughts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            if (list.isEmpty)
              Padding(padding: EdgeInsets.all(20), child: Text('No thoughts yet.', style: TextStyle(color: C.muted))),
            for (final t in list)
              ListTile(
                title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${t.messages.length} messages', style: TextStyle(color: C.muted)),
                selected: t.id == store.currentThoughtId,
                onTap: () {
                  store.selectThought(t);
                  Navigator.pop(c);
                },
                trailing: IconButton(
                  tooltip: 'Delete thought',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => store.deleteThought(t),
                ),
              ),
            const SizedBox(height: 16),
          ],
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      final t = store.currentThought;
      final msgs = t?.messages ?? const <ChatMsg>[];
      if (msgs.length != _lastCount) {
        _lastCount = msgs.length;
        _toBottom();
      }
      return Column(children: [
        TabHeader(
          title: 'Think',
          subtitle: t?.title ?? 'New thought',
          onSubtitleTap: _showThoughts,
          actions: [
            HeaderButton(icon: Icons.notes, tooltip: 'All thoughts', onPressed: _showThoughts),
            HeaderButton(icon: Icons.add, tooltip: 'New thought', onPressed: () => store.newThought()),
          ],
        ),
        if (!ai.isReady)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: InfoBanner(
              text: 'Set up an AI first: download an on-device model or add an API key (Gemini, Groq and OpenRouter are free).',
              action: 'Set up',
              onTap: _openSettings,
            ),
          ),
        // Jobs that came out of this thought.
        if (t != null && store.graphs.any((g) => g.thoughtId == t.id))
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              children: [
                for (final g in store.graphs.where((g) => g.thoughtId == t.id))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Material(
                      color: C.surface,
                      shape: StadiumBorder(side: BorderSide(color: C.border)),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: () => openJobInPlan(g),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(agent.isRunning(g) ? Icons.play_circle_outline : Icons.event_outlined, size: 14, color: C.accent),
                            const SizedBox(width: 5),
                            Text(
                              g.schedule?.enabled == true ? '${g.title} · ${fmtDateTime(g.schedule!.next)}' : g.title,
                              style: TextStyle(fontSize: 12, color: C.text, fontWeight: FontWeight.w500),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: msgs.isEmpty
              ? const _Empty()
              : ListView.separated(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  itemCount: msgs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (c, i) => _Bubble(msgs[i]),
                ),
        ),
      ]);
    });
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.bubble_chart_outlined, size: 48, color: C.muted),
          SizedBox(height: 12),
          Text('Think it through, then let the agent do it.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          SizedBox(height: 8),
          Text(
            'Type below. Ask me to brainstorm, make a task, run something now or write a new skill. The chips just start the sentence for you.',
            textAlign: TextAlign.center,
            style: TextStyle(color: C.muted, height: 1.4),
          ),
          if (ai.isReady) ...[
            SizedBox(height: 12),
            Text('Using ${ai.activeLabel}', style: TextStyle(fontSize: 12, color: C.muted)),
          ],
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMsg m;
  const _Bubble(this.m);

  @override
  Widget build(BuildContext context) {
    final g = store.graphOf(m.graphId);
    final s = m.skillId == null ? null : store.skillOf(m.skillId!);
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: m.isUser ? C.accentDeep : C.surface,
        border: m.isUser ? null : Border.all(color: C.border),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(m.isUser ? 18 : 4),
          bottomRight: Radius.circular(m.isUser ? 4 : 18),
        ),
      ),
      child: SelectableText(m.text, style: const TextStyle(fontSize: 14, height: 1.45)),
    );
    return Column(
      crossAxisAlignment: m.isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        bubble,
        if (g != null) ...[const SizedBox(height: 8), _ProposalCard(g)],
        if (s != null) ...[const SizedBox(height: 8), _SkillCard(s)],
      ],
    );
  }
}

class _ProposalCard extends StatelessWidget {
  final TaskGraph g;
  const _ProposalCard(this.g);

  @override
  Widget build(BuildContext context) {
    final skills = <Skill>{};
    for (final n in g.nodes.values) {
      for (final id in n.skillIds) {
        final s = store.skillOf(id);
        if (s != null) skills.add(s);
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.surface,
        border: Border.all(color: C.borderStrong),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: SectionLabel('Task graph', color: C.accent)),
          Text('${g.nodes.length} tasks', style: TextStyle(fontSize: 12, color: C.muted)),
        ]),
        const SizedBox(height: 8),
        for (final n in g.ordered().take(7))
          Padding(
            padding: EdgeInsets.only(left: 16.0 * g.depthOf(n), bottom: 4),
            child: Row(children: [
              KindMark(n.kind),
              const SizedBox(width: 8),
              Expanded(
                child: Text(n.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: n.kind == TaskKind.root ? FontWeight.w600 : FontWeight.w400)),
              ),
            ]),
          ),
        if (g.nodes.length > 7) Text('+ ${g.nodes.length - 7} more', style: TextStyle(fontSize: 12, color: C.muted)),
        if (skills.isNotEmpty) ...[
          const Divider(height: 20),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in skills) SkillChip(s),
          ]),
        ],
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: () {
                store.selectGraph(g);
                AppFocus.openEditFor = g.id; // open its Edit sheet in Plan
                AppFocus.graphId.value = g.id;
                final s = g.schedule;
                if (s != null && s.enabled) AppFocus.day.value = DateTime(s.next.year, s.next.month, s.next.day);
                tabIndex.value = 1;
              },
              child: const Text('Edit'),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: agent.isRunning(g)
                ? null
                : () {
                    AppFocus.graphId.value = g.id;
                    agent.run(g);
                    tabIndex.value = 2;
                  },
            child: const Text('Run'),
          ),
        ]),
      ]),
    );
  }
}

class _SkillCard extends StatelessWidget {
  final Skill s;
  const _SkillCard(this.s);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: C.surface, border: Border.all(color: C.node), borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15))),
          TestBadge(s.testStatus),
        ]),
        const SizedBox(height: 4),
        Text(s.description, style: TextStyle(color: C.muted, fontSize: 13)),
        const SizedBox(height: 10),
        FilledButton.tonal(
          onPressed: () =>
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => SkillScreen(skill: s))),
          child: const Text('Review & Test'),
        ),
      ]),
    );
  }
}
