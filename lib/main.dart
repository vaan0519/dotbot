import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent/gmail.dart';
import 'ai/local_ai.dart';
import 'app.dart';
import 'background.dart';
import 'daily/daily.dart';
import 'screens/do_screen.dart';
import 'screens/plan_screen.dart';
import 'screens/think_screen.dart';
import 'screens/today_screen.dart';
import 'widgets/command_bar.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadTheme();
  await store.load();
  try {
    await LocalAi.init();
  } catch (e) {
    debugPrint('DotBot: on-device AI unavailable: $e');
  }
  unawaited(ai.load());
  unawaited(gmail.load());
  scheduler.start();
  await Background.init();
  runApp(const DotBotApp());
  // Notifications, triggers, widget and launches from the share sheet / shortcuts.
  unawaited(Daily.init());
}

/// Android starts this in the background when a trigger fires or a notification
/// button asks for a run while the app is closed (packages/dotbot_native).
@pragma('vm:entry-point')
Future<void> dotbotBackgroundMain() => runBackgroundJobs();

/// The bottom bar shows Today first; tab numbers stay 0 Think, 1 Plan, 2 Run, 3 Today.
const _navOrder = [3, 0, 1, 2];

class DotBotApp extends StatelessWidget {
  const DotBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (context, dark, _) => MaterialApp(
        title: 'DotBot',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        // Colours are read straight from C, so rebuild the screens when the mode flips.
        home: AnnotatedRegion<SystemUiOverlayStyle>(
          value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: Shell(key: ValueKey(dark)),
        ),
      ),
    );
  }
}

class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: tabIndex,
      builder: (context, i, _) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: Stack(children: [
            Column(children: [
              Expanded(
                child: IndexedStack(
                  index: i,
                  children: const [ThinkScreen(), PlanScreen(), DoScreen(), TodayScreen()],
                ),
              ),
              // One chat for the whole app; it acts on the tab you're on.
              const CommandBar(),
            ]),
            // Plan's job panel slides up over the chat bar.
            const Positioned(left: 0, right: 0, bottom: 0, child: PlanJobOverlay()),
          ]),
        ),
        bottomNavigationBar: AppBuilder(
          builder: (context) => NavigationBar(
            height: 64,
            selectedIndex: _navOrder.indexOf(i),
            onDestinationSelected: (v) => tabIndex.value = _navOrder[v],
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: agent.runningGraphs
                      .any((g) => agent.stuckNode(g) != null || agent.runOf(g)?.approvalNodeId != null),
                  backgroundColor: C.amber,
                  child: const Icon(Icons.wb_sunny_outlined),
                ),
                selectedIcon: const Icon(Icons.wb_sunny),
                label: 'Today',
              ),
              const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Think'),
              const NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Plan'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: agent.runs.isNotEmpty,
                  backgroundColor: C.amber,
                  child: const Icon(Icons.play_circle_outline),
                ),
                selectedIcon: const Icon(Icons.play_circle),
                label: 'Run',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
