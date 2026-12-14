import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../core/security/secure_vault.dart';
import '../../core/services/hf_model_pull_service.dart';
import '../../core/services/model_download_service.dart';
import '../../core/services/notifications_service.dart';
import '../../core/services/openrouter_oauth_service.dart';
import '../../core/services/remote_ai_service.dart';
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

enum _ModelSheetSection { localOffline, customApiKeys }

class _ModelManagerContentState extends ConsumerState<_ModelManagerContent> {
  final _vault = SecureVault();
  final _pullService = HfModelPullService();
  final _pullInputCtrl = TextEditingController();
  final _hfTokenCtrl = TextEditingController();
  final _customPathCtrl = TextEditingController();

  _ModelSheetSection _section = _ModelSheetSection.localOffline;
  ModelPullSource _source = ModelPullSource.huggingFace;
  ModelCategory? _categoryFilter; // null = All

  bool _hasHfToken = false;
  bool _searching = false;
  String? _pullError;
  List<HfRepoSearchHit> _repoHits = const [];
  List<LocalModelInfo> _repoFiles = const [];
  String? _inspectedRepo;
  String? _testingProviderId;
  CustomAiPresetCategory? _presetCategory;
  bool _oauthRunning = false;
  bool _testingAll = false;
  Map<String, ({bool ok, String message, int latencyMs})> _liveTestResults =
      const {};

