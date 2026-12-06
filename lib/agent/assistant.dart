import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../ai/gemini_ai.dart';
import '../app.dart';
import '../models.dart';
import '../widgets/common.dart';
import 'planner.dart';

/// What the user is looking at right now. The chat bar sends this to the AI, so
/// "rethink this" or "run it" works without naming the job.
class AppFocus {
  static final graphId = ValueNotifier<String?>(null); // job selected in Plan / shown in Do
  static final nodeId = ValueNotifier<String?>(null); // task selected in Do
  static final day = ValueNotifier<DateTime>(_today()); // day picked in the Plan calendar
  /// A job whose Edit sheet should open when its Plan panel appears (a job just
  /// made, or "Open In Plan"). Tapping a job in Plan just shows its details.
  static String? openEditFor;
  static final executeView = ValueNotifier<int>(0); // set to 1 to open the skills page (the Run tab opens it)

  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }
}

/// One exchange outside Think (Plan and Do show the latest one above the chat bar).
class AssistantReply {
  final String ask;
  String text;
  final List<String> done; // what was changed, in plain words
  final bool busy;
  AssistantReply(this.ask, this.text, {this.done = const [], this.busy = false});
}

/// The universal chat. The whole app state is written out as text (the context
/// the AI reasons over); the AI answers in words plus a short list of actions,
/// which the app applies to its data. Every change is one of a few safe actions,
/// so a model mistake can't wipe your data.
class Assistant extends ChangeNotifier {
  AssistantReply? last;
  bool busy = false;

  // =====================================================================
  // App state → text
  // =====================================================================

  static String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static String _dt(DateTime d) =>
      '${_d(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  static const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  /// The app as text: today, the screen in view, what's selected, every job with
  /// its schedule, status and tasks, the thoughts, and the skills.
  String stateText() {
    final now = DateTime.now();
    final b = StringBuffer()
      ..writeln('NOW: ${_dt(now)} (${_wd[now.weekday - 1]})')
      ..writeln('SCREEN: ${const ['Think (chat)', 'Plan (calendar)', 'Run (live run)', 'Today (results feed)'][tabIndex.value]}');
    final fg = store.graphOf(AppFocus.graphId.value);
    if (fg != null) {
      final fn = fg.nodes[AppFocus.nodeId.value];
      b.writeln('SELECTED: job ${fg.id} "${fg.title}"${fn == null ? '' : ', task ${fn.id} "${fn.title}"'}');
    }
    if (tabIndex.value == 1) b.writeln('CALENDAR DAY IN VIEW: ${_d(AppFocus.day.value)}');
    final t = store.currentThought;
    if (tabIndex.value == 0 && t != null) {
      final linked = store.graphs.where((g) => g.thoughtId == t.id).map((g) => '${g.id} "${g.title}"').join(', ');
      b.writeln('OPEN THOUGHT: ${t.id} "${t.title}"${linked.isEmpty ? '' : ' (about job $linked)'}');
    }
    b.writeln('\nJOBS (root tasks):');
    if (store.graphs.isEmpty) b.writeln('none');
    for (final g in store.graphs) {
      final s = g.schedule;
      final when = s == null || !s.enabled ? 'not scheduled' : '${s.repeatLabel.toLowerCase()}, next ${_dt(s.next)}';
      final status = agent.isRunning(g)
          ? 'running now'
          : (g.lastRunAt == null ? 'never run' : 'last run ${_dt(g.lastRunAt!)} ${g.lastRunResult.isEmpty ? '' : g.lastRunResult}');
      final from = store.thoughtOf(g.thoughtId);
      b.writeln('- ${g.id} "${g.title}" | $when | $status${from == null ? '' : ' | from thought ${from.id}'}');
      final r = agent.runOf(g);
      if (r != null) {
        final cur = g.nodes[r.currentNodeId];
        final stuck = agent.stuckNode(g);
        final ask = g.nodes[r.approvalNodeId];
        b.writeln('  RUN: ${r.paused ? 'paused' : 'running'}'
            '${cur == null ? '' : ', at ${cur.id} "${cur.title}"'}'
            '${stuck == null ? '' : ', STUCK on ${stuck.id} "${stuck.title}" (failed; waiting for retry/skip/stop)'}'
            '${ask == null ? '' : ', waiting for approval of ${ask.id} "${ask.title}"'}');
      }
      if (g.nodes.length > 15) b.writeln('  (${g.nodes.length - 15} more steps: use look to see all)');
      for (final n in g.ordered().skip(1).take(14)) {
        final skill = n.skillIds.map((id) => store.skillOf(id)?.name).whereType<String>().join(', ');
        b.writeln('${'  ' * g.depthOf(n)}- ${n.id} "${n.title}"${skill.isEmpty ? '' : ' [$skill]'}'
            '${n.status == TaskStatus.idle ? '' : ' (${C.statusLabel(n.status).toLowerCase()})'}'
            '${n.output.isEmpty ? '' : ' (has output)'}');
      }
    }
    b.writeln('\nTHOUGHTS:');
    for (final th in (List.of(store.thoughts)..sort((a, b) => b.updated.compareTo(a.updated))).take(8)) {
      b.writeln('- ${th.id} "${th.title}" (started ${_dt(th.created)})');
    }
    b.writeln('\nSKILLS: ${store.skills.map((s) => '${s.name}${s.builtIn ? '' : ' (mine)'}').join(', ')}');
    return b.toString();
  }

