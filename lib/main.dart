import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'agent/gmail.dart';
import 'ai/local_ai.dart';
import 'app.dart';
import 'background.dart';
import 'screens/do_screen.dart';
import 'screens/plan_screen.dart';
import 'screens/think_screen.dart';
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
}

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
                  children: const [ThinkScreen(), PlanScreen(), DoScreen()],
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
            selectedIndex: i,
            onDestinationSelected: (v) => tabIndex.value = v,
            destinations: [
              const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Think'),
              const NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Plan'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: agent.runs.isNotEmpty,
                  backgroundColor: C.amber,
                  child: const Icon(Icons.play_circle_outline),
                ),
                selectedIcon: const Icon(Icons.play_circle),
                label: 'Execute',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
