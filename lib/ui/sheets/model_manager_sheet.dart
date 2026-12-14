import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../core/security/secure_vault.dart';
import '../../core/services/hf_model_pull_service.dart';
import '../../core/services/model_download_service.dart';
import '../../core/services/notifications_service.dart';
import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

Future<void> showModelManagerSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _ModelManagerContent(),
  );
}

class _ModelManagerContent extends ConsumerStatefulWidget {
  const _ModelManagerContent();

  @override
  ConsumerState<_ModelManagerContent> createState() =>
      _ModelManagerContentState();
}

class _ModelManagerContentState extends ConsumerState<_ModelManagerContent> {
  final _vault = SecureVault();
  final _pullService = HfModelPullService();
  final _pullInputCtrl = TextEditingController();
  final _hfTokenCtrl = TextEditingController();
  final _customPathCtrl = TextEditingController();

  ModelPullSource _source = ModelPullSource.huggingFace;
  ModelCategory? _categoryFilter; // null = All

  bool _hasHfToken = false;
  bool _searching = false;
  String? _pullError;
  List<HfRepoSearchHit> _repoHits = const [];
  List<LocalModelInfo> _repoFiles = const [];
  String? _inspectedRepo;

  @override
  void initState() {
    super.initState();
    _loadTokenState();
    Future<void>.microtask(
      () => ref.read(modelRuntimeStatusProvider.notifier).refresh(),
    );
  }

  Future<void> _loadTokenState() async {
    final t = await _vault.readHuggingFaceToken();
    if (mounted) {
      setState(() => _hasHfToken = t != null && t.isNotEmpty);
    }
  }

  @override
  void dispose() {
    _pullInputCtrl.dispose();
    _hfTokenCtrl.dispose();
    _customPathCtrl.dispose();
    super.dispose();
  }

