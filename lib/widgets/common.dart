import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../screens/settings_screen.dart';

class SectionLabel extends StatelessWidget {
  final String text;
  final Color? color;
  const SectionLabel(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: TextStyle(fontSize: 11, letterSpacing: 0.7, fontWeight: FontWeight.w600, color: color ?? C.muted));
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
          side: filled ? BorderSide.none : BorderSide(color: C.border),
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
  final Color? _color;
  final Color? _fill;
  const InfoBanner({super.key, required this.text, this.action, this.onTap, Color? color, Color? fill})
      : _color = color,
        _fill = fill;

  @override
  Widget build(BuildContext context) {
    final color = _color ?? C.amber;
    final fill = _fill ?? C.amberFill;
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
          decoration: BoxDecoration(color: C.leafMark, borderRadius: BorderRadius.circular(2))),
    };
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color? color;
  final Color? border;
  const Pill(this.text, {super.key, this.color, this.border});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: C.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border ?? C.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 12, color: color ?? C.textSoft)),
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
        color: untested ? C.amberText : C.textSoft, border: untested ? C.amber : null);
  }
}

class TestBadge extends StatelessWidget {
  final String status;
  const TestBadge(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    return switch (status) {
      'passed' => Pill('Tested', color: C.ok, border: C.okBorder),
      'failed' => Pill('Test failed', color: C.bad, border: C.badBorder),
      _ => Pill('Untested', color: C.amberText, border: C.amber),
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
  final Color? color;
  final Color? borderColor;
  const Card2({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.color, this.borderColor});

  @override
  Widget build(BuildContext context) {
    // Inside a section that already draws a card (settings folds): no second frame.
    if (FlatCards.on(context) && color == null && borderColor == null) {
      return SizedBox(width: double.infinity, child: child);
    }
    return Container(
      width: double.infinity,
      padding: padding,
      decoration:
          BoxDecoration(color: color ?? C.surface, border: Border.all(color: borderColor ?? C.border), borderRadius: BorderRadius.circular(16)),
      child: child,
    );
  }
}

/// Makes [Card2]s below it draw without their own frame.
class FlatCards extends InheritedWidget {
  const FlatCards({super.key, required super.child});

  static bool on(BuildContext context) => context.getInheritedWidgetOfExactType<FlatCards>() != null;

  @override
  bool updateShouldNotify(FlatCards oldWidget) => false;
}

String fmtTime(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String fmtDate(DateTime d) {
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${wd[d.weekday - 1]} ${d.day} ${mo[d.month - 1]}';
}

/// The one header used by every tab: one bold line of context (the thought,
/// the day, the job), then small same-size buttons on the right (settings last).
/// [title] names the tab for screen readers.
class TabHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback? onSubtitleTap;
  final List<Widget> actions;
  const TabHeader({super.key, required this.title, this.subtitle, this.onSubtitleTap, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      label: title,
      child: SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
        child: Row(children: [
          Expanded(
            child: subtitle == null
                ? const SizedBox.shrink()
                : InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: onSubtitleTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(children: [
                        Flexible(
                          child: Text(subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text, letterSpacing: -0.3)),
                        ),
                        if (onSubtitleTap != null) Icon(Icons.expand_more, size: 18, color: C.muted),
                      ]),
                    ),
                  ),
          ),
          for (final a in actions) ...[const SizedBox(width: 4), a],
          const SizedBox(width: 4),
          HeaderButton(
            icon: Icons.tune,
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ]),
      ),
    ),
    );
  }
}

/// A 34×34 header button; identical on every tab.
class HeaderButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  const HeaderButton({super.key, required this.icon, required this.tooltip, this.onPressed, this.color});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: C.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: C.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onPressed,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: color ?? C.text, semanticLabel: tooltip),
          ),
        ),
      ),
    );
  }
}
