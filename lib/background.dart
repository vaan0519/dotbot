import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'daily/daily.dart';
import 'models.dart';

/// Background runs (Android only; iOS: coming soon).
///
/// * Every scheduled job gets an exact alarm, so Android wakes DotBot at the
///   job's time even when the app is closed (alarms survive a reboot).
/// * A check every 15 minutes catches anything missed (phone off, Doze…).
/// * While a job runs, a notification keeps DotBot alive and has buttons:
///   Pause/Resume and Stop, or Approve/Skip, or Retry/Skip when a step is stuck.
class Background {
  static bool get supported => !kIsWeb && Platform.isAndroid;
  static final enabled = ValueNotifier<bool>(false);

  static const _port = 'dotbot_main';
  static const _sweepId = 1;
  static ReceivePort? _rx;
  static String _alarmSig = '';
  static String _notifSig = '';
  static Timer? _debounce;

  /// Call once in main() (main isolate).
  static Future<void> init() async {
    if (!supported) return;
    try {
      final p = await SharedPreferences.getInstance();
      enabled.value = p.getBool('bg_enabled') ?? false;
      await AndroidAlarmManager.initialize();
      FlutterForegroundTask.initCommunicationPort();
      _initService();
      FlutterForegroundTask.addTaskDataCallback(_onButton);

      // Alarms that fire while the app is open just ask this isolate to check.
      _rx = ReceivePort();
      IsolateNameServer.removePortNameMapping(_port);
      IsolateNameServer.registerPortWithName(_rx!.sendPort, _port);
      _rx!.listen((_) => scheduler.tick());

      store.addListener(_onChange);
      agent.addListener(_onAgent);
      if (enabled.value) _scheduleAlarms(force: true);
    } catch (e) {
      debugPrint('DotBot background: $e');
    }
  }

  static void _initService() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'dotbot_runs',
        channelName: 'Running jobs',
        channelDescription: 'Shows while DotBot runs a job, with controls',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  /// Turns background runs on: asks for notifications, exact alarms and to skip
  /// battery optimisation. Returns a note for anything still missing.
  static Future<String?> setEnabled(bool on) async {
    if (!supported) return null;
    final p = await SharedPreferences.getInstance();
    enabled.value = on;
    await p.setBool('bg_enabled', on);
    if (!on) {
      await _cancelAll();
      return null;
    }
    final missing = <String>[];
    if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        missing.add('notifications');
      }
    }
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) missing.add('battery: unrestricted');
    }
    if (!await FlutterForegroundTask.canScheduleExactAlarms) {
      await FlutterForegroundTask.openAlarmsAndRemindersSettings();
      missing.add('"Alarms & reminders" (turn it on in the page that opened)');
    }
    await _scheduleAlarms(force: true);
    return missing.isEmpty ? null : 'Still needed: ${missing.join(', ')}.';
  }

  /// Another background isolate runs jobs (a trigger fired while the app was
  /// closed): show the running notification and its buttons there too.
  static void attachRunNotification() {
    if (!supported) return;
    enabled.value = true;
    _initService();
    agent.addListener(_onAgent);
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onButton);
  }

  static Future<String> status() async {
    if (!supported) return '';
    final ok = <String>[
      if (await FlutterForegroundTask.checkNotificationPermission() == NotificationPermission.granted) 'notifications ✓',
      if (await FlutterForegroundTask.isIgnoringBatteryOptimizations) 'battery ✓',
      if (await FlutterForegroundTask.canScheduleExactAlarms) 'exact alarms ✓',
    ];
    return ok.join(' · ');
  }

  // ---------------- alarms ----------------

  static int _idFor(TaskGraph g) => 1000 + (g.id.hashCode & 0x3fffffff);

  static void _onChange() {
    if (!enabled.value) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _scheduleAlarms);
  }

  static Future<void> _scheduleAlarms({bool force = false}) async {
    if (!enabled.value || !supported) return;
    final jobs = store.graphs.where((g) => g.schedule?.enabled == true).toList();
    final sig = jobs.map((g) => '${g.id}@${g.schedule!.next.millisecondsSinceEpoch}').join(',');
    if (!force && sig == _alarmSig) return; // nothing changed: keep the alarms
    final old = _alarmSig.split(',').where((x) => x.isNotEmpty).map((x) => x.split('@').first).toSet();
    _alarmSig = sig;
    for (final id in old) {
      await AndroidAlarmManager.cancel(1000 + (id.hashCode & 0x3fffffff));
    }
    final now = DateTime.now();
    for (final g in jobs) {
      final at = g.schedule!.next.isBefore(now) ? now.add(const Duration(seconds: 30)) : g.schedule!.next;
      await AndroidAlarmManager.oneShotAt(at, _idFor(g), alarmFired,
          exact: true, wakeup: true, allowWhileIdle: true, rescheduleOnReboot: true);
    }
    await AndroidAlarmManager.periodic(const Duration(minutes: 15), _sweepId, alarmFired,
        allowWhileIdle: true, rescheduleOnReboot: true);
  }

  static Future<void> _cancelAll() async {
    for (final g in store.graphs) {
      await AndroidAlarmManager.cancel(_idFor(g));
    }
    await AndroidAlarmManager.cancel(_sweepId);
    _alarmSig = '';
  }

  // ---------------- the running notification ----------------

  static void _onAgent() {
    if (!supported || !enabled.value) return;
    final running = agent.runningGraphs.toList();
    if (running.isEmpty) {
      if (_notifSig.isNotEmpty) {
        _notifSig = '';
        FlutterForegroundTask.stopService();
      }
      return;
    }
    final g = running.first;
    final r = agent.runOf(g)!;
    final stuck = agent.stuckNode(g);
    final ask = g.nodes[r.approvalNodeId];
    final cur = g.nodes[r.currentNodeId];
    final more = running.length > 1 ? ' (+${running.length - 1} more)' : '';
    final String text;
    final List<NotificationButton> buttons;
    if (stuck != null) {
      text = 'Stuck on "${stuck.title}"';
      buttons = const [NotificationButton(id: 'retry', text: 'Retry'), NotificationButton(id: 'skip', text: 'Skip'), NotificationButton(id: 'stop', text: 'Stop')];
    } else if (ask != null) {
      text = 'Needs your OK: "${ask.title}"';
      buttons = const [NotificationButton(id: 'approve', text: 'Approve'), NotificationButton(id: 'skip', text: 'Skip'), NotificationButton(id: 'stop', text: 'Stop')];
    } else {
      text = r.paused ? 'Paused' : (cur == null ? 'Starting…' : 'Working on "${cur.title}"');
      buttons = [
        r.paused ? const NotificationButton(id: 'resume', text: 'Resume') : const NotificationButton(id: 'pause', text: 'Pause'),
        const NotificationButton(id: 'stop', text: 'Stop'),
      ];
    }
    final title = '${g.title}$more';
    final sig = '$title|$text|${buttons.map((b) => b.id).join()}';
    if (sig == _notifSig) return;
    final first = _notifSig.isEmpty;
    _notifSig = sig;
    if (first) {
      FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: title,
        notificationText: text,
        notificationButtons: buttons,
        callback: startServiceCallback,
      );
    } else {
      FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text, notificationButtons: buttons);
    }
  }

  static void _onButton(Object data) {
    final running = agent.runningGraphs.toList();
    if (running.isEmpty) return;
    final g = running.first;
    final r = agent.runOf(g);
    switch (data) {
      case 'pause':
        agent.pause(g);
      case 'resume':
        agent.resume(g);
      case 'stop':
        agent.stop(g);
      case 'approve':
        agent.answerApproval(g, true);
      case 'retry':
        agent.retry(g);
      case 'skip':
        final id = agent.stuckNode(g)?.id ?? r?.approvalNodeId ?? r?.currentNodeId;
        if (id != null) agent.skip(g, id);
    }
  }
}

