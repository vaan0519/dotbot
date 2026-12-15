import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/job_edit_sheet.dart';
import '../widgets/thought_link.dart';
import 'task_screen.dart';

/// Plan: a month calendar of jobs. Pick a day to see its jobs; tap a job for
/// its panel at the bottom (▶ run, 💭 rethink, ⌃ details and schedule).
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key});

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  late DateTime month; // first day of the month in view
  bool weekly = true; // calendar shows one week (default) or the whole month

  @override
  void initState() {
    super.initState();
    final d = AppFocus.day.value;
    month = DateTime(d.year, d.month);
  }

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  List<TaskGraph> _jobsOn(DateTime day) => store.graphs.where((g) => g.schedule?.occursOn(day) == true).toList()
    ..sort((a, b) => _minutes(a).compareTo(_minutes(b)));

  int _minutes(TaskGraph g) => g.schedule!.next.hour * 60 + g.schedule!.next.minute;

  bool _ranOn(TaskGraph g, DateTime day) {
    final r = g.lastRunAt;
    return r != null && r.year == day.year && r.month == day.month && r.day == day.day;
  }

  /// New task from one sentence: the AI makes the steps, schedule and approvals,
  /// then its screen opens with a review card. Without an AI: a blank task.
  Future<void> _newJob() async {
    final d = AppFocus.day.value;
    final text = await askText(context, 'New task',
        hint: ai.isReady ? 'e.g. every Monday 8:00 find Go jobs in Berlin and email me the top 3' : 'e.g. Weekly job hunt');
    if (text == null || text.trim().isEmpty) return;
    if (ai.isReady) {
      final day = d == DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day) ? '' : ' (on ${fmtDate(d)} unless I said otherwise)';
      assistant.send('Make a task: ${text.trim()}$day', 1);
      return;
    }
    final g = store.newBlankGraph(text.trim());
    g.schedule = Schedule(next: DateTime(d.year, d.month, d.day, 9));
    store.originThought(g, 'New task: ${text.trim()}');
    AppFocus.openEditFor = g.id;
    AppFocus.graphId.value = g.id;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, agent, AppFocus.day, AppFocus.graphId]),
      builder: (context, _) {
        final day = AppFocus.day.value;
        final selected = store.graphOf(AppFocus.graphId.value);
        final onDay = _jobsOn(day);
        final ranOnly = store.graphs.where((g) => _ranOn(g, day) && !onDay.contains(g)).toList();
        final unscheduled = store.graphs.where((g) => g.schedule == null || !g.schedule!.enabled).toList()
          ..sort((a, b) => (a.schedule?.next ?? a.created).compareTo(b.schedule?.next ?? b.created));
        final thoughtsOn = store.thoughts.where((t) => t.activeOn(day)).toList()
          ..sort((a, b) => b.updated.compareTo(a.updated));
        // Days with thought activity, for the calendar's hollow dots.
        final thoughtDays = <int>{
          for (final t in store.thoughts) ...[_dayKey(t.created), for (final m in t.messages) _dayKey(m.at)]
        };

        void goTo(DateTime d) {
          AppFocus.day.value = DateTime(d.year, d.month, d.day);
          setState(() => month = DateTime(d.year, d.month));
        }

        Future<void> pickDate() async {
          final d = await showDatePicker(
            context: context,
            initialDate: day,
            firstDate: DateTime(2020),
            lastDate: DateTime(_today.year + 5, 12, 31),
            helpText: 'Show tasks for',
          );
          if (d != null) goTo(d);
        }

        void step(int dir) {
          if (weekly) {
            goTo(day.add(Duration(days: 7 * dir)));
          } else {
            setState(() => month = DateTime(month.year, month.month + dir));
          }
        }

        final monday = day.subtract(Duration(days: day.weekday - 1));

        return Column(children: [
          TabHeader(
            title: 'Plan',
            subtitle: day == _today ? 'Today · ${fmtDate(day)}' : fmtDate(day),
            onSubtitleTap: pickDate,
            actions: [
              HeaderButton(
                icon: weekly ? Icons.calendar_month_outlined : Icons.calendar_month,
                tooltip: weekly ? 'Show the month' : 'Show one week',
                onPressed: () => setState(() => weekly = !weekly),
              ),
              HeaderButton(icon: Icons.add, tooltip: 'New task on this day', onPressed: _newJob),
            ],
          ),
          Expanded(
            child: Stack(children: [
          ListView(
            padding: EdgeInsets.fromLTRB(16, 0, 16, selected == null ? 24 : 110),
            children: [
              Row(children: [
                IconButton(
                    tooltip: weekly ? 'Previous week' : 'Previous month',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => step(-1),
                    icon: Icon(Icons.chevron_left, color: C.muted)),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(weekly ? 'Week of ${fmtDate(monday)}' : _monthName(month),
                        key: ValueKey(weekly ? 'w$monday' : 'm$month'),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.text)),
                  ),
                ),
                if (day != _today)
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () => goTo(_today),
                    child: const Text('Today'),
                  ),
                IconButton(
                    tooltip: weekly ? 'Next week' : 'Next month',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => step(1),
                    icon: Icon(Icons.chevron_right, color: C.muted)),
              ]),
              const SizedBox(height: 4),
              _MonthGrid(
                month: weekly ? DateTime(day.year, day.month) : month,
                weekly: weekly,
                selected: day,
                today: _today,
                jobsOn: _jobsOn,
                thoughtDays: thoughtDays,
                onPick: (d) {
                  AppFocus.day.value = d;
                  if (d.month != month.month) setState(() => month = DateTime(d.year, d.month));
                },
              ),
              const SizedBox(height: 8),

              // ---- the day ----
              SectionLabel(day == _today ? 'Today · ${fmtDate(day)}' : fmtDate(day)),
              const SizedBox(height: 8),
              if (onDay.isEmpty && ranOnly.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    store.graphs.isEmpty
                        ? 'No tasks yet. Tell the chat below what you want done, e.g. "every Monday 8:00 find new job posts".'
                        : 'Nothing planned. Tap ＋ or ask the chat to add a task for this day.',
                    style: TextStyle(color: C.muted, height: 1.4),
                  ),
                ),
              // Scheduled and already-run jobs together, earliest first.
              for (final (g, _) in [
                for (final g in onDay) (g, _minutes(g)),
                for (final g in ranOnly) (g, g.lastRunAt!.hour * 60 + g.lastRunAt!.minute),
              ]..sort((a, b) => a.$2.compareTo(b.$2)))
                _JobTile(g,
                    time: onDay.contains(g) ? fmtTime(g.schedule!.next) : 'ran\n${fmtTime(g.lastRunAt!)}',
                    selected: g.id == selected?.id),

              if (thoughtsOn.isNotEmpty) ...[
                const SizedBox(height: 16),
                SectionLabel('Thoughts · ${thoughtsOn.length}'),
                const SizedBox(height: 8),
                for (final t in thoughtsOn) _ThoughtTile(t, day),
              ],

              if (unscheduled.isNotEmpty) ...[
                const SizedBox(height: 16),
                SectionLabel('Not on the calendar · ${unscheduled.length}'),
                const SizedBox(height: 8),
                for (final g in unscheduled)
                  _JobTile(g, time: g.schedule == null ? '—' : 'off\n${fmtTime(g.schedule!.next)}', selected: g.id == selected?.id),
              ],
            ],
          ),
            ]),
          ),
        ]);
      },
    );
  }

  static String _monthName(DateTime m) {
    const names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return '${names[m.month - 1]} ${m.year}';
  }
}

