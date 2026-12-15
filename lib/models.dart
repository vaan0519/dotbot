// Data model for DotBot: thoughts (chats), skills, task graphs (DAGs) and schedules.

int _seq = 0;
String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';

enum TaskKind { root, node, leaf }

enum TaskStatus { idle, waiting, running, needsApproval, done, failed, skipped }

enum Repeat { once, daily, weekly, monthly, yearly }

T _enum<T extends Enum>(List<T> values, dynamic name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

class LogLine {
  final DateTime at;
  final String text;
  final bool error;
  LogLine(this.text, {this.error = false, DateTime? at}) : at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {'at': at.toIso8601String(), 't': text, 'e': error};
  factory LogLine.fromJson(Map<String, dynamic> j) =>
      LogLine(j['t'] ?? '', error: j['e'] == true, at: DateTime.tryParse(j['at'] ?? ''));
}

/// A skill is something the agent knows how to do. Prompt skills are written
/// in plain language (by the user or by the AI); built-in ones run code.
class Skill {
  String id;
  String name;
  String description;
  String instructions;

  /// 'prompt' (AI follows instructions) or a built-in tool id (see agent/tools.dart).
  String type;

  /// For tools: the parameters the AI fills in, one per line ("destination: where to go").
  String params;
  String category;
  bool builtIn;
  bool aiWritten;
  int version;

  /// 'untested' | 'passed' | 'failed'
  String testStatus;
  String lastTestOutput;
  String testInput;

  Skill({
    String? id,
    required this.name,
    this.description = '',
    this.instructions = '',
    this.type = 'prompt',
    this.params = '',
    this.category = 'AI',
    this.builtIn = false,
    this.aiWritten = false,
    this.version = 1,
    this.testStatus = 'untested',
    this.lastTestOutput = '',
    this.testInput = '',
  }) : id = id ?? newId();

  String get permissionLabel => switch (type) {
        'web_read' || 'web_search' || 'find_support_email' || 'wikipedia' || 'weather' || 'currency' || 'rss' => 'Internet',
        'location' => 'Location',
        'read_email' => 'Email (Gmail or IMAP)',
        'compose_email' => 'Opens Mail',
        'open_maps' || 'directions' => 'Opens Maps',
        'send_sms' => 'Opens Messages',
        'call' => 'Opens Phone',
        'add_calendar' => 'Opens Calendar',
        'share' || 'open_url' => 'Opens other apps',
        'copy_clipboard' || 'read_clipboard' => 'Clipboard',
        'save_note' || 'read_notes' => 'Phone storage',
        _ => 'No permissions',
      };

  /// Opens another app or acts for the user: runs should ask first.
  bool get isAction => const {
        'compose_email',
        'open_maps',
        'directions',
        'send_sms',
        'call',
        'add_calendar',
        'share',
        'open_url',
      }.contains(type);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'instructions': instructions,
        'type': type,
        'params': params,
        'category': category,
        'builtIn': builtIn,
        'aiWritten': aiWritten,
        'version': version,
        'testStatus': testStatus,
        'lastTestOutput': lastTestOutput,
        'testInput': testInput,
      };

  factory Skill.fromJson(Map<String, dynamic> j) => Skill(
        id: j['id'],
        name: j['name'] ?? 'Skill',
        description: j['description'] ?? '',
        instructions: j['instructions'] ?? '',
        type: j['type'] ?? 'prompt',
        params: j['params'] ?? '',
        category: j['category'] ?? 'AI',
        builtIn: j['builtIn'] == true,
        aiWritten: j['aiWritten'] == true,
        version: (j['version'] as num?)?.toInt() ?? 1,
        testStatus: j['testStatus'] ?? 'untested',
        lastTestOutput: j['lastTestOutput'] ?? '',
        testInput: j['testInput'] ?? '',
      );
}

class TaskNode {
  String id;
  String title;
  String instructions;
  String? parentId;
  List<String> childIds;
  List<String> skillIds;
  bool needsApproval;
  int retries;

  /// Sibling tasks that must finish before this one (the DAG's constraints).
  /// null = after the previous sibling (the default, a simple sequence);
  /// [] = can start right away.
  List<String>? after;

  // run state
  TaskStatus status;
  String output;
  List<LogLine> logs;
  DateTime? startedAt;
  DateTime? finishedAt;

  // testing
  String testInput;
  String lastTestOutput;
  String testStatus; // untested | passed | failed

