import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../agent/gmail.dart';
import '../agent/tools.dart';
import '../app.dart';
import '../background.dart';
import '../daily/daily.dart';
import '../daily/templates.dart';
import '../daily/triggers.dart';
import '../models.dart';
import '../native.dart';
import '../widgets/common.dart';

/// Today: what DotBot did for you, what needs you, what's next, and what it watches for.
class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> with WidgetsBindingObserver {
  bool listenerOn = true;
  final expanded = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final on = !Native.supported || await Native.hasNotificationAccess();
    if (mounted && on != listenerOn) setState(() => listenerOn = on);
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  String get _greeting {
    final h = DateTime.now().hour;
    return h < 5 ? 'Good night' : (h < 12 ? 'Good morning' : (h < 18 ? 'Good afternoon' : 'Good evening'));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, agent, triggers, Daily.settings, Background.enabled]),
      builder: (context, _) {
        final now = DateTime.now();
        final running = agent.runningGraphs.toList();
        final needs = running.where((g) => agent.stuckNode(g) != null || agent.runOf(g)?.approvalNodeId != null).toList();
        final busy = running.where((g) => !needs.contains(g)).toList();
        final ran = store.graphs.where((g) => g.lastRunAt != null && !agent.isRunning(g)).toList()
          ..sort((a, b) => b.lastRunAt!.compareTo(a.lastRunAt!));
        final brief = Daily.brief;
        final todayRuns = ran.where((g) => _sameDay(g.lastRunAt!, now) && g.id != brief?.id).toList();
        final earlier = ran
            .where((g) => !_sameDay(g.lastRunAt!, now) && now.difference(g.lastRunAt!).inDays < 7 && g.id != brief?.id)
            .take(5)
            .toList();
        final upcoming = store.graphs.where((g) {
          final s = g.schedule;
          return s != null && s.enabled && s.next.isAfter(now) && _sameDay(s.next, now);
        }).toList()
          ..sort((a, b) => a.schedule!.next.compareTo(b.schedule!.next));
        final scheduled = store.graphs.any((g) => g.schedule?.enabled == true);
        final autos = triggers.all.where((t) => store.graphOf(t.graphId) != null).toList();

        return Column(children: [
          TabHeader(
            title: 'Today',
            subtitle: '$_greeting · ${fmtDate(now)}',
            actions: [
              HeaderButton(icon: Icons.bolt_outlined, tooltip: 'New automation', onPressed: () => showTriggerSheet(context)),
              HeaderButton(icon: Icons.auto_awesome_motion_outlined, tooltip: 'Ready-made jobs', onPressed: () => showJobGallery(context)),
            ],
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _check,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
                const DailySetupCard(compact: true),
                if (Background.supported && !Background.enabled.value && (scheduled || autos.isNotEmpty)) ...[
                  InfoBanner(
                    text: 'Your jobs only run while DotBot is open. Turn on background runs so they happen on time.',
                    action: 'Turn On',
                    onTap: () async {
                      final n = await Background.setEnabled(true);
                      if (context.mounted && n != null) toast(context, n);
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (needs.isNotEmpty) ...[
                  _label('Needs you', color: C.amberText),
                  for (final g in needs) _NeedsYouCard(g),
                ],
                if (busy.isNotEmpty) ...[
                  _label('Running now'),
                  for (final g in busy) _RunningCard(g),
                ],
                _BriefCard(brief: brief),
                if (todayRuns.isNotEmpty) ...[
                  _label('Done today'),
                  for (final g in todayRuns) _result(g),
                ],
                if (upcoming.isNotEmpty) ...[
                  _label('Coming up today'),
                  Card2(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Column(children: [for (final g in upcoming) _UpcomingRow(g)]),
                  ),
                  const SizedBox(height: 12),
                ],
                _label('Automations'),
                if (autos.any((t) => t.needsListener) && !listenerOn) ...[
                  InfoBanner(
                    text: 'Turn on notification access so DotBot can watch for these in the background.',
                    action: 'Allow',
                    onTap: Native.openNotificationAccess,
                  ),
                  const SizedBox(height: 8),
                ],
                if (autos.isEmpty)
                  Card2(
                    child: Row(children: [
                      Icon(Icons.bolt_outlined, color: C.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Start a job when something happens: a notification, plugging in, Wi-Fi, arriving home.',
                            style: TextStyle(fontSize: 13, color: C.muted, height: 1.35)),
                      ),
                      TextButton(onPressed: () => showTriggerSheet(context), child: const Text('Add')),
                    ]),
                  )
                else
                  Card2(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(children: [for (final t in autos) _AutomationRow(t)]),
                  ),
                const SizedBox(height: 12),
                _label('Ready-made jobs'),
                SizedBox(
                  height: 112,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final t in jobTemplates.where((t) => t.id != 'morning_brief').take(6)) _TemplateTile(t),
                    _MoreTile(onTap: () => showJobGallery(context)),
                  ]),
                ),
                if (earlier.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _label('Earlier this week'),
                  for (final g in earlier) _result(g),
                ],
              ]),
            ),
          ),
        ]);
      },
    );
  }

  Widget _label(String t, {Color? color}) =>
      Padding(padding: const EdgeInsets.fromLTRB(2, 4, 0, 8), child: SectionLabel(t, color: color));

  Widget _result(TaskGraph g) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: ResultCard(
          g,
          expanded: expanded.contains(g.id),
          onToggle: () => setState(() => expanded.contains(g.id) ? expanded.remove(g.id) : expanded.add(g.id)),
        ),
      );
}