  static const _actions = '''
Actions you can use (only these):
{"do":"open","tab":"think|plan|run|skills|today"}
{"do":"select","job":"<job id>"}                      show a job (Plan panel / Run graph)
{"do":"create_job","request":"<what the agent should do>","when":"YYYY-MM-DD HH:MM or empty","repeat":"once|daily|weekly|monthly|yearly","run_now":false}
   set "run_now":true when the user wants it done now ("run it now", "do it now")
{"do":"edit_job","job":"<job id>","change":"<change in plain words, e.g. fewer subtasks>"}
{"do":"schedule","job":"<job id>","when":"YYYY-MM-DD HH:MM","repeat":"once|daily|weekly|monthly|yearly"}
{"do":"unschedule","job":"<job id>"}
{"do":"run","job":"<job id> or all_today"}         all_today runs all of today's jobs as one tree
{"do":"stop","job":"<job id>"}  {"do":"pause","job":"<job id>"}  {"do":"resume","job":"<job id>"}
{"do":"approve","job":"<job id>","yes":true}
{"do":"skip","job":"<job id>","task":"<task id>"}      skip a step (running, stuck or later); the job carries on
{"do":"retry","job":"<job id>"}                        retry the step the job is stuck on
{"do":"run_step","job":"<job id>","task":"<task id>"}  run just this step (and its subtasks)
{"do":"edit_task","job":"<job id>","task":"<task id>","title":"...","instructions":"...","skill":"skill name","needsApproval":false}  change one step directly (give only what changes)
{"do":"link","job":"<job id>","thought":"<thought id, or none>"}  connect a job to the thought it came from
{"do":"revert","job":"<job id>"}                       undo the last change to the job's steps
{"do":"edit_skill","skill":"<skill name>","change":"<what to change>"}
{"do":"look","job":"<job id>","task":"<task id, optional>"}   read details you don't have: all steps, instructions, outputs, recent logs.
   Use look (alone, with no other actions) when the user asks what a step found/did or something not in the state; you'll then get the details and answer.
{"do":"look","skill":"<skill name>"}                  read a skill's full instructions
{"do":"rethink","job":"<job id>"}                     open a thought to talk the job through
{"do":"rename","job":"<job id>","title":"..."}
{"do":"delete","job":"<job id>"}
{"do":"write_skill","description":"..."}
{"do":"new_thought","title":"..."}
Use the SELECTED job/task when the user says "this", "it" or "that". Use ids from the state exactly.
Every action works from every screen: e.g. while a job runs in Run the user can add or edit other jobs, or skip/retry steps of the running one.''';