  TaskNode({
    String? id,
    required this.title,
    this.instructions = '',
    this.parentId,
    List<String>? childIds,
    List<String>? skillIds,
    this.needsApproval = false,
    this.retries = 1,
    this.after,
    this.status = TaskStatus.idle,
    this.output = '',
    List<LogLine>? logs,
    this.startedAt,
    this.finishedAt,
    this.testInput = '',
    this.lastTestOutput = '',
    this.testStatus = 'untested',
  })  : id = id ?? newId(),
        childIds = childIds ?? [],
        skillIds = skillIds ?? [],
        logs = logs ?? [];

  TaskKind get kind => parentId == null ? TaskKind.root : (childIds.isEmpty ? TaskKind.leaf : TaskKind.node);

  void log(String text, {bool error = false}) {
    logs.add(LogLine(text, error: error));
    if (logs.length > 200) logs.removeRange(0, logs.length - 200);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'instructions': instructions,
        'parentId': parentId,
        'childIds': childIds,
        'skillIds': skillIds,
        'needsApproval': needsApproval,
        'retries': retries,
        if (after != null) 'after': after,
        'status': status.name,
        'output': output,
        'logs': logs.map((l) => l.toJson()).toList(),
        'startedAt': startedAt?.toIso8601String(),
        'finishedAt': finishedAt?.toIso8601String(),
        'testInput': testInput,
        'lastTestOutput': lastTestOutput,
        'testStatus': testStatus,
      };

  factory TaskNode.fromJson(Map<String, dynamic> j) => TaskNode(
        id: j['id'],
        title: j['title'] ?? 'Task',
        instructions: j['instructions'] ?? '',
        parentId: j['parentId'],
        childIds: List<String>.from(j['childIds'] ?? const []),
        skillIds: List<String>.from(j['skillIds'] ?? const []),
        needsApproval: j['needsApproval'] == true,
        retries: (j['retries'] as num?)?.toInt() ?? 1,
        after: j['after'] == null ? null : List<String>.from(j['after']),
        status: _enum(TaskStatus.values, j['status'], TaskStatus.idle),
        output: j['output'] ?? '',
        logs: ((j['logs'] as List?) ?? const []).map((e) => LogLine.fromJson(Map<String, dynamic>.from(e))).toList(),
        startedAt: DateTime.tryParse(j['startedAt'] ?? ''),
        finishedAt: DateTime.tryParse(j['finishedAt'] ?? ''),
        testInput: j['testInput'] ?? '',
        lastTestOutput: j['lastTestOutput'] ?? '',
        testStatus: j['testStatus'] ?? 'untested',
      );
}

class Schedule {
  bool enabled;
  DateTime next;
  Repeat repeat;
  DateTime? lastRun;

  /// Day of the month monthly/yearly runs aim for (so the 31st stays the 31st
  /// after a short month). Taken from [next] when not set.
  int? anchorDay;

  Schedule({this.enabled = true, required this.next, this.repeat = Repeat.once, this.lastRun, this.anchorDay});

  static int _daysIn(int y, int m) => DateTime(y, m + 1, 0).day;

  /// The date [months] months after [from], on [day] (or the month's last day).
  static DateTime _addMonths(DateTime from, int months, int day) {
    final y = from.year + (from.month - 1 + months) ~/ 12;
    final m = (from.month - 1 + months) % 12 + 1;
    final d = day > _daysIn(y, m) ? _daysIn(y, m) : day;
    return DateTime(y, m, d, from.hour, from.minute);
  }

  /// Moves [next] past [now] according to [repeat]. Returns false when a one-off schedule is used up.
  bool advance(DateTime now) {
    switch (repeat) {
      case Repeat.once:
        enabled = false;
        return false;
      case Repeat.daily:
        while (!next.isAfter(now)) {
          next = next.add(const Duration(days: 1));
        }
        return true;
      case Repeat.weekly:
        while (!next.isAfter(now)) {
          next = next.add(const Duration(days: 7));
        }
        return true;
      case Repeat.monthly:
      case Repeat.yearly:
        final day = anchorDay ??= next.day;
        final step = repeat == Repeat.monthly ? 1 : 12;
        while (!next.isAfter(now)) {
          next = _addMonths(next, step, day);
        }
        return true;
    }
  }