// =====================================================================
// Cards
// =====================================================================

/// A finished job: what it found, when, and Open / Run again / Copy.
class ResultCard extends StatelessWidget {
  final TaskGraph g;
  final bool expanded;
  final VoidCallback? onToggle;
  const ResultCard(this.g, {super.key, this.expanded = false, this.onToggle});

  @override
  Widget build(BuildContext context) {
    final failed = g.lastRunResult == 'failed';
    final stopped = g.lastRunResult == 'stopped';
    final raw = g.root.output.trim();
    final quiet = Daily.isNoNews(raw);
    final bad = g.nodes.values.where((n) => n.status == TaskStatus.failed).firstOrNull;
    final text = failed
        ? 'Stopped at "${bad?.title ?? 'a step'}". Open it to retry or change the step.'
        : stopped
            ? 'You stopped this run.'
            : quiet
                ? 'Nothing new. DotBot checked and will tell you when something changes.'
                : (raw.isEmpty ? 'Finished.' : raw);
    final t = g.lastRunAt!;
    return Card2(
      borderColor: failed ? C.badBorder : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(failed ? Icons.error_outline : (quiet ? Icons.check_circle_outline : Icons.check_circle),
              size: 18, color: failed ? C.bad : (stopped ? C.muted : C.ok)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(g.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
          ),
          Text(_sameDayNow(t) ? fmtTime(t) : '${fmtDate(t)} ${fmtTime(t)}', style: TextStyle(fontSize: 12, color: C.muted)),
        ]),
        const SizedBox(height: 8),
        InkWell(
          onTap: onToggle,
          child: Text(text,
              maxLines: expanded ? null : 6,
              overflow: expanded ? null : TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, height: 1.4, color: quiet || stopped ? C.muted : C.textSoft)),
        ),
        const SizedBox(height: 4),
        Row(children: [
          TextButton.icon(
            onPressed: () => Daily.openRun(g),
            icon: const Icon(Icons.open_in_new, size: 16),
            label: const Text('Open'),
          ),
          TextButton.icon(
            onPressed: agent.isRunning(g) ? null : () => agent.run(g),
            icon: const Icon(Icons.replay, size: 16),
            label: const Text('Run Again'),
          ),
          const Spacer(),
          if (!failed && !quiet && raw.isNotEmpty)
            IconButton(
              tooltip: 'Copy',
              icon: Icon(Icons.copy, size: 18, color: C.muted),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: raw));
                toast(context, 'Copied.');
              },
            ),
        ]),
      ]),
    );
  }

  static bool _sameDayNow(DateTime t) {
    final n = DateTime.now();
    return t.year == n.year && t.month == n.month && t.day == n.day;
  }
}

