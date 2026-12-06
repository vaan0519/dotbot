import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';

/// "💭 From: <thought>" for a job: tap to open the thought, 🔗 to change it.
class ThoughtLink extends StatelessWidget {
  final TaskGraph g;
  const ThoughtLink(this.g, {super.key});

  Future<void> _pick(BuildContext context) async {
    final list = List.of(store.thoughts)..sort((a, b) => b.updated.compareTo(a.updated));
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: C.surface,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Link "${g.title}" to', style: TextStyle(fontWeight: FontWeight.w600, color: C.text)),
          ),
          for (final t in list)
            ListTile(
              dense: true,
              leading: Icon(t.id == g.thoughtId ? Icons.check : Icons.chat_bubble_outline, size: 18, color: C.muted),
              title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(c, t.id),
            ),
          if (g.thoughtId != null)
            ListTile(
              dense: true,
              leading: Icon(Icons.link_off, size: 18, color: C.muted),
              title: const Text('No thought'),
              onTap: () => Navigator.pop(c, ''),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    g.thoughtId = picked.isEmpty ? null : picked;
    store.changed();
  }

  @override
  Widget build(BuildContext context) {
    final t = store.thoughtOf(g.thoughtId);
    return Row(children: [
      Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: t == null ? () => _pick(context) : () => openThought(t),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Icon(Icons.chat_bubble_outline, size: 16, color: C.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(t == null ? 'Link to a thought…' : 'From: ${t.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: t == null ? C.muted : C.accent)),
              ),
            ]),
          ),
        ),
      ),
      if (t != null)
        IconButton(
          tooltip: 'Link to another thought',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.link, size: 18, color: C.muted),
          onPressed: () => _pick(context),
        ),
    ]);
  }
}
