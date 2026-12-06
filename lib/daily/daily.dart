import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../agent/assistant.dart';
import '../agent/executor.dart';
import '../app.dart';
import '../background.dart';
import '../models.dart';
import '../native.dart';
import 'templates.dart';
import 'triggers.dart';

/// Text to put in the chat bar (from the share sheet, the widget, the tile…).
final chatPrefill = ValueNotifier<String?>(null);

/// What makes DotBot useful every day without opening it: results and "needs you"
/// notifications, triggers, the widget, and opening the app from shortcuts.
class Daily {
  static final settings = ValueNotifier<int>(0); // bumps when a setting changes
  static bool notifyResults = true;
  static String? briefId;

  static final Map<String, String> _seen = {}; // job id → 'run' | 'ask:<node>' | 'stuck:<node>'
  static final Set<String> _triggered = {};
  static bool _background = false;

  static int _resultId(String graphId) => 20000 + (graphId.hashCode & 0x7fff);
  static int _alertId(String graphId) => 60000 + (graphId.hashCode & 0x7fff);

  /// The app (UI isolate): call once after the store is loaded.
  static Future<void> init() async {
    await _loadSettings();
    await triggers.load();
    _wire();
    await Native.listen(runner: true);
    agent.addListener(_onAgent);
    store.addListener(_onStore);
    unawaited(triggers.sync());
    unawaited(_refreshWidget());
    final l = await Native.takeLaunch();
    if (l != null) _launch(l);
    await _drainQueue();
  }

  /// A background isolate (a scheduled alarm) that runs jobs: notifications and buttons work there too.
  static Future<void> attachBackground() async {
    _background = true;
    await _loadSettings();
    await triggers.load();
    _wire();
    await Native.listen(runner: true);
    agent.addListener(_onAgent);
  }

  static Future<void> detachBackground() async {
    agent.removeListener(_onAgent);
    await Native.call('registerRunner', {'on': false});
  }

  static void _wire() {
    Native.onLaunch = _launch;
    Native.onTriggered = () => unawaited(_drainQueue());
    Native.onNotifAction = _notifAction;
  }

  static Future<void> _loadSettings() async {
    try {
      final p = await SharedPreferences.getInstance();
      notifyResults = p.getBool('daily_notify') ?? true;
      briefId = p.getString('brief_graph');
    } catch (_) {}
  }

  static Future<void> setNotifyResults(bool v) async {
    notifyResults = v;
    settings.value++;
    (await SharedPreferences.getInstance()).setBool('daily_notify', v);
  }

  static TaskGraph? get brief => store.graphOf(briefId) ?? store.graphs.where((g) => g.title == 'Morning brief').firstOrNull;

  static Future<void> setBrief(TaskGraph g) async {
    briefId = g.id;
    settings.value++;
    (await SharedPreferences.getInstance()).setString('brief_graph', g.id);
  }

  // ---------------- opening the app from outside ----------------

  static void openRun(TaskGraph g) {
    store.selectGraph(g);
    AppFocus.graphId.value = g.id;
    AppFocus.executeView.value = 0;
    tabIndex.value = 2;
  }

  static void runBriefNow() {
    final b = brief;
    if (b == null) {
      tabIndex.value = 3;
      return;
    }
    if (!agent.isRunning(b)) agent.run(b);
    openRun(b);
  }

  static void _launch(Map<String, dynamic> l) {
    switch (l['action']) {
      case 'share':
        tabIndex.value = 0;
        chatPrefill.value = '${l['text'] ?? ''}\n\n';
      case 'ask':
        tabIndex.value = 0;
        chatPrefill.value = '';
      case 'today':
        tabIndex.value = 3;
      case 'brief':
        runBriefNow();
      case 'open':
        final g = store.graphOf(l['graphId'] as String?);
        if (g != null) {
          openRun(g);
        } else {
          tabIndex.value = 3;
        }
    }
  }

  // ---------------- triggers and notification buttons ----------------

  /// Starts the jobs Android queued (a trigger fired, or "Run again" on a notification).
  static Future<int> _drainQueue() async {
    var started = 0;
    for (final q in await Native.takeQueue()) {
      final g = store.graphOf(q['graphId'] as String?);
      if (g == null || agent.isRunning(g)) continue;
      final event = '${q['event'] ?? ''}';
      final t = triggers.of(g.id);
      if (t != null && !event.startsWith('Run again') && !t.allowedAt(DateTime.now())) continue;
      if (event.isNotEmpty) Agent.events[g.id] = event;
      _triggered.add(g.id);
      unawaited(agent.run(g));
      started++;
    }
    return started;
  }

  static void _notifAction(String action, String? graphId) {
    final g = store.graphOf(graphId) ?? agent.runningGraphs.firstOrNull;
    if (g == null || !agent.isRunning(g)) return;
    final r = agent.runOf(g);
    switch (action) {
      case 'approve':
        agent.answerApproval(g, true);
      case 'retry':
        agent.retry(g);
      case 'stop':
        agent.stop(g);
      case 'skip':
        final id = agent.stuckNode(g)?.id ?? r?.approvalNodeId ?? r?.currentNodeId;
        if (id != null) agent.skip(g, id);
    }
  }