  bool occursOn(DateTime day) {
    if (!enabled) return false;
    final d = DateTime(day.year, day.month, day.day);
    final n = DateTime(next.year, next.month, next.day);
    if (d.isBefore(n)) return false;
    return switch (repeat) {
      Repeat.once => d == n,
      Repeat.daily => true,
      Repeat.weekly => d.difference(n).inDays % 7 == 0,
      Repeat.monthly => d.day == _clampDay(d, anchorDay ?? next.day),
      Repeat.yearly => d.month == next.month && d.day == _clampDay(d, anchorDay ?? next.day),
    };
  }

  static int _clampDay(DateTime d, int day) => day > _daysIn(d.year, d.month) ? _daysIn(d.year, d.month) : day;

  String get repeatLabel => switch (repeat) {
        Repeat.once => 'Once',
        Repeat.daily => 'Every day',
        Repeat.weekly => 'Every week',
        Repeat.monthly => 'Every month',
        Repeat.yearly => 'Every year',
      };

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'next': next.toIso8601String(),
        'repeat': repeat.name,
        'lastRun': lastRun?.toIso8601String(),
        if (anchorDay != null) 'anchorDay': anchorDay,
      };

  factory Schedule.fromJson(Map<String, dynamic> j) => Schedule(
        enabled: j['enabled'] != false,
        next: DateTime.tryParse(j['next'] ?? '') ?? DateTime.now(),
        repeat: _enum(Repeat.values, j['repeat'], Repeat.once),
        lastRun: DateTime.tryParse(j['lastRun'] ?? ''),
        anchorDay: (j['anchorDay'] as num?)?.toInt(),
      );
}

/// One agentic job: a root task and all its subtasks.
class TaskGraph {
  String id;
  String rootId;
  Map<String, TaskNode> nodes;
  Schedule? schedule;
  String? thoughtId;
  DateTime created;
  DateTime? lastRunAt;
  String lastRunResult; // '', 'done', 'failed', 'stopped'

  TaskGraph({
    String? id,
    required this.rootId,
    required this.nodes,
    this.schedule,
    this.thoughtId,
    DateTime? created,
    this.lastRunAt,
    this.lastRunResult = '',
  })  : id = id ?? newId(),
        created = created ?? DateTime.now();

  TaskNode get root => nodes[rootId]!;
  String get title => root.title;

  List<TaskNode> children(TaskNode n) => n.childIds.map((id) => nodes[id]).whereType<TaskNode>().toList();

  /// The sibling tasks [n] waits for (see [TaskNode.after]).
  List<TaskNode> depsOf(TaskNode n) {
    final p = nodes[n.parentId];
    if (p == null) return const [];
    if (n.after == null) {
      final i = p.childIds.indexOf(n.id);
      return i > 0 && nodes[p.childIds[i - 1]] != null ? [nodes[p.childIds[i - 1]]!] : const [];
    }
    return n.after!.where((id) => id != n.id && p.childIds.contains(id)).map((id) => nodes[id]!).toList();
  }

  /// [p]'s children in an order that respects their constraints
  /// (stable: keeps the listed order where it can; ignores cycles).
  List<TaskNode> runOrder(TaskNode p) {
    final kids = children(p);
    final done = <String>{};
    final out = <TaskNode>[];
    while (out.length < kids.length) {
      final next = kids.firstWhere(
        (k) => !done.contains(k.id) && depsOf(k).every((d) => done.contains(d.id)),
        orElse: () => kids.firstWhere((k) => !done.contains(k.id)), // cycle: just go on
      );
      done.add(next.id);
      out.add(next);
    }
    return out;
  }

  /// Column of each child in [p]'s DAG: 0 for tasks that can start right away,
  /// otherwise one more than the latest task they wait for.
  Map<String, int> layersOf(TaskNode p) {
    final layer = <String, int>{};
    for (final k in runOrder(p)) {
      final ds = depsOf(k);
      layer[k.id] = ds.isEmpty ? 0 : ds.map((d) => (layer[d.id] ?? 0) + 1).reduce((a, b) => a > b ? a : b);
    }
    return layer;
  }

  /// All leaf tasks under [n] (n itself if it is one).
  List<TaskNode> leavesUnder(TaskNode n) => subtree(n).where((x) => x.childIds.isEmpty).toList();

  /// Depth-first order, parents before children.
  List<TaskNode> ordered() {
    final out = <TaskNode>[];
    void walk(TaskNode n) {
      out.add(n);
      for (final c in children(n)) {
        walk(c);
      }
    }

    walk(root);
    return out;
  }

