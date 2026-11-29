import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';

class SectionLabel extends StatelessWidget {
  final String text;
  final Color color;
  const SectionLabel(this.text, {super.key, this.color = C.muted});

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: TextStyle(fontSize: 11, letterSpacing: 0.7, fontWeight: FontWeight.w600, color: color));
}

class SquareIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? color;
  const SquareIconButton(
      {super.key, required this.icon, required this.tooltip, this.onPressed, this.filled = false, this.color});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? C.accent : C.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: filled ? BorderSide.none : const BorderSide(color: C.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(icon, size: 20, color: color ?? (filled ? C.bg : C.text), semanticLabel: tooltip),
          ),
        ),
      ),
    );
  }
}

class InfoBanner extends StatelessWidget {
  final String text;
  final String? action;
  final VoidCallback? onTap;
  final Color color;
  final Color fill;
  const InfoBanner(
      {super.key, required this.text, this.action, this.onTap, this.color = C.amber, this.fill = C.amberFill});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration:
          BoxDecoration(color: fill, border: Border.all(color: color.withValues(alpha: 0.5)), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13, height: 1.35))),
        if (action != null) TextButton(onPressed: onTap, child: Text(action!, style: TextStyle(color: color))),
      ]),
    );
  }
}

class KindMark extends StatelessWidget {
  final TaskKind kind;
  const KindMark(this.kind, {super.key});

  @override
  Widget build(BuildContext context) {
    return switch (kind) {
      TaskKind.root => Container(
          width: 10, height: 10, decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(3))),
      TaskKind.node => Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.nodeLight, width: 2))),
      TaskKind.leaf => Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: const Color(0xFF3A3F4B), borderRadius: BorderRadius.circular(2))),
    };
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color color;
  final Color? border;
  const Pill(this.text, {super.key, this.color = const Color(0xFFD5D9E1), this.border});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border ?? C.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, color: color)),
    );
  }
}

class SkillChip extends StatelessWidget {
  final Skill s;
  const SkillChip(this.s, {super.key});

  @override
  Widget build(BuildContext context) {
    final untested = s.testStatus != 'passed';
    return Pill(untested ? '${s.name} · untested' : s.name,
        color: untested ? C.amberText : const Color(0xFFD5D9E1), border: untested ? C.amber : null);
  }
}

class TestBadge extends StatelessWidget {
  final String status;
  const TestBadge(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      'passed' => const Pill('Tested', color: C.ok, border: Color(0xFF2F5A40)),
      'failed' => const Pill('Test failed', color: C.bad, border: Color(0xFF5A2A2A)),
      _ => const Pill('Untested', color: C.amberText, border: C.amber),
    };
  }
}

class StatusPill extends StatelessWidget {
  final TaskStatus s;
  const StatusPill(this.s, {super.key});

  @override
  Widget build(BuildContext context) => Pill(C.statusLabel(s), color: s == TaskStatus.idle ? C.muted : C.status(s));
}

class Card2 extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final Color borderColor;
  const Card2(
      {super.key,
      required this.child,
      this.padding = const EdgeInsets.all(14),
      this.color = C.surface,
      this.borderColor = C.border});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration:
            BoxDecoration(color: color, border: Border.all(color: borderColor), borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

String fmtTime(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String fmtDate(DateTime d) {
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${wd[d.weekday - 1]} ${d.day} ${mo[d.month - 1]}';
}