class _NeedsYouCard extends StatelessWidget {
  final TaskGraph g;
  const _NeedsYouCard(this.g);

  @override
  Widget build(BuildContext context) {
    final stuck = agent.stuckNode(g);
    final r = agent.runOf(g);
    final ask = g.nodes[r?.approvalNodeId];
    final step = stuck ?? ask;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card2(
        color: C.amberFill,
        borderColor: C.amberBorder,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(g.title, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
          const SizedBox(height: 4),
          Text(stuck != null ? '"${step?.title}" is stuck. Try again, skip it or stop.' : 'Next: "${step?.title}". OK to go ahead?',
              style: TextStyle(fontSize: 13, color: C.amberText, height: 1.35)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (stuck != null)
              FilledButton(onPressed: () => agent.retry(g), child: const Text('Retry'))
            else
              FilledButton(onPressed: () => agent.answerApproval(g, true), child: const Text('Approve')),
            OutlinedButton(onPressed: step == null ? null : () => agent.skip(g, step.id), child: const Text('Skip')),
            TextButton(onPressed: () => Daily.openRun(g), child: const Text('Open')),
          ]),
        ]),
      ),
    );
  }
}

class _RunningCard extends StatelessWidget {
  final TaskGraph g;
  const _RunningCard(this.g);

  @override
  Widget build(BuildContext context) {
    final cur = g.nodes[agent.runOf(g)?.currentNodeId];
    final total = g.nodes.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card2(
        child: InkWell(
          onTap: () => Daily.openRun(g),
          child: Row(children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: C.amber)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(g.title, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
                Text(cur == null ? 'Starting…' : 'Working on "${cur.title}" · ${g.doneCount}/$total',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
              ]),
            ),
            Icon(Icons.chevron_right, color: C.muted),
          ]),
        ),
      ),
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  final TaskGraph g;
  const _UpcomingRow(this.g);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => openJobInPlan(g),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          SizedBox(
            width: 52,
            child: Text(fmtTime(g.schedule!.next), style: TextStyle(fontWeight: FontWeight.w700, color: C.accent)),
          ),
          Expanded(child: Text(g.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: C.text))),
          IconButton(
            tooltip: 'Run now',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.play_arrow_rounded, color: C.accent),
            onPressed: agent.isRunning(g) ? null : () => agent.run(g),
          ),
        ]),
      ),
    );
  }
}

class _AutomationRow extends StatelessWidget {
  final JobTrigger t;
  const _AutomationRow(this.t);

  @override
  Widget build(BuildContext context) {
    final g = store.graphOf(t.graphId)!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Icon(_kindIcon(t.kind), size: 20, color: t.enabled ? C.accent : C.muted),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: () => showTriggerSheet(context, job: g),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
              Text(t.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
            ]),
          ),
        ),
        Switch(
          value: t.enabled,
          onChanged: (v) {
            t.enabled = v;
            triggers.set(t);
          },
        ),
      ]),
    );
  }
}

IconData _kindIcon(String kind) => switch (kind) {
      'notification' => Icons.notifications_outlined,
      'charging' => Icons.battery_charging_full,
      'wifi' => Icons.wifi,
      'arrive' => Icons.login,
      'leave' => Icons.logout,
      _ => Icons.bolt_outlined,
    };

/// The morning brief: today's result, or a quick setup.
class _BriefCard extends StatefulWidget {
  final TaskGraph? brief;
  const _BriefCard({required this.brief});

  @override
  State<_BriefCard> createState() => _BriefCardState();
}

