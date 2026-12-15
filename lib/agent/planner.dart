import 'dart:convert';

import '../ai/ai_service.dart';
import '../ai/gemini_ai.dart';
import '../models.dart';
import '../store.dart';

/// Turns plain-language requests into task graphs and skills, using the AI.
class Planner {
  final AiService ai;
  final AppStore store;
  Planner(this.ai, this.store);

  static const brainstormSystem =
      'You are DotBot, a friendly thinking partner inside a phone app. Help the user brainstorm, '
      'ask one good question at a time when something is unclear, and keep answers short (under 150 words). '
      'When the idea is ready to be done by the app\'s AI agent, say so and suggest they tap "Make task".';

  String _skillList() => store.skills.map((s) => '- ${s.name}: ${s.description}').join('\n');

  /// Builds a task graph (root → nodes → leaves) for a request. Also writes any
  /// new skills the plan needs. Returns the graph (already added to the store).
  Future<TaskGraph> plan(String request, {List<AiTurn> context = const [], String? thoughtId}) async {
    final system = '''
You are the planner of an on-device AI agent. Break the user's request into a tree of tasks the agent can do by itself.
Rules:
- The agent can only use these skills (or new prompt skills you define):
${_skillList()}
- Leaves do the work; a parent task combines its children's results.
- Give every task a short "key". In "after", list the keys of SIBLING tasks it needs first (its constraints); [] if it can start right away. Order children in the order they should run.
- 2 to 8 tasks in total, at most 3 levels deep. Keep titles under 6 words.
- Set "needsApproval": true for anything that sends, buys, deletes or posts.
- Prefer the phone and web skills above for real actions (maps, email, calendar, weather, search…).
- To email a company's customer care/support: first "Find customer care email", then "Write email", then "Compose email" (ask me first).
- If a needed ability is missing, add it to "newSkills" (type "prompt") and use its name.
Reply with ONLY this JSON, no other text:
{"title":"...","instructions":"what the whole job should achieve","tasks":[{"key":"a","title":"...","instructions":"...","skill":"skill name","needsApproval":false,"after":[],"children":[]}],"newSkills":[{"name":"...","description":"...","instructions":"...","type":"prompt"}]}''';

    final raw = await ai.complete(system: system, turns: [...context, AiTurn(true, 'Request: $request')]);
    final j = extractJson(raw);
    final title = (j?['title'] ?? '').toString().trim();
    final root = TaskNode(
      title: title.isEmpty ? _shortTitle(request) : title,
      instructions: (j?['instructions'] ?? request).toString(),
    );
    final g = TaskGraph(rootId: root.id, nodes: {root.id: root}, thoughtId: thoughtId);

    // New skills first, so tasks can point at them.
    for (final s in (j?['newSkills'] as List? ?? const [])) {
      if (s is! Map) continue;
      final name = (s['name'] ?? '').toString().trim();
      if (name.isEmpty || store.skillByName(name) != null) continue;
      store.skills.add(Skill(
        name: name,
        description: (s['description'] ?? '').toString(),
        instructions: (s['instructions'] ?? '').toString(),
        type: _skillType(s['type']),
        aiWritten: true,
      ));
    }

    void addTasks(TaskNode parent, dynamic list, int depth) {
      if (list is! List || depth > 3) return;
      final byKey = <String, TaskNode>{};
      final afterKeys = <TaskNode, List>{};
      for (final t in list) {
        if (t is! Map) continue;
        final c = g.addChild(parent, (t['title'] ?? 'Step').toString(), instructions: (t['instructions'] ?? '').toString());
        final key = (t['key'] ?? '').toString();
        if (key.isNotEmpty) byKey[key] = c;
        if (t['after'] is List) afterKeys[c] = t['after'] as List;
        c.needsApproval = t['needsApproval'] == true;
        final sk = store.skillByName((t['skill'] ?? '').toString());
        if (sk != null) {
          c.skillIds.add(sk.id);
          if (sk.isAction) c.needsApproval = true; // opens another app: ask first
        }
        addTasks(c, t['children'], depth + 1);
      }
      // Constraints between siblings (only when the model gave them).
      if (afterKeys.isNotEmpty) {
        for (final c in g.children(parent)) {
          c.after = [for (final k in afterKeys[c] ?? const []) if (byKey[k.toString()] != null) byKey[k.toString()]!.id];
        }
      }
    }

    addTasks(root, j?['tasks'], 1);
    if (root.childIds.isEmpty) {
      // The model didn't give a usable plan: one leaf that does the whole request.
      final c = g.addChild(root, 'Do it', instructions: request);
      c.skillIds.add('builtin_think');
    }
    for (final n in g.nodes.values) {
      if (n.kind == TaskKind.leaf && n.skillIds.isEmpty) n.skillIds.add('builtin_think');
    }
    store.addGraph(g);
    return g;
  }

