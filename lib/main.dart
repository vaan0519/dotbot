import 'dart:async';

import 'package:flutter/material.dart';

import 'ai/local_ai.dart';
import 'app.dart';
import 'screens/do_screen.dart';
import 'screens/plan_screen.dart';
import 'screens/skills_screen.dart';
import 'screens/think_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.load();
  try {
    await LocalAi.init();
  } catch (e) {
    debugPrint('DotBot: on-device AI unavailable: $e');
  }
  unawaited(ai.load());
  scheduler.start();
  runApp(const DotBotApp());
}

class DotBotApp extends StatelessWidget {
  const DotBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DotBot',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const Shell(),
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
          child: IndexedStack(
            index: i,
            children: const [ThinkScreen(), PlanScreen(), DoScreen(), SkillsScreen()],
          ),
        ),
        bottomNavigationBar: AppBuilder(
          builder: (context) => NavigationBar(
            selectedIndex: i,
            onDestinationSelected: (v) => tabIndex.value = v,
            destinations: [
              const NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Think'),
              const NavigationDestination(icon: Icon(Icons.account_tree_outlined), selectedIcon: Icon(Icons.account_tree), label: 'Plan'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: agent.runs.isNotEmpty,
                  backgroundColor: C.amber,
                  child: const Icon(Icons.play_arrow_outlined),
                ),
                selectedIcon: const Icon(Icons.play_arrow),
                label: 'Do',
              ),
              const NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Skills'),
            ],
          ),
        ),
      ),
    );
  }
}