class _BriefCardState extends State<_BriefCard> {
  final city = TextEditingController();
  TimeOfDay time = const TimeOfDay(hour: 7, minute: 30);
  bool busy = false;
  bool open = false;

  @override
  void dispose() {
    city.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() => busy = true);
    final email = gmail.connected || await EmailAccount.load() != null;
    final g = buildMorningBrief(city: city.text.trim(), hour: time.hour, minute: time.minute, email: email);
    store.addGraph(g);
    store.originThought(g, 'Set up my morning brief');
    await Daily.setBrief(g);
    await Native.request('calendar');
    String? note;
    if (Background.supported && !Background.enabled.value) note = await Background.setEnabled(true);
    if (!mounted) return;
    setState(() => busy = false);
    toast(context, note ?? 'Morning brief set for ${time.format(context)}. Tap "Brief Now" to try it.');
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.brief;
    final now = DateTime.now();
    if (g != null) {
      final ranToday = g.lastRunAt != null &&
          g.lastRunAt!.year == now.year && g.lastRunAt!.month == now.month && g.lastRunAt!.day == now.day;
      final s = g.schedule;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(2, 4, 0, 8), child: const SectionLabel('Morning brief')),
          if (ranToday && !agent.isRunning(g))
            ResultCard(g, expanded: open, onToggle: () => setState(() => open = !open))
          else
            Card2(
              color: C.rootFill,
              borderColor: C.accentDeep,
              child: Row(children: [
                Icon(Icons.wb_sunny_outlined, color: C.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    agent.isRunning(g)
                        ? 'Writing your brief…'
                        : (s != null && s.enabled ? 'Next brief ${_when(s.next)}.' : 'Your brief is paused.'),
                    style: TextStyle(color: C.text, fontSize: 13.5),
                  ),
                ),
                FilledButton(
                  onPressed: agent.isRunning(g) ? null : Daily.runBriefNow,
                  child: const Text('Brief Now'),
                ),
              ]),
            ),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card2(
        color: C.rootFill,
        borderColor: C.accentDeep,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.wb_sunny_outlined, color: C.accent),
            const SizedBox(width: 10),
            Text('Start every day with a brief', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: C.text)),
          ]),
          const SizedBox(height: 6),
          Text('Each morning DotBot sends one notification: your calendar, the weather, top headlines and important email.',
              style: TextStyle(fontSize: 13, color: C.muted, height: 1.35)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: city,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(isDense: true, hintText: 'Your city (for the weather)'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final t = await showTimePicker(context: context, initialTime: time);
                if (t != null) setState(() => time = t);
              },
              icon: const Icon(Icons.schedule, size: 16),
              label: Text(time.format(context)),
            ),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy ? null : _create,
              child: Text(busy ? 'Setting up…' : 'Turn On Morning Brief'),
            ),
          ),
        ]),
      ),
    );
  }

  static String _when(DateTime d) {
    final n = DateTime.now();
    final tomorrow = DateTime(n.year, n.month, n.day + 1);
    if (d.year == n.year && d.month == n.month && d.day == n.day) return 'today at ${fmtTime(d)}';
    if (d.year == tomorrow.year && d.month == tomorrow.month && d.day == tomorrow.day) return 'tomorrow at ${fmtTime(d)}';
    return '${fmtDate(d)} at ${fmtTime(d)}';
  }
}

class _TemplateTile extends StatelessWidget {
  final JobTemplate t;
  const _TemplateTile(this.t);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: SizedBox(
        width: 150,
        child: Material(
          color: C.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.border)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => showTemplateSheet(context, t),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(t.icon, color: C.accent, size: 22),
                const Spacer(),
                Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
                Text(t.when, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: C.muted)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _MoreTile extends StatelessWidget {
  final VoidCallback onTap;
  const _MoreTile({required this.onTap});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 110,
        child: Material(
          color: C.surface2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.border)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.grid_view_rounded, color: C.accent),
                const SizedBox(height: 6),
                Text('See all', style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
              ]),
            ),
          ),
        ),
      );
}