// ---------------- month grid ----------------

class _MonthGrid extends StatelessWidget {
  final DateTime month;
  final bool weekly;
  final DateTime selected;
  final DateTime today;
  final List<TaskGraph> Function(DateTime) jobsOn;
  final Set<int> thoughtDays;
  final ValueChanged<DateTime> onPick;
  const _MonthGrid(
      {required this.month, this.weekly = false, required this.selected, required this.today, required this.jobsOn, this.thoughtDays = const {}, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month, 1);
    final start = first.subtract(Duration(days: first.weekday - 1)); // Monday
    final cells = List.generate(42, (i) => DateTime(start.year, start.month, start.day + i));
    final rows = cells.last.month != month.month && cells[35].month != month.month ? 5 : 6;
    return Column(children: [
      Row(children: [
        for (final d in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
          Expanded(child: Center(child: Text(d, style: TextStyle(fontSize: 11, color: C.muted)))),
      ]),
      const SizedBox(height: 4),
      // In week view the other rows fold away smoothly, leaving the picked day's week.
      for (var r = 0; r < rows; r++)
        AnimatedSize(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeInOutCubic,
          child: !weekly || cells.sublist(r * 7, r * 7 + 7).contains(selected)
              ? Row(children: [
                  for (var c = 0; c < 7; c++) Expanded(child: _cell(cells[r * 7 + c])),
                ])
              : const SizedBox(width: double.infinity),
        ),
    ]);
  }

  Widget _cell(DateTime d) {
    final inMonth = d.month == month.month;
    final isSel = d == selected;
    final isToday = d == today;
    final jobs = jobsOn(d);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: isSel ? C.accentDeep : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isToday && !isSel ? BorderSide(color: C.accent) : BorderSide.none,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onPick(d),
          child: SizedBox(
            height: 46,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${d.day}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isToday || isSel ? FontWeight.w700 : FontWeight.w500,
                    color: inMonth ? C.text : C.muted.withValues(alpha: 0.5),
                  )),
              const SizedBox(height: 4),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (final g in jobs.take(3))
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: _jobColor(g)),
                  ),
                if (thoughtDays.contains(_dayKey(d)))
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.muted, width: 1)),
                  ),
                if (jobs.isEmpty && !thoughtDays.contains(_dayKey(d))) const SizedBox(height: 5),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

