import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app.dart';
import '../models.dart';

/// A friendly emoji for a skill (by tool type, falling back to its name).
String skillEmoji(Skill? s) {
  if (s == null) return '✨';
  final t = s.type;
  const byType = {
    'web_search': '🔎',
    'find_support_email': '📇',
    'web_read': '🌐',
    'wikipedia': '📚',
    'weather': '🌦️',
    'currency': '💱',
    'rss': '📰',
    'location': '📍',
    'open_maps': '🗺️',
    'directions': '🧭',
    'compose_email': '✉️',
    'read_email': '📬',
    'send_sms': '💬',
    'call': '📞',
    'add_calendar': '📅',
    'share': '📤',
    'open_url': '🔗',
    'copy_clipboard': '📋',
    'read_clipboard': '📋',
    'save_note': '📝',
    'read_notes': '🗒️',
    'datetime': '⏰',
    'calculator': '🧮',
  };
  if (byType[t] != null) return byType[t]!;
  final n = s.name.toLowerCase();
  if (n.contains('write') || n.contains('draft')) return '✍️';
  if (n.contains('summar')) return '🧾';
  if (n.contains('plan')) return '🗂️';
  if (n.contains('code')) return '💻';
  if (n.contains('translat')) return '🈯';
  return '🧠';
}

String nodeEmoji(TaskNode n) {
  if (n.kind == TaskKind.root) return '🎯';
  if (n.skillIds.isNotEmpty) return skillEmoji(store.skillOf(n.skillIds.first));
  return n.kind == TaskKind.node ? '📦' : '✨';
}

/// One task's subtasks as a DAG of constraints (an arrow = "needs this first").
///
/// * Tap a task that has subtasks to open its own DAG; ‹ goes back up.
/// * ⤢ shows every level at once (subtasks drawn inside their task).
/// * Left-to-right (default) or top-to-bottom; the height is fixed and the
///   graph scrolls sideways, starting at the first steps.
/// * While a job runs it follows the running step; go back up to see the
///   overall progress, "Live" jumps back to it.
class GraphView extends StatefulWidget {
  final TaskGraph graph;
  final String? selectedId;

  /// Tap on a task without subtasks.
  final ValueChanged<TaskNode>? onTap;

  /// Long-press on any task (details / edit).
  final ValueChanged<TaskNode>? onOpen;
  final bool live;

  /// Height of the whole graph area (toolbar included).
  final double maxHeight;

  /// When set, a small ✎ button at the bottom left (mirrors ◎ on the right).
  final VoidCallback? onEdit;

  const GraphView({
    super.key,
    required this.graph,
    this.selectedId,
    this.onTap,
    this.onOpen,
    this.live = false,
    this.maxHeight = 420,
    this.onEdit,
  });

  static const nodeW = 176.0;
  static const nodeH = 66.0;
  static const gapMain = 52.0; // between columns of the DAG
  static const gapCross = 14.0; // between tasks in a column
  static const groupPad = 12.0;
  static const groupHead = 36.0;
  static const margin = 18.0;
  static const bar = 40.0;

  /// Left-to-right (true) or top-to-bottom; remembered on the phone.
  static final leftToRight = ValueNotifier<bool>(true);
  static bool _loaded = false;

  @override
  State<GraphView> createState() => _GraphViewState();
}

class _Item {
  final TaskNode n;
  final Rect r;
  final bool group;
  final int depth;
  _Item(this.n, this.r, this.group, this.depth);
}

class _Edge {
  final Rect from, to;
  final TaskNode dep, task;
  _Edge(this.from, this.to, this.dep, this.task);
}

