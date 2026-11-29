import 'dart:async';

import 'package:flutter/material.dart';

import 'agent/executor.dart';
import 'agent/planner.dart';
import 'ai/ai_service.dart';
import 'models.dart';
import 'store.dart';

/// App-wide services. DotBot is small enough that plain singletons are clearer than a DI package.
final store = AppStore();
final ai = AiService();
final agent = Agent(ai, store);
final planner = Planner(ai, store);

/// Which bottom tab is showing (0 Think, 1 Plan, 2 Do, 3 Skills).
final tabIndex = ValueNotifier<int>(0);

/// Plan tab view (0 Graph, 1 List, 2 Schedule).
final planView = ValueNotifier<int>(0);

/// Runs scheduled jobs while the app is open (checked every 30 s and on resume).
class Scheduler with WidgetsBindingObserver {
  Timer? _timer;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => tick());
    tick();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) tick();
  }

  void tick() {
    if (!store.loaded) return;
    final now = DateTime.now();
    for (final g in List<TaskGraph>.from(store.graphs)) {
      final s = g.schedule;
      if (s == null || !s.enabled || s.next.isAfter(now) || agent.isRunning(g)) continue;
      s.lastRun = now;
      s.advance(now);
      store.changed();
      agent.run(g);
    }
  }
}

final scheduler = Scheduler();

class C {
  static const bg = Color(0xFF0E1014);
  static const bar = Color(0xFF12151B);
  static const surface = Color(0xFF171A21);
  static const surface2 = Color(0xFF1F232C);
  static const border = Color(0xFF2A2F3A);
  static const text = Color(0xFFECEEF2);
  static const muted = Color(0xFF9AA3B2);
  static const accent = Color(0xFF8FA8FF);
  static const accentDeep = Color(0xFF2B3A70);
  static const rootFill = Color(0xFF1C2446);
  static const node = Color(0xFF6C5BB0);
  static const nodeLight = Color(0xFFC9B6FF);
  static const amber = Color(0xFFF5A524);
  static const amberText = Color(0xFFF8C76B);
  static const amberFill = Color(0xFF231B0C);
  static const ok = Color(0xFF9BE38A);
  static const okFill = Color(0xFF14201A);
  static const bad = Color(0xFFFF9A9A);

  static Color status(TaskStatus s) => switch (s) {
        TaskStatus.done => ok,
        TaskStatus.running => amber,
        TaskStatus.needsApproval => amber,
        TaskStatus.failed => bad,
        TaskStatus.skipped => muted,
        TaskStatus.waiting => muted,
        TaskStatus.idle => border,
      };

  static String statusLabel(TaskStatus s) => switch (s) {
        TaskStatus.done => 'Done',
        TaskStatus.running => 'Running',
        TaskStatus.needsApproval => 'Needs your OK',
        TaskStatus.failed => 'Failed',
        TaskStatus.skipped => 'Skipped',
        TaskStatus.waiting => 'Waiting',
        TaskStatus.idle => 'Not run',
      };
}

ThemeData buildTheme() {
  final base = ThemeData(useMaterial3: true, brightness: Brightness.dark);
  return base.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: C.accent,
      onPrimary: C.bg,
      secondary: C.nodeLight,
      surface: C.surface,
      onSurface: C.text,
      outline: C.border,
      error: C.bad,
    ),
    appBarTheme: const AppBarTheme(backgroundColor: C.bg, elevation: 0, scrolledUnderElevation: 0),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: C.bar,
      indicatorColor: C.accentDeep,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.border)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.border)),
      focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.accent)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: C.surface2,
      side: const BorderSide(color: C.border),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(fontSize: 12, color: Color(0xFFD5D9E1)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 46),
        foregroundColor: C.text,
        side: const BorderSide(color: C.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    dividerColor: C.border,
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: C.surface),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}

/// Rebuilds when any of the app's services change.
class AppBuilder extends StatelessWidget {
  final WidgetBuilder builder;
  const AppBuilder({super.key, required this.builder});

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: Listenable.merge([store, ai, agent]), builder: (c, _) => builder(c));
}