// ---------------- entry points (must be top-level) ----------------

/// The foreground service's handler: forwards notification buttons to the app.
@pragma('vm:entry-point')
void startServiceCallback() => FlutterForegroundTask.setTaskHandler(_RunHandler());

class _RunHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) => FlutterForegroundTask.sendDataToMain(id);

  @override
  void onNotificationPressed() => FlutterForegroundTask.launchApp();
}

/// Fired by Android at a job's time (or the 15-minute check), even with the app closed.
@pragma('vm:entry-point')
Future<void> alarmFired() async {
  // App open? Let it run the job (one copy of the data, live UI).
  final main = IsolateNameServer.lookupPortByName(Background._port);
  if (main != null) {
    main.send('tick');
    return;
  }
  // App closed: load the data here and run what's due, then save and finish.
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  try {
    await store.load();
    await ai.load();
    final now = DateTime.now();
    final due = store.graphs.where((g) {
      final s = g.schedule;
      return s != null && s.enabled && !s.next.isAfter(now);
    }).toList();
    if (due.isEmpty) return;
    Background.enabled.value = true;
    Background._initService();
    agent.addListener(Background._onAgent);
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(Background._onButton);
    // Result / "needs you" notifications, and triggers that fire meanwhile.
    await Daily.attachBackground();
    scheduler.tick(); // starts the due jobs and moves their schedules on
    // Keep this isolate alive until they finish (approvals wait for the notification buttons).
    final started = DateTime.now();
    while (agent.runs.isNotEmpty && DateTime.now().difference(started) < const Duration(hours: 2)) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    for (final g in agent.runningGraphs.toList()) {
      agent.stop(g);
    }
    await store.saveNow();
    await Daily.detachBackground();
    await FlutterForegroundTask.stopService();
    // Set the next alarms from the moved-on schedules.
    await Background._scheduleAlarms(force: true);
  } catch (e) {
    debugPrint('DotBot background run failed: $e');
  }
}