// =====================================================================
// "Make DotBot daily" checklist (Today and Settings)
// =====================================================================

class DailySetupCard extends StatefulWidget {
  /// On Today: folds away once the essentials are done, and can be hidden.
  final bool compact;
  const DailySetupCard({super.key, this.compact = false});

  @override
  State<DailySetupCard> createState() => _DailySetupCardState();
}

class _DailySetupCardState extends State<DailySetupCard> with WidgetsBindingObserver {
  bool notif = false, calendar = false, listener = false, sms = false, contacts = false;
  bool hidden = false, open = false, loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final p = await SharedPreferences.getInstance();
    final r = (
      await Native.has('notifications'),
      await Native.has('calendar'),
      await Native.hasNotificationAccess(),
      await Native.has('sms'),
      await Native.has('contacts'),
    );
    if (!mounted) return;
    setState(() {
      notif = r.$1;
      calendar = r.$2;
      listener = r.$3;
      sms = r.$4;
      contacts = r.$5;
      hidden = p.getBool('daily_setup_hidden') ?? false;
      loaded = true;
    });
  }

  Future<void> _do(Future<void> Function() f) async {
    await f();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!Native.supported || !loaded) {
      if (widget.compact) return const SizedBox.shrink();
      return _notifySwitch();
    }
    final bg = Background.enabled.value;
    final brief = Daily.brief != null;
    final essentials = [brief, bg, notif, calendar, listener];
    final done = essentials.where((x) => x).length;
    if (widget.compact && (hidden || done == essentials.length)) return const SizedBox.shrink();

    final items = <Widget>[
      _item(Icons.wb_sunny_outlined, 'Morning brief', 'One notification each morning with your day.', brief,
          brief ? null : ('Set Up', () async => showTemplateSheet(context, jobTemplates.first))),
      _item(Icons.schedule_outlined, 'Background runs', 'Jobs run on time even when DotBot is closed.', bg,
          bg ? null : ('Turn On', () => _do(() async {
                final n = await Background.setEnabled(true);
                if (n != null && mounted) toast(context, n);
              }))),
      _item(Icons.notifications_outlined, 'Notifications', 'Results, and Approve / Skip right from the notification.', notif,
          notif ? null : ('Allow', () => _do(() => Native.request('notifications')))),
      _item(Icons.event_outlined, 'Calendar', 'So briefs and plans know your day.', calendar,
          calendar ? null : ('Allow', () => _do(() => Native.request('calendar')))),
      _item(Icons.mark_chat_unread_outlined, 'Notification access', 'For the evening digest and "when a notification arrives".',
          listener, listener ? null : ('Allow', () => _do(Native.openNotificationAccess))),
    ];
    final extras = <Widget>[
      _item(Icons.sms_outlined, 'SMS (optional)', 'For spending summaries from bank alerts.', sms,
          sms ? null : ('Allow', () => _do(() => Native.request('sms')))),
      _item(Icons.contacts_outlined, 'Contacts (optional)', 'So "text Mum" finds the number.', contacts,
          contacts ? null : ('Allow', () => _do(() => Native.request('contacts')))),
      _item(Icons.widgets_outlined, 'Home-screen widget', 'Your latest result, and Ask in one tap.', false, ('Add', () async {
        if (!await Native.pinWidget() && mounted) toast(context, 'Long-press your home screen › Widgets › DotBot.');
      })),
      _item(Icons.toggle_on_outlined, 'Quick Settings tile', '"Ask DotBot" from the notification shade.', false, ('Add', () async {
        if (!await Native.addTile() && mounted) toast(context, 'Pull down Quick Settings › edit (pencil) › drag "Ask DotBot" in.');
      })),
      _item(Icons.touch_app_outlined, 'Assistant gesture', 'Make DotBot your digital assistant app (long-press home).', false,
          ('Open', Native.openAssistantSettings)),
      _notifySwitch(),
    ];

    final showAll = !widget.compact || open;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.compact ? 12 : 0),
      child: Card2(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.compact)
            InkWell(
              onTap: () => setState(() => open = !open),
              child: Row(children: [
                Icon(Icons.rocket_launch_outlined, color: C.accent, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Make DotBot daily', style: TextStyle(fontWeight: FontWeight.w700, color: C.text)),
                    Text('$done of ${essentials.length} done', style: TextStyle(fontSize: 12, color: C.muted)),
                  ]),
                ),
                Icon(open ? Icons.expand_less : Icons.expand_more, color: C.muted),
              ]),
            ),
          if (widget.compact) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: done / essentials.length,
                minHeight: 4,
                color: C.accent,
                backgroundColor: C.surface2,
              ),
            ),
          ],
          if (showAll) ...[
            const SizedBox(height: 4),
            ...items,
            if (!widget.compact) ...extras,
            if (widget.compact) ...[
              ...extras.take(extras.length - 1),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    (await SharedPreferences.getInstance()).setBool('daily_setup_hidden', true);
                    setState(() => hidden = true);
                  },
                  child: Text('Hide (it\'s also in Settings)', style: TextStyle(color: C.muted, fontSize: 12)),
                ),
              ),
            ],
          ],
        ]),
      ),
    );
  }

  Widget _notifySwitch() => ValueListenableBuilder<int>(
        valueListenable: Daily.settings,
        builder: (context, _, __) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Notify Me When Jobs Finish'),
          subtitle: Text('Only when DotBot is closed, and never for "nothing new".',
              style: TextStyle(fontSize: 12, color: C.muted)),
          value: Daily.notifyResults,
          onChanged: (v) => Daily.setNotifyResults(v),
        ),
      );

  Widget _item(IconData icon, String title, String sub, bool ok, (String, Future<void> Function())? action) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(ok ? Icons.check_circle : icon, size: 20, color: ok ? C.ok : C.muted),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: ok ? C.muted : C.text)),
            Text(sub, style: TextStyle(fontSize: 12, color: C.muted, height: 1.3)),
          ]),
        ),
        if (action != null) TextButton(onPressed: () => action.$2(), child: Text(action.$1)),
      ]),
    );
  }
}

