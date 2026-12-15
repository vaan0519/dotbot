import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ai/ai_service.dart';
import '../ai/gemini_ai.dart';
import '../models.dart';
import '../store.dart';
import 'planner.dart';
import 'tools.dart';

class RunState {
  final String graphId;
  bool paused = false;
  bool stopped = false;
  String? currentNodeId;
  Completer<bool>? approval;
  String? approvalNodeId;
  Completer<void>? _resume;

  /// Steps the user asked to skip before they start.
  final Set<String> skipIds = {};
  Completer<void>? _skipNow; // completes when the user skips the running step
  /// A step that failed and waits for the user: retry, skip or stop.
  String? stuckNodeId;
  Completer<String>? _stuck;
  final DateTime started = DateTime.now();
  RunState(this.graphId);
}

/// Runs task graphs: children before parents, siblings in order, each leaf
/// through its skills. Pausable, stoppable, with approvals.
class Agent extends ChangeNotifier {
  final AiService ai;
  final AppStore store;
  Agent(this.ai, this.store);

  final Map<String, RunState> runs = {};

  bool isRunning(TaskGraph g) => runs.containsKey(g.id);
  RunState? runOf(TaskGraph g) => runs[g.id];
  Iterable<TaskGraph> get runningGraphs => runs.keys.map(store.graphOf).whereType<TaskGraph>();

  void _changed() {
    store.changed();
    notifyListeners();
  }

  // ---------------- whole runs ----------------

  /// Runs the whole graph, or only the subtree under [from].
  Future<void> run(TaskGraph g, {TaskNode? from}) async {
    if (isRunning(g)) return;
    final state = RunState(g.id);
    runs[g.id] = state;
    final scope = g.subtree(from ?? g.root);
    for (final n in scope) {
      n.status = TaskStatus.waiting;
      n.output = '';
      n.startedAt = null;
      n.finishedAt = null;
    }
    g.lastRunAt = DateTime.now();
    g.lastRunResult = '';
    _changed();

    var ok = false;
    try {
      ok = await _runNode(g, from ?? g.root, state);
    } catch (e) {
      ok = false;
    }
    g.lastRunResult = state.stopped ? 'stopped' : (ok ? 'done' : 'failed');
    for (final n in scope) {
      if (n.status == TaskStatus.waiting) n.status = TaskStatus.skipped;
    }
    runs.remove(g.id);
    _changed();
  }

  void pause(TaskGraph g) {
    runs[g.id]?.paused = true;
    notifyListeners();
  }

  void resume(TaskGraph g) {
    final s = runs[g.id];
    if (s == null) return;
    s.paused = false;
    final r = s._resume;
    if (r != null && !r.isCompleted) r.complete();
    s._resume = null;
    notifyListeners();
  }

  void stop(TaskGraph g) {
    final s = runs[g.id];
    if (s == null) return;
    s.stopped = true;
    final a = s.approval;
    if (a != null && !a.isCompleted) a.complete(false);
    final st = s._stuck;
    if (st != null && !st.isCompleted) st.complete('stop');
    final k = s._skipNow;
    if (k != null && !k.isCompleted) k.complete();
    resume(g);
  }

  /// Skips a step: the running one right away, a later one when it comes up.
  /// The job carries on with the next step.
  void skip(TaskGraph g, String nodeId) {
    final s = runs[g.id];
    final n = g.nodes[nodeId];
    if (s == null || n == null) return;
    if (s.stuckNodeId == nodeId) {
      s._stuck?.complete('skip');
    } else if (s.approvalNodeId == nodeId) {
      answerApproval(g, false);
    } else if (s.currentNodeId == nodeId && n.status == TaskStatus.running) {
      final k = s._skipNow;
      if (k != null && !k.isCompleted) k.complete();
    } else if (n.status == TaskStatus.waiting || n.status == TaskStatus.idle) {
      s.skipIds.add(nodeId);
      n.log('Will be skipped.');
      _changed();
    }
  }

  /// Tries a stuck step again.
  void retry(TaskGraph g) {
    final st = runs[g.id]?._stuck;
    if (st != null && !st.isCompleted) st.complete('retry');
  }

  /// The step a run is stuck on (failed and waiting for the user), if any.
  TaskNode? stuckNode(TaskGraph g) => g.nodes[runs[g.id]?.stuckNodeId];