  String _system(int tab) {
    final role = switch (tab) {
      0 => 'The user is in Think: brainstorm with them (short, friendly, one good question at a time). '
          'When they ask to make a task / plan / run something, use create_job (and run if they want it now). '
          'When they ask to write a skill, use write_skill. If this thought is about a job and they want it changed '
          '(more or fewer subtasks, other steps), use edit_job on that job.',
      1 => 'The user is in Plan (a calendar of jobs). Help them open, create, edit, rethink, schedule and run jobs. '
          'Dates like "tomorrow 9" are relative to NOW.',
      3 => 'The user is in Today (results of today\'s jobs, what needs them, automations). Help them run, '
          'approve or change jobs, and add new daily jobs or schedules. Dates like "tomorrow 9" are relative to NOW.',
      _ => 'The user is in Run (watching jobs run, or browsing skills). Help them run, pause, stop, approve, '
          'skip or retry steps, change jobs or skills, '
          'and add or schedule new ones without leaving the screen.',
    };
    return '''
You are DotBot, the assistant that controls this app. $role
The app's current state:
${stateText()}
$_actions
Reply with ONLY this JSON: {"reply":"what you say to the user (short)","actions":[...]}
Use "actions":[] when nothing should change.''';
  }

  // =====================================================================
  // Sending
  // =====================================================================

  /// Sends what the user typed on [tab]. In Think the exchange goes into the open
  /// thought; on Plan and Do it shows above the chat bar.
  Future<void> send(String text, int tab) async {
    text = text.trim();
    if (text.isEmpty || busy) return;
    if (!ai.isReady) {
      last = AssistantReply(text, 'Set up an AI first: tap ⚙ and download an on-device model or add an API key (Gemini, Groq, OpenRouter, OpenAI or Claude).');
      notifyListeners();
      return;
    }
    busy = true;
    Thought? thought;
    ChatMsg? reply;
    final history = <AiTurn>[];
    if (tab == 0) {
      thought = store.currentThought ?? store.newThought();
      if (thought.messages.isEmpty || thought.title == 'New thought') thought.title = _titleFrom(text);
      history.addAll(thought.messages.map((m) => AiTurn(m.isUser, m.text)));
      thought.messages.add(ChatMsg('user', text));
      reply = ChatMsg('ai', '…');
      thought.messages.add(reply);
      thought.updated = DateTime.now();
      store.changed();
    } else {
      last = AssistantReply(text, '', busy: true);
    }
    notifyListeners();

    // "Run Now" (or saying "run it now") makes a new job start right away, even if
    // the model forgets the run_now flag.
    _lastAsk = text;
    _runNow = RegExp(r'\b(run|do|start) (it )?(right )?now\b', caseSensitive: false).hasMatch(text);
    final keep = history.length > 12 ? history.sublist(history.length - 12) : history;
    String said;
    final done = <String>[];
    String? graphForCard;
    try {
      final turns = [...keep, AiTurn(true, text)];
      final system = _system(tab);
      var j = <String, dynamic>{};
      said = '';
      // Usually one call. Only when the AI asks to "look" at details (outputs,
      // logs, all steps) do we send them and ask once more, at most twice.
      for (var round = 0; round < 3; round++) {
        final raw = await ai.complete(system: system, turns: turns);
        final parsed = Planner.extractJson(raw);
        if (parsed == null) {
          said = raw.trim(); // plain answer (small models): just show it
          j = {};
          break;
        }
        j = parsed;
        said = (j['reply'] ?? '').toString().trim();
        final acts = (j['actions'] as List? ?? const []).whereType<Map>().toList();
        final looks = acts.where((a) => a['do'] == 'look').toList();
        if (looks.isEmpty || round == 2) break;
        turns
          ..add(AiTurn(false, raw))
          ..add(AiTurn(true, 'DETAILS YOU ASKED FOR:\n${looks.map((a) => lookText(Map<String, dynamic>.from(a))).join('\n\n')}\n\n'
              'Now answer the user (same JSON format, no more "look" for these).'));
      }
      for (final a in (j['actions'] as List? ?? const [])) {
        if (a is! Map || a['do'] == 'look') continue;
        try {
          final r = await _apply(Map<String, dynamic>.from(a), thought);
          if (r.$1 != null) done.add(r.$1!);
          graphForCard ??= r.$2;
        } catch (e) {
          done.add('Couldn\'t ${a['do']}: $e');
        }
      }
      if (said.isEmpty) said = done.isEmpty ? 'Done.' : done.join('\n');
    } catch (e) {
      said = 'Sorry, that didn\'t work: $e';
    }

    if (reply != null && thought != null) {
      reply.text = said + (done.isEmpty ? '' : '\n\n${done.map((d) => '✓ $d').join('\n')}');
      reply.graphId = graphForCard;
      thought.updated = DateTime.now();
      store.changed();
    } else {
      last = AssistantReply(text, said, done: done);
    }
    busy = false;
    notifyListeners();
  }