  int depthOf(TaskNode n) {
    var d = 0;
    var p = n.parentId;
    while (p != null) {
      d++;
      p = nodes[p]?.parentId;
    }
    return d;
  }

  List<TaskNode> subtree(TaskNode n) {
    final out = <TaskNode>[];
    void walk(TaskNode x) {
      out.add(x);
      for (final c in children(x)) {
        walk(c);
      }
    }

    walk(n);
    return out;
  }

  TaskNode addChild(TaskNode parent, String title, {String instructions = ''}) {
    final c = TaskNode(title: title, instructions: instructions, parentId: parent.id);
    nodes[c.id] = c;
    parent.childIds.add(c.id);
    return c;
  }

  void remove(TaskNode n) {
    if (n.id == rootId) return;
    for (final x in subtree(n)) {
      nodes.remove(x.id);
    }
    nodes[n.parentId]?.childIds.remove(n.id);
  }

  void move(TaskNode n, int delta) {
    final p = nodes[n.parentId];
    if (p == null) return;
    final i = p.childIds.indexOf(n.id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= p.childIds.length) return;
    p.childIds.removeAt(i);
    p.childIds.insert(j, n.id);
  }

  int get doneCount => nodes.values.where((n) => n.status == TaskStatus.done).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'rootId': rootId,
        'nodes': nodes.values.map((n) => n.toJson()).toList(),
        'schedule': schedule?.toJson(),
        'thoughtId': thoughtId,
        'created': created.toIso8601String(),
        'lastRunAt': lastRunAt?.toIso8601String(),
        'lastRunResult': lastRunResult,
      };

  factory TaskGraph.fromJson(Map<String, dynamic> j) {
    final nodes = <String, TaskNode>{};
    for (final e in (j['nodes'] as List? ?? const [])) {
      final n = TaskNode.fromJson(Map<String, dynamic>.from(e));
      nodes[n.id] = n;
    }
    return TaskGraph(
      id: j['id'],
      rootId: j['rootId'],
      nodes: nodes,
      schedule: j['schedule'] == null ? null : Schedule.fromJson(Map<String, dynamic>.from(j['schedule'])),
      thoughtId: j['thoughtId'],
      created: DateTime.tryParse(j['created'] ?? ''),
      lastRunAt: DateTime.tryParse(j['lastRunAt'] ?? ''),
      lastRunResult: j['lastRunResult'] ?? '',
    );
  }
}

class ChatMsg {
  final String role; // 'user' | 'ai'
  String text;
  String? graphId; // a task graph the AI proposed
  String? skillId; // a skill the AI wrote
  final DateTime at;

  ChatMsg(this.role, this.text, {this.graphId, this.skillId, DateTime? at}) : at = at ?? DateTime.now();

  bool get isUser => role == 'user';

  Map<String, dynamic> toJson() =>
      {'role': role, 'text': text, 'graphId': graphId, 'skillId': skillId, 'at': at.toIso8601String()};
  factory ChatMsg.fromJson(Map<String, dynamic> j) => ChatMsg(j['role'] ?? 'ai', j['text'] ?? '',
      graphId: j['graphId'], skillId: j['skillId'], at: DateTime.tryParse(j['at'] ?? ''));
}

/// A brainstorm conversation ("Think").
class Thought {
  String id;
  String title;
  List<ChatMsg> messages;
  DateTime updated;
  DateTime created;

  Thought({String? id, required this.title, List<ChatMsg>? messages, DateTime? updated, DateTime? created})
      : id = id ?? newId(),
        messages = messages ?? [],
        updated = updated ?? DateTime.now(),
        created = created ?? (messages != null && messages.isNotEmpty ? messages.first.at : (updated ?? DateTime.now()));

  /// Started or written in on [day].
  bool activeOn(DateTime day) {
    bool same(DateTime x) => x.year == day.year && x.month == day.month && x.day == day.day;
    return same(created) || messages.any((m) => same(m.at));
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'messages': messages.map((m) => m.toJson()).toList(),
        'updated': updated.toIso8601String(),
      };
  factory Thought.fromJson(Map<String, dynamic> j) => Thought(
        id: j['id'],
        title: j['title'] ?? 'Thought',
        messages: ((j['messages'] as List?) ?? const []).map((e) => ChatMsg.fromJson(Map<String, dynamic>.from(e))).toList(),
        updated: DateTime.tryParse(j['updated'] ?? ''),
        created: DateTime.tryParse(j['created'] ?? ''),
      );
}