// =====================================================================
// Ready-made jobs
// =====================================================================

Future<void> showJobGallery(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
        Text('Ready-made jobs', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: C.text)),
        const SizedBox(height: 4),
        Text('One tap to add. You can change every step later in Plan.', style: TextStyle(fontSize: 13, color: C.muted)),
        const SizedBox(height: 12),
        for (final t in jobTemplates)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: C.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: C.border)),
              child: ListTile(
                leading: Icon(t.icon, color: C.accent),
                title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${t.blurb}\n${t.when}', style: TextStyle(fontSize: 12.5, color: C.muted, height: 1.35)),
                isThreeLine: true,
                trailing: Icon(Icons.add_circle_outline, color: C.accent),
                onTap: () {
                  Navigator.pop(sheet);
                  showTemplateSheet(context, t);
                },
              ),
            ),
          ),
      ]),
    ),
  );
}

/// Asks for a template's fields, adds the job and asks for what it needs.
Future<void> showTemplateSheet(BuildContext context, JobTemplate t) async {
  final ctrls = {for (final f in t.fields) f.key: TextEditingController(text: f.initial)};
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheet).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(t.icon, color: C.accent),
          const SizedBox(width: 10),
          Expanded(child: Text(t.title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text))),
          Pill(t.when),
        ]),
        const SizedBox(height: 6),
        Text(t.blurb, style: TextStyle(fontSize: 13, color: C.muted, height: 1.35)),
        const SizedBox(height: 12),
        for (final f in t.fields) ...[
          TextField(
            controller: ctrls[f.key],
            decoration: InputDecoration(labelText: f.label, hintText: f.hint, isDense: true),
          ),
          const SizedBox(height: 10),
        ],
        if (t.needs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('Needs: ${t.needs.map(_needLabel).join(', ')}. DotBot asks after adding.',
                style: TextStyle(fontSize: 12, color: C.muted)),
          ),
        FilledButton(onPressed: () => Navigator.pop(sheet, true), child: const Text('Add Job')),
      ]),
    ),
  );
  final values = {for (final e in ctrls.entries) e.key: e.value.text.trim()};
  if (ok != true || !context.mounted) return;

  if (t.id == 'morning_brief') {
    values['email'] = '${gmail.connected || await EmailAccount.load() != null}';
  }
  JobTrigger? trig;
  if (t.id == 'arrive_home') {
    final at = await resolvePlace(values['place'] ?? 'here');
    if (at == null) {
      if (context.mounted) toast(context, 'Could not find that place. Try "here" while you\'re at home, or a full address.');
      return;
    }
    trig = JobTrigger(graphId: '', kind: 'arrive', place: 'home', lat: at.$1, lon: at.$2);
  }
  final g = await addTemplate(t, values, trigger: trig);
  if (t.id == 'morning_brief') await Daily.setBrief(g);
  final notes = await askFor(t.needs, scheduled: g.schedule != null);
  if (context.mounted) toast(context, notes ?? 'Added "${g.title}".');
}