  void dismiss() {
    last = null;
    notifyListeners();
  }

  // =====================================================================
  // Actions → app data
  // =====================================================================

  /// Applies one action. Returns (what changed in plain words, a job to show as a card).
  Future<(String?, String?)> _apply(Map<String, dynamic> a, Thought? thought) async {
    final what = (a['do'] ?? '').toString();
    TaskGraph? job() {
      final id = (a['job'] ?? '').toString();
      final g = store.graphOf(id) ??
          store.graphs.where((x) => x.title.toLowerCase() == id.toLowerCase()).firstOrNull ??
          store.graphOf(AppFocus.graphId.value);
      if (g == null) throw Exception('which job?');
      return g;
    }

    TaskNode task(TaskGraph g) {
      final id = (a['task'] ?? '').toString();
      final n = g.nodes[id] ??
          g.nodes.values.where((x) => x.title.toLowerCase() == id.toLowerCase()).firstOrNull ??
          g.nodes[AppFocus.nodeId.value] ??
          agent.stuckNode(g) ??
          g.nodes[agent.runOf(g)?.currentNodeId];
      if (n == null) throw Exception('which step?');
      return n;
    }

    switch (what) {
      case 'open':
        final tab = (a['tab'] ?? '').toString();
        tabIndex.value = switch (tab) { 'think' => 0, 'do' || 'run' || 'execute' || 'skills' => 2, 'today' => 3, _ => 1 };
        if (tabIndex.value == 2) AppFocus.executeView.value = tab == 'skills' ? 1 : 0;
        return (null, null);
      case 'select':
        final g = job()!;
        store.selectGraph(g);
        AppFocus.graphId.value = g.id;
        if (g.schedule?.enabled == true) AppFocus.day.value = DateTime(g.schedule!.next.year, g.schedule!.next.month, g.schedule!.next.day);
        return (null, g.id);
      case 'create_job':
        final request = (a['request'] ?? a['title'] ?? '').toString();
        if (request.trim().isEmpty) return (null, null);
        final ctx = thought == null
            ? <AiTurn>[]
            : thought.messages.where((m) => m.text != '…').map((m) => AiTurn(m.isUser, m.text)).toList();
        final g = await planner.plan(request,
            context: ctx.length > 8 ? ctx.sublist(ctx.length - 8) : ctx, thoughtId: thought?.id);
        // Made outside Think: keep where it came from in a small thought.
        if (thought == null) store.originThought(g, _lastAsk.trim().isEmpty ? request : _lastAsk.trim());
        final when = _parseWhen(a['when']);
        if (when != null) g.schedule = Schedule(next: when, repeat: _repeat(a['repeat']));
        AppFocus.graphId.value = g.id;
        if (when != null) AppFocus.day.value = DateTime(when.year, when.month, when.day);
        store.changed();
        if (a['run_now'] == true || _runNow) {
          // Straight to Run, no Edit sheet.
          _runNow = false;
          agent.run(g);
          tabIndex.value = 2;
          return ('Made "${g.title}" (${g.nodes.length} tasks) and started it', null);
        }
        // Show it in Plan with its Edit sheet open.
        AppFocus.openEditFor = g.id;
        tabIndex.value = 1;
        return ('Made "${g.title}" (${g.nodes.length} tasks)${when == null ? '' : ' for ${fmtDateTime(when)}'}', g.id);
      case 'edit_job':
        final g = job()!;
        await planner.edit(g, (a['change'] ?? '').toString());
        return ('Changed "${g.title}" (${g.nodes.length} tasks now)', g.id);
      case 'schedule':
        final g = job()!;
        final when = _parseWhen(a['when']) ?? DateTime.now().add(const Duration(hours: 1));
        g.schedule = Schedule(next: when, repeat: _repeat(a['repeat']));
        AppFocus.day.value = DateTime(when.year, when.month, when.day);
        store.changed();
        return ('Scheduled "${g.title}" ${g.schedule!.repeatLabel.toLowerCase()}, next ${fmtDateTime(when)}', null);
      case 'unschedule':
        final g = job()!;
        g.schedule?.enabled = false;
        store.changed();
        return ('Took "${g.title}" off the calendar', null);
      case 'run':
        if ((a['job'] ?? '').toString() == 'all_today') {
          return (runDay(AppFocus._today()), null);
        }
        final g = job()!;
        AppFocus.graphId.value = g.id;
        tabIndex.value = 2;
        if (agent.isRunning(g)) return (null, null); // already started (e.g. by run_now)
        agent.run(g);
        return ('Started "${g.title}"', null);
      case 'stop':
        final g = job()!;
        agent.stop(g);
        return ('Stopped "${g.title}"', null);
      case 'pause':
        final g = job()!;
        agent.pause(g);
        return ('Paused "${g.title}"', null);
      case 'resume':
        final g = job()!;
        agent.resume(g);
        return ('Resumed "${g.title}"', null);
      case 'approve':
        final g = job()!;
        agent.answerApproval(g, a['yes'] != false);
        return (a['yes'] == false ? 'Skipped the step' : 'Approved the step', null);
      case 'link':
        final g = job()!;
        final tid = (a['thought'] ?? '').toString();
        final t = store.thoughtOf(tid) ?? store.thoughts.where((x) => x.title.toLowerCase() == tid.toLowerCase()).firstOrNull;
        g.thoughtId = t?.id;
        store.changed();
        return (t == null ? 'Unlinked "${g.title}" from its thought' : 'Linked "${g.title}" to "${t.title}"', null);
      case 'skip':
        final g = job()!;
        final n = task(g);
        agent.skip(g, n.id);
        return ('Skipping "${n.title}"', null);
      case 'retry':
        final g = job()!;
        final n = agent.stuckNode(g);
        agent.retry(g);
        return (n == null ? 'Nothing to retry' : 'Retrying "${n.title}"', null);
      case 'run_step':
        final g = job()!;
        final n = task(g);
        if (agent.isRunning(g)) return ('"${g.title}" is already running', null);
        AppFocus.graphId.value = g.id;
        AppFocus.nodeId.value = n.id;
        agent.run(g, from: n);
        return ('Running "${n.title}"', null);
      case 'edit_task':
        final g = job()!;
        final n = task(g);
        planner.snapshot(g);
        if (a['title'] != null) n.title = a['title'].toString();
        if (a['instructions'] != null) n.instructions = a['instructions'].toString();
        if (a['needsApproval'] is bool) n.needsApproval = a['needsApproval'] as bool;
        final sk = a['skill'] == null ? null : store.skillByName(a['skill'].toString());
        if (sk != null) n.skillIds = [sk.id];
        store.changed();
        return ('Changed step "${n.title}"', null);
      case 'revert':
        final g = job()!;
        return (planner.revert(g) ? 'Undid the last change to "${g.title}"' : 'No earlier version of "${g.title}"', null);
      case 'edit_skill':
        final name = (a['skill'] ?? '').toString();
        final sk = store.skillByName(name);
        if (sk == null) return ('No skill called "$name"', null);
        await _editSkill(sk, (a['change'] ?? '').toString());
        return ('Updated the skill "${sk.name}"', null);
      case 'rethink':
        final g = job()!;
        rethink(g);
        return ('Opened a thought about "${g.title}"', null);
      case 'rename':
        final g = job()!;
        final title = (a['title'] ?? '').toString().trim();
        if (title.isNotEmpty) g.root.title = title;
        store.changed();
        return ('Renamed to "$title"', null);
      case 'delete':
        final g = job()!;
        final copy = TaskGraph.fromJson(jsonDecode(jsonEncode(g.toJson())));
        store.deleteGraph(g);
        _undo = () => store.addGraph(copy);
        return ('Deleted "${g.title}"', null);
      case 'write_skill':
        final s = await planner.writeSkill((a['description'] ?? '').toString());
        if (thought != null) thought.messages.lastOrNull?.skillId = s.id;
        return ('Wrote the skill "${s.name}" (test it in Run › Skills)', null);
      case 'new_thought':
        final t = store.newThought((a['title'] ?? 'New thought').toString());
        store.selectThought(t);
        tabIndex.value = 0;
        return (null, null);
    }
    return (null, null);
  }

