import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../ai/ai_service.dart';
import '../ai/gemini_ai.dart';
import '../models.dart';
import '../store.dart';

class RunState {
  final String graphId;
  bool paused = false;
  bool stopped = false;
  String? currentNodeId;
  Completer<bool>? approval;
  String? approvalNodeId;
  Completer<void>? _resume;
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
    resume(g);
  }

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

    // Children first, in order. A failed child stops its parent.
    for (final c in g.children(n)) {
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
        n.log('Not approved.', error: true);
        _changed();
        return false;
      }
      n.log('Approved.');
    }

    s.currentNodeId = n.id;
    n.status = TaskStatus.running;
    n.startedAt = DateTime.now();
    _changed();

    for (var attempt = 0; attempt <= n.retries; attempt++) {
      try {
        if (attempt > 0) n.log('Retry $attempt…');
        n.output = await _work(g, n, inputFor(g, n));
        n.status = TaskStatus.done;
        n.finishedAt = DateTime.now();
        n.log('Done.');
        _changed();
        return true;
      } catch (e) {
        n.log('Error: $e', error: true);
        _changed();
        if (s.stopped) break;
      }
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
      for (final sib in g.children(p)) {
        if (sib.id == n.id) break;
        if (sib.output.isNotEmpty) b.writeln('\nResult of "${sib.title}":\n${_clip(sib.output, 2500)}');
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
    switch (s.type) {
      case 'web_read':
        final url = RegExp(r'https?://[^\s)>\]"]+').firstMatch('$task\n$input')?.group(0);
        if (url == null) throw Exception('No web address (URL) found in the task or its input.');
        log?.call('Reading $url');
        final res = await http.get(Uri.parse(url), headers: {'User-Agent': 'DotBot/0.1'}).timeout(const Duration(seconds: 30));
        if (res.statusCode >= 400) throw Exception('The page answered ${res.statusCode}.');
        final text = _clip(_htmlToText(res.body), 6000);
        return ai.complete(
          system: s.instructions.isEmpty ? 'Extract what the task asks for from the page text.' : s.instructions,
          turns: [AiTurn(true, 'Task: $task\n\nPage text from $url:\n$text')],
        );
      case 'save_note':
        final dir = await getApplicationDocumentsDirectory();
        final notes = Directory('${dir.path}/notes');
        await notes.create(recursive: true);
        final slug = task.split('\n').first.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
        final f = File('${notes.path}/${DateTime.now().millisecondsSinceEpoch}-${slug.length > 40 ? slug.substring(0, 40) : slug}.md');
        await f.writeAsString(input);
        log?.call('Saved ${f.path.split('/').last}');
        return 'Saved note "${f.path.split('/').last}".\n\n$input';
      default:
        return ai.complete(
          system: '${s.instructions}\n\nOutput only the result.',
          turns: [AiTurn(true, 'Task: $task${input.isEmpty ? '' : '\n\nInput:\n$input'}')],
        );
    }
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

  static String _htmlToText(String html) {
    var s = html.replaceAll(RegExp(r'<(script|style|noscript)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ');
    s = s.replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>|</h\d>', caseSensitive: false), '\n');
    s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = s
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'\n\s*\n+'), '\n\n');
    return s.trim();
  }
}