  @override
  void initState() {
    super.initState();
    _loadTokenState();
    if (ref.read(customProvidersProvider).any((p) => p.isActive)) {
      _section = _ModelSheetSection.customApiKeys;
    }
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
    final customProviders = ref.watch(customProvidersProvider);
    final activeCustom = customProviders.where((p) => p.isActive).firstOrNull;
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
                  _section == _ModelSheetSection.localOffline
                      ? FontAwesomeIcons.microchip
                      : FontAwesomeIcons.key,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _section == _ModelSheetSection.localOffline
                        ? 'Pull & Manage Local Models'
                        : 'Custom AI Models & API Keys',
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
            const SizedBox(height: 10),
            SegmentedButton<_ModelSheetSection>(
              segments: const [
                ButtonSegment(
                  value: _ModelSheetSection.localOffline,
                  icon: FaIcon(FontAwesomeIcons.microchip, size: 12),
                  label: Text('Local Offline'),
                ),
                ButtonSegment(
                  value: _ModelSheetSection.customApiKeys,
                  icon: FaIcon(FontAwesomeIcons.key, size: 12),
                  label: Text('Custom API Keys'),
                ),
              ],
              selected: {_section},
              onSelectionChanged: (sel) => setState(() => _section = sel.first),
            ),
            const SizedBox(height: 12),
            if (_section == _ModelSheetSection.customApiKeys) ...[
              ..._buildCustomProvidersChildren(
                ctx,
                customProviders,
                activeCustom,
              ),
            ] else ...[
              if (activeCustom != null) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      FaIcon(
                        FontAwesomeIcons.cloud,
                        size: 14,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Using custom AI: ${activeCustom.label}. Tap Use on a local model or Switch Offline below.',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () => ref
                            .read(customProvidersProvider.notifier)
                            .deactivateAll(),
                        child: const Text('Use Local'),
                      ),
                    ],
                  ),
                ),
              ],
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
          ],
        );
      },
    );
  }

  List<Widget> _buildCustomProvidersChildren(
    BuildContext ctx,
    List<CustomAiProvider> providers,
    CustomAiProvider? activeCustom,
  ) {
    final scheme = Theme.of(ctx).colorScheme;
    return [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            FaIcon(FontAwesomeIcons.shieldHalved, size: 15, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'API keys are encrypted in Android Keystore via SecureVault. Connect cloud APIs, FreeLLMAPI, or Ollama.',
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              scheme.primaryContainer.withValues(alpha: 0.55),
              scheme.secondaryContainer.withValues(alpha: 0.45),
            ],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FaIcon(
                  FontAwesomeIcons.bolt,
                  size: 14,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    '1-Tap Sign-In with OpenRouter',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                Chip(
                  label: const Text('Gmail / Google'),
                  visualDensity: VisualDensity.compact,
                  labelStyle: const TextStyle(fontSize: 10.5),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Sign in once in browser to access ChatGPT, Claude, DeepSeek, and Gemini models under one auto-detected key.',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _oauthRunning ? null : _connectWithOpenRouterOAuth,
                  icon: _oauthRunning
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const FaIcon(
                          FontAwesomeIcons.arrowUpRightFromSquare,
                          size: 11,
                        ),
                  label: Text(
                    _oauthRunning
                        ? 'Waiting for browser...'
                        : 'Sign in with OpenRouter',
                  ),
                ),
                if (_oauthRunning) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () async {
                      await OpenRouterOAuthService.instance.cancel();
                      if (mounted) setState(() => _oauthRunning = false);
                    },
                    child: const Text('Cancel'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      if (activeCustom != null) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: activeCustom.isLocalNetworkEndpoint
                      ? Colors.green
                      : Colors.lightBlue,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Active: ${activeCustom.label}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ),
                    ),
                    Text(
                      '${activeCustom.modelId} • ${activeCustom.isLocalNetworkEndpoint ? "Local Network" : "Cloud API"}',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton(
                onPressed: () => ref
                    .read(customProvidersProvider.notifier)
                    .deactivateAll(),
                child: const Text('Switch Offline'),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: Text(
              'QUICK ADD PRESET',
              style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: () => _openCustomProviderEditor(),
            icon: const FaIcon(FontAwesomeIcons.plus, size: 12),
            label: const Text('Add Key'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            ChoiceChip(
              label: const Text('All'),
              selected: _presetCategory == null,
              onSelected: (_) => setState(() => _presetCategory = null),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('Free / Account'),
              selected: _presetCategory == CustomAiPresetCategory.freeAndAccount,
              onSelected: (_) => setState(
                () => _presetCategory = CustomAiPresetCategory.freeAndAccount,
              ),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('Cloud APIs'),
              selected: _presetCategory == CustomAiPresetCategory.cloud,
              onSelected: (_) =>
                  setState(() => _presetCategory = CustomAiPresetCategory.cloud),
            ),
            const SizedBox(width: 6),
            ChoiceChip(
              label: const Text('Self-Hosted'),
              selected: _presetCategory == CustomAiPresetCategory.selfHosted,
              onSelected: (_) => setState(
                () => _presetCategory = CustomAiPresetCategory.selfHosted,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: RemoteAiService.presets
            .where((p) => _presetCategory == null || p.category == _presetCategory)
            .map((preset) {
              return ActionChip(
                avatar: FaIcon(
                  preset.category == CustomAiPresetCategory.selfHosted
                      ? FontAwesomeIcons.server
                      : FontAwesomeIcons.bolt,
                  size: 11,
                  color: scheme.primary,
                ),
                label: Text(preset.label),
                onPressed: () => _openCustomProviderEditor(preset: preset),
              );
            })
            .toList(),
      ),
      const SizedBox(height: 18),
      Row(
        children: [
          Expanded(
            child: Text(
              'SAVED PROVIDERS (${providers.length})',
              style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.8,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (providers.isNotEmpty)
            TextButton.icon(
              onPressed: _testingAll ? null : () => _runTestAll(providers),
              icon: _testingAll
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const FaIcon(FontAwesomeIcons.gaugeHigh, size: 12),
              label: Text(_testingAll ? 'Testing...' : 'Test All'),
            ),
        ],
      ),
      const SizedBox(height: 8),
      if (providers.isEmpty)
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
          ),
          child: Column(
            children: [
              FaIcon(
                FontAwesomeIcons.key,
                size: 24,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 8),
              const Text(
                'No custom API keys added yet',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Pick a preset above (OpenAI, Gemini, Claude, OpenRouter, Groq, or Custom URL) to connect your own model.',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        )
      else
        ...providers.map((p) {
          final isTesting = _testingProviderId == p.id || _testingAll;
          final liveRes = _liveTestResults[p.id];
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      FaIcon(
                        p.isLocalNetworkEndpoint
                            ? FontAwesomeIcons.server
                            : FontAwesomeIcons.cloud,
                        size: 14,
                        color: p.isActive
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          p.label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                      ),
                      if (p.lastTestedOk)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Chip(
                            label: const Text('Verified'),
                            visualDensity: VisualDensity.compact,
                            labelStyle: const TextStyle(fontSize: 10.5),
                          ),
                        ),
                      Chip(
                        label: Text(
                          p.isLocalNetworkEndpoint ? 'LAN' : 'Cloud',
                        ),
                        visualDensity: VisualDensity.compact,
                        labelStyle: const TextStyle(fontSize: 10.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${p.modelId} • ${p.baseUrl}',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FutureBuilder<String?>(
                    future: _vault.readCustomAiKey(p.id),
                    builder: (_, snap) {
                      final raw = snap.data;
                      final masked = (raw == null || raw.isEmpty)
                          ? 'Key: None (LAN / unauthenticated)'
                          : raw.length > 6
                          ? 'Key: ••••••${raw.substring(raw.length - 4)}'
                          : 'Key: Saved in Keystore';
                      return Text(
                        masked,
                        style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFamily: 'monospace',
                        ),
                      );
                    },
                  ),
                  if (liveRes != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      liveRes.ok
                          ? 'Live check: ${liveRes.latencyMs}ms'
                          : liveRes.message,
                      style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                        color: liveRes.ok ? Colors.green : scheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (p.isActive)
                        FilledButton.tonalIcon(
                          onPressed: null,
                          icon: const FaIcon(FontAwesomeIcons.check, size: 11),
                          label: const Text('Active'),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: () => ref
                              .read(customProvidersProvider.notifier)
                              .activateProvider(p),
                          icon: const FaIcon(FontAwesomeIcons.bolt, size: 11),
                          label: const Text('Use'),
                        ),
                      OutlinedButton.icon(
                        onPressed: isTesting
                            ? null
                            : () async {
                                setState(() => _testingProviderId = p.id);
                                final key =
                                    await _vault.readCustomAiKey(p.id) ?? '';
                                final res = await RemoteAiService.instance
                                    .testConnection(
                                      protocol: p.protocol,
                                      baseUrl: p.baseUrl,
                                      modelId: p.modelId,
                                      apiKey: key,
                                    );
                                if (!mounted) return;
                                setState(() {
                                  _testingProviderId = null;
                                  _liveTestResults = {
                                    ..._liveTestResults,
                                    p.id: res,
                                  };
                                });
                                if (res.ok && !p.lastTestedOk) {
                                  await ref
                                      .read(customProvidersProvider.notifier)
                                      .saveProvider(
                                        p.copyWith(lastTestedOk: true),
                                      );
                                }
                                ref.read(toastProvider.notifier).show(
                                  res.message,
                                  kind: res.ok
                                      ? NimoToastKind.success
                                      : NimoToastKind.error,
                                );
                              },
                        icon: isTesting
                            ? const SizedBox(
                                width: 11,
                                height: 11,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const FaIcon(FontAwesomeIcons.plug, size: 11),
                        label: const Text('Test'),
                      ),
                      OutlinedButton(
                        onPressed: () => _openCustomProviderEditor(existing: p),
                        child: const Text('Edit'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _quickPickModelForProvider(p),
                        icon: const FaIcon(FontAwesomeIcons.listUl, size: 11),
                        label: const Text('Models'),
                      ),
                      IconButton(
                        tooltip: 'Delete provider',
                        icon: const FaIcon(FontAwesomeIcons.trash, size: 13),
                        onPressed: () async {
                          final ok = await showConfirmPopup(
                            context: context,
                            title: 'Delete ${p.label}?',
                            message:
                                'Removes this provider and erases its API key from Android Keystore.',
                            confirmLabel: 'Delete',
                            destructive: true,
                          );
                          if (ok) {
                            await ref
                                .read(customProvidersProvider.notifier)
                                .deleteProvider(p);
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  Future<void> _connectWithOpenRouterOAuth() async {
    setState(() => _oauthRunning = true);
    try {
      final apiKey = await OpenRouterOAuthService.instance
          .authenticateWithBrowser();
      if (!mounted) return;
      if (apiKey == null || apiKey.isEmpty) {
        setState(() => _oauthRunning = false);
        return;
      }

      final preset = RemoteAiService.presets.firstWhere(
        (p) => p.id == 'openrouter',
      );
      final models = await RemoteAiService.instance.fetchAvailableModels(
        protocol: preset.protocol,
        baseUrl: preset.baseUrl,
        apiKey: apiKey,
      );
      final chosenModel = models.contains(preset.defaultModelId)
          ? preset.defaultModelId
          : (models.isNotEmpty ? models.first : preset.defaultModelId);

      final testRes = await RemoteAiService.instance.testConnection(
        protocol: preset.protocol,
        baseUrl: preset.baseUrl,
        modelId: chosenModel,
        apiKey: apiKey,
      );

      final provider = CustomAiProvider(
        id: 'openrouter_oauth',
        label: 'OpenRouter (OAuth)',
        protocol: preset.protocol,
        baseUrl: preset.baseUrl,
        modelId: chosenModel,
        isActive: true,
        lastTestedOk: testRes.ok,
        createdAt: DateTime.now(),
      );

      final notifier = ref.read(customProvidersProvider.notifier);
      await notifier.saveProvider(provider, apiKey: apiKey);
      await notifier.activateProvider(provider);
      if (!mounted) return;
      setState(() {
        _oauthRunning = false;
        _liveTestResults = {..._liveTestResults, provider.id: testRes};
      });
      ref.read(toastProvider.notifier).show(
        'Connected OpenRouter (${models.length} models found)',
        kind: NimoToastKind.success,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _oauthRunning = false);
      ref.read(toastProvider.notifier).show(
        'OpenRouter sign-in failed: $e',
        kind: NimoToastKind.error,
      );
    }
  }

  Future<void> _runTestAll(List<CustomAiProvider> providers) async {
    setState(() => _testingAll = true);
    final results = await RemoteAiService.instance.testAllProviders(
      providers: providers,
      readKey: _vault.readCustomAiKey,
    );
    if (!mounted) return;
    final notifier = ref.read(customProvidersProvider.notifier);
    for (final p in providers) {
      final res = results[p.id];
      if (res != null && res.ok && !p.lastTestedOk) {
        await notifier.saveProvider(p.copyWith(lastTestedOk: true));
      }
    }
    if (!mounted) return;
    final okCount = results.values.where((r) => r.ok).length;
    setState(() {
      _testingAll = false;
      _liveTestResults = {..._liveTestResults, ...results};
    });
    ref.read(toastProvider.notifier).show(
      'Tested ${providers.length} provider(s): $okCount reachable',
      kind: okCount > 0 ? NimoToastKind.success : NimoToastKind.error,
    );
  }

  Future<void> _quickPickModelForProvider(CustomAiProvider p) async {
    final key = await _vault.readCustomAiKey(p.id) ?? '';
    if (!mounted) return;
    final matchingPreset = RemoteAiService.presets
        .where((preset) => preset.baseUrl == p.baseUrl)
        .firstOrNull;
    final fetchedFuture = RemoteAiService.instance.fetchAvailableModels(
      protocol: p.protocol,
      baseUrl: p.baseUrl,
      apiKey: key,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: FutureBuilder<List<String>>(
            future: fetchedFuture,
            builder: (_, snap) {
              final suggestions =
                  matchingPreset?.quickModelSuggestions ?? const <String>[];
              final fetched = snap.data ?? const <String>[];
              final combined = {...suggestions, ...fetched}.toList();
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Select Model • ${p.label}',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (snap.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  if (combined.isEmpty)
                    const Text(
                      'No models returned from this endpoint. Use Edit to enter a Model ID manually.',
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 340),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: combined.length,
                        itemBuilder: (_, i) {
                          final modelId = combined[i];
                          final selected = modelId == p.modelId;
                          return ListTile(
                            dense: true,
                            title: Text(
                              modelId,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                            trailing: selected
                                ? const FaIcon(FontAwesomeIcons.check, size: 12)
                                : null,
                            onTap: () async {
                              final updated = p.copyWith(modelId: modelId);
                              await ref
                                  .read(customProvidersProvider.notifier)
                                  .saveProvider(updated);
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            },
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _openCustomProviderEditor({
    CustomAiProvider? existing,
    CustomAiPreset? preset,
  }) async {
    final existingKey = existing != null
        ? (await _vault.readCustomAiKey(existing.id) ?? '')
        : '';
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CustomProviderEditorSheet(
        existing: existing,
        preset: preset,
        initialApiKey: existingKey,
        onSave: (provider, apiKey, activate) async {
          final notifier = ref.read(customProvidersProvider.notifier);
          await notifier.saveProvider(provider, apiKey: apiKey);
          if (activate) {
            await notifier.activateProvider(provider);
          }
        },
      ),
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

class _CustomProviderEditorSheet extends StatefulWidget {
  const _CustomProviderEditorSheet({
    required this.initialApiKey,
    required this.onSave,
    this.existing,
    this.preset,
  });

  final CustomAiProvider? existing;
  final CustomAiPreset? preset;
  final String initialApiKey;
  final Future<void> Function(
    CustomAiProvider provider,
    String apiKey,
    bool activate,
  )
  onSave;

  @override
  State<_CustomProviderEditorSheet> createState() =>
      _CustomProviderEditorSheetState();
}

class _CustomProviderEditorSheetState
    extends State<_CustomProviderEditorSheet> {
  final _labelCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController();

  late CustomAiProtocol _protocol;
  bool _obscureKey = true;
  bool _testing = false;
  bool _fetchingModels = false;
  bool _saving = false;
  ({bool ok, String message, int latencyMs})? _testResult;
  List<String> _fetchedModels = const [];
  String? _formError;
  String? _detectedHint;
  String? _savedHfToken;
  String? _autoFetchedForPresetId;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final preset = widget.preset ?? RemoteAiService.presets.first;
    if (existing != null) {
      _protocol = existing.protocol;
      _labelCtrl.text = existing.label;
      _urlCtrl.text = existing.baseUrl;
      _modelCtrl.text = existing.modelId;
      _keyCtrl.text = widget.initialApiKey;
    } else {
      _protocol = preset.protocol;
      _labelCtrl.text = preset.label;
      _urlCtrl.text = preset.baseUrl;
      _modelCtrl.text = preset.defaultModelId;
    }
    _loadHfToken();
  }

  Future<void> _loadHfToken() async {
    final token = await SecureVault().readHuggingFaceToken();
    if (mounted && token != null && token.trim().isNotEmpty) {
      setState(() => _savedHfToken = token.trim());
    }
  }

  void _handleKeyChanged(String val) {
    final trimmed = val.trim();
    if (trimmed.length < 10) {
      if (_detectedHint != null) setState(() => _detectedHint = null);
      return;
    }
    final detected = RemoteAiService.detectPresetFromApiKey(trimmed);
    if (detected == null) return;

    final currentUrl = RemoteAiService.normalizeBaseUrl(_urlCtrl.text);
    final isCurrentlyPresetUrl = RemoteAiService.presets.any(
      (p) => p.baseUrl == currentUrl,
    );
    if (widget.existing == null &&
        isCurrentlyPresetUrl &&
        currentUrl != detected.baseUrl) {
      _applyPreset(detected);
    }
    setState(() {
      _detectedHint = 'Detected ${detected.label} API key';
    });
    if (_autoFetchedForPresetId != detected.id &&
        trimmed.length >= 20 &&
        !_fetchingModels) {
      _autoFetchedForPresetId = detected.id;
      _fetchModels();
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(CustomAiPreset preset) {
    setState(() {
      _protocol = preset.protocol;
      _labelCtrl.text = preset.label;
      _urlCtrl.text = preset.baseUrl;
      _modelCtrl.text = preset.defaultModelId;
      _fetchedModels = const [];
      _testResult = null;
      _formError = null;
      _detectedHint = null;
    });
  }

  Future<void> _fetchModels() async {
    setState(() {
      _fetchingModels = true;
      _formError = null;
    });
    final list = await RemoteAiService.instance.fetchAvailableModels(
      protocol: _protocol,
      baseUrl: _urlCtrl.text,
      apiKey: _keyCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _fetchingModels = false;
      _fetchedModels = list;
      if (list.isEmpty) {
        _formError =
            'Could not list models from this endpoint (enter Model ID manually).';
      } else if (_modelCtrl.text.trim().isEmpty) {
        _modelCtrl.text = list.first;
      }
    });
  }

  Future<void> _runTest() async {
    setState(() {
      _testing = true;
      _testResult = null;
      _formError = null;
    });
    final res = await RemoteAiService.instance.testConnection(
      protocol: _protocol,
      baseUrl: _urlCtrl.text,
      modelId: _modelCtrl.text,
      apiKey: _keyCtrl.text,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = res;
    });
  }

  Future<void> _submit({required bool activate}) async {
    final label = _labelCtrl.text.trim();
    final url = RemoteAiService.normalizeBaseUrl(_urlCtrl.text);
    final modelId = _modelCtrl.text.trim();
    if (label.isEmpty || url.isEmpty || modelId.isEmpty) {
      setState(() {
        _formError = 'Label, Base URL, and Model ID are all required.';
      });
      return;
    }

    setState(() {
      _saving = true;
      _formError = null;
    });

    final existing = widget.existing;
    final provider = CustomAiProvider(
      id: existing?.id ?? 'custom_${DateTime.now().microsecondsSinceEpoch}',
      label: label,
      protocol: _protocol,
      baseUrl: url,
      modelId: modelId,
      isActive: existing?.isActive ?? activate,
      lastTestedOk: (_testResult?.ok ?? false) || (existing?.lastTestedOk ?? false),
      createdAt: existing?.createdAt ?? DateTime.now(),
    );

    await widget.onSave(provider, _keyCtrl.text.trim(), activate);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                FaIcon(FontAwesomeIcons.key, size: 16, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.existing == null
                        ? 'Add Custom AI Model Key'
                        : 'Edit ${widget.existing!.label}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const FaIcon(FontAwesomeIcons.xmark, size: 15),
                ),
              ],
            ),
            if (widget.existing == null) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: RemoteAiService.presets.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final preset = RemoteAiService.presets[i];
                    final selected =
                        RemoteAiService.normalizeBaseUrl(_urlCtrl.text) ==
                        preset.baseUrl;
                    return ChoiceChip(
                      label: Text(preset.label),
                      selected: selected,
                      onSelected: (_) => _applyPreset(preset),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
            SegmentedButton<CustomAiProtocol>(
              segments: const [
                ButtonSegment(
                  value: CustomAiProtocol.openAiCompatible,
                  label: Text('OpenAI / LAN'),
                ),
                ButtonSegment(
                  value: CustomAiProtocol.gemini,
                  label: Text('Gemini'),
                ),
                ButtonSegment(
                  value: CustomAiProtocol.anthropic,
                  label: Text('Claude'),
                ),
              ],
              selected: {_protocol},
              onSelectionChanged: (sel) =>
                  setState(() => _protocol = sel.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _labelCtrl,
              decoration: const InputDecoration(
                labelText: 'Provider Name',
                hintText: 'e.g. My OpenAI Key, Home Ollama',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'API Base URL',
                hintText: 'https://api.openai.com/v1',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _keyCtrl,
              obscureText: _obscureKey,
              onChanged: _handleKeyChanged,
              decoration: InputDecoration(
                labelText: 'API Key (stored in Android Keystore)',
                hintText: 'Paste key to auto-detect platform (optional for Ollama)',
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: _obscureKey ? 'Show key' : 'Hide key',
                  icon: FaIcon(
                    _obscureKey
                        ? FontAwesomeIcons.eye
                        : FontAwesomeIcons.eyeSlash,
                    size: 14,
                  ),
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
            ),
            if (_detectedHint != null ||
                (_savedHfToken != null &&
                    RemoteAiService.normalizeBaseUrl(_urlCtrl.text) ==
                        'https://router.huggingface.co/v1')) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_detectedHint != null)
                    Chip(
                      avatar: FaIcon(
                        FontAwesomeIcons.wandMagicSparkles,
                        size: 11,
                        color: scheme.primary,
                      ),
                      label: Text(
                        _detectedHint!,
                        style: const TextStyle(fontSize: 11),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  if (_savedHfToken != null &&
                      RemoteAiService.normalizeBaseUrl(_urlCtrl.text) ==
                          'https://router.huggingface.co/v1')
                    ActionChip(
                      avatar: const FaIcon(FontAwesomeIcons.key, size: 11),
                      label: const Text(
                        'Use Saved HF Token',
                        style: TextStyle(fontSize: 11),
                      ),
                      onPressed: () {
                        _keyCtrl.text = _savedHfToken!;
                        _handleKeyChanged(_savedHfToken!);
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _modelCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Model ID',
                      hintText: 'e.g. gpt-4o-mini, gemini-2.5-flash',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _fetchingModels ? null : _fetchModels,
                  icon: _fetchingModels
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const FaIcon(FontAwesomeIcons.listUl, size: 12),
                  label: const Text('Fetch Models'),
                ),
              ],
            ),
            Builder(
              builder: (_) {
                final activePreset = RemoteAiService.presets
                    .where(
                      (p) =>
                          p.baseUrl ==
                          RemoteAiService.normalizeBaseUrl(_urlCtrl.text),
                    )
                    .firstOrNull;
                final chips = _fetchedModels.isNotEmpty
                    ? _fetchedModels
                    : (activePreset?.quickModelSuggestions ?? const <String>[]);
                if (chips.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: chips.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, idx) {
                        final m = chips[idx];
                        return ChoiceChip(
                          label: Text(m, style: const TextStyle(fontSize: 11.5)),
                          selected: _modelCtrl.text.trim() == m,
                          onSelected: (_) => setState(() => _modelCtrl.text = m),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
            if (_formError != null) ...[
              const SizedBox(height: 10),
              Text(
                _formError!,
                style: TextStyle(color: scheme.error, fontSize: 12.5),
              ),
            ],
            if (_testResult != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (_testResult!.ok ? Colors.green : scheme.error)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (_testResult!.ok ? Colors.green : scheme.error)
                        .withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    FaIcon(
                      _testResult!.ok
                          ? FontAwesomeIcons.circleCheck
                          : FontAwesomeIcons.triangleExclamation,
                      size: 13,
                      color: _testResult!.ok ? Colors.green : scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _testResult!.message,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: _testing || _saving ? null : _runTest,
                  icon: _testing
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const FaIcon(FontAwesomeIcons.plug, size: 12),
                  label: const Text('Test'),
                ),
                const Spacer(),
                if (widget.existing != null) ...[
                  TextButton(
                    onPressed: _saving ? null : () => _submit(activate: false),
                    child: const Text('Save'),
                  ),
                  const SizedBox(width: 6),
                ],
                FilledButton.icon(
                  onPressed: _saving ? null : () => _submit(activate: true),
                  icon: const FaIcon(FontAwesomeIcons.check, size: 12),
                  label: const Text('Save & Activate'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