  /// Details the summary leaves out, for the AI's "look" action. Kept short.
  String lookText(Map<String, dynamic> a) {
    String clip(String x, int max) => x.length <= max ? x : '${x.substring(0, max)}…';
    final skillName = (a['skill'] ?? '').toString();
    if (skillName.isNotEmpty) {
      final sk = store.skillByName(skillName);
      if (sk == null) return 'No skill called "$skillName".';
      return 'SKILL "${sk.name}" (${sk.builtIn ? 'built-in' : 'yours'}, ${sk.testStatus}, v${sk.version})\n'
          'Description: ${sk.description}\nInstructions: ${clip(sk.instructions, 1500)}'
          '${sk.params.isEmpty ? '' : '\nParameters: ${sk.params}'}';
    }
    final id = (a['job'] ?? '').toString();
    final g = store.graphOf(id) ??
        store.graphs.where((x) => x.title.toLowerCase() == id.toLowerCase()).firstOrNull ??
        store.graphOf(AppFocus.graphId.value);
    if (g == null) return 'No job "$id".';
    final tid = (a['task'] ?? '').toString();
    final one = g.nodes[tid] ?? g.nodes.values.where((n) => n.title.toLowerCase() == tid.toLowerCase()).firstOrNull;
    final b = StringBuffer('JOB ${g.id} "${g.title}"\n');
    for (final n in one == null ? g.ordered() : [one]) {
      final skill = n.skillIds.map((x) => store.skillOf(x)?.name).whereType<String>().join(', ');
      b.writeln('${'  ' * g.depthOf(n)}- ${n.id} "${n.title}" (${C.statusLabel(n.status).toLowerCase()})'
          '${skill.isEmpty ? '' : ' [$skill]'}${n.needsApproval ? ' asks first' : ''}');
      if (n.instructions.isNotEmpty) b.writeln('    instructions: ${clip(n.instructions, one == null ? 200 : 800)}');
      if (n.output.isNotEmpty) b.writeln('    output: ${clip(n.output, one == null ? 400 : 2500)}');
      if (one != null && n.logs.isNotEmpty) {
        b.writeln('    recent log:');
        for (final l in n.logs.reversed.take(8).toList().reversed) {
          b.writeln('      ${l.error ? '! ' : ''}${clip(l.text, 200)}');
        }
      }
    }
    return clip(b.toString(), 6000);
  }

