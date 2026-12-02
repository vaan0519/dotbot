import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import '../screens/task_screen.dart';
import 'common.dart';
import 'graph_view.dart';

/// Opens the "Edit job" sheet: see the steps, tell the AI what to change, undo.
Future<void> showJobEditSheet(BuildContext context, TaskGraph g) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: C.surface,
      builder: (_) => JobEditSheet(g),
    );

class JobEditSheet extends StatefulWidget {
  final TaskGraph g;
  const JobEditSheet(this.g, {super.key});

  @override
  State<JobEditSheet> createState() => _JobEditSheetState();
}

class _JobEditSheetState extends State<JobEditSheet> {
  final _c = TextEditingController();
  bool busy = false;
  String? msg;
  bool error = false;

  TaskGraph get g => widget.g;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final t = _c.text.trim();
    if (t.isEmpty || busy) return;
    if (!ai.isReady) {
      setState(() {
        msg = 'Set up an AI in Settings first.';
        error = true;
      });
      return;
    }
    setState(() {
      busy = true;
      msg = null;
    });
    final before = g.nodes.length;
    try {
      await planner.edit(g, t);
      _c.clear();
      final d = g.nodes.length - before;
      msg = 'Done · ${g.nodes.length - 1} steps${d == 0 ? '' : ' (${d > 0 ? '+' : ''}$d)'}';
      error = false;
    } catch (e) {
      msg = e.toString().replaceFirst('Exception: ', '');
      error = true;
    }
    if (mounted) setState(() => busy = false);
  }

  void _hint(String p) {
    _c.text = '$p${_c.text.trimLeft()}';
    _c.selection = TextSelection.collapsed(offset: _c.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final running = agent.isRunning(g);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text('Edit job', style: TextStyle(fontSize: 12, color: C.muted, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(g.title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.text)),
              if (running)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Running now: changes apply to steps that have not started yet.',
                      style: TextStyle(fontSize: 12, color: C.amberText)),
                ),
              const SizedBox(height: 12),
              // ---- the steps (tap to edit one by hand) ----
              for (final n in g.ordered())
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TaskScreen(graph: g, node: n))),
                  child: Padding(
                    padding: EdgeInsets.only(left: 16.0 * g.depthOf(n), top: 5, bottom: 5),
                    child: Row(children: [
                      Text(nodeEmoji(n), style: const TextStyle(fontSize: 15)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(n.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: C.text, fontWeight: n.kind == TaskKind.root ? FontWeight.w600 : FontWeight.w400)),
                      ),
                      if (n.needsApproval) Text('✋', style: const TextStyle(fontSize: 13)),
                      Icon(Icons.chevron_right, size: 18, color: C.muted),
                    ]),
                  ),
                ),
              const SizedBox(height: 14),
              // ---- tell the AI ----
              SizedBox(
                height: 26,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final (l, p) in const [
                    ('Add a step', 'Add a step that '),
                    ('Fewer steps', 'Use fewer, simpler steps. '),
                    ('Split a step', 'Split the step '),
                    ('Ask me first', 'Ask me before any step that sends or posts. '),
                    ('Change a skill', 'Use the skill '),
                  ])
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _hint(p),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(l, style: TextStyle(fontSize: 12, color: C.muted, fontWeight: FontWeight.w500)),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _c,
                minLines: 1,
                maxLines: 4,
                autofocus: false,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _apply(),
                decoration: const InputDecoration(isDense: true, hintMaxLines: 1, hintText: 'Tell the AI what to change…'),
              ),
              const SizedBox(height: 10),
              Row(children: [
                if (planner.canRevert(g))
                  TextButton.icon(
                    onPressed: busy ? null : () => setState(() => msg = planner.revert(g) ? 'Undid the last change' : null),
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo change'),
                  ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: busy ? null : _apply,
                  icon: busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.auto_fix_high, size: 18),
                  label: Text(busy ? 'Changing…' : 'Apply'),
                ),
              ]),
              if (msg != null) ...[
                const SizedBox(height: 6),
                Text(msg!, style: TextStyle(fontSize: 13, color: error ? C.bad : C.ok)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
