import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

Future<void> showMemoryManagerSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _MemoryManagerSheet(),
  );
}

class _MemoryManagerSheet extends ConsumerStatefulWidget {
  const _MemoryManagerSheet();

  @override
  ConsumerState<_MemoryManagerSheet> createState() =>
      _MemoryManagerSheetState();
}

class _MemoryManagerSheetState extends ConsumerState<_MemoryManagerSheet> {
  final _factCtrl = TextEditingController();
  MemoryScope _scope = MemoryScope.global;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => ref.read(memoryProvider.notifier).reload());
  }

  @override
  void dispose() {
    _factCtrl.dispose();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final mem = ref.watch(memoryProvider);
    final ws = ref.watch(workspaceProvider);
    final activeProj = ws.activeProject;
    final summaries = ws.projects
        .where((p) => p.memorySummary.trim().isNotEmpty)
        .toList();
    final scheme = Theme.of(context).colorScheme;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            20,
            6,
            20,
            24 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          children: [
            Row(
              children: [
                FaIcon(FontAwesomeIcons.brain, size: 18, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'On-Device AI Memory',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '${mem.facts.length} facts • ${summaries.length} thread digest(s) • ${_formatBytes(mem.estimatedBytes)} stored locally',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: mem.enabled,
                  onChanged: (v) =>
                      ref.read(memoryProvider.notifier).setEnabled(v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                'Memory stores compact facts and thread summaries in local SQLite (<5 MB even across thousands of messages) so Nimo AI remembers preferences across 20+ message chats and all project files.',
                style: Theme.of(
                  ctx,
                ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _factCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Add a durable rule or preference',
                      hintText: 'e.g. Always use Material 3 dark theme',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () async {
                    final text = _factCtrl.text.trim();
                    if (text.isEmpty) return;
                    await ref
                        .read(memoryProvider.notifier)
                        .addFact(
                          text,
                          scope: _scope,
                          projectId: activeProj?.id,
                        );
                    _factCtrl.clear();
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
            if (activeProj != null) ...[
              const SizedBox(height: 8),
              SegmentedButton<MemoryScope>(
                segments: [
                  const ButtonSegment(
                    value: MemoryScope.global,
                    label: Text('All Chats & Apps'),
                  ),
                  ButtonSegment(
                    value: MemoryScope.project,
                    label: Text('Only ${activeProj.name}'),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: (sel) => setState(() => _scope = sel.first),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'SAVED MEMORY FACTS (${mem.facts.length})',
                    style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (mem.facts.isNotEmpty || summaries.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final ok = await showConfirmPopup(
                        context: context,
                        title: 'Clear all saved AI memory?',
                        message:
                            'Deletes saved preference facts and thread summaries (chat transcripts remain untouched).',
                        confirmLabel: 'Clear Memory',
                        destructive: true,
                      );
                      if (!ok) return;
                      await ref.read(memoryProvider.notifier).clearAll();
                      ref.read(toastProvider.notifier).show(
                        'AI Memory cleared',
                        kind: NimoToastKind.info,
                      );
                    },
                    icon: const FaIcon(FontAwesomeIcons.trash, size: 11),
                    label: const Text('Clear All'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (mem.facts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No memory facts saved yet. Say "remember that ..." in chat or add a preference above.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ...mem.facts.map((fact) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    dense: true,
                    leading: FaIcon(
                      fact.scope == MemoryScope.global
                          ? FontAwesomeIcons.globe
                          : FontAwesomeIcons.folderOpen,
                      size: 14,
                      color: scheme.primary,
                    ),
                    title: Text(fact.fact),
                    subtitle: Text(
                      fact.scope == MemoryScope.global
                          ? 'Global preference (${fact.source})'
                          : 'Project-scoped (${fact.source})',
                    ),
                    trailing: IconButton(
                      icon: const FaIcon(FontAwesomeIcons.xmark, size: 13),
                      onPressed: () => ref
                          .read(memoryProvider.notifier)
                          .deleteFact(fact.id),
                    ),
                  ),
                );
              }),
            if (summaries.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                'THREAD ROLLING DIGESTS (${summaries.length})',
                style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              ...summaries.map((proj) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          proj.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          proj.memorySummary,
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        );
      },
    );
  }
}
