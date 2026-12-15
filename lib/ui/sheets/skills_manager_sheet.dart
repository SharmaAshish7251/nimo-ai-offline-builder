import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/ai/skill_manager.dart';
import '../../core/services/native_bridge.dart';
import '../../data/catalog/skill_catalog.dart';
import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_toast.dart';

Future<void> showSkillsManagerSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _SkillsManagerSheet(),
  );
}

Future<AiSkill?> showCustomSkillEditorSheet(
  BuildContext context,
  WidgetRef ref, {
  AiSkill? existing,
}) {
  return showModalBottomSheet<AiSkill>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CustomSkillEditorSheet(existing: existing),
  );
}

Future<AiSkill?> showImportSkillSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<AiSkill>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _ImportSkillSheet(),
  );
}

enum _SkillFilter { all, builder, chats, custom }

class _SkillsManagerSheet extends ConsumerStatefulWidget {
  const _SkillsManagerSheet();

  @override
  ConsumerState<_SkillsManagerSheet> createState() =>
      _SkillsManagerSheetState();
}

class _SkillsManagerSheetState extends ConsumerState<_SkillsManagerSheet> {
  _SkillFilter _filter = _SkillFilter.all;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(() => ref.read(skillsProvider.notifier).reload());
  }

  List<AiSkill> _filtered(List<AiSkill> all) {
    return switch (_filter) {
      _SkillFilter.all => all,
      _SkillFilter.builder => all
          .where(
            (s) =>
                s.modeScope == SkillModeScope.builder ||
                s.modeScope == SkillModeScope.both,
          )
          .toList(),
      _SkillFilter.chats => all
          .where(
            (s) =>
                s.modeScope == SkillModeScope.chat ||
                s.modeScope == SkillModeScope.both,
          )
          .toList(),
      _SkillFilter.custom =>
        all.where((s) => s.source != SkillSource.builtin).toList(),
    };
  }

  Future<void> _exportSkillMd(AiSkill skill) async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, '${skill.slug}_SKILL.md'));
      await file.writeAsString(SkillManager.toSkillMarkdown(skill));
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: '${skill.title} (SKILL.md)',
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ref.read(toastProvider.notifier).show(
        'Could not export SKILL.md: $e',
        kind: NimoToastKind.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final skillsState = ref.watch(skillsProvider);
    final scheme = Theme.of(context).colorScheme;
    final starterCount = skillsState.skills
        .where((s) => s.source == SkillSource.builtin)
        .length;
    final customCount = skillsState.skills
        .where((s) => s.source != SkillSource.builtin)
        .length;
    final visible = _filtered(skillsState.skills);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.84,
      maxChildSize: 0.95,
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
                FaIcon(
                  FontAwesomeIcons.wandMagicSparkles,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI Skills',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        '$starterCount starter • $customCount custom • SKILL.md compatible',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: skillsState.enabled,
                  onChanged: (v) =>
                      ref.read(skillsProvider.notifier).setEnabled(v),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () => showCustomSkillEditorSheet(context, ref),
                    icon: const FaIcon(FontAwesomeIcons.plus, size: 12),
                    label: const Text('New Skill'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => showImportSkillSheet(context, ref),
                    icon: const FaIcon(FontAwesomeIcons.fileImport, size: 12),
                    label: const Text('Import SKILL.md'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final entry in const [
                    (_SkillFilter.all, 'All'),
                    (_SkillFilter.builder, 'Builder'),
                    (_SkillFilter.chats, 'Chats'),
                    (_SkillFilter.custom, 'Custom'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(entry.$2),
                        selected: _filter == entry.$1,
                        onSelected: (_) => setState(() => _filter = entry.$1),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (visible.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    Text(
                      _filter == _SkillFilter.custom
                          ? 'No custom skills yet'
                          : 'No skills in this filter',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Create your own rules or import a SKILL.md file so Nimo AI follows your preferred patterns.',
                      textAlign: TextAlign.center,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else
              ...visible.map(
                (skill) => _SkillListTile(
                  skill: skill,
                  isPinned: skillsState.pinnedSkillIds.contains(skill.id),
                  onToggleEnabled: () =>
                      ref.read(skillsProvider.notifier).toggleSkillEnabled(skill),
                  onTogglePin: () => ref
                      .read(skillsProvider.notifier)
                      .toggleComposerPin(skill.id),
                  onEdit: () => showCustomSkillEditorSheet(
                    context,
                    ref,
                    existing: skill,
                  ),
                  onDuplicate: () async {
                    final copy = await ref
                        .read(skillsProvider.notifier)
                        .duplicateAsCustom(skill);
                    if (!context.mounted) return;
                    showCustomSkillEditorSheet(context, ref, existing: copy);
                  },
                  onExport: () => _exportSkillMd(skill),
                  onDelete: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: Text('Delete "${skill.title}"?'),
                        content: const Text(
                          'This custom skill will be removed from device storage.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(dCtx).pop(false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.of(dCtx).pop(true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await ref
                          .read(skillsProvider.notifier)
                          .deleteSkill(skill.id);
                    }
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SkillListTile extends StatelessWidget {
  const _SkillListTile({
    required this.skill,
    required this.isPinned,
    required this.onToggleEnabled,
    required this.onTogglePin,
    required this.onEdit,
    required this.onDuplicate,
    required this.onExport,
    required this.onDelete,
  });

  final AiSkill skill;
  final bool isPinned;
  final VoidCallback onToggleEnabled;
  final VoidCallback onTogglePin;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isBuiltin = skill.source == SkillSource.builtin;

    Widget badge(String label, {bool highlighted = false}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: highlighted
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: highlighted
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skill.title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '/${skill.slug}',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: skill.isEnabled,
                onChanged: (_) => onToggleEnabled(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            skill.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    badge(switch (skill.modeScope) {
                      SkillModeScope.builder => 'Builder',
                      SkillModeScope.chat => 'Chats',
                      SkillModeScope.both => 'Both',
                    }),
                    badge(switch (skill.activation) {
                      SkillActivation.auto => 'Auto',
                      SkillActivation.always => 'Always',
                      SkillActivation.manual => 'Manual',
                    }),
                    if (!isBuiltin)
                      badge(
                        skill.source == SkillSource.imported
                            ? 'Imported'
                            : 'Custom',
                        highlighted: true,
                      ),
                    if (skill.frameworkFilter != 'all')
                      badge(skill.frameworkFilter),
                  ],
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: isPinned ? 'Unpin from composer' : 'Pin for next prompt',
                onPressed: skill.isEnabled ? onTogglePin : null,
                icon: FaIcon(
                  FontAwesomeIcons.thumbtack,
                  size: 13,
                  color: isPinned ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              if (isBuiltin)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Duplicate & customize',
                  onPressed: onDuplicate,
                  icon: const FaIcon(FontAwesomeIcons.copy, size: 13),
                )
              else
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Edit skill',
                  onPressed: onEdit,
                  icon: const FaIcon(FontAwesomeIcons.pen, size: 13),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Export SKILL.md',
                onPressed: onExport,
                icon: const FaIcon(FontAwesomeIcons.shareNodes, size: 13),
              ),
              if (!isBuiltin)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Delete skill',
                  onPressed: onDelete,
                  icon: FaIcon(
                    FontAwesomeIcons.trash,
                    size: 13,
                    color: scheme.error,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomSkillEditorSheet extends ConsumerStatefulWidget {
  const _CustomSkillEditorSheet({this.existing});

  final AiSkill? existing;

  @override
  ConsumerState<_CustomSkillEditorSheet> createState() =>
      _CustomSkillEditorSheetState();
}

class _CustomSkillEditorSheetState
    extends ConsumerState<_CustomSkillEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _slugCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _keywordsCtrl;
  late final TextEditingController _bodyCtrl;
  late final TextEditingController _compactCtrl;

  late SkillModeScope _modeScope;
  late SkillActivation _activation;
  late String _framework;
  String _selectedTemplateId = 'blank';
  bool _slugEditedManually = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _slugCtrl = TextEditingController(text: e?.slug ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _keywordsCtrl = TextEditingController(text: e?.triggerKeywords ?? '');
    _bodyCtrl = TextEditingController(text: e?.instructions ?? '');
    _compactCtrl = TextEditingController(text: e?.compactInstructions ?? '');
    _modeScope = e?.modeScope ?? SkillModeScope.builder;
    _activation = e?.activation ?? SkillActivation.auto;
    _framework = e?.frameworkFilter ?? 'all';
    _slugEditedManually = e != null;

    _titleCtrl.addListener(() {
      if (!_slugEditedManually) {
        final next = SkillManager.sanitizeSlug(_titleCtrl.text);
        if (_slugCtrl.text != next) {
          _slugCtrl.text = next;
        }
      }
    });
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _slugCtrl.dispose();
    _descCtrl.dispose();
    _keywordsCtrl.dispose();
    _bodyCtrl.dispose();
    _compactCtrl.dispose();
    super.dispose();
  }

  void _applyTemplate(SkillTemplateOption opt) {
    setState(() {
      _selectedTemplateId = opt.id;
      _titleCtrl.text = opt.title;
      _slugEditedManually = false;
      _slugCtrl.text = opt.title.isEmpty
          ? ''
          : SkillManager.sanitizeSlug(opt.title);
      _descCtrl.text = opt.description;
      _keywordsCtrl.text = opt.triggerKeywords;
      _bodyCtrl.text = opt.instructions;
      _compactCtrl.text = opt.compactInstructions;
      _modeScope = opt.modeScope;
      _activation = opt.activation;
    });
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final saved = await ref.read(skillsProvider.notifier).saveSkill(
      id: widget.existing?.id,
      title: _titleCtrl.text,
      slug: _slugCtrl.text,
      description: _descCtrl.text,
      triggerKeywords: _keywordsCtrl.text,
      instructions: _bodyCtrl.text,
      compactInstructions: _compactCtrl.text,
      modeScope: _modeScope,
      frameworkFilter: _framework,
      activation: _activation,
      source: widget.existing?.source ?? SkillSource.custom,
    );
    if (!mounted) return;
    ref.read(toastProvider.notifier).show(
      'Saved skill "/${saved.slug}"',
      kind: NimoToastKind.success,
    );
    Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isEditing = widget.existing != null;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      maxChildSize: 0.96,
      builder: (ctx, scrollCtrl) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Form(
            key: _formKey,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isEditing ? 'Edit Custom Skill' : 'New Custom Skill',
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const FaIcon(FontAwesomeIcons.xmark, size: 16),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    children: [
                      if (!isEditing) ...[
                        Text(
                          'Starter templates',
                          style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: SkillCatalog.starterTemplates.map((opt) {
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(opt.label),
                                  selected: _selectedTemplateId == opt.id,
                                  onSelected: (_) => _applyTemplate(opt),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: _titleCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Title',
                          hintText: 'e.g. SaaS Landing Pro',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter a skill title'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _slugCtrl,
                        onChanged: (_) => _slugEditedManually = true,
                        decoration: const InputDecoration(
                          labelText: 'Slash Slug',
                          prefixText: '/',
                          hintText: 'saas-landing-pro',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _descCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Description (When to use)',
                          hintText:
                              'Use when building landing pages or pricing UI.',
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _keywordsCtrl,
                        decoration: const InputDecoration(
                          labelText:
                              'Trigger Keywords (optional, comma-separated)',
                          hintText: 'landing, hero, pricing, saas',
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Mode Scope',
                        style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final m in const [
                            (SkillModeScope.builder, 'Builder'),
                            (SkillModeScope.chat, 'Chats'),
                            (SkillModeScope.both, 'Both'),
                          ])
                            ChoiceChip(
                              label: Text(m.$2),
                              selected: _modeScope == m.$1,
                              onSelected: (_) =>
                                  setState(() => _modeScope = m.$1),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Activation',
                        style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final a in const [
                            (SkillActivation.auto, 'Auto match'),
                            (SkillActivation.always, 'Always on'),
                            (SkillActivation.manual, 'Manual (/slug)'),
                          ])
                            ChoiceChip(
                              label: Text(a.$2),
                              selected: _activation == a.$1,
                              onSelected: (_) =>
                                  setState(() => _activation = a.$1),
                            ),
                        ],
                      ),
                      if (_modeScope != SkillModeScope.chat) ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: _framework,
                          decoration: const InputDecoration(
                            labelText: 'Framework Filter',
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'all',
                              child: Text('All Frameworks'),
                            ),
                            DropdownMenuItem(
                              value: 'html',
                              child: Text('HTML / CSS / JS'),
                            ),
                            DropdownMenuItem(
                              value: 'react',
                              child: Text('React'),
                            ),
                            DropdownMenuItem(
                              value: 'next',
                              child: Text('Next.js'),
                            ),
                            DropdownMenuItem(
                              value: 'flutter',
                              child: Text('Flutter'),
                            ),
                            DropdownMenuItem(
                              value: 'kotlin',
                              child: Text('Kotlin / Android'),
                            ),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _framework = v);
                          },
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _bodyCtrl,
                        maxLines: 6,
                        decoration: const InputDecoration(
                          labelText: 'Markdown Instructions',
                          alignLabelWithHint: true,
                          hintText: '- Step 1...\n- Rule 2...',
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Enter instructions for this skill'
                            : null,
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _compactCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: 'Short 4 GB Rule (optional)',
                          hintText:
                              'Compact 1-2 line version for low-RAM offline phones',
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 20, 16),
                  child: Row(
                    children: [
                      if (!isEditing)
                        TextButton.icon(
                          onPressed: () async {
                            final nav = Navigator.of(ctx);
                            final imported = await showImportSkillSheet(
                              context,
                              ref,
                            );
                            if (imported != null && mounted) {
                              nav.pop(imported);
                            }
                          },
                          icon: const FaIcon(
                            FontAwesomeIcons.fileImport,
                            size: 13,
                          ),
                          label: const Text('Import .md / .zip / URL'),
                        ),
                      const Spacer(),
                      FilledButton(
                        onPressed: _save,
                        child: const Text('Save Skill'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ImportSkillSheet extends ConsumerStatefulWidget {
  const _ImportSkillSheet();

  @override
  ConsumerState<_ImportSkillSheet> createState() => _ImportSkillSheetState();
}

class _ImportSkillSheetState extends ConsumerState<_ImportSkillSheet> {
  final _pasteCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pasteCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _importPasted() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final skill = await ref
          .read(skillsProvider.notifier)
          .importFromMarkdown(_pasteCtrl.text);
      if (!mounted) return;
      ref.read(toastProvider.notifier).show(
        'Imported "/${skill.slug}"',
        kind: NimoToastKind.success,
      );
      Navigator.of(context).pop(skill);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromUrl() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final skill = await ref
          .read(skillsProvider.notifier)
          .importFromUrl(_urlCtrl.text);
      if (!mounted) return;
      ref.read(toastProvider.notifier).show(
        'Imported "/${skill.slug}" from URL',
        kind: NimoToastKind.success,
      );
      Navigator.of(context).pop(skill);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLocalFile() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final picked = await NativeBridge.instance.pickSkillFile();
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final isZip = picked.name.toLowerCase().endsWith('.zip') ||
          (picked.bytes.length >= 2 &&
              picked.bytes[0] == 0x50 &&
              picked.bytes[1] == 0x4B);
      final skill = isZip
          ? await ref
                .read(skillsProvider.notifier)
                .importFromZipBytes(picked.bytes)
          : await ref
                .read(skillsProvider.notifier)
                .importFromMarkdown(
                  utf8.decode(picked.bytes, allowMalformed: true),
                );
      if (!mounted) return;
      ref.read(toastProvider.notifier).show(
        'Imported "/${skill.slug}" from ${picked.name}',
        kind: NimoToastKind.success,
      );
      Navigator.of(context).pop(skill);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            24 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Import SKILL.md',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const FaIcon(FontAwesomeIcons.xmark, size: 16),
                ),
              ],
            ),
            if (_error != null) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(color: scheme.onErrorContainer, fontSize: 12),
                ),
              ),
            ],
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _pickLocalFile,
              icon: const FaIcon(FontAwesomeIcons.fileArrowUp, size: 13),
              label: const Text('Pick .md or .zip File from Device'),
            ),
            const SizedBox(height: 16),
            Text(
              'Import from HTTPS URL',
              style: Theme.of(ctx).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlCtrl,
                    decoration: const InputDecoration(
                      hintText: 'https://raw.githubusercontent.com/.../SKILL.md',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : _importFromUrl,
                  child: const Text('Fetch'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Or Paste SKILL.md / Markdown',
              style: Theme.of(ctx).textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _pasteCtrl,
              maxLines: 7,
              decoration: const InputDecoration(
                hintText:
                    '---\nname: my-skill\ndescription: Use when...\n---\n\n# Instructions\n- Rule 1...',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _importPasted,
              child: Text(_busy ? 'Importing…' : 'Import Pasted Skill'),
            ),
          ],
        );
      },
    );
  }
}