  void answerApproval(TaskGraph g, bool approved) {
    final a = runs[g.id]?.approval;
    if (a != null && !a.isCompleted) a.complete(approved);
  }

  Future<void> _checkpoint(RunState s) async {
    while (s.paused && !s.stopped) {
      s._resume ??= Completer<void>();
      await s._resume!.future;
    }
  }

  Future<bool> _runNode(TaskGraph g, TaskNode n, RunState s) async {
    await _checkpoint(s);
    if (s.stopped) return false;
    if (s.skipIds.remove(n.id)) {
      for (final x in g.subtree(n)) {
        x.status = TaskStatus.skipped;
      }
      n.log('Skipped by you.');
      _changed();
      return true;
    }

    // Children first, in an order that keeps their constraints. A failed child stops its parent.
    for (final c in g.runOrder(n)) {
      final ok = await _runNode(g, c, s);
      if (!ok) {
        n.status = TaskStatus.skipped;
        n.log('Stopped: "${c.title}" did not finish.', error: true);
        _changed();
        return false;
      }
    }
    await _checkpoint(s);
    if (s.stopped) return false;

    if (n.needsApproval) {
      n.status = TaskStatus.needsApproval;
      s.approval = Completer<bool>();
      s.approvalNodeId = n.id;
      s.currentNodeId = n.id;
      n.log('Waiting for your OK…');
      _changed();
      final yes = await s.approval!.future;
      s.approval = null;
      s.approvalNodeId = null;
      if (!yes || s.stopped) {
        n.status = TaskStatus.skipped;
        n.log(s.stopped ? 'Stopped.' : 'Skipped (not approved).', error: s.stopped);
        _changed();
        return !s.stopped; // a skipped step lets the job carry on
      }
      n.log('Approved.');
    }

    s.currentNodeId = n.id;
    n.status = TaskStatus.running;
    n.startedAt = DateTime.now();
    _changed();

    while (true) {
      for (var attempt = 0; attempt <= n.retries; attempt++) {
        try {
          if (attempt > 0) n.log('Retry $attempt…');
          final skipNow = s._skipNow = Completer<void>();
          final out = await Future.any<String?>([
            _work(g, n, inputFor(g, n)),
            skipNow.future.then((_) => null),
          ]);
          s._skipNow = null;
          if (out == null) {
            n.status = TaskStatus.skipped;
            n.finishedAt = DateTime.now();
            n.log(s.stopped ? 'Stopped.' : 'Skipped by you.');
            _changed();
            return !s.stopped;
          }
          n.output = out;
          n.status = TaskStatus.done;
          n.finishedAt = DateTime.now();
          n.log('Done.');
          _changed();
          return true;
        } catch (e) {
          s._skipNow = null;
          n.log('Error: $e', error: true);
          _changed();
          if (s.stopped) break;
        }
      }
      if (s.stopped) break;
      // Stuck: wait for the user to retry, skip or stop.
      n.status = TaskStatus.failed;
      s.stuckNodeId = n.id;
      final st = s._stuck = Completer<String>();
      n.log('Stuck here. Retry, skip or stop?', error: true);
      _changed();
      final d = await st.future;
      s._stuck = null;
      s.stuckNodeId = null;
      if (d == 'retry' && !s.stopped) {
        n.status = TaskStatus.running;
        n.startedAt = DateTime.now();
        _changed();
        continue;
      }
      if (d == 'skip' && !s.stopped) {
        n.status = TaskStatus.skipped;
        n.log('Skipped by you.');
        _changed();
        return true;
      }
      break;
    }
    n.status = TaskStatus.failed;
    n.finishedAt = DateTime.now();
    _changed();
    return false;
  }

  /// What a task gets as input: the job's goal, results of earlier siblings
  /// and, for parents, the results of their children.
  String inputFor(TaskGraph g, TaskNode n) {
    final b = StringBuffer();
    if (n.id != g.rootId) b.writeln('Overall goal: ${g.root.instructions.isEmpty ? g.root.title : g.root.instructions}');
    final p = g.nodes[n.parentId];
    if (p != null) {
      // Results of the earlier steps it waits for (directly or through others).
      final need = <String>{};
      void addDeps(TaskNode x) {
        for (final d in g.depsOf(x)) {
          if (need.add(d.id)) addDeps(d);
        }
      }

      addDeps(n);
      for (final sib in g.runOrder(p)) {
        if (sib.id == n.id) break;
        if (need.contains(sib.id) && sib.output.isNotEmpty) {
          b.writeln('\nResult of "${sib.title}":\n${_clip(sib.output, 2500)}');
        }
      }
    }
    for (final c in g.children(n)) {
      if (c.output.isNotEmpty) b.writeln('\nResult of subtask "${c.title}":\n${_clip(c.output, 2500)}');
    }
    return b.toString().trim();
  }