  Future<void> _handlePullSearch([String? overrideQuery]) async {
    final query = (overrideQuery ?? _pullInputCtrl.text).trim();
    if (query.isEmpty) return;

    setState(() {
      _searching = true;
      _pullError = null;
      _repoHits = const [];
      _repoFiles = const [];
      _inspectedRepo = null;
    });

    final token = await _vault.readHuggingFaceToken();

    // 1. Direct .gguf HTTPS URL (Hugging Face, ModelScope, GitHub Releases, CDN)
    final directModel = HfModelPullService.parseDirectGgufUrl(query);
    if (directModel != null) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _repoFiles = [directModel];
        _inspectedRepo = directModel.hfRepo;
      });
      return;
    }

    try {
      // 2. Ollama Registry pull (selected or "ollama pull ..." or "model:tag")
      final looksLikeOllama =
          _source == ModelPullSource.ollama ||
          query.startsWith('ollama pull ') ||
          (query.contains(':') && !query.contains('://'));
      if (looksLikeOllama) {
        final model = await _pullService.inspectOllamaModel(query);
        if (!mounted) return;
        setState(() {
          _searching = false;
          if (model != null) {
            _repoFiles = [model];
            _inspectedRepo = model.hfRepo;
          } else {
            _pullError = 'Could not find Ollama model "$query".';
          }
        });
        return;
      }

      // 3. Direct Hugging Face repo ID (e.g. "Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF")
      if (query.contains('/') && !query.contains(' ')) {
        final files = await _pullService.inspectRepoGgufFiles(
          query,
          hfToken: token,
        );
        if (!mounted) return;
        setState(() {
          _searching = false;
          _repoFiles = files;
          _inspectedRepo = query;
          if (files.isEmpty) {
            _pullError = 'No .gguf files found in "$query".';
          }
        });
        return;
      }

      // 4. Keyword search across Hugging Face GGUF models
      final hits = await _pullService.searchGgufRepos(query, hfToken: token);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _repoHits = hits;
        if (hits.isEmpty) {
          _pullError = 'No GGUF models matched "$query".';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _pullError =
            'Could not reach registry. Check internet connection or model name.';
      });
    }
  }

  Future<void> _inspectRepo(String repoId) async {
    setState(() {
      _searching = true;
      _pullError = null;
      _repoFiles = const [];
      _inspectedRepo = repoId;
    });
    try {
      final token = await _vault.readHuggingFaceToken();
      final files = await _pullService.inspectRepoGgufFiles(
        repoId,
        hfToken: token,
      );
      if (!mounted) return;
      setState(() {
        _searching = false;
        _repoFiles = files;
        if (files.isEmpty) {
          _pullError = 'No .gguf quantizations found in $repoId.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _pullError = 'Failed to fetch file list for $repoId.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final allModels = ref.watch(modelsProvider);
    final runtimeStatus = ref.watch(modelRuntimeStatusProvider);
    final models = _categoryFilter == null
        ? allModels
        : allModels.where((m) => m.category == _categoryFilter).toList();
    final activeModel = allModels
        .where((m) => m.isActive && m.isDownloaded)
        .firstOrNull;
    final profile = ref.watch(deviceProfileProvider);
    final deviceRamGb = (profile.totalRamMb / 1024).round();
    final scheme = Theme.of(context).colorScheme;

    final searchHint = switch (_source) {
      ModelPullSource.huggingFace =>
        'Search Hugging Face or paste user/repo',
      ModelPullSource.ollama =>
        'e.g. qwen2.5-coder:1.5b, llama3.2:1b, phi4-mini',
      ModelPullSource.directUrl =>
        'Paste HTTPS .gguf URL (ModelScope, GitHub Releases)',
    };

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          children: [
            Row(
              children: [
                FaIcon(
                  FontAwesomeIcons.microchip,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Pull & Manage Local Models',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Chip(
                  label: Text('${deviceRamGb}GB RAM'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Pull coding or general models from Hugging Face, Ollama, ModelScope, or GitHub Releases to run 100% offline.',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            _LocalModelStatusCard(
              status: runtimeStatus,
              activeModel: activeModel,
              onCheck: () =>
                  ref.read(modelRuntimeStatusProvider.notifier).refresh(),
              onLoad: activeModel == null
                  ? null
                  : () => ref
                        .read(modelsProvider.notifier)
                        .activateModel(activeModel),
              onUnload: () =>
                  ref.read(modelsProvider.notifier).unloadActiveModel(),
            ),
            const SizedBox(height: 12),
            SegmentedButton<ModelPullSource>(
              segments: const [
                ButtonSegment(
                  value: ModelPullSource.huggingFace,
                  label: Text('Hugging Face'),
                ),
                ButtonSegment(
                  value: ModelPullSource.ollama,
                  label: Text('Ollama'),
                ),
                ButtonSegment(
                  value: ModelPullSource.directUrl,
                  label: Text('URL / Mirror'),
                ),
              ],
              selected: {_source},
              onSelectionChanged: (values) {
                setState(() {
                  _source = values.first;
                  _pullError = null;
                  _repoHits = const [];
                  _repoFiles = const [];
                });
              },
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _pullInputCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _handlePullSearch(),
                    decoration: InputDecoration(
                      hintText: searchHint,
                      prefixIcon: const Padding(
                        padding: EdgeInsets.all(12),
                        child: FaIcon(FontAwesomeIcons.magnifyingGlass, size: 14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching ? null : () => _handlePullSearch(),
                  child: const Text('Pull'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _source == ModelPullSource.ollama
                  ? [
                      _quickChip('qwen2.5-coder:1.5b', 'qwen2.5-coder:1.5b'),
                      _quickChip('llama3.2:1b', 'llama3.2:1b'),
                      _quickChip('smollm2:1.7b', 'smollm2:1.7b'),
                      _quickChip('gemma3:1b', 'gemma3:1b'),
                      _quickChip('phi4-mini', 'phi4-mini'),
                    ]
                  : [
                      _quickChip(
                        'Qwen2.5-Coder 1.5B',
                        'Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF',
                      ),
                      _quickChip(
                        'SmolLM2 1.7B',
                        'bartowski/SmolLM2-1.7B-Instruct-GGUF',
                      ),
                      _quickChip(
                        'Phi-4 Mini',
                        'bartowski/microsoft_Phi-4-mini-instruct-GGUF',
                      ),
                      _quickChip('DeepSeek Coder', 'deepseek coder gguf'),
                    ],
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
            if (_pullError != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _pullError!,
                  style: TextStyle(color: scheme.error, fontSize: 13),
                ),
              ),
            if (_repoHits.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'MATCHING HUGGING FACE REPOS',
                style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              ..._repoHits.map(
                (hit) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(
                      hit.repoId,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text('${hit.downloads} downloads • ${hit.license}'),
                    trailing: const FaIcon(
                      FontAwesomeIcons.chevronRight,
                      size: 12,
                    ),
                    onTap: () => _inspectRepo(hit.repoId),
                  ),
                ),
              ),
            ],
            if (_repoFiles.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'READY TO PULL (${_inspectedRepo ?? ""})',
                      style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _repoFiles = const []),
                    child: const Text('Clear'),
                  ),
                ],
              ),
              ..._repoFiles.map((fileModel) {
                final fits = fileModel.minRamGb <= deviceRamGb;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    title: Text(
                      fileModel.filename,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '${fileModel.sizeBytes > 0 ? fileModel.sizeReadable : "Direct URL"} • ${fits ? "Fits ${deviceRamGb}GB RAM" : "Needs ${fileModel.minRamGb}GB+ RAM"} • ${fileModel.license}',
                    ),
                    trailing: FilledButton.tonalIcon(
                      onPressed: () async {
                        await _handleDownloadTap(fileModel);
                        if (mounted) {
                          setState(() => _repoFiles = const []);
                        }
                      },
                      icon: const FaIcon(FontAwesomeIcons.download, size: 12),
                      label: const Text('Pull & Use'),
                    ),
                  ),
                );
              }),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  'CATALOG & PULLED MODELS',
                  style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: 0.8,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                ChoiceChip(
                  label: const Text('All'),
                  selected: _categoryFilter == null,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _categoryFilter = null),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('Coding'),
                  selected: _categoryFilter == ModelCategory.coding,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _categoryFilter = ModelCategory.coding),
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: const Text('General'),
                  selected: _categoryFilter == ModelCategory.general,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      setState(() => _categoryFilter = ModelCategory.general),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...models.map((model) {
              final tooHeavy = model.minRamGb > deviceRamGb + 1;
              final existsOnDisk =
                  model.localPath != null &&
                  model.localPath!.isNotEmpty &&
                  File(model.localPath!).existsSync();
              final isLoadedActive =
                  model.isActive && existsOnDisk && runtimeStatus.modelLoaded;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              model.displayName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          Chip(
                            label: Text(
                              model.category == ModelCategory.coding
                                  ? 'Coding'
                                  : 'General',
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          if (model.isActive) ...[
                            const SizedBox(width: 6),
                            Chip(
                              label: Text(
                                !existsOnDisk
                                    ? 'File Missing'
                                    : isLoadedActive
                                    ? 'Active • Loaded'
                                    : 'Selected (Unloaded)',
                              ),
                              backgroundColor: !existsOnDisk
                                  ? scheme.errorContainer
                                  : isLoadedActive
                                  ? scheme.primaryContainer
                                  : scheme.secondaryContainer,
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${model.tierLabel} • ${model.sizeBytes > 0 ? model.sizeReadable : "Custom size"} • ${model.license}',
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (tooHeavy)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Requires ${model.minRamGb} GB+ RAM (may be slow on your phone)',
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (model.isDownloading || model.isPaused) ...[
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: model.downloadProgress > 0
                              ? model.downloadProgress
                              : null,
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Text(
                              model.isPaused
                                  ? 'Paused'
                                  : '${(model.downloadProgress * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(fontSize: 12),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () => model.isPaused
                                  ? ref
                                      .read(modelsProvider.notifier)
                                      .resume(model.id)
                                  : ref
                                      .read(modelsProvider.notifier)
                                      .pause(model.id),
                              child: Text(model.isPaused ? 'Resume' : 'Pause'),
                            ),
                            TextButton(
                              onPressed: () => ref
                                  .read(modelsProvider.notifier)
                                  .cancel(model.id),
                              child: const Text('Cancel'),
                            ),
                          ],
                        ),
                      ] else ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            if (model.isDownloaded && existsOnDisk) ...[
                              if (isLoadedActive)
                                OutlinedButton.icon(
                                  onPressed: () => ref
                                      .read(modelsProvider.notifier)
                                      .unloadActiveModel(),
                                  icon: const FaIcon(
                                    FontAwesomeIcons.circleCheck,
                                    size: 13,
                                  ),
                                  label: const Text('Loaded • Unload'),
                                )
                              else
                                FilledButton.tonalIcon(
                                  onPressed: () => ref
                                      .read(modelsProvider.notifier)
                                      .activateModel(model),
                                  icon: const FaIcon(
                                    FontAwesomeIcons.bolt,
                                    size: 13,
                                  ),
                                  label: Text(
                                    model.isActive
                                        ? 'Load into RAM'
                                        : 'Use Model',
                                  ),
                                ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Delete local model file',
                                onPressed: () async {
                                  final ok = await showConfirmPopup(
                                    context: context,
                                    title: 'Delete ${model.displayName}?',
                                    message:
                                        'Frees local storage. You can re-pull it anytime.',
                                    confirmLabel: 'Delete',
                                    destructive: true,
                                  );
                                  if (ok) {
                                    await ref
                                        .read(modelsProvider.notifier)
                                        .deleteLocalModel(model);
                                  }
                                },
                                icon: const FaIcon(
                                  FontAwesomeIcons.trash,
                                  size: 14,
                                ),
                              ),
                            ] else
                              FilledButton.icon(
                                onPressed: () => _handleDownloadTap(model),
                                icon: const FaIcon(
                                  FontAwesomeIcons.download,
                                  size: 13,
                                ),
                                label: Text(
                                  model.isDownloaded ? 'Re-pull' : 'Pull & Use',
                                ),
                              ),
                            if (!model.isVerified) ...[
                              const SizedBox(width: 8),
                              const Text(
                                'User-imported (unverified)',
                                style: TextStyle(fontSize: 11),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
            const SizedBox(height: 12),
            ExpansionTile(
              title: const Text('Advanced: Hugging Face Token & Local GGUF'),
              childrenPadding: const EdgeInsets.only(bottom: 12),
              children: [
                TextField(
                  controller: _hfTokenCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: _hasHfToken
                        ? 'Hugging Face Token (saved in Keystore)'
                        : 'Optional Hugging Face Token (hf_...)',
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: () async {
                      await _vault.saveHuggingFaceToken(_hfTokenCtrl.text);
                      _hfTokenCtrl.clear();
                      await _loadTokenState();
                      if (!mounted) return;
                      ref.read(toastProvider.notifier).show(
                        'Saved Hugging Face token securely',
                        kind: NimoToastKind.success,
                      );
                    },
                    child: const Text('Save Token'),
                  ),
                ),
                const Divider(height: 24),
                TextField(
                  controller: _customPathCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Local .gguf path on device',
                    hintText: '/storage/emulated/0/Download/model.gguf',
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: () async {
                      final path = _customPathCtrl.text.trim();
                      final ok = await ModelDownloadService.instance
                          .importCustomGguf(
                            sourceFilePath: path,
                            modelId: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                          );
                      if (!mounted) return;
                      if (ok) {
                        await ref.read(modelsProvider.notifier).reloadFromDb();
                      }
                      ref.read(toastProvider.notifier).show(
                        ok
                            ? 'Imported custom GGUF (badged unverified)'
                            : 'Invalid or unreadable .gguf file',
                        kind: ok ? NimoToastKind.success : NimoToastKind.error,
                      );
                    },
                    child: const Text('Import Local GGUF'),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _quickChip(String label, String query) {
    return ActionChip(
      label: Text(label),
      onPressed: () {
        _pullInputCtrl.text = query;
        _handlePullSearch(query);
      },
    );
  }

  Future<void> _handleDownloadTap(LocalModelInfo model) async {
    final prompted = await NotificationsService.instance.hasPromptedPermission();
    if (!prompted && mounted) {
      final allow = await showPrePermissionPopup(
        context: context,
        title: 'Stay updated on downloads & builds',
        message:
            'Allow notifications so Nimo AI can notify you when pulled models finish downloading.',
        allowLabel: 'Allow',
      );
      if (allow) {
        await NotificationsService.instance.requestSystemNotificationPermission();
      } else {
        await NotificationsService.instance.markPermissionPrompted();
      }
    }
    await ref.read(modelsProvider.notifier).startDownload(model);
  }
}

class _LocalModelStatusCard extends StatelessWidget {
  const _LocalModelStatusCard({
    required this.status,
    required this.activeModel,
    required this.onCheck,
    required this.onLoad,
    required this.onUnload,
  });

  final ModelRuntimeStatus status;
  final LocalModelInfo? activeModel;
  final VoidCallback onCheck;
  final VoidCallback? onLoad;
  final VoidCallback onUnload;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isLoaded = status.modelLoaded && status.fileExistsOnDisk;
    final hasFileUnloaded =
        activeModel != null && status.fileExistsOnDisk && !status.modelLoaded;
    final isMissing = activeModel != null && !status.fileExistsOnDisk;

    final badgeColor = isLoaded
        ? Colors.green
        : isMissing
        ? scheme.error
        : hasFileUnloaded
        ? Colors.amber
        : scheme.outline;
    final titleText = isLoaded
        ? 'Local Model Active & Loaded'
        : isMissing
        ? 'Active Model File Missing'
        : hasFileUnloaded
        ? 'Downloaded, Not Loaded in RAM'
        : status.downloadedCount > 0
        ? '${status.downloadedCount} Model(s) Downloaded (None Active)'
        : 'No Local Model Downloaded';

    final sizeMb = status.fileSizeBytes != null
        ? ' • ${(status.fileSizeBytes! / (1024 * 1024)).toStringAsFixed(0)} MB on disk'
        : '';
    final engineText = status.nativeAvailable ? 'Engine Ready' : 'Engine Off';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: badgeColor.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: badgeColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  titleText,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: status.checking ? null : onCheck,
                icon: status.checking
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const FaIcon(FontAwesomeIcons.arrowsRotate, size: 12),
                label: const Text('Check'),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${status.statusMessage}$sizeMb • $engineText',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (hasFileUnloaded || isLoaded) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (hasFileUnloaded && onLoad != null)
                  FilledButton.tonalIcon(
                    onPressed: onLoad,
                    icon: const FaIcon(FontAwesomeIcons.bolt, size: 12),
                    label: const Text('Load Now'),
                  ),
                if (isLoaded)
                  OutlinedButton.icon(
                    onPressed: onUnload,
                    icon: const FaIcon(FontAwesomeIcons.powerOff, size: 12),
                    label: const Text('Unload RAM'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
