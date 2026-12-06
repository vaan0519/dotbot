import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../app.dart';
import '../daily/daily.dart';
import '../screens/today_screen.dart';

/// The one chat bar under every tab. It talks to [assistant], which sees the
/// whole app (as text) plus what's selected, and can change anything.
/// The chips only put a hint at the start of the text; you can type anything.
class CommandBar extends StatefulWidget {
  const CommandBar({super.key});

  @override
  State<CommandBar> createState() => _CommandBarState();
}

class _CommandBarState extends State<CommandBar> {
  final _c = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    chatPrefill.addListener(_prefill);
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefill());
  }

  /// Text from the share sheet / "Ask DotBot" (widget, tile, assistant gesture): put it in and focus.
  void _prefill() {
    final t = chatPrefill.value;
    if (t == null || !mounted) return;
    chatPrefill.value = null;
    if (t.isNotEmpty) {
      _c.text = t;
      _c.selection = TextSelection.collapsed(offset: _c.text.length);
    }
    _focus.requestFocus();
  }

  @override
  void dispose() {
    chatPrefill.removeListener(_prefill);
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final t = _c.text.trim();
    if (t.isEmpty || assistant.busy) return;
    _c.clear();
    assistant.send(t, tabIndex.value);
  }

  static const _runDay = '__run_day__';
  static const _brief = '__brief__';
  static const _gallery = '__gallery__';
  static bool _isToday(DateTime d) {
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  void _prefix(String p, {bool sendNow = false}) {
    if (p == _brief) {
      Daily.runBriefNow();
      return;
    }
    if (p == _gallery) {
      showJobGallery(context);
      return;
    }
    if (p == _runDay) {
      // No AI needed: one tree for the day's jobs, straight to Run.
      final note = assistant.runDay(AppFocus.day.value);
      if (tabIndex.value == 2) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(note)));
      return;
    }
    if (sendNow) {
      assistant.send(p, tabIndex.value);
      return;
    }
    // Swap any earlier hint ("Brainstorm: ", "Make a task: "…) for the new one.
    var rest = _c.text.trimLeft();
    var changed = true;
    while (changed) {
      changed = false;
      for (final h in _allPrefixes) {
        if (h.trim().isNotEmpty && rest.toLowerCase().startsWith(h.trim().toLowerCase())) {
          rest = rest.substring(h.trim().length).trimLeft();
          changed = true;
        }
      }
    }
    _c.text = '$p$rest';
    _c.selection = TextSelection.collapsed(offset: _c.text.length);
    _focus.requestFocus();
  }

  /// Every hint text the chips can put at the start of the message (longest first).
  static final _allPrefixes = [
    'Make a task and run it now:',
    'Every day at 08:00,',
    'Add a job for tomorrow 09:00:',
    'New job tomorrow 09:00:',
    'Change this job:',
    'Write a skill that',
    'Make a task:',
    'Brainstorm:',
  ];

  List<(String, String, bool)> _chips(int tab) {
    final g = store.graphOf(AppFocus.graphId.value);
    return switch (tab) {
      0 => [
          ('Brainstorm', 'Brainstorm: ', false),
          ('Make Task', 'Make a task: ', false),
          ('Run Now', 'Make a task and run it now: ', false),
          ('Write Skill', 'Write a skill that ', false),
        ],
      1 => [
          ('New Job', 'New job tomorrow 09:00: ', false),
          if (g != null) ('Run "${_short(g.title)}"', 'Run this job now', true),
          if (g != null) ('Edit', 'Change this job: ', false),
          if (g != null) ('Rethink', 'Rethink this job', true),
          (_isToday(AppFocus.day.value) ? 'Run Today\'s Jobs' : 'Run This Day\'s Jobs', _runDay, true),
        ],
      3 => [
          if (Daily.brief != null) ('Brief Now', _brief, true),
          ('Ready-Made Jobs', _gallery, true),
          ('Add For Tomorrow', 'Add a job for tomorrow 09:00: ', false),
          ('Every Day', 'Every day at 08:00, ', false),
        ],
      _ => [
          if (g != null && agent.stuckNode(g) != null) ('Retry', 'Retry the stuck step', true),
          if (g != null && agent.stuckNode(g) != null) ('Skip It', 'Skip the stuck step', true),
          if (g != null && agent.isRunning(g) && agent.stuckNode(g) == null) ('Skip Step', 'Skip the current step', true),
          if (g != null && agent.isRunning(g)) ('Pause', 'Pause this job', true),
          if (g != null && !agent.isRunning(g)) ('Run Again', 'Run this job again', true),
          if (g != null) ('Edit', 'Change this job: ', false),
          ('Add For Tomorrow', 'Add a job for tomorrow 09:00: ', false),
          ('New Skill', 'Write a skill that ', false),
        ],
    };
  }

  static String _short(String s) => s.length > 16 ? '${s.substring(0, 15)}…' : s;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([assistant, tabIndex, AppFocus.graphId, AppFocus.day, store, agent]),
      builder: (context, _) {
        final tab = tabIndex.value;
        final r = assistant.last;
        return Container(
          color: C.bg,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (tab != 0 && r != null) _ReplyCard(r),
            // Centred when they fit; scrolls sideways when they don't.
            SizedBox(
              height: 28,
              child: LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: box.maxWidth),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (final (label, text, now) in _chips(tab))
                        _Hint(label, onTap: assistant.busy ? null : () => _prefix(text, sendNow: now)),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _c,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    isDense: true,
                    hintMaxLines: 1,
                    hintText: switch (tab) {
                      0 => 'Think out loud…',
                      1 => 'Add, change or run a job…',
                      3 => 'Ask DotBot or add a daily job…',
                      _ => 'Control the run…',
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton.filled(
                  tooltip: 'Send',
                  onPressed: assistant.busy ? null : _send,
                  icon: assistant.busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.arrow_upward),
                ),
              ),
            ]),
          ]),
        );
      },
    );
  }
}

class _ReplyCard extends StatelessWidget {
  final AssistantReply r;
  const _ReplyCard(this.r);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: C.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: C.borderStrong),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.ask, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 4),
            if (r.busy)
              Row(children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('Thinking…', style: TextStyle(color: C.muted)),
              ])
            else ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: SingleChildScrollView(child: Text(r.text, style: const TextStyle(fontSize: 14, height: 1.4))),
              ),
              for (final d in r.done)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('✓ $d', style: TextStyle(fontSize: 13, color: C.ok)),
                ),
              if (assistant.canUndo)
                TextButton(onPressed: assistant.undo, child: const Text('Undo')),
            ],
          ]),
        ),
        IconButton(
          tooltip: 'Close',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close, size: 18, color: C.muted),
          onPressed: assistant.dismiss,
        ),
      ]),
    );
  }
}

/// A small, quiet suggestion: plain text, no background.
class _Hint extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  const _Hint(this.label, {this.onTap});

  @override
  Widget build(BuildContext context) {
    // A soft, rounded suggestion pill (iOS style): tinted, no hard background.
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: C.accent.withValues(alpha: C.dark ? 0.16 : 0.10),
        shape: StadiumBorder(side: BorderSide(color: C.accent.withValues(alpha: 0.25), width: 0.6)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            child: Text(label,
                style: TextStyle(fontSize: 12.5, color: C.accent, fontWeight: FontWeight.w600, letterSpacing: -0.1)),
          ),
        ),
      ),
    );
  }
}