  // ---------------- notifications for runs ----------------

  static bool get _visible =>
      !_background && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static void _onAgent() {
    final now = <String, String>{};
    for (final g in agent.runningGraphs) {
      final r = agent.runOf(g)!;
      final stuck = agent.stuckNode(g);
      final sig = stuck != null ? 'stuck:${stuck.id}' : (r.approvalNodeId != null ? 'ask:${r.approvalNodeId}' : 'run');
      now[g.id] = sig;
      final before = _seen[g.id];
      if (sig == before) continue;
      if (sig == 'run') {
        if (before != null && before != 'run') Native.cancel(_alertId(g.id));
      } else if (!_visible) {
        final n = stuck ?? g.nodes[r.approvalNodeId];
        final isStuck = stuck != null;
        Native.notify(
          id: _alertId(g.id),
          title: isStuck ? '${g.title}: a step is stuck' : '${g.title} needs your OK',
          text: isStuck
              ? '"${n?.title ?? 'A step'}" failed. ${_lastError(n)}'
              : 'Next step: "${n?.title ?? ''}". Approve to let DotBot do it.',
          alert: true,
          graphId: g.id,
          actions: isStuck
              ? const [('retry', 'Retry'), ('skip', 'Skip'), ('stop', 'Stop')]
              : const [('approve', 'Approve'), ('skip', 'Skip'), ('stop', 'Stop')],
        );
      }
    }
    for (final id in _seen.keys.where((id) => !now.containsKey(id)).toList()) {
      final g = store.graphOf(id);
      if (g != null) _finished(g);
    }
    _seen
      ..clear()
      ..addAll(now);
  }

  static String _lastError(TaskNode? n) {
    final e = n?.logs.lastWhere((l) => l.error, orElse: () => LogLine('')).text ?? '';
    return e.isEmpty ? '' : (e.length > 160 ? '${e.substring(0, 160)}…' : e);
  }

  static bool isNoNews(String out) => out.trim().toUpperCase().startsWith(noNews);

  static void _finished(TaskGraph g) {
    Native.cancel(_alertId(g.id));
    Agent.events.remove(g.id);
    _triggered.remove(g.id);
    unawaited(_refreshWidget());
    if (_visible || !notifyResults) return;
    final out = g.root.output.trim();
    switch (g.lastRunResult) {
      case 'done':
        if (out.isEmpty || isNoNews(out)) return;
        Native.notify(
          id: _resultId(g.id),
          title: g.title,
          text: out.length > 1500 ? '${out.substring(0, 1500)}…' : out,
          graphId: g.id,
          actions: const [('run', 'Run again')],
        );
      case 'failed':
        final bad = g.nodes.values.where((n) => n.status == TaskStatus.failed).firstOrNull;
        Native.notify(
          id: _resultId(g.id),
          title: '${g.title} didn\'t finish',
          text: bad == null ? 'Open it to see what went wrong.' : '"${bad.title}" failed. ${_lastError(bad)}',
          alert: true,
          graphId: g.id,
          actions: const [('run', 'Run again')],
        );
    }
  }

  static void _onStore() {
    // Jobs deleted: drop their triggers.
    final gone = triggers.all.where((t) => store.graphOf(t.graphId) == null).map((t) => t.graphId).toList();
    for (final id in gone) {
      unawaited(triggers.remove(id));
    }
  }

  /// The newest finished result goes on the home-screen widget.
  static Future<void> _refreshWidget() async {
    final done = store.graphs.where((g) => g.lastRunAt != null && g.lastRunResult == 'done' && g.root.output.trim().isNotEmpty)
        .where((g) => !isNoNews(g.root.output))
        .toList()
      ..sort((a, b) => b.lastRunAt!.compareTo(a.lastRunAt!));
    final g = done.firstOrNull;
    if (g == null) return;
    final t = g.lastRunAt!;
    final when = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final out = g.root.output.trim();
    await Native.updateWidget('${g.title} · $when', out.length > 400 ? '${out.substring(0, 400)}…' : out);
  }
}

/// Runs jobs that a trigger or a notification button started while the app was closed.
/// Android starts this in its own Dart isolate (see packages/dotbot_native).
Future<void> runBackgroundJobs() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await store.load();
    await ai.load();
    Background.attachRunNotification();
    await Daily.attachBackground();
    final started = await Daily._drainQueue();
    if (started > 0) {
      final t0 = DateTime.now();
      // More triggers can arrive while these run; they come in through Native.onTriggered.
      while (agent.runs.isNotEmpty && DateTime.now().difference(t0) < const Duration(hours: 2)) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      for (final g in agent.runningGraphs.toList()) {
        agent.stop(g);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await store.saveNow();
    }
    await Daily.detachBackground();
  } catch (e) {
    debugPrint('DotBot background jobs failed: $e');
  }
  await Native.finishBackground();
}