/// A thought that was started or written in on the picked day.
class _ThoughtTile extends StatelessWidget {
  final Thought t;
  final DateTime day;
  const _ThoughtTile(this.t, this.day);

  @override
  Widget build(BuildContext context) {
    final msgs = t.messages.where((m) => _dayKey(m.at) == _dayKey(day)).length;
    final jobs = store.graphs.where((g) => g.thoughtId == t.id).length;
    final started = _dayKey(t.created) == _dayKey(day);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => openThought(t),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Row(children: [
              Icon(Icons.chat_bubble_outline, size: 18, color: C.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
                  Text(
                    [
                      started ? 'Started' : 'Edited',
                      if (msgs > 0) '$msgs message${msgs == 1 ? '' : 's'}',
                      if (jobs > 0) '→ $jobs task${jobs == 1 ? '' : 's'}',
                    ].join(' · '),
                    style: TextStyle(fontSize: 12, color: C.muted),
                  ),
                ]),
              ),
              Icon(Icons.chevron_right, size: 18, color: C.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A stable, friendly colour per job.
Color _jobColor(TaskGraph g) {
  const palette = [Color(0xFF8FA8FF), Color(0xFFC9B6FF), Color(0xFF7ED3B2), Color(0xFFF8C76B), Color(0xFFFF9EB5), Color(0xFF7CC8F2)];
  return palette[g.id.hashCode.abs() % palette.length];
}

// ---------------- a job in the day list ----------------

class _JobTile extends StatelessWidget {
  final TaskGraph g;
  final String time;
  final bool selected;
  const _JobTile(this.g, {required this.time, required this.selected});

  @override
  Widget build(BuildContext context) {
    final running = agent.isRunning(g);
    final leaves = g.nodes.values.where((n) => n.kind == TaskKind.leaf).length;
    final skills = <String>{
      for (final n in g.nodes.values)
        for (final id in n.skillIds) store.skillOf(id)?.name ?? ''
    }..remove('');
    final status = running
        ? ('Running now', C.amberText)
        : switch (g.lastRunResult) {
            'done' => ('Last run OK', C.ok),
            'failed' => ('Last run failed', C.bad),
            'stopped' => ('Stopped', C.muted),
            _ => (g.lastRunAt == null ? 'Not run yet' : 'Ran', C.muted),
          };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Material(
            color: selected ? C.rootFill : C.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: selected ? C.accent : C.border, width: selected ? 1.5 : 1),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                AppFocus.graphId.value = selected ? null : g.id;
                if (!selected) store.selectGraph(g);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(children: [
                  Container(width: 4, height: 38, decoration: BoxDecoration(color: _jobColor(g), borderRadius: BorderRadius.circular(2))),
                  const SizedBox(width: 10),
                  // the time, big enough to scan the day at a glance
                  SizedBox(
                    width: 50,
                    child: Text(time,
                        maxLines: 2,
                        style: TextStyle(fontSize: time.length > 5 ? 12 : 15, fontWeight: FontWeight.w700, color: C.text, height: 1.2)),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(g.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (g.schedule?.enabled == true) g.schedule!.repeatLabel,
                          '$leaves step${leaves == 1 ? '' : 's'}',
                          if (skills.isNotEmpty) skills.take(2).join(', '),
                          if (g.nodes.values.any((n) => n.needsApproval)) 'asks first',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: C.muted),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  if (running)
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber))
                  else
                    Text(status.$1, style: TextStyle(fontSize: 11, color: status.$2)),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

// ---------------- the job panel (bottom) ----------------

/// The selected job's panel. The shell lays it over the bottom of the screen,
/// covering the chat bar, while Plan is showing and a job is picked.
class PlanJobOverlay extends StatelessWidget {
  const PlanJobOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([tabIndex, AppFocus.graphId, store, agent]),
      builder: (context, _) {
        final g = tabIndex.value == 1 ? store.graphOf(AppFocus.graphId.value) : null;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          transitionBuilder: (child, a) => SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(a),
            child: child,
          ),
          child: g == null ? const SizedBox.shrink() : _JobPanel(g, key: ValueKey(g.id)),
        );
      },
    );
  }
}

class _JobPanel extends StatefulWidget {
  final TaskGraph g;
  const _JobPanel(this.g, {super.key});

  @override
  State<_JobPanel> createState() => _JobPanelState();
}

class _JobPanelState extends State<_JobPanel> {
  bool open = true; // details (schedule, steps…) shown straight away

  @override
  void initState() {
    super.initState();
    // Only a job just made (or "Edit" in Think) opens its Edit sheet.
    if (AppFocus.openEditFor == widget.g.id) {
      AppFocus.openEditFor = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && tabIndex.value == 1) showJobEditSheet(context, widget.g, review: true);
      });
    }
  }

  TaskGraph get g => widget.g;

  Future<void> _editTime() async {
    final s = g.schedule ?? Schedule(next: DateTime.now().add(const Duration(hours: 1)));
    final date = await showDatePicker(
      context: context,
      initialDate: s.next.isBefore(DateTime.now()) ? DateTime.now() : s.next,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(s.next));
    if (time == null) return;
    s.next = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    s.anchorDay = null; // monthly/yearly follow the newly picked day
    s.enabled = true;
    g.schedule = s;
    AppFocus.day.value = DateTime(date.year, date.month, date.day);
    store.changed();
  }

  void _run() {
    AppFocus.graphId.value = g.id;
    if (!agent.isRunning(g)) agent.run(g);
    tabIndex.value = 2;
  }

  @override
  Widget build(BuildContext context) {
    final s = g.schedule;
    final running = agent.isRunning(g);
    final when = s == null || !s.enabled ? 'Not on the calendar' : '${s.repeatLabel} · next ${fmtDateTime(s.next)}';
    return Material(
      color: C.surface,
      elevation: 12,
      shadowColor: Colors.black,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: C.borderStrong),
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * (open ? 0.62 : 0.3)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              // ---- always visible: title, when, think, run ----
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                    width: 4,
                    height: 40,
                    margin: const EdgeInsets.only(top: 4, right: 10),
                    decoration: BoxDecoration(color: _jobColor(g), borderRadius: BorderRadius.circular(2))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(g.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 3),
                    Text(running ? 'Running now' : when,
                        style: TextStyle(fontSize: 12, color: running ? C.amberText : C.muted)),
                  ]),
                ),
                IconButton(
                  tooltip: open ? 'Less' : 'Details and schedule',
                  icon: Icon(open ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up),
                  onPressed: () => setState(() => open = !open),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, size: 20, color: C.muted),
                  onPressed: () => AppFocus.graphId.value = null,
                ),
              ]),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => assistant.rethink(g),
                      icon: const Icon(Icons.psychology_alt_outlined, size: 20),
                      label: const Text('Think'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => showJobEditSheet(context, g),
                      icon: const Icon(Icons.edit_note, size: 20),
                      label: const Text('Edit'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _run,
                      icon: Icon(running ? Icons.visibility : Icons.play_arrow),
                      label: Text(running ? 'Watch' : 'Run'),
                    ),
                  ),
                ]),
              ),

              // ---- expanded: schedule, steps, last run, manage ----
              if (open) ...[
                const SizedBox(height: 10),
                ThoughtLink(g),
                const SizedBox(height: 4),
                const SectionLabel('Schedule'),
                SwitchListTile(
                  contentPadding: const EdgeInsets.only(right: 8),
                  title: const Text('Run on a schedule'),
                  value: s?.enabled == true,
                  onChanged: (v) {
                    if (v && s == null) {
                      _editTime();
                    } else if (s != null) {
                      s.enabled = v;
                      store.changed();
                    }
                  },
                ),
                if (s != null) ...[
                  ListTile(
                    contentPadding: const EdgeInsets.only(right: 8),
                    title: const Text('Next run'),
                    trailing: Text('${fmtDateTime(s.next)} ›', style: TextStyle(color: C.muted)),
                    onTap: _editTime,
                  ),
                  ListTile(
                    contentPadding: const EdgeInsets.only(right: 8),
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
                Text('Scheduled runs start while DotBot is open or the next time you open it.',
                    style: TextStyle(fontSize: 12, color: C.muted)),
                const SizedBox(height: 14),
                if (g.lastRunAt != null) ...[
                  const SectionLabel('Last run'),
                  const SizedBox(height: 4),
                  Text(
                    '${fmtDateTime(g.lastRunAt!)} · ${g.lastRunResult.isEmpty ? 'unfinished' : g.lastRunResult}',
                    style: TextStyle(color: C.muted),
                  ),
                  if (g.root.output.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, right: 8),
                      child: Text(g.root.output, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, height: 1.4)),
                    ),
                  const SizedBox(height: 14),
                ],
                SectionLabel('Steps · ${g.nodes.length - 1}'),
                const SizedBox(height: 4),
                for (final n in g.ordered())
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => showStepSheet(context, g, n),
                    child: Padding(
                      padding: EdgeInsets.only(left: 14.0 * g.depthOf(n), top: 6, bottom: 6, right: 8),
                      child: Row(children: [
                        KindMark(n.kind),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(n.title, style: TextStyle(fontWeight: n.kind == TaskKind.root ? FontWeight.w600 : FontWeight.w400)),
                            if (n.skillIds.isNotEmpty)
                              Text(n.skillIds.map((id) => store.skillOf(id)?.name ?? '?').join(' · '),
                                  style: TextStyle(fontSize: 11, color: C.muted)),
                          ]),
                        ),
                        if (n.needsApproval) Icon(Icons.pan_tool_alt_outlined, size: 16, color: C.amberText),
                        if (n.status != TaskStatus.idle) ...[const SizedBox(width: 6), StatusPill(n.status)],
                      ]),
                    ),
                  ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Rename'),
                    onPressed: () async {
                      final name = await askText(context, 'Rename', initial: g.title);
                      if (name != null && name.trim().isNotEmpty) {
                        g.root.title = name.trim();
                        store.changed();
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.account_tree_outlined, size: 18),
                    label: const Text('See Graph'),
                    onPressed: () {
                      AppFocus.graphId.value = g.id;
                      tabIndex.value = 2;
                    },
                  ),
                  OutlinedButton.icon(
                    icon: Icon(Icons.delete_outline, size: 18, color: C.bad),
                    label: Text('Delete', style: TextStyle(color: C.bad)),
                    onPressed: () async {
                      final ok = await confirm(context, 'Delete "${g.title}"?', 'This removes the task and all its steps.');
                      if (ok) {
                        AppFocus.graphId.value = null;
                        store.deleteGraph(g);
                      }
                    },
                  ),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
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
