import 'dart:math' as math;

import 'package:flutter/material.dart';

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

/// The task graph as a playful bubble map: goal on top, steps below.
/// The area is exactly the size of the whole graph scaled to fit the screen width
/// (and [GraphView.maxHeight]); pinch to zoom in, drag to pan, ◎ to fit again.
class GraphView extends StatefulWidget {
  final TaskGraph graph;
  final String? selectedId;
  final ValueChanged<TaskNode>? onTap;
  final bool live;

  /// The tallest the graph area may get; it shrinks to fit the graph exactly.
  final double maxHeight;

  /// When set, a small ✎ button at the bottom left (mirrors ◎ on the right).
  final VoidCallback? onEdit;

  const GraphView(
      {super.key, required this.graph, this.selectedId, this.onTap, this.live = false, this.maxHeight = 420, this.onEdit});

  static const nodeW = 172.0;
  static const nodeH = 72.0;
  static const slot = 180.0;
  static const levelH = 118.0;
  static const pad = 8.0;

  @override
  State<GraphView> createState() => _GraphViewState();
}

class _GraphViewState extends State<GraphView> with SingleTickerProviderStateMixin {
  TransformationController _tc = TransformationController();
  Matrix4 _home = Matrix4.identity();
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  String _fittedFor = '';

  TaskGraph get g => widget.graph;

  @override
  void dispose() {
    _tc.dispose();
    _pulse.dispose();
    super.dispose();
  }

  Map<String, Offset> _layout() {
    final pos = <String, Offset>{};
    var nextLeaf = 0;
    double place(TaskNode n, int depth) {
      final kids = g.children(n);
      double cx;
      if (kids.isEmpty) {
        cx = nextLeaf * GraphView.slot + GraphView.slot / 2;
        nextLeaf++;
      } else {
        final xs = kids.map((k) => place(k, depth + 1)).toList();
        cx = (xs.first + xs.last) / 2;
      }
      pos[n.id] = Offset(cx + GraphView.pad, depth * GraphView.levelH + GraphView.nodeH / 2 + GraphView.pad);
      return cx;
    }

    place(g.root, 0);
    return pos;
  }

  @override
  Widget build(BuildContext context) {
    final pos = _layout();
    final maxX = pos.values.fold<double>(0, (a, o) => math.max(a, o.dx));
    final maxY = pos.values.fold<double>(0, (a, o) => math.max(a, o.dy));
    final content = Size(maxX + GraphView.slot / 2 + GraphView.pad, maxY + GraphView.nodeH / 2 + GraphView.pad);

    final anyActive = widget.live &&
        g.nodes.values.any((n) => n.status == TaskStatus.running || n.status == TaskStatus.needsApproval);
    if (anyActive && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!anyActive && _pulse.isAnimating) {
      _pulse.stop();
    }
    final allDone = widget.live && g.nodes.values.where((n) => n.kind == TaskKind.leaf).every((n) => n.status == TaskStatus.done);

    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      // Fixed height (half the screen from Run); the graph is fitted to the
      // width with a slim gutter on both sides.
      final viewH = math.min(widget.maxHeight, box.maxHeight);
      const gutter = 6.0;
      final scale = math.min(1.0, math.min((w - 2 * gutter) / content.width, viewH / content.height));
      // The child fills the view exactly at the fitted scale, graph centred in it.
      final childW = w / scale;
      final childH = viewH / scale;
      final shift = (childW - content.width) / 2;
      final shiftY = (childH - content.height) / 2;
      final maxH = viewH;
      final shape = Object.hashAll([for (final n in g.nodes.values) Object.hash(n.id, n.childIds.length)]);
      final key = '${g.id}:$shape:${w.round()}:${maxH.round()}';
      if (key != _fittedFor) {
        _fittedFor = key;
        _home = Matrix4.diagonal3Values(scale, scale, 1);
        final old = _tc;
        _tc = TransformationController(_home.clone());
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
      return SizedBox(
        height: viewH,
        child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _DotsPainter())),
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
                  left: shift,
                  top: shiftY,
                  width: content.width,
                  height: content.height,
                  child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) => Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(
                    child: CustomPaint(painter: _EdgePainter(g, pos, widget.live, _pulse.value)),
                  ),
                  for (final n in g.nodes.values)
                    if (pos[n.id] != null)
                      Positioned(
                        left: pos[n.id]!.dx - GraphView.nodeW / 2,
                        top: pos[n.id]!.dy - GraphView.nodeH / 2,
                        width: GraphView.nodeW,
                        height: GraphView.nodeH,
                        child: _Bubble(
                          graph: g,
                          node: n,
                          index: _orderIndex(n),
                          selected: n.id == widget.selectedId,
                          live: widget.live,
                          pulse: _pulse.value,
                          celebrate: allDone && n.kind == TaskKind.root,
                          onTap: widget.onTap == null ? null : () => widget.onTap!(n),
                        ),
                      ),
                ]),
              ),
                ),
              ]),
            ),
          ),
          if (widget.onEdit != null)
            Positioned(
              left: 4,
              bottom: 4,
              child: Material(
                color: C.surface2.withValues(alpha: 0.9),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Edit job',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.edit_outlined, color: C.muted),
                  onPressed: widget.onEdit,
                ),
              ),
            ),
          Positioned(
            right: 4,
            bottom: 4,
            child: Material(
              color: C.surface2.withValues(alpha: 0.9),
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'Recentre',
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                padding: EdgeInsets.zero,
                icon: Icon(Icons.center_focus_strong_outlined, color: C.muted),
                onPressed: () => _tc.value = _home.clone(),
              ),
            ),
          ),
        ]),
      ),
      );
    });
  }

  int? _orderIndex(TaskNode n) {
    final p = g.nodes[n.parentId];
    if (p == null || p.childIds.length < 2) return null;
    return p.childIds.indexOf(n.id) + 1;
  }
}