  /// Rewrites a skill's description and instructions as asked.
  Future<void> _editSkill(Skill sk, String change) async {
    final raw = await ai.complete(
      system: 'You improve a skill (instructions an AI agent follows). '
          'Reply with ONLY JSON: {"name":"...","description":"...","instructions":"..."}',
      turns: [
        AiTurn(true,
            'Skill: ${jsonEncode({'name': sk.name, 'description': sk.description, 'instructions': sk.instructions})}\nChange: $change')
      ],
    );
    final j = Planner.extractJson(raw);
    if (j == null) throw Exception('could not change the skill');
    if (!sk.builtIn && (j['name'] ?? '').toString().trim().isNotEmpty) sk.name = j['name'].toString().trim();
    if (j['description'] != null) sk.description = j['description'].toString();
    if (j['instructions'] != null) sk.instructions = j['instructions'].toString();
    sk.version++;
    sk.testStatus = 'untested';
    store.changed();
  }

  /// Runs all of [day]'s jobs as ONE tree: a root for the day, each job (with
  /// all its own levels) as a branch, in time order. Results are copied back to
  /// the original jobs when it finishes. Returns a short note.
  String runDay(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    final jobs = store.graphs.where((g) => g.schedule?.occursOn(d) == true && !agent.isRunning(g) && !_isDayRun(g)).toList()
      ..sort((a, b) =>
          (a.schedule!.next.hour * 60 + a.schedule!.next.minute).compareTo(b.schedule!.next.hour * 60 + b.schedule!.next.minute));
    if (jobs.isEmpty) return 'No jobs on ${fmtDate(d)}';

    final title = 'All jobs · ${fmtDate(d)}';
    for (final old in store.graphs.where((g) => g.title == title && !agent.isRunning(g)).toList()) {
      store.deleteGraph(old);
    }
    final root = TaskNode(
        title: title,
        instructions: 'Run each of these jobs in order and sum up how they went: ${jobs.map((g) => g.title).join('; ')}');
    final day0 = TaskGraph(rootId: root.id, nodes: {root.id: root});
    final maps = <TaskGraph, Map<String, String>>{}; // original job → (original node id → copy id)
    for (final g in jobs) {
      final map = <String, String>{};
      void copy(TaskNode n, TaskNode parent) {
        final c = TaskNode(
          title: n.id == g.rootId ? '${fmtTime(g.schedule!.next)} ${n.title}' : n.title,
          instructions: n.instructions,
          parentId: parent.id,
          skillIds: List.of(n.skillIds),
          needsApproval: n.needsApproval,
          retries: n.retries,
        );
        day0.nodes[c.id] = c;
        parent.childIds.add(c.id);
        map[n.id] = c.id;
        for (final k in g.children(n)) {
          copy(k, c);
        }
      }

      copy(g.root, root);
      maps[g] = map;
      // Ran now, so the scheduler won't start it again later today.
      final s = g.schedule!;
      if (!s.next.isBefore(DateTime(d.year, d.month, d.day)) && s.next.isBefore(DateTime(d.year, d.month, d.day + 1))) {
        s.lastRun = DateTime.now();
        s.advance(DateTime.now().isAfter(s.next) ? DateTime.now() : s.next);
      }
    }
    store.addGraph(day0);
    AppFocus.graphId.value = day0.id;
    AppFocus.nodeId.value = null;
    tabIndex.value = 2;
    agent.run(day0).then((_) {
      // Copy each branch's results back to its own job (status, output, logs, last run).
      for (final e in maps.entries) {
        final g = e.key;
        for (final m in e.value.entries) {
          final from = day0.nodes[m.value];
          final to = g.nodes[m.key];
          if (from == null || to == null) continue;
          to
            ..status = from.status
            ..output = from.output
            ..startedAt = from.startedAt
            ..finishedAt = from.finishedAt
            ..logs.addAll(from.logs);
        }
        final r = day0.nodes[e.value[g.rootId]];
        g.lastRunAt = day0.lastRunAt;
        g.lastRunResult = switch (r?.status) {
          TaskStatus.done => 'done',
          TaskStatus.failed => 'failed',
          _ => 'stopped',
        };
      }
      store.changed();
    });
    return 'Running ${jobs.length} job${jobs.length == 1 ? '' : 's'} for ${fmtDate(d)} as one tree';
  }