String _needLabel(String n) => switch (n) {
      'calendar' => 'calendar',
      'sms' => 'SMS',
      'notificationAccess' => 'notification access',
      'backgroundLocation' => 'location all the time',
      'email' => 'email (Settings › Email)',
      'notifications' => 'notifications',
      _ => n,
    };

/// Asks for each permission a job needs; returns a note about anything still missing.
Future<String?> askFor(List<String> needs, {bool scheduled = true}) async {
  if (!Native.supported) return null;
  final missing = <String>[];
  for (final n in needs) {
    switch (n) {
      case 'calendar' || 'sms' || 'contacts' || 'notifications':
        if (!await Native.request(n)) missing.add(_needLabel(n));
      case 'notificationAccess':
        if (!await Native.hasNotificationAccess()) {
          await Native.openNotificationAccess();
          missing.add('notification access (turn DotBot on in the page that opened)');
        }
      case 'backgroundLocation':
        if (!await Native.request('location') || !await Native.request('backgroundLocation')) {
          missing.add('location "Allow all the time"');
        }
      case 'email':
        if (!gmail.connected && await EmailAccount.load() == null) missing.add('an email account (Settings › Email)');
    }
  }
  if (Background.supported && !Background.enabled.value) {
    final n = await Background.setEnabled(true);
    if (n != null) missing.add(n);
  }
  await triggers.sync();
  return missing.isEmpty ? null : 'Added. Still needed: ${missing.join('; ')}';
}

/// "here" → where the phone is now; anything else → looked up on OpenStreetMap.
Future<(double, double)?> resolvePlace(String text) async {
  final q = text.trim();
  try {
    if (q.isEmpty || q.toLowerCase() == 'here') {
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied || p == LocationPermission.deniedForever) return null;
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      return (pos.latitude, pos.longitude);
    }
    final res = await http.get(Uri.https('nominatim.openstreetmap.org', '/search', {'format': 'json', 'q': q, 'limit': '1'}),
        headers: {'User-Agent': 'DotBot/0.2 (personal assistant app)'}).timeout(const Duration(seconds: 20));
    final list = jsonDecode(res.body) as List;
    if (list.isEmpty) return null;
    return (double.parse('${list.first['lat']}'), double.parse('${list.first['lon']}'));
  } catch (_) {
    return null;
  }
}

// =====================================================================
// Automations (triggers)
// =====================================================================

