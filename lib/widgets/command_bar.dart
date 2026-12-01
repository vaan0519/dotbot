import 'package:flutter/material.dart';

import '../agent/assistant.dart';
import '../app.dart';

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
  void dispose() {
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

  void _prefix(String p, {bool sendNow = false}) {
    if (sendNow) {
      assistant.send(p, tabIndex.value);
      return;
    }
    final rest = _c.text.trimLeft();
    _c.text = '$p$rest';
    _c.selection = TextSelection.collapsed(offset: _c.text.length);
    _focus.requestFocus();
  }

  List<(String, String, bool)> _chips(int tab) {
    final g = store.graphOf(AppFocus.graphId.value);
    return switch (tab) {
      0 => [
          ('💡 Brainstorm', 'Brainstorm: ', false),
          ('🧩 Make task', 'Make a task: ', false),
          ('▶ Run now', 'Make a task and run it now: ', false),
          ('🛠 Write skill', 'Write a skill that ', false),
        ],
      1 => [
          ('＋ New job', 'New job tomorrow 09:00: ', false),
          if (g != null) ('▶ Run "${_short(g.title)}"', 'Run this job now', true),
          if (g != null) ('💭 Rethink it', 'Rethink this job', true),
          ('Run today\'s jobs', 'Run all of today\'s jobs', true),
        ],
      _ => [
          if (g != null && agent.isRunning(g)) ('⏸ Pause', 'Pause this job', true),
          if (g != null && !agent.isRunning(g)) ('▶ Run again', 'Run this job again', true),
          if (g != null) ('✂ Fewer steps', 'Change this job: fewer, simpler steps', true),
          ('＋ Add for tomorrow', 'Add a job for tomorrow 09:00: ', false),
          ('🛠 New skill', 'Write a skill that ', false),
        ],
    };
  }

  static String _short(String s) => s.length > 16 ? '${s.substring(0, 15)}…' : s;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([assistant, tabIndex, AppFocus.graphId, store, agent]),
      builder: (context, _) {
        final tab = tabIndex.value;
        final r = assistant.last;
        return Container(
          color: C.bg,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (tab != 0 && r != null) _ReplyCard(r),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (label, text, now) in _chips(tab))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(label),
                      onPressed: assistant.busy ? null : () => _prefix(text, sendNow: now),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 6),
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
                    hintText: switch (tab) {
                      0 => 'Think out loud, or ask me to plan it…',
                      1 => 'Add, change, schedule or run a job…',
                      _ => 'Control the run, or add a job…',
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 48,
                height: 48,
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
        border: Border.all(color: const Color(0xFF3A4466)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.ask, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.muted)),
            const SizedBox(height: 4),
            if (r.busy)
              const Row(children: [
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
                  child: Text('✓ $d', style: const TextStyle(fontSize: 13, color: C.ok)),
                ),
              if (assistant.canUndo)
                TextButton(onPressed: assistant.undo, child: const Text('Undo')),
            ],
          ]),
        ),
        IconButton(
          tooltip: 'Close',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 18, color: C.muted),
          onPressed: assistant.dismiss,
        ),
      ]),
    );
  }
}
