import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent/assistant.dart';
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
final assistant = Assistant();

/// Which bottom tab is showing (0 Think, 1 Plan, 2 Run, 3 Today). The app reopens on the last one (Plan at first).
final tabIndex = ValueNotifier<int>(1);

/// Shows a thought in Think.
void openThought(Thought t) {
  store.selectThought(t);
  tabIndex.value = 0;
}

/// Shows a job in Plan (its day and panel).
void openJobInPlan(TaskGraph g) {
  final n = g.schedule?.enabled == true ? g.schedule!.next : null;
  if (n != null) AppFocus.day.value = DateTime(n.year, n.month, n.day);
  store.selectGraph(g);
  AppFocus.graphId.value = g.id;
  tabIndex.value = 1;
}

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

/// Light (default) or dark look, remembered on the phone.
final darkMode = ValueNotifier<bool>(false);

Future<void> loadTheme() async {
  try {
    final p = await SharedPreferences.getInstance();
    C.dark = p.getBool('dark_mode') ?? false;
    darkMode.value = C.dark;
    tabIndex.value = (p.getInt('tab') ?? 1).clamp(0, 3);
    tabIndex.addListener(() => p.setInt('tab', tabIndex.value));
  } catch (_) {}
}

void setDark(bool v) {
  C.dark = v;
  darkMode.value = v;
  SharedPreferences.getInstance().then((p) => p.setBool('dark_mode', v));
}

class C {
  /// Dark mode on/off. Changed through [setDark]; the whole UI rebuilds.
  static bool dark = false;

  static Color get bg => dark ? const Color(0xFF0E1014) : const Color(0xFFF6F7FB);
  static Color get bar => dark ? const Color(0xFF12151B) : const Color(0xFFFFFFFF);
  static Color get surface => dark ? const Color(0xFF171A21) : const Color(0xFFFFFFFF);
  static Color get surface2 => dark ? const Color(0xFF1F232C) : const Color(0xFFEFF1F6);
  static Color get border => dark ? const Color(0xFF2A2F3A) : const Color(0xFFE1E4EC);
  static Color get borderStrong => dark ? const Color(0xFF3A4466) : const Color(0xFFC9CEDB);
  static Color get text => dark ? const Color(0xFFECEEF2) : const Color(0xFF1B1F29);
  static Color get textSoft => dark ? const Color(0xFFD5D9E1) : const Color(0xFF3B4252);
  static Color get muted => dark ? const Color(0xFF9AA3B2) : const Color(0xFF6B7385);
  static Color get accent => dark ? const Color(0xFF8FA8FF) : const Color(0xFF4F6BED);
  static Color get onAccent => dark ? const Color(0xFF0E1014) : const Color(0xFFFFFFFF);
  static Color get accentDeep => dark ? const Color(0xFF2B3A70) : const Color(0xFFDCE3FF);
  static Color get rootFill => dark ? const Color(0xFF1C2446) : const Color(0xFFEAEEFF);
  static Color get node => dark ? const Color(0xFF6C5BB0) : const Color(0xFF6C5BB0);
  static Color get nodeLight => dark ? const Color(0xFFC9B6FF) : const Color(0xFF7B61D6);
  static Color get leafMark => dark ? const Color(0xFF3A3F4B) : const Color(0xFFB8BECC);
  static Color get amber => dark ? const Color(0xFFF5A524) : const Color(0xFFE08A00);
  static Color get amberText => dark ? const Color(0xFFF8C76B) : const Color(0xFF9A5B00);
  static Color get amberFill => dark ? const Color(0xFF231B0C) : const Color(0xFFFFF4DF);
  static Color get amberBorder => dark ? const Color(0xFF6B4E14) : const Color(0xFFF2C98A);
  static Color get ok => dark ? const Color(0xFF9BE38A) : const Color(0xFF2E8B3E);
  static Color get okFill => dark ? const Color(0xFF14201A) : const Color(0xFFE6F5E9);
  static Color get okBorder => dark ? const Color(0xFF2F5A40) : const Color(0xFFA9D8B3);
  static Color get bad => dark ? const Color(0xFFFF9A9A) : const Color(0xFFD23C3C);
  static Color get badFill => dark ? const Color(0xFF241416) : const Color(0xFFFDECEC);
  static Color get badBorder => dark ? const Color(0xFF5A2A2A) : const Color(0xFFEFB2B2);
  static Color get canvas => dark ? const Color(0xFF12151C) : const Color(0xFFF1F3F8);
  static Color get canvasDot => dark ? const Color(0xFF232836) : const Color(0xFFDCE0EA);
  static Color get edge => dark ? const Color(0xFF3A4462) : const Color(0xFFC2C8D6);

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
  final base = ThemeData(useMaterial3: true, brightness: C.dark ? Brightness.dark : Brightness.light);
  return base.copyWith(
    scaffoldBackgroundColor: C.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: C.accent,
      onPrimary: C.onAccent,
      secondary: C.nodeLight,
      surface: C.surface,
      onSurface: C.text,
      outline: C.border,
      error: C.bad,
    ),
    appBarTheme: AppBarTheme(backgroundColor: C.bg, elevation: 0, scrolledUnderElevation: 0),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: C.bar,
      indicatorColor: C.accentDeep,
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: C.border)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: C.border)),
      focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: C.accent)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: C.surface2,
      side: BorderSide(color: C.border),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(fontSize: 12, color: C.textSoft),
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
        side: BorderSide(color: C.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    // Switches: clear contrast in both modes (accent track when on, outlined grey when off).
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.disabled)
          ? C.border
          : st.contains(WidgetState.selected)
              ? C.onAccent
              : C.muted),
      trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.disabled)
          ? C.surface2
          : st.contains(WidgetState.selected)
              ? C.accent
              : C.surface2),
      trackOutlineColor: WidgetStateProperty.resolveWith(
          (st) => st.contains(WidgetState.selected) && !st.contains(WidgetState.disabled) ? C.accent : C.borderStrong),
    ),
    sliderTheme: SliderThemeData(activeTrackColor: C.accent, inactiveTrackColor: C.borderStrong, thumbColor: C.accent),
    dividerColor: C.border,
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: C.surface),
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
      ListenableBuilder(listenable: Listenable.merge([store, ai, agent, assistant]), builder: (c, _) => builder(c));
}