class _GraphViewState extends State<GraphView> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  List<String> _path = []; // root … focused task
  bool _expandAll = false;
  bool _follow = true; // follow the running step while live
  bool _forward = true; // direction of the last move (for the slide)
  TransformationController _tc = TransformationController();
  Matrix4 _home = Matrix4.identity();
  String _fitKey = '';

  TaskGraph get g => widget.graph;
  bool get ltr => GraphView.leftToRight.value;

  @override
  void initState() {
    super.initState();
    if (!GraphView._loaded) {
      GraphView._loaded = true;
      SharedPreferences.getInstance().then((p) {
        final v = p.getBool('graph_ltr');
        if (v != null) GraphView.leftToRight.value = v;
      });
    }
    GraphView.leftToRight.addListener(_relayout);
  }

  @override
  void didUpdateWidget(GraphView old) {
    super.didUpdateWidget(old);
    if (old.graph.id != widget.graph.id) {
      _path = [];
      _follow = true;
    }
  }

  @override
  void dispose() {
    GraphView.leftToRight.removeListener(_relayout);
    _pulse.dispose();
    final tc = _tc;
    Future.delayed(const Duration(milliseconds: 600), tc.dispose);
    super.dispose();
  }

  void _relayout() {
    if (mounted) setState(() {});
  }

  // ---------------- navigation ----------------

  TaskNode get _focus {
    while (_path.isNotEmpty && g.nodes[_path.last] == null) {
      _path.removeLast();
    }
    if (_path.isEmpty || _path.first != g.rootId) _path = [g.rootId];
    return g.nodes[_path.last]!;
  }

  List<String> _chain(TaskNode n) {
    final out = <String>[];
    TaskNode? x = n;
    while (x != null) {
      out.insert(0, x.id);
      x = g.nodes[x.parentId];
    }
    return out;
  }

  void _open(TaskNode n) => setState(() {
        _follow = false;
        _forward = true;
        _path = _chain(n);
      });

  void _back() => setState(() {
        _follow = false;
        _forward = false;
        if (_path.length > 1) _path.removeLast();
      });

  /// The step that needs attention while running (stuck › approval › current).
  TaskNode? get _active {
    if (!widget.live) return null;
    final r = agent.runOf(g);
    if (r == null) return null;
    return agent.stuckNode(g) ?? g.nodes[r.approvalNodeId] ?? g.nodes[r.currentNodeId];
  }

  // ---------------- status shown ----------------

  /// A task's status as drawn: a task with subtasks takes the most urgent
  /// status of what runs inside it.
  TaskStatus _shown(TaskNode n) {
    if (!widget.live) return TaskStatus.idle;
    final s = n.status;
    if (n.childIds.isEmpty || s != TaskStatus.idle && s != TaskStatus.waiting) return s;
    final inside = g.subtree(n).skip(1).map((x) => x.status).toSet();
    if (inside.contains(TaskStatus.failed)) return TaskStatus.failed;
    if (inside.contains(TaskStatus.needsApproval)) return TaskStatus.needsApproval;
    if (inside.contains(TaskStatus.running)) return TaskStatus.running;
    return s;
  }

  // ---------------- layout ----------------

  final Map<String, Size> _blockCache = {};

  bool _asGroup(TaskNode k, int depth) => _expandAll && k.childIds.isNotEmpty && depth < 6;

  Size _itemSize(TaskNode k, int depth) {
    if (!_asGroup(k, depth)) return const Size(GraphView.nodeW, GraphView.nodeH);
    final b = _block(k, depth + 1);
    return Size(b.width + GraphView.groupPad * 2, b.height + GraphView.groupPad * 2 + GraphView.groupHead);
  }

  /// Size of [p]'s children laid out as a DAG.
  Size _block(TaskNode p, int depth) => _blockCache.putIfAbsent('${p.id}@$depth', () {
        final cols = _columns(p);
        double main = 0, cross = 0;
        for (final col in cols) {
          double cm = 0, cc = 0;
          for (final k in col) {
            final sz = _itemSize(k, depth);
            cm = math.max(cm, ltr ? sz.width : sz.height);
            cc += (ltr ? sz.height : sz.width);
          }
          cc += GraphView.gapCross * (col.length - 1);
          main += cm;
          cross = math.max(cross, cc);
        }
        main += GraphView.gapMain * math.max(0, cols.length - 1);
        return ltr ? Size(main, cross) : Size(cross, main);
      });

  List<List<TaskNode>> _columns(TaskNode p) {
    final layers = g.layersOf(p);
    if (layers.isEmpty) return const [];
    final n = layers.values.reduce(math.max) + 1;
    final cols = List.generate(n, (_) => <TaskNode>[]);
    for (final k in g.runOrder(p)) {
      cols[layers[k.id]!].add(k);
    }
    return cols.where((c) => c.isNotEmpty).toList();
  }

  void _place(TaskNode p, Offset origin, int depth, List<_Item> items, List<_Edge> edges) {
    final block = _block(p, depth);
    final blockCross = ltr ? block.height : block.width;
    final rects = <String, Rect>{};
    double main = 0;
    for (final col in _columns(p)) {
      final sizes = [for (final k in col) _itemSize(k, depth)];
      final cm = sizes.map((z) => ltr ? z.width : z.height).reduce(math.max);
      final cc = sizes.map((z) => ltr ? z.height : z.width).reduce((a, b) => a + b) + GraphView.gapCross * (col.length - 1);
      var cross = (blockCross - cc) / 2;
      for (var i = 0; i < col.length; i++) {
        final k = col[i], z = sizes[i];
        final along = main + (cm - (ltr ? z.width : z.height)) / 2;
        final r = ltr
            ? Rect.fromLTWH(origin.dx + along, origin.dy + cross, z.width, z.height)
            : Rect.fromLTWH(origin.dx + cross, origin.dy + along, z.width, z.height);
        rects[k.id] = r;
        final group = _asGroup(k, depth);
        items.add(_Item(k, r, group, depth));
        if (group) {
          _place(k, r.topLeft + const Offset(GraphView.groupPad, GraphView.groupPad + GraphView.groupHead), depth + 1, items,
              edges);
        }
        cross += (ltr ? z.height : z.width) + GraphView.gapCross;
      }
      main += cm + GraphView.gapMain;
    }
    for (final k in g.children(p)) {
      for (final d in g.depsOf(k)) {
        if (rects[d.id] != null && rects[k.id] != null) edges.add(_Edge(rects[d.id]!, rects[k.id]!, d, k));
      }
    }
  }

  // ---------------- build ----------------

  @override
  Widget build(BuildContext context) {
    // Follow the running step: show the DAG it is in.
    final act = _active;
    if (widget.live && _follow && !_expandAll && act != null) {
      final target = g.nodes[act.parentId] ?? act;
      if (_path.isEmpty || _path.last != target.id) {
        _forward = _path.length <= _chain(target).length;
        _path = _chain(target);
      }
    }
    final focus = _focus;
    final running = widget.live && agent.isRunning(g);
    final anyActive = widget.live &&
        g.nodes.values.any((n) => n.status == TaskStatus.running || n.status == TaskStatus.needsApproval);
    if (anyActive && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!anyActive && _pulse.isAnimating) {
      _pulse.stop();
    }

    final leaves = g.leavesUnder(focus);
    final done = leaves.where((n) => n.status == TaskStatus.done).length;

    return SizedBox(
      height: widget.maxHeight,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: C.canvas,
          child: Column(children: [
            _toolbar(focus, done, leaves.length, running),
            Expanded(child: LayoutBuilder(builder: (context, box) => _canvas(focus, box.biggest))),
          ]),
        ),
      ),
    );
  }

  Widget _toolbar(TaskNode focus, int done, int total, bool running) {
    final crumbs = _path.map((id) => g.nodes[id]?.title ?? '').toList();
    Widget icon(IconData i, String tip, VoidCallback onTap, {Color? color}) => IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          padding: EdgeInsets.zero,
          iconSize: 18,
          icon: Icon(i, color: color ?? C.muted),
          onPressed: onTap,
        );
    return SizedBox(
      height: GraphView.bar,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: _path.length > 1
                ? icon(Icons.arrow_back_ios_new, 'Back to "${crumbs[crumbs.length - 2]}"', _back, color: C.text)
                : const SizedBox(width: 8),
          ),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                if (crumbs.length > 1)
                  TextSpan(
                      text: '${crumbs.length > 2 ? '… › ' : ''}${crumbs[crumbs.length - 2]} › ',
                      style: TextStyle(color: C.muted)),
                TextSpan(text: crumbs.last, style: TextStyle(color: C.text, fontWeight: FontWeight.w600)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          if (widget.live && total > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text('$done/$total', style: TextStyle(fontSize: 12, color: done == total ? C.ok : C.muted)),
            ),
          if (running && !_follow)
            TextButton.icon(
              style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact, foregroundColor: C.amberText, padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: () => setState(() {
                _follow = true;
                _forward = true;
              }),
              icon: const Icon(Icons.fiber_manual_record, size: 10),
              label: const Text('Live', style: TextStyle(fontSize: 12)),
            ),
          icon(_expandAll ? Icons.unfold_less : Icons.unfold_more, _expandAll ? 'Collapse steps' : 'Show all steps',
              () => setState(() => _expandAll = !_expandAll),
              color: _expandAll ? C.accent : null),
          icon(ltr ? Icons.swap_vert : Icons.swap_horiz, ltr ? 'Top to bottom' : 'Left to right', () {
            GraphView.leftToRight.value = !ltr;
            SharedPreferences.getInstance().then((p) => p.setBool('graph_ltr', GraphView.leftToRight.value));
          }),
        ]),
      ),
    );
  }

  Widget _canvas(TaskNode focus, Size view) {
    _blockCache.clear();
    final items = <_Item>[];
    final edges = <_Edge>[];
    final block = _block(focus, 0);
    _place(focus, const Offset(GraphView.margin, GraphView.margin), 0, items, edges);
    final content = Size(block.width + GraphView.margin * 2, block.height + GraphView.margin * 2 + 16);

    // Fit the fixed height (left-to-right) or the width (top-to-bottom); never
    // blow up past 100 %. The rest scrolls, starting at the first steps.
    final fit = ltr ? view.height / content.height : view.width / content.width;
    final scale = fit.clamp(0.45, 1.0).toDouble();
    final childW = math.max(content.width, view.width / scale);
    final childH = math.max(content.height, view.height / scale);
    final dx = (childW - content.width) / 2;
    final dy = (childH - content.height) / 2;

    final viewKey = '${focus.id}:$_expandAll:$ltr';
    final shape = Object.hashAll([for (final it in items) Object.hash(it.n.id, it.r.left.round(), it.r.top.round())]);
    final fitKey = '$viewKey:$shape:${view.width.round()}x${view.height.round()}';
    if (fitKey != _fitKey) {
      _fitKey = fitKey;
      _home = Matrix4.diagonal3Values(scale, scale, 1);
      final old = _tc;
      _tc = TransformationController(_home.clone());
      Future.delayed(const Duration(milliseconds: 600), old.dispose);
    }

    final empty = items.isEmpty;
    final canvas = SizedBox.fromSize(
      key: ValueKey(viewKey),
      size: view,
      child: Stack(children: [
        Positioned.fill(child: CustomPaint(painter: _DotsPainter(C.canvas, C.canvasDot))),
        if (empty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('"${focus.title}" has no subtasks.\nIt is a single step.',
                  textAlign: TextAlign.center, style: TextStyle(color: C.muted)),
            ),
          )
        else
          InteractiveViewer(
            transformationController: _tc,
            constrained: false,
            minScale: scale,
            maxScale: math.max(2.5, scale * 3),
            boundaryMargin: EdgeInsets.zero,
            child: SizedBox(
              width: childW,
              height: childH,
              child: Stack(children: [
                Positioned(
                  left: dx,
                  top: dy,
                  width: content.width,
                  height: content.height,
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, _) => Stack(clipBehavior: Clip.none, children: [
                      for (final it in items.where((i) => i.group).toList()..sort((a, b) => a.depth.compareTo(b.depth)))
                        Positioned.fromRect(rect: it.r, child: _groupBox(it)),
                      Positioned.fill(
                        child: CustomPaint(painter: _EdgePainter(edges, ltr, _pulse.value, _shown)),
                      ),
                      for (final it in items.where((i) => !i.group))
                        Positioned.fromRect(rect: it.r, child: _card(it.n)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        Positioned(
          right: 4,
          bottom: 4,
          child: _roundButton(Icons.center_focus_strong_outlined, 'Recentre', () => _tc.value = _home.clone()),
        ),
        if (widget.onEdit != null)
          Positioned(left: 4, bottom: 4, child: _roundButton(Icons.edit_outlined, 'Edit task', widget.onEdit!)),
      ]),
    );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, a) {
        final incoming = child.key == ValueKey(viewKey);
        final from = Offset((_forward == incoming ? 1 : -1) * 0.06, 0);
        return FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: from, end: Offset.zero).animate(a), child: child),
        );
      },
      child: canvas,
    );
  }

  Widget _roundButton(IconData icon, String tip, VoidCallback onTap) => Material(
        color: C.surface2.withValues(alpha: 0.92),
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tip,
          iconSize: 16,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          icon: Icon(icon, color: C.muted),
          onPressed: onTap,
        ),
      );

  // ---------------- a task with its subtasks drawn inside (⤢ mode) ----------------

  Widget _groupBox(_Item it) {
    final n = it.n;
    final s = _shown(n);
    final (tint, _) = _colors(n, s);
    final active = s == TaskStatus.running || s == TaskStatus.needsApproval;
    final leaves = g.leavesUnder(n);
    final done = leaves.where((x) => x.status == TaskStatus.done).length;
    return GestureDetector(
      onTap: () => _open(n),
      onLongPress: widget.onOpen == null ? null : () => widget.onOpen!(n),
      child: Container(
        decoration: BoxDecoration(
          color: Color.alphaBlend(tint.withValues(alpha: 0.06), C.surface2.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: active ? C.amber.withValues(alpha: 0.5 + 0.5 * math.sin(_pulse.value * math.pi)) : tint.withValues(alpha: 0.45),
              width: active ? 2 : 1.2),
        ),
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: GraphView.groupHead,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 0),
            child: Row(children: [
              Text(nodeEmoji(n), style: const TextStyle(fontSize: 15)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(n.title,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: C.text)),
              ),
              Text(widget.live ? '$done/${leaves.length}' : '${n.childIds.length} steps',
                  style: TextStyle(fontSize: 11.5, color: C.muted)),
              Icon(Icons.chevron_right, size: 18, color: C.muted),
            ]),
          ),
        ),
      ),
    );
  }

  // ---------------- one task card ----------------

  (Color, Color) _colors(TaskNode n, TaskStatus s) {
    final hue = _soft[n.id.hashCode.abs() % _soft.length];
    return switch (s) {
      TaskStatus.done => (C.ok, C.ok),
      TaskStatus.failed => (C.bad, C.bad),
      TaskStatus.running || TaskStatus.needsApproval => (C.amber, C.amber),
      TaskStatus.skipped => (C.muted, C.border),
      _ => (hue, hue.withValues(alpha: 0.6)),
    };
  }

  Widget _card(TaskNode n) {
    final s = _shown(n);
    final (tint, edge) = _colors(n, s);
    final parent = n.childIds.isNotEmpty;
    final active = s == TaskStatus.running || s == TaskStatus.needsApproval;
    final selected = n.id == widget.selectedId;
    final glow = active ? 6 + 10 * math.sin(_pulse.value * math.pi) : (selected ? 10.0 : 0.0);
    final leaves = parent ? g.leavesUnder(n) : const <TaskNode>[];
    final done = leaves.where((x) => x.status == TaskStatus.done).length;
    final isStuck = agent.stuckNode(g)?.id == n.id;

    final sub = switch (s) {
      TaskStatus.running => parent ? 'Working · $done/${leaves.length}' : 'Working…',
      TaskStatus.needsApproval => 'Needs your OK ✋',
      TaskStatus.done => 'Done',
      TaskStatus.failed => isStuck || !parent ? 'Stuck — tap to fix' : 'Has a stuck step',
      TaskStatus.skipped => 'Skipped',
      TaskStatus.waiting => 'Up next',
      _ => parent
          ? '${n.childIds.length} subtasks ›'
          : (n.skillIds.isEmpty
              ? 'Think it through'
              : n.skillIds.map((id) => store.skillOf(id)?.name ?? '').where((x) => x.isNotEmpty).take(2).join(' + ')),
    };
    final radius = BorderRadius.circular(16);
    final face = AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        color: Color.alphaBlend(tint.withValues(alpha: 0.13), C.surface),
        borderRadius: radius,
        border: Border.all(color: selected ? C.accent : edge, width: selected || active ? 2 : 1.2),
        boxShadow: [
          if (glow > 0) BoxShadow(color: (selected && !active ? C.accent : tint).withValues(alpha: 0.4), blurRadius: glow, spreadRadius: 1),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: parent ? () => _open(n) : (widget.onTap == null ? null : () => widget.onTap!(n)),
          onLongPress: widget.onOpen == null ? null : () => widget.onOpen!(n),
          child: Stack(clipBehavior: Clip.none, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: tint.withValues(alpha: 0.2)),
                  child: parent && widget.live && leaves.isNotEmpty && s != TaskStatus.done
                      ? Stack(alignment: Alignment.center, children: [
                          SizedBox(
                            width: 34,
                            height: 34,
                            child: CircularProgressIndicator(
                                value: done / leaves.length, strokeWidth: 3, color: C.ok, backgroundColor: C.border),
                          ),
                          Text(nodeEmoji(n), style: const TextStyle(fontSize: 15)),
                        ])
                      : Text(nodeEmoji(n), style: const TextStyle(fontSize: 17)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, height: 1.15, color: C.text)),
                    const SizedBox(height: 2),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: s == TaskStatus.idle ? (parent ? C.accent : C.muted) : tint)),
                  ]),
                ),
              ]),
            ),
            if (s == TaskStatus.done)
              Positioned(
                right: -6,
                top: -6,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: C.ok),
                  child: Icon(Icons.check, size: 14, color: C.bg),
                ),
              ),
            if (n.needsApproval && s != TaskStatus.done)
              const Positioned(right: -4, top: -8, child: Text('✋', style: TextStyle(fontSize: 14))),
          ]),
        ),
      ),
    );
    if (!parent) return face;
    // A task with subtasks looks like a small stack of cards.
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: 5,
        top: 5,
        right: -5,
        bottom: -5,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Color.alphaBlend(tint.withValues(alpha: 0.06), C.surface),
            borderRadius: radius,
            border: Border.all(color: edge.withValues(alpha: 0.5)),
          ),
        ),
      ),
      Positioned.fill(child: face),
    ]);
  }
}

