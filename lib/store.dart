import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// All app data, kept in one JSON file on the phone. No backend.
class AppStore extends ChangeNotifier {
  final List<Thought> thoughts = [];
  final List<Skill> skills = [];
  final List<TaskGraph> graphs = [];

  String? currentThoughtId;
  String? currentGraphId;

  File? _file;
  Timer? _saveTimer;
  bool loaded = false;

  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _file = File('${dir.path}/dotbot.json');
      if (await _file!.exists()) {
        final j = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        thoughts.addAll(((j['thoughts'] as List?) ?? const []).map((e) => Thought.fromJson(Map<String, dynamic>.from(e))));
        skills.addAll(((j['skills'] as List?) ?? const []).map((e) => Skill.fromJson(Map<String, dynamic>.from(e))));
        graphs.addAll(((j['graphs'] as List?) ?? const []).map((e) => TaskGraph.fromJson(Map<String, dynamic>.from(e))));
        currentThoughtId = j['currentThoughtId'];
        currentGraphId = j['currentGraphId'];
      }
    } catch (e) {
      debugPrint('DotBot: could not load data: $e');
    }
    _ensureBuiltIns();
    // A run can't survive the app being closed: mark anything left "running" as stopped.
    for (final g in graphs) {
      for (final n in g.nodes.values) {
        if (n.status == TaskStatus.running || n.status == TaskStatus.waiting || n.status == TaskStatus.needsApproval) {
          n.status = TaskStatus.idle;
        }
      }
    }
    loaded = true;
    notifyListeners();
  }

  void _ensureBuiltIns() {
    final builtIns = [
      Skill(
        id: 'builtin_think',
        name: 'Think (AI)',
        description: 'Reason, write, summarise or decide using the AI model.',
        instructions: 'Do the task carefully. Be concise and concrete. Output only the result.',
        type: 'prompt',
        builtIn: true,
        testStatus: 'passed',
      ),
      Skill(
        id: 'builtin_web_read',
        name: 'Read web page',
        description: 'Downloads a web page (the first URL in the task or input) and passes its text on.',
        instructions: 'Extract the information the task asks for from the page text.',
        type: 'web_read',
        builtIn: true,
        testStatus: 'passed',
      ),
      Skill(
        id: 'builtin_save_note',
        name: 'Save note',
        description: 'Saves the input as a note file on this phone and returns where it was saved.',
        type: 'save_note',
        builtIn: true,
        testStatus: 'passed',
      ),
    ];
    for (final b in builtIns) {
      if (!skills.any((s) => s.id == b.id)) skills.insert(0, b);
    }
  }

  /// Saves soon (batched), and refreshes listeners now.
  void changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), saveNow);
  }

  Future<void> saveNow() async {
    final f = _file;
    if (f == null) return;
    final data = jsonEncode({
      'v': 1,
      'thoughts': thoughts.map((t) => t.toJson()).toList(),
      'skills': skills.map((s) => s.toJson()).toList(),
      'graphs': graphs.map((g) => g.toJson()).toList(),
      'currentThoughtId': currentThoughtId,
      'currentGraphId': currentGraphId,
    });
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('DotBot: could not save: $e');
    }
  }

  // ---------- lookups ----------

  Thought? get currentThought => thoughts.where((t) => t.id == currentThoughtId).firstOrNull;
  TaskGraph? get currentGraph => graphOf(currentGraphId) ?? graphs.lastOrNull;

  TaskGraph? graphOf(String? id) => id == null ? null : graphs.where((g) => g.id == id).firstOrNull;
  Skill? skillOf(String id) => skills.where((s) => s.id == id).firstOrNull;

  Skill? skillByName(String name) {
    final n = name.trim().toLowerCase();
    if (n.isEmpty) return null;
    return skills.where((s) => s.name.toLowerCase() == n).firstOrNull ??
        skills.where((s) => s.name.toLowerCase().contains(n) || n.contains(s.name.toLowerCase())).firstOrNull;
  }

  int usageCount(Skill s) => graphs.fold(0, (a, g) => a + g.nodes.values.where((n) => n.skillIds.contains(s.id)).length);

  // ---------- edits ----------

  Thought newThought([String title = 'New thought']) {
    final t = Thought(title: title);
    thoughts.add(t);
    currentThoughtId = t.id;
    changed();
    return t;
  }

  void selectThought(Thought t) {
    currentThoughtId = t.id;
    changed();
  }

  void deleteThought(Thought t) {
    thoughts.remove(t);
    if (currentThoughtId == t.id) currentThoughtId = thoughts.lastOrNull?.id;
    changed();
  }

  void addGraph(TaskGraph g) {
    graphs.add(g);
    currentGraphId = g.id;
    changed();
  }

  void selectGraph(TaskGraph g) {
    currentGraphId = g.id;
    changed();
  }

  void deleteGraph(TaskGraph g) {
    graphs.remove(g);
    if (currentGraphId == g.id) currentGraphId = graphs.lastOrNull?.id;
    changed();
  }

  TaskGraph newBlankGraph(String title) {
    final root = TaskNode(title: title, instructions: '');
    final g = TaskGraph(rootId: root.id, nodes: {root.id: root});
    addGraph(g);
    return g;
  }

  void addSkill(Skill s) {
    skills.add(s);
    changed();
  }

  void deleteSkill(Skill s) {
    if (s.builtIn) return;
    skills.remove(s);
    for (final g in graphs) {
      for (final n in g.nodes.values) {
        n.skillIds.remove(s.id);
      }
    }
    changed();
  }
}