// ---------------- a node bubble ----------------

const _soft = [Color(0xFF8FA8FF), Color(0xFFC9B6FF), Color(0xFF7ED3B2), Color(0xFFF8C76B), Color(0xFFFF9EB5), Color(0xFF7CC8F2)];

class _Bubble extends StatelessWidget {
  final TaskGraph graph;
  final TaskNode node;
  final int? index;
  final bool selected, live, celebrate;
  final double pulse;
  final VoidCallback? onTap;
  const _Bubble({
    required this.graph,
    required this.node,
    this.index,
    required this.selected,
    required this.live,
    required this.pulse,
    required this.celebrate,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = live ? node.status : TaskStatus.idle;
    final isRoot = node.kind == TaskKind.root;
    final hue = isRoot ? C.accent : _soft[(node.id.hashCode.abs()) % _soft.length];
    final (Color tint, Color edge) = switch (s) {
      TaskStatus.done => (C.ok, C.ok),
      TaskStatus.failed => (C.bad, C.bad),
      TaskStatus.running || TaskStatus.needsApproval => (C.amber, C.amber),
      TaskStatus.skipped => (C.muted, C.border),
      _ => (hue, hue.withValues(alpha: 0.55)),
    };
    final active = s == TaskStatus.running || s == TaskStatus.needsApproval;
    final glow = active ? 6 + 10 * math.sin(pulse * math.pi) : (selected ? 10.0 : 0.0);
    final leaves = graph.nodes.values.where((n) => n.kind == TaskKind.leaf).toList();
    final done = leaves.where((n) => n.status == TaskStatus.done).length;

    final sub = isRoot
        ? (live ? (celebrate ? 'All done! 🎉' : '$done of ${leaves.length} done') : 'Goal')
        : switch (s) {
            TaskStatus.running => 'Working…',
            TaskStatus.needsApproval => 'Needs your OK ✋',
            TaskStatus.done => 'Done',
            TaskStatus.failed => 'Hit a snag',
            TaskStatus.skipped => 'Skipped',
            TaskStatus.waiting => 'Up next',
            _ => node.skillIds.isEmpty
                ? (node.kind == TaskKind.node ? '${node.childIds.length} steps inside' : 'Think it through')
                : node.skillIds.map((id) => store.skillOf(id)?.name ?? '').where((x) => x.isNotEmpty).take(2).join(' + '),
          };

    return Semantics(
      button: onTap != null,
      label: '${node.title}, ${C.statusLabel(node.status)}',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          color: Color.alphaBlend(tint.withValues(alpha: isRoot ? 0.22 : 0.13), C.surface),
          borderRadius: BorderRadius.circular(isRoot ? 22 : 18),
          border: Border.all(color: selected ? C.text : edge, width: selected || active || isRoot ? 2 : 1.2),
          boxShadow: [
            if (glow > 0) BoxShadow(color: (selected && !active ? C.accent : tint).withValues(alpha: 0.45), blurRadius: glow, spreadRadius: 1),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(isRoot ? 22 : 18),
            onTap: onTap,
            child: Stack(clipBehavior: Clip.none, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
                child: Row(children: [
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: tint.withValues(alpha: 0.22)),
                    child: isRoot && live && !celebrate && leaves.isNotEmpty
                        ? Stack(alignment: Alignment.center, children: [
                            CircularProgressIndicator(
                              value: done / leaves.length,
                              strokeWidth: 3,
                              color: C.ok,
                              backgroundColor: C.border,
                            ),
                            Text(nodeEmoji(node), style: const TextStyle(fontSize: 16)),
                          ])
                        : Text(celebrate ? '🎉' : nodeEmoji(node), style: const TextStyle(fontSize: 18)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(node.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: isRoot ? 15 : 14, fontWeight: FontWeight.w600, height: 1.15, color: C.text)),
                      const SizedBox(height: 2),
                      Text(sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: s == TaskStatus.idle ? C.muted : tint)),
                    ]),
                  ),
                ]),
              ),
              if (index != null)
                Positioned(
                  left: -6,
                  top: -6,
                  child: Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: C.bg, border: Border.all(color: edge)),
                    child: Text('$index', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                  ),
                ),
              if (s == TaskStatus.done && !isRoot)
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
              if (node.needsApproval && s != TaskStatus.done)
                const Positioned(right: -4, top: -8, child: Text('✋', style: TextStyle(fontSize: 14))),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------- painters ----------------