  Future<String> _work(TaskGraph g, TaskNode n, String input) async {
    final task = '${n.title}${n.instructions.isEmpty ? '' : '\n${n.instructions}'}';
    if (n.childIds.isNotEmpty) {
      n.log('Combining ${n.childIds.length} results…');
      return ai.complete(
        system: 'You combine the results of subtasks into the final result of their parent task. '
            'Be concise and concrete. Output only the result.',
        turns: [AiTurn(true, 'Task: $task\n\n$input')],
      );
    }
    final skills = n.skillIds.map(store.skillOf).whereType<Skill>().toList();
    if (skills.isEmpty) skills.add(store.skillOf('builtin_think')!);
    var current = input;
    for (final sk in skills) {
      n.log('Skill "${sk.name}"…');
      _changed();
      current = await runSkill(sk, task, current, log: n.log);
    }
    return current;
  }

  // ---------------- skills ----------------

  Future<String> runSkill(Skill s, String task, String input, {void Function(String text, {bool error})? log}) async {
    if (s.type == 'prompt') {
      return ai.complete(
        system: '${s.instructions}\n\nOutput only the result.',
        turns: [AiTurn(true, 'Task: $task${input.isEmpty ? '' : '\n\nInput:\n$input'}')],
      );
    }
    final args = await _args(s, task, input);
    if (args.isNotEmpty) log?.call('${s.name}: ${jsonEncode(args)}');
    final out = await Tools.run(s.type, args, input: input, log: log);
    if (Tools.dataTools.contains(s.type)) {
      return ai.complete(
        system: s.instructions.isEmpty ? 'Extract what the task asks for from the text.' : s.instructions,
        turns: [AiTurn(true, 'Task: $task\n\nText:\n$out')],
      );
    }
    return out;
  }

  /// Asks the AI to fill a tool's parameters from the task and its input.
  Future<Map<String, dynamic>> _args(Skill s, String task, String input) async {
    if (s.params.trim().isEmpty) return {};
    // Already JSON with the right keys (e.g. a test input)? Use it as is.
    final direct = Planner.extractJson(input);
    final keys = s.params.split('\n').map((l) => l.split(':').first.trim()).where((k) => k.isNotEmpty).toList();
    if (direct != null && direct.keys.any(keys.contains)) return direct;
    final raw = await ai.complete(
      system: 'You fill in the parameters for the phone action "${s.name}" (${s.description}).\n'
          'Parameters:\n${s.params}\n'
          'Now is ${DateTime.now().toIso8601String().substring(0, 16)}. '
          'Use the task and input. Leave a parameter out if unknown. Reply with ONLY a JSON object.',
      turns: [AiTurn(true, 'Task: $task${input.isEmpty ? '' : '\n\nInput:\n${_clip(input, 3000)}'}')],
    );
    return Planner.extractJson(raw) ?? {};
  }

  // ---------------- tests ----------------

  /// Runs one task on its own with a test input (doesn't touch the rest of the graph).
  Future<String> testTask(TaskGraph g, TaskNode n, String testInput) async {
    n.testInput = testInput;
    n.log('Test run…');
    _changed();
    try {
      final out = await _work(g, n, testInput.isEmpty ? inputFor(g, n) : testInput);
      n.lastTestOutput = out;
      n.testStatus = 'passed';
      n.log('Test finished.');
      return out;
    } catch (e) {
      n.lastTestOutput = 'Error: $e';
      n.testStatus = 'failed';
      n.log('Test failed: $e', error: true);
      return n.lastTestOutput;
    } finally {
      _changed();
    }
  }

  Future<String> testSkill(Skill s, String input) async {
    s.testInput = input;
    try {
      final out = await runSkill(s, s.description.isEmpty ? s.name : s.description, input);
      s.lastTestOutput = out;
      s.testStatus = 'passed';
      return out;
    } catch (e) {
      s.lastTestOutput = 'Error: $e';
      s.testStatus = 'failed';
      return s.lastTestOutput;
    } finally {
      _changed();
    }
  }

  static String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max)}…';


}