  static bool _isDayRun(TaskGraph g) => g.root.title.startsWith('All jobs · ');

  bool _runNow = false;
  String _lastAsk = '';
  VoidCallback? _undo;
  bool get canUndo => _undo != null;
  void undo() {
    _undo?.call();
    _undo = null;
    notifyListeners();
  }

  /// Opens (or starts) the thought for a job, with the job written out, in Think.
  void rethink(TaskGraph g) {
    var t = store.thoughts.where((x) => x.id == g.thoughtId).firstOrNull;
    if (t == null) {
      t = store.newThought('Rethink: ${g.title}');
      g.thoughtId = t.id;
      final steps = g.ordered().skip(1).map((n) => '${'  ' * (g.depthOf(n) - 1)}• ${n.title}').join('\n');
      t.messages.add(ChatMsg('ai',
          'Let\'s rethink "${g.title}". It has these steps now:\n$steps\n\nWhat should change? More or fewer steps, different ones, another time?',
          graphId: g.id));
    }
    store.selectThought(t);
    AppFocus.graphId.value = g.id;
    tabIndex.value = 0;
    store.changed();
  }

  static Repeat _repeat(dynamic r) => switch (r?.toString()) {
        'daily' => Repeat.daily,
        'weekly' => Repeat.weekly,
        'monthly' => Repeat.monthly,
        'yearly' => Repeat.yearly,
        _ => Repeat.once,
      };

  static DateTime? _parseWhen(dynamic v) {
    final s = (v ?? '').toString().trim();
    if (s.isEmpty) return null;
    return DateTime.tryParse(s.replaceFirst(' ', 'T'));
  }

  static String _titleFrom(String s) {
    final w = s.split(RegExp(r'\s+'));
    final t = w.take(6).join(' ');
    return w.length > 6 ? '$t…' : t;
  }
}

String fmtDateTime(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${wd[d.weekday - 1]} ${d.day} ${m[d.month - 1]}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