  /// Writes a new skill from a description.
  Future<Skill> writeSkill(String description, {Skill? improve}) async {
    final system = '''
You write skills for an on-device AI agent. A skill is reusable instructions the agent follows for one kind of step.
Types: "prompt" (the AI follows the instructions on the input), "web_read" (the app downloads the first URL in the input, then the AI follows the instructions on the page text).
Reply with ONLY this JSON:
{"name":"2-4 words","description":"one sentence","instructions":"clear step-by-step instructions, including the output format","type":"prompt","testInput":"a realistic example input"}''';
    final ask = improve == null
        ? 'Write a skill that: $description'
        : 'Improve this skill. Change request: $description\nCurrent skill:\n${jsonEncode(improve.toJson())}';
    final raw = await ai.complete(system: system, turns: [AiTurn(true, ask)]);
    final j = extractJson(raw) ?? {};
    final s = improve ?? Skill(name: 'New skill', aiWritten: true);
    s.name = (j['name'] ?? s.name).toString().trim();
    s.description = (j['description'] ?? description).toString();
    s.instructions = (j['instructions'] ?? raw).toString();
    s.type = _skillType(j['type']);
    s.testInput = (j['testInput'] ?? s.testInput).toString();
    s.testStatus = 'untested';
    if (improve != null) s.version += 1;
    if (improve == null) {
      store.addSkill(s);
    } else {
      store.changed();
    }
    return s;
  }

  /// Changes an existing graph from a plain-language request ("add a step that…").
  // ---------- edit history (for "Undo change" / revert) ----------
  final Map<String, List<String>> _history = {};

  /// Saves the job's steps so the next change can be undone.
  void snapshot(TaskGraph g) {
    final h = _history.putIfAbsent(g.id, () => []);
    h.add(jsonEncode(g.toJson()));
    if (h.length > 10) h.removeAt(0);
  }

  bool canRevert(TaskGraph g) => _history[g.id]?.isNotEmpty == true;

  /// Puts back the steps as they were before the last change.
  bool revert(TaskGraph g) {
    final h = _history[g.id];
    if (h == null || h.isEmpty) return false;
    final old = TaskGraph.fromJson(jsonDecode(h.removeLast()));
    g.nodes
      ..clear()
      ..addAll(old.nodes);
    g.rootId = old.rootId;
    store.changed();
    return true;
  }

  Future<void> edit(TaskGraph g, String request) async {
    final current = g.ordered().map((n) => {
          'id': n.id,
          'parent': n.parentId,
          'title': n.title,
          'instructions': n.instructions,
          'skill': n.skillIds.map((id) => store.skillOf(id)?.name).whereType<String>().join(', '),
          'after': g.depsOf(n).map((d) => d.id).toList(),
        });
    final system = '''
You edit a task tree (each task's "after" = sibling tasks it waits for) for an on-device AI agent. Available skills:
${_skillList()}
Reply with ONLY JSON listing changes:
{"add":[{"parent":"existing task id","title":"...","instructions":"...","skill":"skill name","needsApproval":false}],"update":[{"id":"...","title":"...","instructions":"...","skill":"skill name","needsApproval":false,"after":["ids of sibling tasks it waits for"]}],"remove":["task id"]}
Add new steps as children of the task they belong under (the root for top-level steps), after its existing children.''';
    final raw = await ai.complete(system: system, turns: [
      AiTurn(true, 'Tasks: ${jsonEncode(current.toList())}\nChange: $request'),
    ]);
    final j = extractJson(raw);
    if (j == null) throw Exception('The AI did not return a change I could apply. Try rephrasing.');
    snapshot(g);
    for (final id in (j['remove'] as List? ?? const [])) {
      final n = g.nodes[id.toString()];
      if (n != null) g.remove(n);
    }
    for (final u in (j['update'] as List? ?? const [])) {
      if (u is! Map) continue;
      final n = g.nodes[u['id']?.toString()];
      if (n == null) continue;
      if (u['title'] != null) n.title = u['title'].toString();
      if (u['instructions'] != null) n.instructions = u['instructions'].toString();
      if (u['needsApproval'] is bool) n.needsApproval = u['needsApproval'] as bool;
      if (u['after'] is List) n.after = [for (final id in u['after'] as List) if (g.nodes[id.toString()] != null) id.toString()];
      final sk = u['skill'] == null ? null : store.skillByName(u['skill'].toString());
      if (sk != null) n.skillIds = [sk.id];
    }
    for (final a in (j['add'] as List? ?? const [])) {
      if (a is! Map) continue;
      final parent = g.nodes[a['parent']?.toString()] ?? g.root;
      final c = g.addChild(parent, (a['title'] ?? 'Step').toString(), instructions: (a['instructions'] ?? '').toString());
      final sk = store.skillByName((a['skill'] ?? '').toString());
      c.skillIds.add(sk?.id ?? 'builtin_think');
      if (a['needsApproval'] == true) c.needsApproval = true;
    }
    store.changed();
  }

  static String _skillType(dynamic t) => switch (t?.toString()) {
        'web_read' => 'web_read',
        'save_note' => 'save_note',
        _ => 'prompt',
      };

  static String _shortTitle(String s) {
    final words = s.trim().split(RegExp(r'\s+'));
    return words.take(5).join(' ');
  }

  /// Finds the first JSON object in a model reply (handles ```json fences and chatter).
  static Map<String, dynamic>? extractJson(String raw) {
    var s = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(s);
    if (fence != null) s = fence.group(1)!.trim();
    final start = s.indexOf('{');
    if (start < 0) return null;
    var depth = 0;
    var inStr = false;
    var esc = false;
    for (var i = start; i < s.length; i++) {
      final ch = s[i];
      if (inStr) {
        if (esc) {
          esc = false;
        } else if (ch == '\\') {
          esc = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') inStr = true;
      if (ch == '{') depth++;
      if (ch == '}') {
        depth--;
        if (depth == 0) {
          try {
            final v = jsonDecode(s.substring(start, i + 1));
            return v is Map<String, dynamic> ? v : null;
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }
}
