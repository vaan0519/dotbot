import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../agent/gmail.dart';
import '../agent/tools.dart';
import '../app.dart';
import '../models.dart';
import '../screens/plan_screen.dart' show askText, confirm;
import '../screens/settings_screen.dart';
import '../screens/task_screen.dart';
import 'common.dart';
import 'graph_view.dart';
import 'thought_link.dart';

/// Opens the task's one screen: Steps · When · History.
/// [review] shows the "check and go" card for a task that was just made.
Future<void> showJobEditSheet(BuildContext context, TaskGraph g, {int tab = 0, bool review = false}) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskPage(g, tab: tab, review: review)));

typedef _Issue = ({String label, IconData icon, Color color, VoidCallback onTap});

/// Everything about a task in one place.
/// * Steps: the graph (tap a step → its settings sheet) and "tell the AI what to change".
/// * When: schedule on/off, quick times, next run, repeats.
/// * History: last result, every step's result, the log.
/// On top: a review card for a new task, or a "Ready?" line listing only what needs you.
class TaskPage extends StatefulWidget {
  final TaskGraph g;
  final int tab;
  final bool review;
  const TaskPage(this.g, {super.key, this.tab = 0, this.review = false});

  @override
  State<TaskPage> createState() => _TaskPageState();
}

class _TaskPageState extends State<TaskPage> {
  late int tab = widget.tab;
  late bool review = widget.review;
  final _c = TextEditingController();
  bool busy = false;
  String? msg;
  bool error = false;
  late final Future<EmailAccount?> _imap = EmailAccount.load();

  TaskGraph get g => widget.g;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // ---------------- actions ----------------

  Future<void> _apply() async {
    final t = _c.text.trim();
    if (t.isEmpty || busy) return;
    if (!ai.isReady) {
      setState(() {
        msg = 'Set up an AI in Settings first.';
        error = true;
      });
      return;
    }
    setState(() {
      busy = true;
      msg = null;
    });
    final before = g.nodes.length;
    try {
      await planner.edit(g, t);
      _c.clear();
      final d = g.nodes.length - before;
      msg = 'Done · ${g.nodes.length - 1} steps${d == 0 ? '' : ' (${d > 0 ? '+' : ''}$d)'}';
      error = false;
    } catch (e) {
      msg = e.toString().replaceFirst('Exception: ', '');
      error = true;
    }
    if (mounted) setState(() => busy = false);
  }

  void _hint(String p) {
    _c.text = '$p${_c.text.trimLeft()}';
    _c.selection = TextSelection.collapsed(offset: _c.text.length);
  }