const _soft = [Color(0xFF8FA8FF), Color(0xFFC9B6FF), Color(0xFF7ED3B2), Color(0xFFF8C76B), Color(0xFFFF9EB5), Color(0xFF7CC8F2)];

// ---------------- painters ----------------

class _DotsPainter extends CustomPainter {
  final Color bg, dot;
  _DotsPainter(this.bg, this.dot);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final p = Paint()..color = dot;
    for (double x = 10; x < size.width; x += 22) {
      for (double y = 10; y < size.height; y += 22) {
        canvas.drawCircle(Offset(x, y), 1.1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotsPainter old) => old.bg != bg || old.dot != dot;
}

/// Arrows from a task to the tasks that wait for it.
class _EdgePainter extends CustomPainter {
  final List<_Edge> edges;
  final bool ltr;
  final double t;
  final TaskStatus Function(TaskNode) shown;
  _EdgePainter(this.edges, this.ltr, this.t, this.shown);

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final a = ltr ? e.from.centerRight : e.from.bottomCenter;
      final b = ltr ? e.to.centerLeft : e.to.topCenter;
      final path = Path()..moveTo(a.dx, a.dy);
      if (ltr) {
        final mx = (a.dx + b.dx) / 2;
        path.cubicTo(mx, a.dy, mx, b.dy, b.dx - 6, b.dy);
      } else {
        final my = (a.dy + b.dy) / 2;
        path.cubicTo(a.dx, my, b.dx, my, b.dx, b.dy - 6);
      }
      final ts = shown(e.task);
      final active = ts == TaskStatus.running || ts == TaskStatus.needsApproval;
      final depDone = shown(e.dep) == TaskStatus.done;
      final color = active
          ? C.amber
          : ts == TaskStatus.failed
              ? C.bad.withValues(alpha: 0.7)
              : depDone
                  ? C.ok.withValues(alpha: 0.75)
                  : C.edge;
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = active ? 2.6 : 2);
      // Sparks travelling into a running task.
      if (active) {
        for (final m in path.computeMetrics()) {
          for (var k = 0; k < 3; k++) {
            final tan = m.getTangentForOffset(m.length * ((t + k / 3) % 1.0));
            if (tan != null) canvas.drawCircle(tan.position, 3.2, Paint()..color = C.amberText);
          }
        }
      }
      // Arrow head.
      final tip = b;
      final head = Path();
      if (ltr) {
        head
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(tip.dx - 8, tip.dy - 5)
          ..lineTo(tip.dx - 8, tip.dy + 5)
          ..close();
      } else {
        head
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(tip.dx - 5, tip.dy - 8)
          ..lineTo(tip.dx + 5, tip.dy - 8)
          ..close();
      }
      canvas.drawPath(head, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _EdgePainter old) => true;
}
