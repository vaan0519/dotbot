import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'agent/builtin_skills.dart';
import 'demo_data.dart';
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
  bool firstRun = false;

  Future<void> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _file = File('${dir.path}/dotbot.json');
      firstRun = !await _file!.exists();
      if (!firstRun) {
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
    if (firstRun || (graphs.isEmpty && thoughts.isEmpty)) seedDemo(this);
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
    // Built-ins are defined in code: refresh them every start, keep user skills as they are.
    final fresh = builtinSkills();
    for (var k = 0; k < fresh.length; k++) {
      final b = fresh[k];
      final i = skills.indexWhere((s) => s.id == b.id);
      if (i >= 0) {
        b.testInput = skills[i].testInput;
        b.lastTestOutput = skills[i].lastTestOutput;
        skills[i] = b;
      } else {
        skills.insert(k.clamp(0, skills.length), b);
      }
    }
  }

  /// Replaces everything with the demo data (thoughts, skills, task graphs, past runs).
  void loadDemo() {
    thoughts.clear();
    graphs.clear();
    skills.removeWhere((s) => !s.builtIn);
    seedDemo(this);
    changed();
  }

  /// Deletes all thoughts, task graphs and your own skills.
  void clearAll() {
    thoughts.clear();
    graphs.clear();
    skills.removeWhere((s) => !s.builtIn);
    currentGraphId = null;
    currentThoughtId = null;
    changed();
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

  Thought? thoughtOf(String? id) => id == null ? null : thoughts.where((t) => t.id == id).firstOrNull;

  /// A small thought holding where a job came from, for jobs made outside Think.
  Thought originThought(TaskGraph g, String request) {
    final t = Thought(title: g.title, messages: [
      ChatMsg('user', request),
      ChatMsg('ai', 'Made the task "${g.title}".', graphId: g.id),
    ]);
    thoughts.add(t);
    g.thoughtId = t.id;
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
