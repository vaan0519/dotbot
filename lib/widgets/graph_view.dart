import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';

/// Draws a task graph top-down: root, nodes, leaves. Pan and pinch to zoom.
class GraphView extends StatelessWidget {
  final TaskGraph graph;
  final String? selectedId;
  final ValueChanged<TaskNode>? onTap;
  final bool live;

  const GraphView({super.key, required this.graph, this.selectedId, this.onTap, this.live = false});

  static const nodeW = 136.0;
  static const nodeH = 58.0;
  static const slot = 152.0;
  static const levelH = 106.0;
  static const pad = 16.0;

  Map<String, Offset> _layout(TaskGraph g) {
    final pos = <String, Offset>{};
    var nextLeaf = 0;
    double place(TaskNode n, int depth) {
      final kids = g.children(n);
      double cx;
      if (kids.isEmpty) {
        cx = nextLeaf * slot + slot / 2;
        nextLeaf++;
      } else {
        final xs = kids.map((k) => place(k, depth + 1)).toList();
        cx = (xs.first + xs.last) / 2;
      }
      pos[n.id] = Offset(cx, depth * levelH + nodeH / 2);
      return cx;
    }

    place(g.root, 0);
    return pos;
  }

  @override
  Widget build(BuildContext context) {
    final pos = _layout(graph);
    final maxX = pos.values.fold<double>(0, (a, o) => math.max(a, o.dx));
    final maxY = pos.values.fold<double>(0, (a, o) => math.max(a, o.dy));
    final width = maxX + slot / 2 + pad * 2;
    final height = maxY + nodeH / 2 + pad * 2;

    return LayoutBuilder(builder: (context, box) {
      final w = math.max(width, box.maxWidth);
      final dx = (w - width) / 2 + pad;
      return InteractiveViewer(
        constrained: false,
        minScale: 0.4,
        maxScale: 2.0,
        boundaryMargin: const EdgeInsets.all(120),
        child: SizedBox(
          width: w,
          height: math.max(height, box.maxHeight.isFinite ? box.maxHeight : height),
          child: Stack(children: [
            Positioned.fill(
              child: CustomPaint(painter: _EdgePainter(graph, pos, Offset(dx, pad), live)),
            ),
            for (final n in graph.nodes.values)
              if (pos[n.id] != null)
                Positioned(
                  left: dx + pos[n.id]!.dx - nodeW / 2,
                  top: pad + pos[n.id]!.dy - nodeH / 2,
                  width: nodeW,
                  height: nodeH,
                  child: _NodeBox(
                    node: n,
                    index: _orderIndex(n),
                    selected: n.id == selectedId,
                    live: live,
                    onTap: onTap == null ? null : () => onTap!(n),
                  ),
                ),
          ]),
        ),
      );
    });
  }

  int? _orderIndex(TaskNode n) {
    final p = graph.nodes[n.parentId];
    if (p == null || p.childIds.length < 2) return null;
    return p.childIds.indexOf(n.id) + 1;
  }
}

class _NodeBox extends StatelessWidget {
  final TaskNode node;
  final int? index;
  final bool selected;
  final bool live;
  final VoidCallback? onTap;
  const _NodeBox({required this.node, this.index, required this.selected, required this.live, this.onTap});

  @override
  Widget build(BuildContext context) {
    final kind = node.kind;
    final fill = switch (kind) { TaskKind.root => C.rootFill, TaskKind.node => C.surface, TaskKind.leaf => C.surface2 };
    var border = switch (kind) { TaskKind.root => C.accent, TaskKind.node => C.node, TaskKind.leaf => C.border };
    var bw = 1.0;
    if (live && (node.status == TaskStatus.running || node.status == TaskStatus.needsApproval)) {
      border = C.amber;
      bw = 2;
    } else if (live && node.status == TaskStatus.failed) {
      border = C.bad;
      bw = 2;
    }
    if (selected) {
      border = C.accent;
      bw = 2;
    }
    final kindLabel = switch (kind) { TaskKind.root => 'ROOT', TaskKind.node => 'NODE', TaskKind.leaf => 'LEAF' };
    return Semantics(
      button: onTap != null,
      label: '${node.title}, $kindLabel, ${C.statusLabel(node.status)}',
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: border, width: bw)),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(children: [
              if (live) ...[_StatusDot(node.status), const SizedBox(width: 8)],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      index == null ? kindLabel : '$index · $kindLabel',
                      style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 0.5,
                          fontWeight: FontWeight.w500,
                          color: kind == TaskKind.root ? const Color(0xFFB7C6FF) : C.muted),
                    ),
                    const SizedBox(height: 2),
                    Text(node.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: 1.2)),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final TaskStatus s;
  const _StatusDot(this.s);

  @override
  Widget build(BuildContext context) {
    switch (s) {
      case TaskStatus.running:
        return const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.5, color: C.amber));
      case TaskStatus.done:
        return Container(
          width: 16,
          height: 16,
          decoration: const BoxDecoration(color: C.ok, shape: BoxShape.circle),
          child: const Icon(Icons.check, size: 12, color: C.bg),
        );
      case TaskStatus.failed:
        return const Icon(Icons.error, size: 16, color: C.bad);
      case TaskStatus.needsApproval:
        return const Icon(Icons.pan_tool_alt, size: 16, color: C.amber);
      default:
        return Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.muted, width: 2)),
        );
    }
  }
}

class _EdgePainter extends CustomPainter {
  final TaskGraph g;
  final Map<String, Offset> pos;
  final Offset origin;
  final bool live;
  _EdgePainter(this.g, this.pos, this.origin, this.live);

  @override
  void paint(Canvas canvas, Size size) {
    for (final n in g.nodes.values) {
      final p = pos[n.id];
      if (p == null) continue;
      for (final c in g.children(n)) {
        final q = pos[c.id];
        if (q == null) continue;
        final a = origin + Offset(p.dx, p.dy + GraphView.nodeH / 2);
        final b = origin + Offset(q.dx, q.dy - GraphView.nodeH / 2);
        final midY = (a.dy + b.dy) / 2;
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..cubicTo(a.dx, midY, b.dx, midY, b.dx, b.dy);
        var color = const Color(0xFF3A4152);
        var w = 1.5;
        if (live) {
          if (c.status == TaskStatus.done) color = const Color(0xFF4F7A4A);
          if (c.status == TaskStatus.running || c.status == TaskStatus.needsApproval) {
            color = C.amber;
            w = 2;
          }
        }
        canvas.drawPath(
            path,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = w);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