Future<void> showTriggerSheet(BuildContext context, {TaskGraph? job}) async {
  if (store.graphs.isEmpty) {
    toast(context, 'Make a job first (or add a ready-made one).');
    return;
  }
  final existing = job == null ? null : triggers.of(job.id);
  var g = job ?? store.graphs.first;
  var kind = existing?.kind ?? 'notification';
  final app = TextEditingController(text: existing?.app ?? '');
  final word = TextEditingController(text: existing?.keyword ?? '');
  final place = TextEditingController(text: existing?.place ?? 'here');
  var window = existing?.fromHour != null;
  var from = existing?.fromHour ?? 20, to = existing?.toHour ?? 2;

  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, set) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheet).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Run a job when…', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: g.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Job', isDense: true),
              items: [
                for (final x in store.graphs)
                  DropdownMenuItem(value: x.id, child: Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: job != null ? null : (v) => set(() => g = store.graphOf(v) ?? g),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in JobTrigger.kinds.entries)
                ChoiceChip(
                  avatar: Icon(_kindIcon(e.key), size: 16),
                  label: Text(e.value),
                  selected: kind == e.key,
                  onSelected: (_) => set(() => kind = e.key),
                ),
            ]),
            const SizedBox(height: 12),
            if (kind == 'notification') ...[
              TextField(
                controller: app,
                decoration: const InputDecoration(labelText: 'From app (empty = any)', hintText: 'e.g. WhatsApp, Gmail, PayPal', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: word,
                decoration: const InputDecoration(labelText: 'Containing (empty = anything)', hintText: 'e.g. invoice, delivered', isDense: true),
              ),
              const SizedBox(height: 6),
              Text('The job gets the notification\'s text as its input.', style: TextStyle(fontSize: 12, color: C.muted)),
            ],
            if (kind == 'arrive' || kind == 'leave') ...[
              TextField(
                controller: place,
                decoration: const InputDecoration(labelText: 'Place', hintText: '"here" or an address', isDense: true),
              ),
              const SizedBox(height: 6),
              Text('Needs location "Allow all the time". Works within about 200 m.', style: TextStyle(fontSize: 12, color: C.muted)),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Only At Certain Hours'),
              value: window,
              onChanged: (v) => set(() => window = v),
            ),
            if (window)
              Row(children: [
                Text('From', style: TextStyle(color: C.muted)),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: from,
                  items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
                  onChanged: (v) => set(() => from = v ?? from),
                ),
                const SizedBox(width: 16),
                Text('to', style: TextStyle(color: C.muted)),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: to,
                  items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
                  onChanged: (v) => set(() => to = v ?? to),
                ),
              ]),
            const SizedBox(height: 12),
            Row(children: [
              if (existing != null)
                TextButton(
                  onPressed: () => Navigator.pop(sheet, 'delete'),
                  child: Text('Remove', style: TextStyle(color: C.bad)),
                ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(sheet, 'save'), child: const Text('Save')),
            ]),
          ]),
        ),
      ),
    ),
  );
  final appText = app.text.trim(), wordText = word.text.trim(), placeText = place.text.trim();
  if (result == 'delete') {
    await triggers.remove(g.id);
    return;
  }
  if (result != 'save' || !context.mounted) return;

  final t = JobTrigger(
    graphId: g.id,
    kind: kind,
    app: kind == 'notification' ? appText : '',
    keyword: kind == 'notification' ? wordText : '',
    fromHour: window ? from : null,
    toHour: window ? to : null,
  );
  if (t.needsLocation) {
    final at = await resolvePlace(placeText);
    if (at == null) {
      if (context.mounted) toast(context, 'Could not find that place. Try "here" while you\'re there, or a full address.');
      return;
    }
    t
      ..lat = at.$1
      ..lon = at.$2
      ..place = placeText.isEmpty || placeText.toLowerCase() == 'here' ? 'this place' : placeText;
  }
  await triggers.set(t);
  final note = await askFor([if (t.needsListener) 'notificationAccess', if (t.needsLocation) 'backgroundLocation']);
  if (context.mounted) toast(context, note ?? 'Saved: "${g.title}" runs ${t.label.toLowerCase()}.');
}