  void _run() {
    AppFocus.graphId.value = g.id;
    if (!agent.isRunning(g)) agent.run(g);
    tabIndex.value = 2;
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _rename() async {
    final name = await askText(context, 'Rename task', initial: g.title);
    if (name != null && name.trim().isNotEmpty) {
      g.root.title = name.trim();
      store.changed();
    }
  }

  Future<void> _delete() async {
    final ok = await confirm(context, 'Delete "${g.title}"?', 'This removes the task and all its steps.');
    if (!ok || !mounted) return;
    AppFocus.graphId.value = null;
    store.deleteGraph(g);
    Navigator.of(context).pop();
  }

  void _setWhen(DateTime at, Repeat r) {
    g.schedule = Schedule(next: at, repeat: r);
    AppFocus.day.value = DateTime(at.year, at.month, at.day);
    store.changed();
  }

  Future<void> _pickWhen() async {
    final s = g.schedule ?? Schedule(next: DateTime.now().add(const Duration(hours: 1)));
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: s.next.isBefore(now) ? now : s.next,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 730)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(s.next));
    if (time == null) return;
    _setWhen(DateTime(date.year, date.month, date.day, time.hour, time.minute), g.schedule?.repeat ?? Repeat.once);
  }

  /// Quick yes/no for every step: ask me before it runs?
  void _approvals() {
    final steps = g.ordered().where((n) => n.parentId != null).toList();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: C.surface,
      isScrollControlled: true,
      builder: (c) => ListenableBuilder(
        listenable: store,
        builder: (c, _) => SafeArea(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Text('Ask me before…', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: C.text)),
            ),
            for (final n in steps)
              SwitchListTile(
                dense: true,
                secondary: Text(nodeEmoji(n), style: const TextStyle(fontSize: 18)),
                title: Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                value: n.needsApproval,
                onChanged: (v) {
                  n.needsApproval = v;
                  store.changed();
                },
              ),
          ]),
        ),
      ),
    );
  }

  void _settings() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));

  // ---------------- what needs attention ----------------

  List<_Issue> _issues(EmailAccount? imap) {
    final out = <_Issue>[];
    if (!ai.isReady) {
      out.add((label: 'Set up an AI', icon: Icons.auto_awesome_outlined, color: C.bad, onTap: _settings));
    }
    final untested = [
      for (final n in g.nodes.values)
        if (n.skillIds.map(store.skillOf).any((s) => s != null && !s.builtIn && s.testStatus != 'passed')) n
    ];
    if (untested.isNotEmpty) {
      out.add((
        label: '${untested.length} step${untested.length == 1 ? '' : 's'} with an untested skill',
        icon: Icons.science_outlined,
        color: C.amberText,
        onTap: () => showStepSheet(context, g, untested.first, tab: 1),
      ));
    }
    final usesEmail = g.nodes.values.any((n) => n.skillIds.map(store.skillOf).any((s) => s?.type == 'read_email'));
    if (usesEmail && !gmail.connected && imap == null) {
      out.add((label: 'Email not set up', icon: Icons.mail_outline, color: C.amberText, onTap: _settings));
    }
    if (g.schedule?.enabled != true) {
      out.add((label: 'No time set', icon: Icons.schedule, color: C.muted, onTap: () => setState(() => tab = 1)));
    }
    return out;
  }

  Widget _chip(String label, IconData icon, Color color, VoidCallback onTap) => Material(
        color: color.withValues(alpha: 0.10),
        shape: StadiumBorder(side: BorderSide(color: color.withValues(alpha: 0.3), width: 0.8)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  /// New task: one card to check everything and go.
  Widget _reviewCard(List<_Issue> issues) {
    final s = g.schedule;
    final steps = g.nodes.length - 1;
    final asks = g.nodes.values.where((n) => n.needsApproval).length;
    return Card2(
      color: C.rootFill,
      borderColor: C.accent.withValues(alpha: 0.4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('New task · check and go', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.accent)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          _chip(s?.enabled == true ? '${fmtDateTime(s!.next)} · ${s.repeatLabel}' : 'No time set', Icons.schedule,
              s?.enabled == true ? C.text : C.muted, () => setState(() => tab = 1)),
          _chip('$steps step${steps == 1 ? '' : 's'}', Icons.account_tree_outlined, C.text, () => setState(() => tab = 0)),
          _chip(asks == 0 ? 'Never asks first' : 'Asks before $asks', Icons.pan_tool_alt_outlined, C.text, _approvals),
          for (final i in issues.where((i) => i.label != 'No time set')) _chip(i.label, i.icon, i.color, i.onTap),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          TextButton(onPressed: _run, child: const Text('Run Now')),
          const Spacer(),
          FilledButton.icon(
            onPressed: () => setState(() => review = false),
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Looks Good'),
          ),
        ]),
      ]),
    );
  }

  Widget _readyLine(List<_Issue> issues) {
    if (issues.isEmpty) {
      return Row(children: [
        Icon(Icons.check_circle, size: 16, color: C.ok),
        const SizedBox(width: 6),
        Text('Ready to run', style: TextStyle(fontSize: 12.5, color: C.ok, fontWeight: FontWeight.w600)),
      ]);
    }
    return SizedBox(
      height: 32,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final i in issues) Padding(padding: const EdgeInsets.only(right: 6), child: _chip(i.label, i.icon, i.color, i.onTap)),
      ]),
    );
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    return AppBuilder(builder: (context) {
      if (store.graphOf(g.id) == null) {
        return const Scaffold(body: Center(child: Text('This task was deleted.')));
      }
      return Scaffold(
        backgroundColor: C.bg,
        appBar: AppBar(
          backgroundColor: C.bg,
          foregroundColor: C.text,
          titleSpacing: 0,
          title: InkWell(
            onTap: _rename,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Edit task', style: TextStyle(fontSize: 12, color: C.muted, fontWeight: FontWeight.w600)),
              Text(g.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text)),
            ]),
          ),
          actions: [
            IconButton(
              tooltip: agent.isRunning(g) ? 'Watch it run' : 'Run now',
              icon: Icon(agent.isRunning(g) ? Icons.visibility_outlined : Icons.play_arrow, color: C.accent),
              onPressed: _run,
            ),
            PopupMenuButton<String>(
              onSelected: (v) => v == 'rename' ? _rename() : _delete(),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('Rename')),
                PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: C.bad))),
              ],
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(children: [
            FutureBuilder<EmailAccount?>(
              future: _imap,
              builder: (context, snap) {
                final issues = _issues(snap.data);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    alignment: Alignment.topCenter,
                    child: review ? _reviewCard(issues) : _readyLine(issues),
                  ),
                );
              },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Steps')),
                    ButtonSegment(value: 1, label: Text('When')),
                    ButtonSegment(value: 2, label: Text('History')),
                  ],
                  selected: {tab},
                  onSelectionChanged: (s) => setState(() => tab = s.first),
                ),
              ),
            ),
            Expanded(child: switch (tab) { 1 => _whenTab(), 2 => _historyTab(), _ => _stepsTab() }),
          ]),
        ),
      );
    });
  }

  // ---------------- Steps ----------------

  Widget _stepsTab() {
    final running = agent.isRunning(g);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 20), children: [
      if (running)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text('Running now: changes apply to steps that have not started yet.',
              style: TextStyle(fontSize: 12, color: C.amberText)),
        ),
      GraphView(
        graph: g,
        live: true,
        maxHeight: MediaQuery.sizeOf(context).height * 0.5,
        onTap: (n) => showStepSheet(context, g, n),
        onOpen: (n) => showStepSheet(context, g, n),
      ),
      const SizedBox(height: 4),
      Text('Tap a step to set it up, test it or see its history. A step with subtasks opens them; hold it for its settings.',
          style: TextStyle(fontSize: 12, color: C.muted)),
      ThoughtLink(g),
      const SizedBox(height: 6),
      // ---- tell the AI ----
      SizedBox(
        height: 30,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          for (final (l, p) in const [
            ('Add A Step', 'Add a step that '),
            ('Fewer Steps', 'Use fewer, simpler steps. '),
            ('Split A Step', 'Split the step '),
            ('Ask Me First', 'Ask me before any step that sends or posts. '),
            ('Change A Skill', 'Use the skill '),
          ])
            Padding(padding: const EdgeInsets.only(right: 6), child: _chip(l, Icons.add, C.accent, () => _hint(p))),
        ]),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _c,
        minLines: 1,
        maxLines: 4,
        textInputAction: TextInputAction.send,
        onSubmitted: (_) => _apply(),
        decoration: const InputDecoration(isDense: true, hintMaxLines: 1, hintText: 'Tell the AI what to change…'),
      ),
      const SizedBox(height: 10),
      Row(children: [
        OutlinedButton.icon(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.check, size: 18),
          label: const Text('Done'),
        ),
        const SizedBox(width: 4),
        if (planner.canRevert(g))
          TextButton.icon(
            onPressed: busy ? null : () => setState(() => msg = planner.revert(g) ? 'Undid the last change' : null),
            icon: const Icon(Icons.undo, size: 18),
            label: const Text('Undo Change'),
          ),
        const Spacer(),
        FilledButton.icon(
          onPressed: busy ? null : _apply,
          icon: busy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.auto_fix_high, size: 18),
          label: Text(busy ? 'Changing…' : 'Apply'),
        ),
      ]),
      if (msg != null) ...[
        const SizedBox(height: 6),
        Text(msg!, style: TextStyle(fontSize: 13, color: error ? C.bad : C.ok)),
      ],
    ]);
  }

  // ---------------- When ----------------

  Widget _whenTab() {
    final s = g.schedule;
    final on = s?.enabled == true;
    final now = DateTime.now();
    DateTime at(DateTime d, int h) => DateTime(d.year, d.month, d.day, h);
    final next9 = now.hour < 9 ? at(now, 9) : at(now.add(const Duration(days: 1)), 9);
    final daysToMonday = (8 - now.weekday) % 7 == 0 ? 7 : (8 - now.weekday) % 7;
    final monday = at(now.add(Duration(days: daysToMonday)), 9);
    final first = DateTime(now.year, now.month + 1, 1, 9);
    final inHour = DateTime(now.year, now.month, now.day, now.hour + 1, (now.minute / 5).ceil() * 5);
    final quick = <(String, DateTime, Repeat)>[
      ('In 1 Hour', inHour, Repeat.once),
      ('Tomorrow 09:00', at(now.add(const Duration(days: 1)), 9), Repeat.once),
      ('Every Day 09:00', next9, Repeat.daily),
      ('Every Monday 09:00', monday, Repeat.weekly),
      ('Every Month (1st)', first, Repeat.monthly),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      Card2(
        child: Row(children: [
          Icon(on ? Icons.event_available : Icons.event_busy_outlined, color: on ? C.accent : C.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(on ? fmtDateTime(s!.next) : 'Not on the calendar',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: C.text)),
              Text(on ? s!.repeatLabel : 'Pick a time below, or run it by hand', style: TextStyle(fontSize: 12.5, color: C.muted)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      const SectionLabel('Quick'),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, when, r) in quick) _chip(label, Icons.bolt, C.accent, () => _setWhen(when, r)),
        _chip('Pick…', Icons.edit_calendar_outlined, C.accent, _pickWhen),
      ]),
      const SizedBox(height: 16),
      Card2(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Column(children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Run on a schedule'),
            value: on,
            onChanged: (v) {
              if (v && s == null) {
                _pickWhen();
              } else if (s != null) {
                s.enabled = v;
                store.changed();
              }
            },
          ),
          if (s != null) ...[
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Next run'),
              trailing: Text('${fmtDateTime(s.next)} ›', style: TextStyle(color: C.muted)),
              onTap: _pickWhen,
            ),
            const Divider(height: 1),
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
                  DropdownMenuItem(value: Repeat.monthly, child: Text('Every month')),
                  DropdownMenuItem(value: Repeat.yearly, child: Text('Every year')),
                ],
                onChanged: (r) {
                  if (r == null) return;
                  s.repeat = r;
                  s.anchorDay = null;
                  store.changed();
                },
              ),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 8),
      Text('Scheduled runs start at their time; Settings › Background Runs keeps them going when the app is closed.',
          style: TextStyle(fontSize: 12, color: C.muted)),
    ]);
  }

  // ---------------- History ----------------

  Widget _historyTab() {
    final steps = g.ordered().where((n) => n.parentId != null).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 20), children: [
      Row(children: [
        const SectionLabel('Last run'),
        const Spacer(),
        if (g.lastRunAt != null)
          Text('${fmtDateTime(g.lastRunAt!)} · ${g.lastRunResult.isEmpty ? 'unfinished' : g.lastRunResult}',
              style: TextStyle(fontSize: 12, color: C.muted)),
      ]),
      const SizedBox(height: 8),
      Card2(
        child: SelectableText(
          g.root.output.isEmpty ? (g.lastRunAt == null ? 'Not run yet.' : 'No final result.') : g.root.output,
          style: TextStyle(fontSize: 13, height: 1.4, color: g.root.output.isEmpty ? C.muted : C.text),
        ),
      ),
      const SizedBox(height: 16),
      SectionLabel('Steps · ${steps.length}'),
      const SizedBox(height: 4),
      for (final n in steps)
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => showStepSheet(context, g, n, tab: 2),
          child: Padding(
            padding: EdgeInsets.only(left: 14.0 * (g.depthOf(n) - 1), top: 7, bottom: 7),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nodeEmoji(n), style: const TextStyle(fontSize: 15)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(n.title, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
                  if (n.output.isNotEmpty)
                    Text(n.output.replaceAll('\n', ' '),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
                ]),
              ),
              if (n.status != TaskStatus.idle) StatusPill(n.status),
            ]),
          ),
        ),
      const SizedBox(height: 16),
      const SectionLabel('Log'),
      const SizedBox(height: 8),
      LogList(g.root.logs.reversed.take(60).toList()),
    ]);
  }
}