class _DotsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = C.canvas);
    final p = Paint()..color = C.canvasDot;
    for (double x = 10; x < size.width; x += 22) {
      for (double y = 10; y < size.height; y += 22) {
        canvas.drawCircle(Offset(x, y), 1.1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _EdgePainter extends CustomPainter {
  final TaskGraph g;
  final Map<String, Offset> pos;
  final bool live;
  final double t;
  _EdgePainter(this.g, this.pos, this.live, this.t);

  @override
  void paint(Canvas canvas, Size size) {
    for (final n in g.nodes.values) {
      final p = pos[n.id];
      if (p == null) continue;
      for (final c in g.children(n)) {
        final q = pos[c.id];
        if (q == null) continue;
        final a = Offset(p.dx, p.dy + GraphView.nodeH / 2);
        final b = Offset(q.dx, q.dy - GraphView.nodeH / 2);
        final midY = (a.dy + b.dy) / 2;
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..cubicTo(a.dx, midY, b.dx, midY, b.dx, b.dy);
        final s = live ? c.status : TaskStatus.idle;
        final active = s == TaskStatus.running || s == TaskStatus.needsApproval;
        final color = switch (s) {
          TaskStatus.done => C.ok.withValues(alpha: 0.7),
          TaskStatus.failed => C.bad.withValues(alpha: 0.6),
          _ when active => C.amber,
          _ => C.edge,
        };
        canvas.drawPath(
            path,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeCap = StrokeCap.round
              ..strokeWidth = active ? 2.5 : 2);
        // little travelling sparks on active edges
        if (active) {
          for (final m in path.computeMetrics()) {
            for (var k = 0; k < 3; k++) {
              final f = ((t + k / 3) % 1.0);
              final tan = m.getTangentForOffset(m.length * f);
              if (tan != null) canvas.drawCircle(tan.position, 3.2, Paint()..color = C.amberText);
            }
          }
        }
        // arrow dot at the child end
        canvas.drawCircle(b, 3, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EdgePainter old) => true;
}
