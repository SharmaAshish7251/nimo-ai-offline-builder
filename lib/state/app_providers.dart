import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/ai/loop_detector.dart';
import '../core/ai/memory_manager.dart';
import '../core/ai/prompt_builder.dart';
import '../core/ai/sentinel_stream_parser.dart';
import '../core/ai/skill_manager.dart';
import '../core/l10n/app_strings.dart';
import '../core/security/secure_vault.dart';
import '../core/services/app_logger.dart';
import '../core/services/model_download_service.dart';
import '../core/services/native_bridge.dart';
import '../core/services/notifications_service.dart';
import '../core/services/remote_ai_service.dart';
import '../core/services/web_preview_server.dart';
import '../core/theme/app_theme.dart';
import '../core/validation/autofix_guard.dart';
import '../core/validation/preflight_validator.dart';
import '../data/catalog/model_catalog.dart';
import '../data/db/app_database.dart';
import '../data/models/entities.dart';
import '../data/repositories/project_workspace.dart';
import '../ui/widgets/nimo_toast.dart';

const _uuid = Uuid();

final themeProvider = NotifierProvider<ThemeController, ThemeSettingsState>(
  ThemeController.new,
);

class ThemeController extends Notifier<ThemeSettingsState> {
  static const _modeKey = 'nimo_theme_mode';
  static const _paletteKey = 'nimo_theme_palette';
  static const _dynamicKey = 'nimo_dynamic_color';
  static const _codeFontKey = 'nimo_code_font_size';

  @override
  ThemeSettingsState build() {
    _loadPersisted();
    return const ThemeSettingsState();
  }

  Future<void> _loadPersisted() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIdx = prefs.getInt(_modeKey) ?? 0;
    final paletteIdx = prefs.getInt(_paletteKey) ?? 0;
    final dynamicColor = prefs.getBool(_dynamicKey) ?? false;
    final codeSize = prefs.getDouble(_codeFontKey) ?? 13.0;

    state = ThemeSettingsState(
      mode: AppAppearanceMode
          .values[modeIdx.clamp(0, AppAppearanceMode.values.length - 1)],
      palette: AppAccentPalette
          .values[paletteIdx.clamp(0, AppAccentPalette.values.length - 1)],
      useDynamicColor: dynamicColor,
      codeFontSize: codeSize.clamp(10.0, 24.0),
    );
  }

  Future<void> setMode(AppAppearanceMode mode) async {
    state = state.copyWith(mode: mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_modeKey, mode.index);
  }

  Future<void> setPalette(AppAccentPalette palette) async {
    state = state.copyWith(palette: palette);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_paletteKey, palette.index);
  }

  Future<void> setDynamicColor(bool enabled) async {
    state = state.copyWith(useDynamicColor: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_dynamicKey, enabled);
  }

  Future<void> setCodeFontSize(double size) async {
    final clamped = size.clamp(10.0, 24.0);
    state = state.copyWith(codeFontSize: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_codeFontKey, clamped);
  }
}

final languageProvider = NotifierProvider<LanguageController, AppLanguage>(
  LanguageController.new,
);

class LanguageController extends Notifier<AppLanguage> {
  static const _langKey = 'nimo_app_lang';

  @override
  AppLanguage build() {
    _load();
    return AppLanguage.en;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString(_langKey) ?? 'en';
    state = code == 'hi' ? AppLanguage.hi : AppLanguage.en;
  }

  Future<void> toggle() async {
    final next = state == AppLanguage.en ? AppLanguage.hi : AppLanguage.en;
    state = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, next.name);
  }
}

final stringsProvider = Provider<AppStrings>((ref) {
  return AppStrings(ref.watch(languageProvider));
});

final logsProvider = StreamProvider<List<LogEntry>>((ref) async* {
  yield AppLogger.instance.entries;
  yield* AppLogger.instance.stream;
});

final toastProvider = NotifierProvider<ToastController, NimoToastData?>(
  ToastController.new,
);

class ToastController extends Notifier<NimoToastData?> {
  @override
  NimoToastData? build() => null;

  void show(
    String message, {
    NimoToastKind kind = NimoToastKind.info,
    String? actionLabel,
    VoidCallback? onAction,
    bool topPosition = false,
  }) {
    final logLevel = switch (kind) {
      NimoToastKind.error => LogLevel.error,
      NimoToastKind.warning => LogLevel.warn,
      _ => LogLevel.info,
    };
    AppLogger.instance.log(
      level: logLevel,
      category: LogCategory.ui,
      source: 'Toast',
      message: message,
    );
    state = NimoToastData(
      id: _uuid.v4(),
      message: message,
      kind: kind,
      actionLabel: actionLabel,
      onAction: onAction,
      topPosition: topPosition,
    );
  }

  void dismiss() => state = null;
}

final deviceProfileProvider =
    NotifierProvider<DeviceProfileController, DeviceProfile>(
      DeviceProfileController.new,
    );

class DeviceProfileController extends Notifier<DeviceProfile> {
  final Completer<DeviceProfile> _readyCompleter = Completer<DeviceProfile>();

  Future<DeviceProfile> waitUntilReady() => _readyCompleter.future;

  @override
  DeviceProfile build() {
    _runSilent();
    return DeviceProfile.fallback4Gb();
  }

  Future<void> _runSilent() async {
    try {
      NativeBridge.instance.initNativeLogListener();
      final profile = await NativeBridge.instance.runSilentBenchmark();
      state = profile;
      AppLogger.instance.info(
        LogCategory.system,
        'DeviceProfile',
        'RAM=${profile.totalRamMb}MB (avail=${profile.availableRamMb}MB), tier=${profile.tier.name}, threads=${profile.recommendedThreads}, ctx=${profile.recommendedCtx}',
      );
      // Initialize Firebase Messaging lazily after first frame
      await NotificationsService.instance.initLocalNotifications();
      await NotificationsService.instance.initFirebaseLazy(tier: profile.tier);
    } finally {
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete(state);
      }
    }
  }
}

class IntegrationsState {
  const IntegrationsState({this.githubLogin, this.vercelLogin});

  final String? githubLogin;
  final String? vercelLogin;

  bool get githubConnected => githubLogin != null && githubLogin!.isNotEmpty;
  bool get vercelConnected => vercelLogin != null && vercelLogin!.isNotEmpty;
}

final integrationsProvider =
    NotifierProvider<IntegrationsController, IntegrationsState>(
      IntegrationsController.new,
    );

class IntegrationsController extends Notifier<IntegrationsState> {
  final _vault = SecureVault();

  @override
  IntegrationsState build() {
    refresh();
    return const IntegrationsState();
  }

  Future<void> refresh() async {
    final gh = await _vault.readGitHubAuth();
    final vc = await _vault.readVercelAuth();
    state = IntegrationsState(githubLogin: gh.login, vercelLogin: vc.login);
  }

  Future<void> disconnectGitHub() async {
    await _vault.disconnectGitHub();
    state = IntegrationsState(
      githubLogin: null,
      vercelLogin: state.vercelLogin,
    );
  }

  Future<void> disconnectVercel() async {
    await _vault.disconnectVercel();
    state = IntegrationsState(
      githubLogin: state.githubLogin,
      vercelLogin: null,
    );
  }
}

class ModelRuntimeStatus {
  const ModelRuntimeStatus({
    this.checking = false,
    this.nativeAvailable = false,
    this.modelLoaded = false,
    this.fileExistsOnDisk = false,
    this.downloadedCount = 0,
    this.fileSizeBytes,
    this.activeModelName,
    this.statusMessage = 'Checking local model status…',
  });

  final bool checking;
  final bool nativeAvailable;
  final bool modelLoaded;
  final bool fileExistsOnDisk;
  final int downloadedCount;
  final int? fileSizeBytes;
  final String? activeModelName;
  final String statusMessage;

  ModelRuntimeStatus copyWith({
    bool? checking,
    bool? nativeAvailable,
    bool? modelLoaded,
    bool? fileExistsOnDisk,
    int? downloadedCount,
    int? fileSizeBytes,
    bool clearFileSize = false,
    String? activeModelName,
    bool clearActiveName = false,
    String? statusMessage,
  }) {
    return ModelRuntimeStatus(
      checking: checking ?? this.checking,
      nativeAvailable: nativeAvailable ?? this.nativeAvailable,
      modelLoaded: modelLoaded ?? this.modelLoaded,
      fileExistsOnDisk: fileExistsOnDisk ?? this.fileExistsOnDisk,
      downloadedCount: downloadedCount ?? this.downloadedCount,
      fileSizeBytes: clearFileSize ? null : (fileSizeBytes ?? this.fileSizeBytes),
      activeModelName: clearActiveName
          ? null
          : (activeModelName ?? this.activeModelName),
      statusMessage: statusMessage ?? this.statusMessage,
    );
  }
}

final modelRuntimeStatusProvider =
    NotifierProvider<ModelRuntimeController, ModelRuntimeStatus>(
      ModelRuntimeController.new,
    );

class ModelRuntimeController extends Notifier<ModelRuntimeStatus> {
  @override
  ModelRuntimeStatus build() {
    Future<void>.microtask(refresh);
    return const ModelRuntimeStatus();
  }

  Future<void> refresh() async {
    state = state.copyWith(checking: true);
    final models = ref.read(modelsProvider);
    final downloaded = models.where((m) {
      final path = m.localPath;
      if (path == null || path.isEmpty) return false;
      try {
        return File(path).existsSync();
      } catch (_) {
        return false;
      }
    }).toList();
    final active = models.where((m) => m.isActive && m.isDownloaded).firstOrNull;

    var fileExists = false;
    int? fileBytes;
    if (active?.localPath != null && active!.localPath!.isNotEmpty) {
      try {
        final f = File(active.localPath!);
        fileExists = f.existsSync();
        if (fileExists) {
          fileBytes = f.lengthSync();
        }
      } catch (_) {}
    }

    final status = await NativeBridge.instance.getServiceStatus();
    final nativeAvailable = status?['nativeAvailable'] == true;
    final modelLoaded = status?['modelLoaded'] == true;

    final String message;
    if (downloaded.isEmpty && active == null) {
      message = 'No local model downloaded yet.';
    } else if (active == null) {
      message =
          '${downloaded.length} model(s) downloaded on device. Tap Use Model to load one.';
    } else if (!fileExists) {
      message =
          '${active.displayName} is selected, but its .gguf file is missing on disk.';
    } else if (!nativeAvailable) {
      message =
          '${active.displayName} is on disk, but the native llama.cpp engine is unavailable.';
    } else if (modelLoaded) {
      message = '${active.displayName} is loaded in RAM & ready offline.';
    } else {
      message =
          '${active.displayName} is downloaded & selected, but not loaded in RAM yet.';
    }

    state = ModelRuntimeStatus(
      checking: false,
      nativeAvailable: nativeAvailable,
      modelLoaded: modelLoaded,
      fileExistsOnDisk: fileExists,
      downloadedCount: downloaded.length,
      fileSizeBytes: fileBytes,
      activeModelName: active?.displayName,
      statusMessage: message,
    );
  }
}

final modelsProvider = NotifierProvider<ModelsController, List<LocalModelInfo>>(
  ModelsController.new,
);

class ModelsController extends Notifier<List<LocalModelInfo>> {
  StreamSubscription<ModelDownloadUpdate>? _sub;
  final _vault = SecureVault();

  @override
  List<LocalModelInfo> build() {
    ref.onDispose(() => _sub?.cancel());
    _init();
    return ModelCatalog.defaultModels;
  }

  Future<void> _init() async {
    await ModelDownloadService.instance.initialize();
    await reloadFromDb();
    _sub = ModelDownloadService.instance.updates.listen(_handleDownloadUpdate);

    final active = state.where((m) => m.isActive && m.isDownloaded).firstOrNull;
    if (active != null) {
      await ref
          .read(deviceProfileProvider.notifier)
          .waitUntilReady()
          .timeout(
            const Duration(seconds: 3),
            onTimeout: () => ref.read(deviceProfileProvider),
          );
      await ensureLoaded(active);
    } else {
      await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    }
  }

  /// Ensures [model] is loaded into native llama.cpp memory (safe to call on startup
  /// or right before generation).
  Future<({bool ok, String message})> ensureLoaded(LocalModelInfo model) async {
    final path = model.localPath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      await ref.read(modelRuntimeStatusProvider.notifier).refresh();
      return (
        ok: false,
        message:
            'Model file for ${model.displayName} is missing on device. Re-download it from Model Manager.',
      );
    }

    final status = await NativeBridge.instance.getServiceStatus();
    if (status?['nativeAvailable'] != true) {
      await ref.read(modelRuntimeStatusProvider.notifier).refresh();
      return (
        ok: false,
        message:
            '${model.displayName} is downloaded, but the native llama.cpp engine (libnimo_llama.so) is not compiled in this APK yet. Bundle llama.cpp in android/app/src/main/cpp/llama.cpp and rebuild.',
      );
    }
    if (status?['modelLoaded'] == true) {
      await ref.read(modelRuntimeStatusProvider.notifier).refresh();
      return (ok: true, message: '${model.displayName} ready');
    }

    final profile = ref.read(deviceProfileProvider);
    final res = await NativeBridge.instance.loadModel(
      modelPath: path,
      nCtx: profile.recommendedCtx,
      nThreads: profile.recommendedThreads,
      isLowRam4Gb: profile.tier == DeviceRamTier.low4Gb,
    );
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    return (ok: res.loaded, message: res.message);
  }

  Future<void> reloadFromDb() async {
    final saved = await AppDatabase.instance.loadModelStates();
    final defaults = ModelCatalog.defaultModels.map((m) {
      final db = saved[m.id];
      if (db == null) return m;
      return m.copyWith(
        localPath: db.localPath,
        isVerified: db.isVerified,
        isActive: db.isActive,
      );
    }).toList();

    final defaultIds = defaults.map((m) => m.id).toSet();
    final custom = (await AppDatabase.instance.listSavedCustomModels())
        .where((m) => !defaultIds.contains(m.id))
        .toList();

    state = [...custom, ...defaults];
  }

  Future<void> startDownload(LocalModelInfo model) async {
    await AppDatabase.instance.saveModelState(
      id: model.id,
      metadata: model,
      localPath: model.localPath,
      isVerified: model.isVerified,
      isActive: model.isActive,
    );
    if (!state.any((m) => m.id == model.id)) {
      state = [model, ...state];
    }

    final token = await _vault.readHuggingFaceToken();
    final ok = await ModelDownloadService.instance.enqueueModelDownload(
      model: model,
      hfToken: token,
    );
    if (!ok) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Could not enqueue download for ${model.displayName}.',
            kind: NimoToastKind.error,
          );
    }
  }

  Future<void> deleteLocalModel(LocalModelInfo model) async {
    if (model.isActive) {
      await NativeBridge.instance.unloadModel();
    }
    if (model.localPath != null && model.localPath!.isNotEmpty) {
      final file = File(model.localPath!);
      if (file.existsSync()) {
        await file.delete();
      }
    }
    await AppDatabase.instance.deleteModelRecord(model.id);
    await reloadFromDb();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    ref
        .read(toastProvider.notifier)
        .show(
          'Removed ${model.displayName} from device',
          kind: NimoToastKind.info,
        );
  }

  Future<void> unloadActiveModel() async {
    await NativeBridge.instance.unloadModel();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    ref
        .read(toastProvider.notifier)
        .show('Unloaded model from RAM', kind: NimoToastKind.info);
  }

  Future<void> pause(String modelId) =>
      ModelDownloadService.instance.pauseDownload(modelId);

  Future<void> resume(String modelId) async {
    final resumed = await ModelDownloadService.instance.resumeDownload(modelId);
    if (!resumed) {
      final model = state.where((m) => m.id == modelId).firstOrNull;
      if (model != null) {
        await startDownload(model);
      }
    }
  }

  Future<void> cancel(String modelId) =>
      ModelDownloadService.instance.cancelDownload(modelId);

  Future<void> activateModel(LocalModelInfo model) async {
    if (!model.isDownloaded) return;
    await AppDatabase.instance.saveModelState(
      id: model.id,
      localPath: model.localPath,
      isVerified: model.isVerified,
      isActive: true,
    );
    await reloadFromDb();

    final profile = ref.read(deviceProfileProvider);
    final res = await NativeBridge.instance.loadModel(
      modelPath: model.localPath!,
      nCtx: profile.recommendedCtx,
      nThreads: profile.recommendedThreads,
      isLowRam4Gb: profile.tier == DeviceRamTier.low4Gb,
    );
    await ref.read(customProvidersProvider.notifier).reloadFromDb();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    ref
        .read(toastProvider.notifier)
        .show(
          res.loaded ? '${model.displayName} ready — offline' : res.message,
          kind: res.loaded ? NimoToastKind.success : NimoToastKind.info,
        );
  }

  void _handleDownloadUpdate(ModelDownloadUpdate update) {
    state = state.map((m) {
      if (m.id != update.modelId) return m;
      return m.copyWith(
        downloadProgress: update.progress,
        isDownloading: update.isDownloading,
        isPaused: update.isPaused,
        localPath: update.localPath ?? m.localPath,
      );
    }).toList();

    if (update.error != null) {
      ref
          .read(toastProvider.notifier)
          .show(update.error!, kind: NimoToastKind.error);
    } else if (update.localPath != null) {
      reloadFromDb().then((_) {
        final pulled = state.where((m) => m.id == update.modelId).firstOrNull;
        if (pulled != null) {
          activateModel(pulled);
        }
      });
      ref
          .read(toastProvider.notifier)
          .show(
            'Model pulled, verified & activating offline…',
            kind: NimoToastKind.success,
          );
    }
  }
}

final customProvidersProvider =
    NotifierProvider<CustomProvidersController, List<CustomAiProvider>>(
      CustomProvidersController.new,
    );

class CustomProvidersController extends Notifier<List<CustomAiProvider>> {
  final _vault = SecureVault();

  @override
  List<CustomAiProvider> build() {
    reloadFromDb();
    return const [];
  }

  Future<void> reloadFromDb() async {
    try {
      state = await AppDatabase.instance.listCustomProviders();
    } catch (_) {}
  }

  Future<void> saveProvider(
    CustomAiProvider provider, {
    String? apiKey,
  }) async {
    await AppDatabase.instance.upsertCustomProvider(provider);
    if (apiKey != null) {
      await _vault.saveCustomAiKey(provider.id, apiKey);
    }
    await reloadFromDb();
    if (provider.isActive) {
      await ref.read(modelsProvider.notifier).reloadFromDb();
      await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    }
  }

  Future<void> activateProvider(CustomAiProvider provider) async {
    await AppDatabase.instance.setActiveCustomProvider(provider.id);
    await reloadFromDb();
    await ref.read(modelsProvider.notifier).reloadFromDb();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    ref
        .read(toastProvider.notifier)
        .show(
          'Active AI: ${provider.label} (${provider.modelId})',
          kind: NimoToastKind.success,
        );
  }

  Future<void> deactivateAll() async {
    await AppDatabase.instance.setActiveCustomProvider(null);
    await reloadFromDb();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
  }

  Future<void> deleteProvider(CustomAiProvider provider) async {
    await _vault.deleteCustomAiKey(provider.id);
    await AppDatabase.instance.deleteCustomProvider(provider.id);
    await reloadFromDb();
    await ref.read(modelRuntimeStatusProvider.notifier).refresh();
    ref
        .read(toastProvider.notifier)
        .show('Removed ${provider.label}', kind: NimoToastKind.info);
  }
}

class MemoryState {
  const MemoryState({
    this.enabled = true,
    this.facts = const [],
    this.estimatedBytes = 0,
  });

  final bool enabled;
  final List<MemoryFact> facts;
  final int estimatedBytes;

  MemoryState copyWith({
    bool? enabled,
    List<MemoryFact>? facts,
    int? estimatedBytes,
  }) {
    return MemoryState(
      enabled: enabled ?? this.enabled,
      facts: facts ?? this.facts,
      estimatedBytes: estimatedBytes ?? this.estimatedBytes,
    );
  }
}

final memoryProvider = NotifierProvider<MemoryController, MemoryState>(
  MemoryController.new,
);

class MemoryController extends Notifier<MemoryState> {
  static const _enabledPrefKey = 'nimo_memory_enabled';

  @override
  MemoryState build() {
    reload();
    return const MemoryState();
  }

  Future<void> reload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_enabledPrefKey) ?? true;
      final facts = await AppDatabase.instance.listMemories();
      final bytes = await AppDatabase.instance.estimateMemoryStorageBytes();
      state = MemoryState(
        enabled: enabled,
        facts: facts,
        estimatedBytes: bytes,
      );
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = state.copyWith(enabled: enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledPrefKey, enabled);
    } catch (_) {}
  }

  Future<void> addFact(
    String factText, {
    MemoryScope scope = MemoryScope.global,
    String? projectId,
    String source = 'user',
  }) async {
    final trimmed = factText.trim();
    if (trimmed.isEmpty) return;
    final now = DateTime.now();
    await AppDatabase.instance.upsertMemory(
      MemoryFact(
        id: 'mem_${now.microsecondsSinceEpoch}',
        scope: scope,
        projectId: scope == MemoryScope.project ? projectId : null,
        fact: trimmed,
        source: source,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await reload();
  }

  Future<void> deleteFact(String id) async {
    await AppDatabase.instance.deleteMemory(id);
    await reload();
  }

  Future<void> clearAll({String? projectId}) async {
    await AppDatabase.instance.clearMemories(projectId: projectId);
    await reload();
  }
}

class SkillsState {
  const SkillsState({
    this.enabled = true,
    this.skills = const [],
    this.pinnedSkillIds = const {},
  });

  final bool enabled;
  final List<AiSkill> skills;
  final Set<String> pinnedSkillIds;

  List<AiSkill> get pinnedSkills =>
      skills.where((s) => pinnedSkillIds.contains(s.id) && s.isEnabled).toList();

  SkillsState copyWith({
    bool? enabled,
    List<AiSkill>? skills,
    Set<String>? pinnedSkillIds,
  }) {
    return SkillsState(
      enabled: enabled ?? this.enabled,
      skills: skills ?? this.skills,
      pinnedSkillIds: pinnedSkillIds ?? this.pinnedSkillIds,
    );
  }
}

final skillsProvider = NotifierProvider<SkillsController, SkillsState>(
  SkillsController.new,
);

class SkillsController extends Notifier<SkillsState> {
  static const _enabledPrefKey = 'nimo_skills_enabled';

  @override
  SkillsState build() {
    reload();
    return const SkillsState();
  }

  Future<void> reload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_enabledPrefKey) ?? true;
      await AppDatabase.instance.seedBuiltinSkillsIfEmpty();
      final skills = await AppDatabase.instance.listSkills();
      final validIds = skills.map((s) => s.id).toSet();
      final retainedPins = state.pinnedSkillIds
          .where(validIds.contains)
          .toSet();
      state = SkillsState(
        enabled: enabled,
        skills: skills,
        pinnedSkillIds: retainedPins,
      );
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    state = state.copyWith(enabled: enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_enabledPrefKey, enabled);
    } catch (_) {}
  }

  Future<void> toggleSkillEnabled(AiSkill skill) async {
    await AppDatabase.instance.upsertSkill(
      skill.copyWith(
        isEnabled: !skill.isEnabled,
        updatedAt: DateTime.now(),
      ),
    );
    await reload();
  }

  Future<AiSkill> saveSkill({
    String? id,
    required String title,
    required String slug,
    required String description,
    required String triggerKeywords,
    required String instructions,
    String compactInstructions = '',
    SkillModeScope modeScope = SkillModeScope.builder,
    String frameworkFilter = 'all',
    SkillActivation activation = SkillActivation.auto,
    SkillSource source = SkillSource.custom,
  }) async {
    final now = DateTime.now();
    final cleanSlug = SkillManager.sanitizeSlug(
      slug.trim().isEmpty ? title : slug,
    );
    final existing = id == null
        ? null
        : state.skills.where((s) => s.id == id).firstOrNull;
    final skill = AiSkill(
      id: id ?? 'skill_${cleanSlug}_${now.microsecondsSinceEpoch}',
      slug: cleanSlug,
      title: title.trim().isEmpty ? SkillManager.deriveTitleFromSlug(cleanSlug) : title.trim(),
      description: description.trim().isEmpty
          ? 'Custom instructions for $title.'
          : description.trim(),
      triggerKeywords: triggerKeywords.trim(),
      instructions: instructions.trim(),
      compactInstructions: compactInstructions.trim(),
      modeScope: modeScope,
      frameworkFilter: frameworkFilter.trim().isEmpty ? 'all' : frameworkFilter.trim().toLowerCase(),
      activation: activation,
      source: existing?.source ?? source,
      isEnabled: existing?.isEnabled ?? true,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    await AppDatabase.instance.upsertSkill(skill);
    await reload();
    return skill;
  }

  Future<AiSkill> duplicateAsCustom(AiSkill original) async {
    final now = DateTime.now();
    final customSlug = SkillManager.sanitizeSlug('${original.slug}-custom');
    final copy = AiSkill(
      id: 'skill_${customSlug}_${now.microsecondsSinceEpoch}',
      slug: customSlug,
      title: '${original.title} (Custom)',
      description: original.description,
      triggerKeywords: original.triggerKeywords,
      instructions: original.instructions,
      compactInstructions: original.compactInstructions,
      modeScope: original.modeScope,
      frameworkFilter: original.frameworkFilter,
      activation: original.activation,
      source: SkillSource.custom,
      isEnabled: true,
      createdAt: now,
      updatedAt: now,
    );
    await AppDatabase.instance.upsertSkill(copy);
    await reload();
    return copy;
  }

  Future<void> deleteSkill(String id) async {
    final nextPins = Set<String>.from(state.pinnedSkillIds)..remove(id);
    state = state.copyWith(pinnedSkillIds: nextPins);
    await AppDatabase.instance.deleteSkill(id);
    await reload();
  }

  Future<AiSkill> importFromMarkdown(String raw) async {
    final parsed = SkillManager.parseSkillMarkdown(
      raw,
      source: SkillSource.imported,
    );
    await AppDatabase.instance.upsertSkill(parsed);
    await reload();
    return parsed;
  }

  Future<AiSkill> importFromZipBytes(List<int> bytes) async {
    final parsed = SkillManager.extractSkillFromZip(bytes);
    await AppDatabase.instance.upsertSkill(parsed);
    await reload();
    return parsed;
  }

  Future<AiSkill> importFromUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      throw const FormatException('Please enter a valid HTTPS URL to a SKILL.md or .zip file.');
    }
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.bytes,
      ),
    );
    try {
      final resp = await dio.get<List<int>>(uri.toString());
      final data = resp.data ?? const <int>[];
      if (data.isEmpty) {
        throw const FormatException('Downloaded skill file was empty.');
      }
      final isZip = uri.path.toLowerCase().endsWith('.zip') ||
          (data.length >= 2 && data[0] == 0x50 && data[1] == 0x4B);
      if (isZip) {
        return importFromZipBytes(data);
      }
      return importFromMarkdown(utf8.decode(data, allowMalformed: true));
    } finally {
      dio.close();
    }
  }

  void toggleComposerPin(String skillId) {
    final next = Set<String>.from(state.pinnedSkillIds);
    if (!next.add(skillId)) {
      next.remove(skillId);
    }
    state = state.copyWith(pinnedSkillIds: next);
  }

  void clearComposerPins() {
    if (state.pinnedSkillIds.isEmpty) return;
    state = state.copyWith(pinnedSkillIds: const {});
  }
}

final buildsProvider = NotifierProvider<BuildsController, List<BuildRecord>>(
  BuildsController.new,
);

class BuildsController extends Notifier<List<BuildRecord>> {
  @override
  List<BuildRecord> build() {
    refresh();
    return const [];
  }

  Future<void> refresh() async {
    state = await AppDatabase.instance.listBuilds();
  }

  Future<void> recordBuild(BuildRecord record) async {
    await AppDatabase.instance.insertBuild(record);
    await refresh();
  }
}

final inboxProvider =
    NotifierProvider<InboxController, List<NotificationInboxItem>>(
      InboxController.new,
    );

class InboxController extends Notifier<List<NotificationInboxItem>> {
  StreamSubscription<NotificationInboxItem>? _sub;

  @override
  List<NotificationInboxItem> build() {
    ref.onDispose(() => _sub?.cancel());
    refresh();
    _sub = NotificationsService.instance.foregroundPushes.listen((item) {
      refresh();
      ref
          .read(toastProvider.notifier)
          .show(
            '${item.title}: ${item.body}',
            kind: NimoToastKind.remotePush,
            topPosition: true,
          );
    });
    return const [];
  }

  Future<void> refresh() async {
    state = await AppDatabase.instance.listNotifications();
  }

  Future<void> markAllRead() async {
    await AppDatabase.instance.markAllNotificationsRead();
    await refresh();
  }
}

enum WorkspaceSection { chat, builder }

class WorkspaceState {
  const WorkspaceState({
    this.projects = const [],
    this.activeProject,
    this.workspaceSection = WorkspaceSection.chat,
    this.activeTab = 0,
    this.hasUnreadCode = false,
    this.hasUnreadPreview = false,
    this.messages = const [],
    this.files = const {},
    this.previousFiles = const {},
    this.activeFilePath,
    this.isGenerating = false,
    this.activeStreamingFile,
    this.activeStreamingLines = 0,
    this.completedStreamingFiles = const [],
    this.streamingMessageId,
    this.streamingProjectId,
    this.streamingProjectTitle,
    this.previewVersion = 0,
    this.previewError,
    this.tapToEditMode = false,
    this.matchThemeOnPreview = true,
    this.assistantMode = AssistantMode.chat,
    this.isBuilderTurn = false,
  });

  final List<Project> projects;
  final Project? activeProject;
  final WorkspaceSection workspaceSection;
  final int activeTab; // 0: Chat, 1: Code, 2: Preview
  final bool hasUnreadCode;
  final bool hasUnreadPreview;
  final List<ChatMessage> messages;
  final Map<String, String> files;
  final Map<String, String> previousFiles;
  final String? activeFilePath;
  final bool isGenerating;
  final String? activeStreamingFile;
  final int activeStreamingLines;
  final List<String> completedStreamingFiles;
  final String? streamingMessageId;
  final String? streamingProjectId;
  final String? streamingProjectTitle;
  final int previewVersion;
  final String? previewError;
  final bool tapToEditMode;
  final bool matchThemeOnPreview;
  final AssistantMode assistantMode;
  final bool isBuilderTurn;

  bool get isGeneratingInCurrentProject =>
      isGenerating &&
      streamingProjectId != null &&
      activeProject?.id == streamingProjectId;

  bool get isGeneratingElsewhere =>
      isGenerating &&
      streamingProjectId != null &&
      activeProject?.id != streamingProjectId;

  WorkspaceState copyWith({
    List<Project>? projects,
    Project? activeProject,
    bool clearActiveProject = false,
    WorkspaceSection? workspaceSection,
    int? activeTab,
    bool? hasUnreadCode,
    bool? hasUnreadPreview,
    List<ChatMessage>? messages,
    Map<String, String>? files,
    Map<String, String>? previousFiles,
    String? activeFilePath,
    bool clearActiveFilePath = false,
    bool? isGenerating,
    String? activeStreamingFile,
    bool clearStreamingFile = false,
    int? activeStreamingLines,
    List<String>? completedStreamingFiles,
    String? streamingMessageId,
    String? streamingProjectId,
    String? streamingProjectTitle,
    bool clearStreamingSession = false,
    int? previewVersion,
    String? previewError,
    bool clearPreviewError = false,
    bool? tapToEditMode,
    bool? matchThemeOnPreview,
    AssistantMode? assistantMode,
    bool? isBuilderTurn,
  }) {
    return WorkspaceState(
      projects: projects ?? this.projects,
      activeProject: clearActiveProject
          ? null
          : (activeProject ?? this.activeProject),
      workspaceSection: workspaceSection ?? this.workspaceSection,
      activeTab: activeTab ?? this.activeTab,
      hasUnreadCode: hasUnreadCode ?? this.hasUnreadCode,
      hasUnreadPreview: hasUnreadPreview ?? this.hasUnreadPreview,
      messages: messages ?? this.messages,
      files: files ?? this.files,
      previousFiles: previousFiles ?? this.previousFiles,
      activeFilePath: clearActiveFilePath
          ? null
          : (activeFilePath ?? this.activeFilePath),
      isGenerating: isGenerating ?? this.isGenerating,
      activeStreamingFile: clearStreamingFile
          ? null
          : (activeStreamingFile ?? this.activeStreamingFile),
      activeStreamingLines: activeStreamingLines ?? this.activeStreamingLines,
      completedStreamingFiles:
          completedStreamingFiles ?? this.completedStreamingFiles,
      streamingMessageId: clearStreamingSession
          ? null
          : (streamingMessageId ?? this.streamingMessageId),
      streamingProjectId: clearStreamingSession
          ? null
          : (streamingProjectId ?? this.streamingProjectId),
      streamingProjectTitle: clearStreamingSession
          ? null
          : (streamingProjectTitle ?? this.streamingProjectTitle),
      previewVersion: previewVersion ?? this.previewVersion,
      previewError: clearPreviewError
          ? null
          : (previewError ?? this.previewError),
      tapToEditMode: tapToEditMode ?? this.tapToEditMode,
      matchThemeOnPreview: matchThemeOnPreview ?? this.matchThemeOnPreview,
      assistantMode: assistantMode ?? this.assistantMode,
      isBuilderTurn: isBuilderTurn ?? this.isBuilderTurn,
    );
  }
}

({
  String content,
  MessageStatus status,
  bool hasGeneratedFiles,
})
resolveStreamCompletion({
  required bool isBuilder,
  required String rawContent,
  required int writtenFilesCount,
  required bool recoveredCode,
  required String? docsSubfolder,
  required bool isStopped,
  required String? effectiveError,
  required int tokenCount,
}) {
  final trimmed = rawContent.trim();
  final onlyEmptyFence = RegExp(r'^```[a-zA-Z0-9_+-]*\s*$').hasMatch(trimmed);
  final hasVisibleText = trimmed.isNotEmpty && !onlyEmptyFence;
  final hasGeneratedFiles = isBuilder && writtenFilesCount > 0;
  final emptyNoOutput = !hasVisibleText && !hasGeneratedFiles;

  final MessageStatus status;
  if (effectiveError != null) {
    status = MessageStatus.error;
  } else if (isStopped) {
    status = MessageStatus.stopped;
  } else if (emptyNoOutput && tokenCount == 0) {
    status = MessageStatus.error;
  } else {
    status = MessageStatus.complete;
  }

  final String content;
  if (effectiveError != null && !hasVisibleText) {
    content = effectiveError;
  } else if (effectiveError != null) {
    content = '$trimmed\n\n$effectiveError';
  } else if (isBuilder && recoveredCode && hasGeneratedFiles) {
    content =
        'Created $writtenFilesCount project files in Documents/NimoAI/${docsSubfolder ?? "App"}.';
  } else if (isBuilder && onlyEmptyFence && !recoveredCode && !hasGeneratedFiles) {
    content =
        'The model stopped before generating code files. Tap Retry to try again.';
  } else if (emptyNoOutput && isStopped) {
    content = isBuilder
        ? 'Generation stopped before any files were created. Tap Retry to run again.'
        : 'Generation stopped before any output was produced. Tap Retry to try again.';
  } else if (emptyNoOutput) {
    content =
        'No response was generated by the model (0 tokens). Tap Retry or try another model.';
  } else {
    content = rawContent;
  }

  return (
    content: content,
    status: status,
    hasGeneratedFiles: hasGeneratedFiles,
  );
}

final workspaceProvider = NotifierProvider<WorkspaceController, WorkspaceState>(
  WorkspaceController.new,
);

class WorkspaceController extends Notifier<WorkspaceState> {
  final SentinelStreamParser _parser = SentinelStreamParser();
  final NGramLoopDetector _loopDetector = NGramLoopDetector();
  final AutoFixGuard _autoFixGuard = AutoFixGuard();
  final Set<String> _appliedEditKeys = {};

  StreamSubscription<InferenceTokenEvent>? _tokenSub;
  StreamSubscription<InferenceTokenEvent>? _remoteTokenSub;
  StreamSubscription<Map<String, dynamic>>? _actionSub;
  AppLifecycleListener? _lifecycleListener;
  Timer? _batchTimer;
  Timer? _stopWatchdog;
  final StringBuffer _pendingBatch = StringBuffer();
  final Stopwatch _genStopwatch = Stopwatch();
  int? _firstTokenMs;
  int _latestSeq = 0;
  int _tokenCounter = 0;
  bool _usingRemoteStream = false;
  bool _stoppedByLoopDetector = false;

  Project? _streamingProject;
  List<ChatMessage> _streamingMessages = const [];
  Map<String, String> _streamingFiles = const {};
  String? _streamingActiveFilePath;
  bool _streamingIsBuilder = false;

  @override
  WorkspaceState build() {
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        if (state.isGenerating ||
            state.streamingMessageId != null ||
            state.messages.any((m) => m.status == MessageStatus.streaming)) {
          _recoverSessionFromJournal(isInitialLaunch: false);
        }
      },
    );
    ref.onDispose(() {
      _lifecycleListener?.dispose();
      _tokenSub?.cancel();
      _remoteTokenSub?.cancel();
      _actionSub?.cancel();
      _batchTimer?.cancel();
      _stopWatchdog?.cancel();
    });
    _init();
    return const WorkspaceState();
  }

  static const _lastActiveProjectKey = 'nimo_last_active_project_id';

  Future<void> _init() async {
    NativeBridge.instance.initNativeLogListener();
    var projects = await AppDatabase.instance.listProjects();
    final legacyChatMsgs = await AppDatabase.instance.listMessages(
      '__nimo_chat__',
    );
    if (legacyChatMsgs.isNotEmpty &&
        !projects.any((p) => p.type == ProjectType.chatOnly)) {
      final migratedChat = Project(
        id: '__nimo_chat__',
        name: 'General Chat',
        type: ProjectType.chatOnly,
        framework: 'chat',
        packageId: 'com.nimo.chat',
        rootPath: '',
        createdAt: legacyChatMsgs.first.createdAt,
        updatedAt: legacyChatMsgs.last.createdAt,
      );
      await AppDatabase.instance.upsertProject(migratedChat);
      projects = await AppDatabase.instance.listProjects();
    }

    if (projects.isNotEmpty) {
      String? lastId;
      try {
        final prefs = await SharedPreferences.getInstance();
        lastId = prefs.getString(_lastActiveProjectKey);
      } catch (_) {}
      final target =
          projects.where((p) => p.id == lastId).firstOrNull ?? projects.first;
      await openProject(target);
    } else {
      state = state.copyWith(
        projects: projects,
        workspaceSection: WorkspaceSection.chat,
        assistantMode: AssistantMode.chat,
        activeTab: 0,
      );
    }
    _tokenSub = NativeBridge.instance.tokenStream.listen(_onTokenEvent);
    _remoteTokenSub = RemoteAiService.instance.tokenStream.listen(
      _onTokenEvent,
    );
    _actionSub = NativeBridge.instance.notificationActionStream.listen((evt) {
      if (evt['action'] == 'open_preview') {
        selectTab(2);
      }
    });
    await _recoverSessionFromJournal(isInitialLaunch: true);
  }

  Future<void> _recoverSessionFromJournal({required bool isInitialLaunch}) async {
    final status = await NativeBridge.instance.getServiceStatus();
    final sessionsDir = status?['sessionsDir'] as String?;
    final activeSessionId = status?['activeSessionId'] as String?;
    final isRunning = status?['isRunning'] == true;

    final streamingMessage = state.messages
        .where(
          (m) => m.role == 'assistant' && m.status == MessageStatus.streaming,
        )
        .lastOrNull;
    final sessionId =
        (isRunning ? activeSessionId : null) ??
        state.streamingMessageId ??
        streamingMessage?.id;

    if (sessionId == null ||
        sessionId.isEmpty ||
        sessionsDir == null ||
        sessionsDir.isEmpty) {
      return;
    }

    final message = state.messages.where((m) => m.id == sessionId).firstOrNull;
    final isBuilderSession =
        (state.activeProject != null &&
            state.activeProject!.type != ProjectType.chatOnly) ||
        message?.writtenFiles.isNotEmpty == true;

    if (isInitialLaunch) {
      _latestSeq = message?.lastAckedSeq ?? 0;
      _genStopwatch
        ..reset()
        ..start();
      _firstTokenMs = null;
      _stoppedByLoopDetector = false;
      _parser.reset();
      _loopDetector.reset();
      _appliedEditKeys.clear();
      _pendingBatch.clear();
      _streamingProject = state.activeProject;
      _streamingMessages = List<ChatMessage>.from(state.messages);
      _streamingFiles = Map<String, String>.from(state.files);
      _streamingActiveFilePath = state.activeFilePath;
      _streamingIsBuilder = isBuilderSession;
      state = state.copyWith(
        isGenerating: isRunning,
        streamingMessageId: sessionId,
        streamingProjectId: state.activeProject?.id,
        streamingProjectTitle: state.activeProject?.name,
        isBuilderTurn: isBuilderSession,
      );
    }

    final events = await NativeBridge.instance.replaySessionJournal(
      journalPath: p.join(sessionsDir, '$sessionId.jsonl'),
      sessionId: sessionId,
      afterSeq: _latestSeq,
    );
    for (final event in events) {
      _onTokenEvent(event);
    }

    final doneEvent = events.where((event) => event.isDone).lastOrNull;
    if (doneEvent == null && _pendingBatch.isNotEmpty) {
      _batchTimer?.cancel();
      _batchTimer = null;
      _flushBatch();
    }

    if (!isRunning && doneEvent == null) {
      final currentMsg = state.messages
          .where((m) => m.id == sessionId)
          .firstOrNull;
      final recoveredPartial = currentMsg != null && isBuilderSession
          ? SentinelStreamParser.recoverCodeFences(
              currentMsg.content,
              framework: state.activeProject?.framework ?? 'html',
            )
          : const <String, String>{};
      if (isBuilderSession &&
          (recoveredPartial.isNotEmpty ||
              (currentMsg?.writtenFiles.isNotEmpty ?? false))) {
        await _completeStream(isStopped: true);
      } else if (events.isNotEmpty || streamingMessage != null) {
        await _markRecoveredGenerationStopped(
          sessionId,
          events.isNotEmpty
              ? 'Generation stopped when the app was closed.'
              : 'Generation did not finish before the app was closed.',
        );
      }
    }
  }

  Future<void> _markRecoveredGenerationStopped(
    String sessionId,
    String notice,
  ) async {
    final updatedMessages = state.messages.map((message) {
      if (message.id != sessionId) return message;
      return message.copyWith(
        content: message.content.isEmpty ? notice : message.content,
        status: MessageStatus.stopped,
      );
    }).toList();
    for (final message in updatedMessages.where(
      (message) => message.id == sessionId,
    )) {
      await AppDatabase.instance.upsertMessage(message);
    }
    state = state.copyWith(
      messages: updatedMessages,
      isGenerating: false,
      clearStreamingFile: true,
      clearStreamingSession: true,
    );
    _streamingProject = null;
  }

  void selectTab(int index) {
    // Dispose temporary external browser server when changing workspace focus
    if (index != 2) {
      WebPreviewService.instance.stopTemporaryBrowserServer();
    }
    state = state.copyWith(
      activeTab: index,
      hasUnreadCode: index == 1 ? false : state.hasUnreadCode,
      hasUnreadPreview: index == 2 ? false : state.hasUnreadPreview,
    );
  }

  void setAssistantMode(AssistantMode mode) {
    state = state.copyWith(assistantMode: mode);
  }

  void setActiveFile(String filePath) {
    state = state.copyWith(activeFilePath: filePath);
  }

  void toggleTapToEdit() {
    state = state.copyWith(tapToEditMode: !state.tapToEditMode);
  }

  void setMatchTheme(bool match) {
    state = state.copyWith(
      matchThemeOnPreview: match,
      previewVersion: state.previewVersion + 1,
    );
  }

  void reportPreviewError(String message) {
    AppLogger.instance.error(LogCategory.preview, 'WebView', message);
    state = state.copyWith(previewError: message);
  }

  void clearPreviewError() {
    state = state.copyWith(clearPreviewError: true);
  }

  Future<void> _rememberLastProjectId(String? projectId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (projectId == null || projectId.isEmpty) {
        await prefs.remove(_lastActiveProjectKey);
      } else {
        await prefs.setString(_lastActiveProjectKey, projectId);
      }
    } catch (_) {}
  }

  Future<void> switchWorkspaceSection(WorkspaceSection section) async {
    if (section == WorkspaceSection.chat) {
      final chats = state.projects
          .where((p) => p.type == ProjectType.chatOnly)
          .toList();
      if (state.activeProject?.type == ProjectType.chatOnly) {
        selectTab(0);
        return;
      }
      if (chats.isNotEmpty) {
        await openProject(chats.first);
      } else {
        await startNewChat();
      }
    } else {
      final builders = state.projects
          .where((p) => p.type != ProjectType.chatOnly)
          .toList();
      if (state.activeProject != null &&
          state.activeProject!.type != ProjectType.chatOnly) {
        return;
      }
      if (builders.isNotEmpty) {
        await openProject(builders.first);
      } else {
        await startNewBuilderDraft();
      }
    }
  }

  Future<void> startNewChat() async {
    _autoFixGuard.reset();
    state = state.copyWith(
      clearActiveProject: true,
      workspaceSection: WorkspaceSection.chat,
      assistantMode: AssistantMode.chat,
      activeTab: 0,
      messages: const [],
      files: const {},
      previousFiles: const {},
      clearActiveFilePath: true,
      hasUnreadCode: false,
      hasUnreadPreview: false,
      clearPreviewError: true,
    );
    await _rememberLastProjectId(null);
  }

  Future<void> startNewBuilderDraft() async {
    _autoFixGuard.reset();
    state = state.copyWith(
      clearActiveProject: true,
      workspaceSection: WorkspaceSection.builder,
      assistantMode: AssistantMode.builder,
      activeTab: 0,
      messages: const [],
      files: const {},
      previousFiles: const {},
      clearActiveFilePath: true,
      hasUnreadCode: false,
      hasUnreadPreview: false,
      clearPreviewError: true,
    );
    await _rememberLastProjectId(null);
  }

  Future<void> openStreamingProject() async {
    final targetId = state.streamingProjectId;
    if (targetId == null) return;
    final match = state.projects.where((p) => p.id == targetId).firstOrNull ??
        (_streamingProject?.id == targetId ? _streamingProject : null);
    if (match != null) {
      await openProject(match);
    }
  }

  Future<void> startNewBlankProject() async {
    final id = _uuid.v4();
    final root = await ProjectWorkspace.instance.projectRootFor(id);
    final now = DateTime.now();
    final project = Project(
      id: id,
      name: 'New App',
      type: ProjectType.web,
      framework: 'html',
      packageId: 'com.nimo.app.${id.substring(0, 6)}',
      rootPath: root,
      createdAt: now,
      updatedAt: now,
    );
    await AppDatabase.instance.upsertProject(project);
    await openProject(project);
    selectTab(0);
  }

  Future<void> openInBuilderFromChat(
    String userPrompt, {
    String? framework,
  }) async {
    if (state.isGenerating) return;
    await startNewBuilderDraft();
    await sendPrompt(
      userPrompt,
      overrideMode: AssistantMode.builder,
      framework: framework,
    );
  }

  Future<void> launchStarterApp(StarterAppTemplate starter) async {
    final project = await ProjectWorkspace.instance.createProjectFromStarter(
      starter,
    );
    await openProject(project);
    selectTab(2); // Jump straight into playable Preview for 30s Aha! moment
    ref
        .read(toastProvider.notifier)
        .show(
          '${starter.title} ready to preview & export',
          kind: NimoToastKind.success,
        );
  }

  Future<void> openProject(Project project) async {
    final projects = await AppDatabase.instance.listProjects();
    final isStreamingThis =
        state.isGenerating && state.streamingProjectId == project.id;
    final messages = isStreamingThis && _streamingMessages.isNotEmpty
        ? List<ChatMessage>.from(_streamingMessages)
        : await AppDatabase.instance.listMessages(project.id);
    final isChatOnly = project.type == ProjectType.chatOnly;
    final files = isChatOnly
        ? const <String, String>{}
        : (isStreamingThis && _streamingFiles.isNotEmpty
              ? Map<String, String>.from(_streamingFiles)
              : await ProjectWorkspace.instance.readProjectFiles(
                  project.rootPath,
                ));
    if (!isStreamingThis) {
      _autoFixGuard.reset();
    }
    await _rememberLastProjectId(project.id);

    state = state.copyWith(
      projects: projects,
      activeProject: project,
      workspaceSection: isChatOnly
          ? WorkspaceSection.chat
          : WorkspaceSection.builder,
      assistantMode: isChatOnly ? AssistantMode.chat : AssistantMode.builder,
      activeTab: isChatOnly ? 0 : state.activeTab,
      messages: messages,
      files: files,
      previousFiles: files,
      activeFilePath: isStreamingThis && _streamingActiveFilePath != null
          ? _streamingActiveFilePath
          : (files.containsKey('index.html')
                ? 'index.html'
                : (files.keys.isNotEmpty ? files.keys.first : null)),
      clearActiveFilePath: files.isEmpty,
      isBuilderTurn: isStreamingThis ? _streamingIsBuilder : !isChatOnly,
      hasUnreadCode: false,
      hasUnreadPreview: false,
      previewVersion: state.previewVersion + 1,
      clearPreviewError: true,
    );
  }

  Future<void> renameActiveProject(String newName) async {
    final p = state.activeProject;
    if (p == null) return;
    await renameProject(p, newName);
  }

  Future<void> renameProject(Project project, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final updated = project.copyWith(name: trimmed, updatedAt: DateTime.now());
    await AppDatabase.instance.upsertProject(updated);
    final all = await AppDatabase.instance.listProjects();
    state = state.copyWith(
      projects: all,
      activeProject: state.activeProject?.id == updated.id
          ? updated
          : state.activeProject,
    );
  }

  Future<void> togglePinProject(Project project) async {
    final updated = project.copyWith(isPinned: !project.isPinned);
    await AppDatabase.instance.upsertProject(updated);
    final all = await AppDatabase.instance.listProjects();
    state = state.copyWith(
      projects: all,
      activeProject: state.activeProject?.id == updated.id
          ? updated
          : state.activeProject,
    );
  }

  Future<void> deleteProject(Project project) async {
    if (project.type != ProjectType.chatOnly && project.rootPath.isNotEmpty) {
      await ProjectWorkspace.instance.deleteProjectRoot(
        projectId: project.id,
        projectRoot: project.rootPath,
      );
    }
    await AppDatabase.instance.deleteProject(project.id);
    final remaining = await AppDatabase.instance.listProjects();
    final sameSection = remaining
        .where(
          (p) => project.type == ProjectType.chatOnly
              ? p.type == ProjectType.chatOnly
              : p.type != ProjectType.chatOnly,
        )
        .toList();
    if (sameSection.isNotEmpty) {
      await openProject(sameSection.first);
    } else if (project.type == ProjectType.chatOnly) {
      state = state.copyWith(projects: remaining);
      await startNewChat();
    } else {
      state = state.copyWith(projects: remaining);
      await startNewBuilderDraft();
    }
  }

  Future<void> saveManualFileEdit(String path, String content) async {
    final project = state.activeProject;
    if (project == null) return;
    await ProjectWorkspace.instance.writeSafeProjectFile(
      projectId: project.id,
      projectRoot: project.rootPath,
      relativePath: path,
      content: content,
      checkpointMessageId: 'manual_${DateTime.now().millisecondsSinceEpoch}',
    );
    final nextFiles = {...state.files, path: content};
    state = state.copyWith(
      files: nextFiles,
      previewVersion: state.previewVersion + 1,
    );
  }

  Future<void> createNewFile(String path) async {
    final project = state.activeProject;
    if (project == null) return;
    await saveManualFileEdit(path, '');
    setActiveFile(path);
  }

  Future<void> deleteProjectFile(String path) async {
    final project = state.activeProject;
    if (project == null) return;
    await ProjectWorkspace.instance.deleteSafeProjectFile(
      projectId: project.id,
      projectRoot: project.rootPath,
      relativePath: path,
      checkpointMessageId: 'delete_${DateTime.now().millisecondsSinceEpoch}',
    );
    final nextFiles = Map<String, String>.from(state.files)..remove(path);
    state = state.copyWith(
      files: nextFiles,
      activeFilePath: nextFiles.keys.isNotEmpty ? nextFiles.keys.first : null,
      previewVersion: state.previewVersion + 1,
    );
  }

  Future<void> undoActiveFile() async {
    final project = state.activeProject;
    final path = state.activeFilePath;
    if (project == null || path == null) return;

    final restored = await ProjectWorkspace.instance.undoLatestFileEdit(
      projectId: project.id,
      projectRoot: project.rootPath,
      relativePath: path,
    );
    if (!restored) {
      ref.read(toastProvider.notifier).show('Nothing to undo for $path');
      return;
    }
    final files = await ProjectWorkspace.instance.readProjectFiles(
      project.rootPath,
    );
    state = state.copyWith(
      files: files,
      previewVersion: state.previewVersion + 1,
    );
    ref
        .read(toastProvider.notifier)
        .show('Reverted $path', kind: NimoToastKind.success);
  }

  Future<void> undoLastAiTurn() async {
    final project = state.activeProject;
    if (project == null) return;
    final restoredCount = await ProjectWorkspace.instance
        .undoLatestTurnCheckpoints(
          projectId: project.id,
          projectRoot: project.rootPath,
        );
    if (restoredCount == 0) {
      ref.read(toastProvider.notifier).show('Nothing to undo from last turn');
      return;
    }
    final files = await ProjectWorkspace.instance.readProjectFiles(
      project.rootPath,
    );
    state = state.copyWith(
      files: files,
      activeFilePath: _pickPreferredActiveFile(
        files,
        current: state.activeFilePath,
        framework: project.framework,
      ),
      clearActiveFilePath: files.isEmpty,
      previewVersion: state.previewVersion + 1,
    );
    ref
        .read(toastProvider.notifier)
        .show(
          'Reverted $restoredCount file(s) from last turn',
          kind: NimoToastKind.success,
        );
  }

  Future<
    ({
      String zipPath,
      String fileName,
      bool savedToDownloads,
      String publicLocation,
    })?
  >
  downloadActiveProjectZip() async {
    final project = state.activeProject;
    if (project == null || state.files.isEmpty) {
      ref.read(toastProvider.notifier).show(
        'No generated project files to compress yet.',
        kind: NimoToastKind.info,
      );
      return null;
    }
    final res = await ProjectWorkspace.instance.downloadProjectZip(
      project: project,
      allProjects: state.projects,
      filesOverride: state.files,
    );
    await ref
        .read(buildsProvider.notifier)
        .recordBuild(
          BuildRecord(
            id: _uuid.v4(),
            projectId: project.id,
            projectName: project.name,
            format: BuildTargetFormat.zip,
            pathUsed: 'zip',
            status: 'success',
            outputPathOrUrl: res.publicLocation,
            logSummary: 'Compressed MVC project into ${res.fileName}',
            createdAt: DateTime.now(),
          ),
        );
    ref.read(toastProvider.notifier).show(
      res.savedToDownloads
          ? 'Saved ${res.fileName} to Downloads'
          : 'Compressed ${res.fileName}',
      kind: NimoToastKind.success,
    );
    return res;
  }

  Future<void> sendPrompt(
    String rawPrompt, {
    AssistantMode? overrideMode,
    String? framework,
    bool forceOfflineLocal = false,
  }) async {
    final text = rawPrompt.trim();
    if (text.isEmpty) return;
    if (state.isGenerating) {
      ref.read(toastProvider.notifier).show(
        'A task is still running in "${state.streamingProjectTitle ?? "another thread"}". Stop or open it first.',
        kind: NimoToastKind.info,
      );
      return;
    }

    final mode = overrideMode ??
        (state.workspaceSection == WorkspaceSection.builder
            ? AssistantMode.builder
            : AssistantMode.chat);
    final isBuilder = mode == AssistantMode.builder;

    var project = state.activeProject;
    if (isBuilder && (project == null || project.type == ProjectType.chatOnly)) {
      final id = _uuid.v4();
      final root = await ProjectWorkspace.instance.projectRootFor(id);
      final now = DateTime.now();
      final selectedFramework = framework ?? _inferFramework(text);
      final projectType = _projectTypeForFramework(selectedFramework);
      project = Project(
        id: id,
        name: _deriveTitle(text),
        type: projectType,
        framework: selectedFramework,
        packageId: 'com.nimo.app.${id.substring(0, 6)}',
        rootPath: root,
        createdAt: now,
        updatedAt: now,
      );
      await AppDatabase.instance.upsertProject(project);
      await _rememberLastProjectId(project.id);
    } else if (isBuilder &&
        project != null &&
        state.files.isEmpty &&
        framework != null &&
        framework != project.framework) {
      project = project.copyWith(
        name: project.name == 'New App' ? _deriveTitle(text) : project.name,
        type: _projectTypeForFramework(framework),
        framework: framework,
        updatedAt: DateTime.now(),
      );
      await AppDatabase.instance.upsertProject(project);
      await _rememberLastProjectId(project.id);
    } else if (!isBuilder &&
        (project == null || project.type != ProjectType.chatOnly)) {
      final id = _uuid.v4();
      final now = DateTime.now();
      project = Project(
        id: id,
        name: _deriveTitle(text),
        type: ProjectType.chatOnly,
        framework: 'chat',
        packageId: 'com.nimo.chat.${id.substring(0, 6)}',
        rootPath: '',
        createdAt: now,
        updatedAt: now,
      );
      await AppDatabase.instance.upsertProject(project);
      await _rememberLastProjectId(project.id);
    }

    final conversationId = project!.id;
    final allProjectsBeforeBuild = await AppDatabase.instance.listProjects();
    if (isBuilder) {
      await ProjectWorkspace.instance.prepareProjectScaffoldDirectory(
        project,
        allProjects: allProjectsBeforeBuild,
      );
    }
    final memState = ref.read(memoryProvider);
    var memories = const <MemoryFact>[];
    if (memState.enabled) {
      final extracted = MemoryManager.extractExplicitFacts(
        text,
        projectId: isBuilder ? conversationId : null,
      );
      for (final fact in extracted) {
        await AppDatabase.instance.upsertMemory(fact);
      }
      if (extracted.isNotEmpty) {
        await ref.read(memoryProvider.notifier).reload();
      }
      memories = await AppDatabase.instance.listMemories(
        projectId: conversationId,
      );
    }

    final priorMessages = List<ChatMessage>.from(state.messages);
    final userMsg = ChatMessage(
      id: _uuid.v4(),
      projectId: conversationId,
      role: 'user',
      content: text,
      status: MessageStatus.complete,
      createdAt: DateTime.now(),
    );
    await AppDatabase.instance.upsertMessage(userMsg);

    final assistantId = _uuid.v4();
    final assistantMsg = ChatMessage(
      id: assistantId,
      projectId: conversationId,
      role: 'assistant',
      content: '',
      status: MessageStatus.streaming,
      createdAt: DateTime.now(),
    );
    await AppDatabase.instance.upsertMessage(assistantMsg);

    _parser.reset();
    _loopDetector.reset();
    _appliedEditKeys.clear();
    _pendingBatch.clear();
    _latestSeq = 0;
    _tokenCounter = 0;
    _firstTokenMs = null;
    _stoppedByLoopDetector = false;
    _genStopwatch
      ..reset()
      ..start();

    final projects = await AppDatabase.instance.listProjects();
    final initialMessages = [...priorMessages, userMsg, assistantMsg];
    final initialFiles = Map<String, String>.from(state.files);
    _streamingProject = project;
    _streamingMessages = List<ChatMessage>.from(initialMessages);
    _streamingFiles = Map<String, String>.from(initialFiles);
    _streamingActiveFilePath = state.activeFilePath;
    _streamingIsBuilder = isBuilder;

    state = state.copyWith(
      projects: projects,
      activeProject: project,
      workspaceSection: isBuilder
          ? WorkspaceSection.builder
          : WorkspaceSection.chat,
      previousFiles: isBuilder ? initialFiles : const {},
      messages: initialMessages,
      isGenerating: true,
      isBuilderTurn: isBuilder,
      assistantMode: mode,
      streamingMessageId: assistantId,
      streamingProjectId: conversationId,
      streamingProjectTitle: project.name,
      completedStreamingFiles: const [],
      clearStreamingFile: true,
    );

    final activeRemote = forceOfflineLocal
        ? null
        : ref
              .read(customProvidersProvider)
              .where((p) => p.isActive)
              .firstOrNull;

    final profile = ref.read(deviceProfileProvider);
    final themeState = ref.read(themeProvider);
    final skillsState = ref.read(skillsProvider);

    SkillSelectionResult selectSkillsFor({
      required DeviceRamTier ramTier,
      required bool isRemote,
    }) {
      final res = SkillManager.selectSkillsForPrompt(
        skills: skillsState.skills,
        skillsEnabled: skillsState.enabled,
        userPrompt: text,
        isBuilder: isBuilder,
        framework: project!.framework,
        pinnedSkillIds: skillsState.pinnedSkillIds,
        tier: ramTier,
        isRemoteModel: isRemote,
      );
      if (res.appliedSkills.isNotEmpty) {
        AppLogger.instance.info(
          LogCategory.chat,
          'Skills',
          'Applied ${res.appliedSkills.length} skill(s): ${res.appliedSkills.map((s) => "/${s.slug}").join(", ")}',
        );
      }
      return res;
    }

    if (activeRemote != null) {
      final apiKey = await SecureVault().readCustomAiKey(activeRemote.id) ?? '';
      if (apiKey.isEmpty && !activeRemote.isLocalNetworkEndpoint) {
        await _finishAssistantWithNotice(
          assistantMsg,
          'API key for ${activeRemote.label} is missing. Add it in Model Manager → Custom API Keys.',
        );
        return;
      }

      final skillSelection = selectSkillsFor(
        ramTier: DeviceRamTier.highEnd12Gb,
        isRemote: true,
      );

      final prompt = isBuilder
          ? PromptBuilder.buildBuilderPrompt(
              tier: DeviceRamTier.highEnd12Gb,
              project: project,
              projectFiles: state.files,
              activeFilePath: state.activeFilePath,
              userInstruction: skillSelection.cleanedPrompt,
              accentHex: themeState.accentHex,
              matchTheme: state.matchThemeOnPreview,
              recentMessages: priorMessages,
              isRemoteModel: true,
              memories: memories,
              memorySummary: project.memorySummary,
              memoryEnabled: memState.enabled,
              alwaysSkills: skillSelection.alwaysSkills,
              perTurnSkills: skillSelection.perTurnSkills,
            )
          : PromptBuilder.buildChatPrompt(
              recentMessages: priorMessages,
              userMessage: skillSelection.cleanedPrompt,
              activeModelName: '${activeRemote.label} (${activeRemote.modelId})',
              isRemoteModel: true,
              tier: DeviceRamTier.highEnd12Gb,
              memories: memories,
              memorySummary: project.memorySummary,
              memoryEnabled: memState.enabled,
              alwaysSkills: skillSelection.alwaysSkills,
              perTurnSkills: skillSelection.perTurnSkills,
            );

      _usingRemoteStream = true;
      AppLogger.instance.info(
        LogCategory.chat,
        'Workspace',
        'Prompt submitted (${text.length} chars, mode=${mode.name}) via ${activeRemote.label}/${activeRemote.modelId}',
      );
      await RemoteAiService.instance.startStream(
        sessionId: assistantId,
        provider: activeRemote,
        apiKey: apiKey,
        prompt: prompt,
        maxTokens: isBuilder ? 4096 : 2048,
      );
      return;
    }

    _usingRemoteStream = false;
    final models = ref.read(modelsProvider);
    final activeModel = models
        .where((m) => m.isActive && m.isDownloaded)
        .firstOrNull;
    if (activeModel == null) {
      await _finishAssistantWithNotice(
        assistantMsg,
        'No local AI model is downloaded yet. Open Model Manager to pull a GGUF model or add a Custom AI API key.',
      );
      return;
    }

    final loadCheck = await ref
        .read(modelsProvider.notifier)
        .ensureLoaded(activeModel);
    if (!loadCheck.ok) {
      await _finishAssistantWithNotice(assistantMsg, loadCheck.message);
      return;
    }

    final localSkills = selectSkillsFor(
      ramTier: profile.tier,
      isRemote: false,
    );

    final prompt = isBuilder
        ? PromptBuilder.buildBuilderPrompt(
            tier: profile.tier,
            project: project,
            projectFiles: state.files,
            activeFilePath: state.activeFilePath,
            userInstruction: localSkills.cleanedPrompt,
            accentHex: themeState.accentHex,
            matchTheme: state.matchThemeOnPreview,
            recentMessages: priorMessages,
            isRemoteModel: false,
            memories: memories,
            memorySummary: project.memorySummary,
            memoryEnabled: memState.enabled,
            alwaysSkills: localSkills.alwaysSkills,
            perTurnSkills: localSkills.perTurnSkills,
          )
        : PromptBuilder.buildChatPrompt(
            recentMessages: priorMessages,
            userMessage: localSkills.cleanedPrompt,
            activeModelName: activeModel.displayName,
            isRemoteModel: false,
            tier: profile.tier,
            memories: memories,
            memorySummary: project.memorySummary,
            memoryEnabled: memState.enabled,
            alwaysSkills: localSkills.alwaysSkills,
            perTurnSkills: localSkills.perTurnSkills,
          );

    AppLogger.instance.info(
      LogCategory.chat,
      'Workspace',
      'Prompt submitted (${text.length} chars, mode=${mode.name}) using ${activeModel.displayName}',
    );
    final started = await NativeBridge.instance.startGeneration(
      sessionId: assistantId,
      prompt: prompt,
      maxTokens: isBuilder
          ? (profile.tier == DeviceRamTier.low4Gb ? 1200 : 2500)
          : (profile.tier == DeviceRamTier.low4Gb ? 512 : 1024),
      taskTitle: isBuilder ? project.name : _deriveTitle(text),
      taskMode: isBuilder ? 'builder' : 'chat',
    );
    if (!started) {
      AppLogger.instance.error(
        LogCategory.inference,
        'Workspace',
        'NativeBridge.startGeneration returned false',
      );
      await _finishAssistantWithNotice(
        assistantMsg,
        'Could not start local inference service on this device.',
      );
    }
  }

  Future<void> triggerAutoFix(String errorText) async {
    if (!_autoFixGuard.canAttemptFix(errorText)) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Auto-fix limit (2 tries) reached for this error. Check Code or Undo.',
            kind: NimoToastKind.warning,
          );
      return;
    }
    _autoFixGuard.recordAttempt(errorText);
    selectTab(0);
    await sendPrompt(
      'Fix this error cleanly:\n$errorText',
      overrideMode: AssistantMode.builder,
    );
  }

  Future<void> stopGeneration() async {
    if (!state.isGenerating) return;
    final sid = state.streamingMessageId;
    if (_usingRemoteStream) {
      RemoteAiService.instance.stopStream();
    } else {
      await NativeBridge.instance.stopGeneration(sessionId: sid);
    }

    _stopWatchdog?.cancel();
    _stopWatchdog = Timer(const Duration(milliseconds: 1200), () async {
      if (!state.isGenerating || state.streamingMessageId != sid) return;
      final stillAlive = _usingRemoteStream
          ? RemoteAiService.instance.isStreaming
          : ((await NativeBridge.instance.getServiceStatus())?['isRunning'] ==
                true);
      if (!stillAlive && state.isGenerating && state.streamingMessageId == sid) {
        _batchTimer?.cancel();
        _batchTimer = null;
        _flushBatch();
        await _completeStream(isStopped: true);
      }
    });
  }

  Future<void> regenerateFor(
    String assistantMessageId, {
    bool forceOfflineLocal = false,
  }) async {
    if (state.isGenerating) return;
    final idx = state.messages.indexWhere((m) => m.id == assistantMessageId);
    if (idx <= 0) return;
    for (var i = idx - 1; i >= 0; i--) {
      final candidate = state.messages[i];
      if (candidate.role == 'user' && candidate.content.trim().isNotEmpty) {
        final mode = state.messages[idx].writtenFiles.isNotEmpty
            ? AssistantMode.builder
            : state.assistantMode;
        await sendPrompt(
          candidate.content,
          overrideMode: mode,
          framework: state.activeProject?.framework,
          forceOfflineLocal: forceOfflineLocal,
        );
        return;
      }
    }
  }

  void _onTokenEvent(InferenceTokenEvent evt) {
    if (evt.sessionId != state.streamingMessageId) return;
    if (evt.seq <= _latestSeq) return;
    _latestSeq = evt.seq;

    if (evt.token.isNotEmpty) {
      _tokenCounter++;
      _firstTokenMs ??= _genStopwatch.elapsedMilliseconds;
      _pendingBatch.write(evt.token);
      if (_loopDetector.feed(evt.token)) {
        _stoppedByLoopDetector = true;
        stopGeneration();
      }
    }

    final profile = ref.read(deviceProfileProvider);
    final batchMs = profile.tier == DeviceRamTier.low4Gb ? 50 : 30;
    _batchTimer ??= Timer(Duration(milliseconds: batchMs), _flushBatch);

    if (evt.isDone) {
      _batchTimer?.cancel();
      _batchTimer = null;
      _flushBatch();
      _completeStream(isStopped: evt.isStopped, error: evt.error);
    }
  }

  void _flushBatch() {
    _batchTimer = null;
    if (_pendingBatch.isEmpty) return;

    final snapshot = _parser.addChunk(_pendingBatch.toString());
    _pendingBatch.clear();

    final msgId = state.streamingMessageId;
    final isSameProjectOpen =
        state.streamingProjectId != null &&
        state.activeProject?.id == state.streamingProjectId;

    if (!_streamingIsBuilder) {
      _streamingMessages = _streamingMessages.map((m) {
        if (m.id != msgId) return m;
        return m.copyWith(
          content: snapshot.chatProse,
          lastAckedSeq: _latestSeq,
        );
      }).toList();
      if (isSameProjectOpen) {
        state = state.copyWith(messages: List<ChatMessage>.from(_streamingMessages));
      }
      return;
    }

    final updatedFiles = Map<String, String>.from(_streamingFiles);
    final completed = <String>[];

    for (final entry in snapshot.files.entries) {
      if (entry.value.op == ParsedFileOp.writeWhole) {
        updatedFiles[entry.key] = entry.value.content;
      } else if (entry.value.isComplete && _appliedEditKeys.add(entry.key)) {
        final orig = updatedFiles[entry.key] ?? '';
        final patched = SentinelStreamParser.applyUniqueSearchReplace(
          original: orig,
          editBlock: entry.value.content,
        );
        if (patched != null) updatedFiles[entry.key] = patched;
      }
      if (entry.value.isComplete) completed.add(entry.key);
    }

    _streamingFiles = updatedFiles;
    _streamingActiveFilePath = snapshot.activeFilePath ?? _streamingActiveFilePath;
    _streamingMessages = _streamingMessages.map((m) {
      if (m.id != msgId) return m;
      return m.copyWith(
        content: snapshot.chatProse,
        lastAckedSeq: _latestSeq,
        writtenFiles: snapshot.files.keys.toList(),
      );
    }).toList();

    if (isSameProjectOpen) {
      state = state.copyWith(
        messages: List<ChatMessage>.from(_streamingMessages),
        files: updatedFiles,
        activeFilePath: snapshot.activeFilePath ?? state.activeFilePath,
        activeStreamingFile: snapshot.activeFilePath,
        activeStreamingLines: snapshot.activeFileLines,
        completedStreamingFiles: completed,
        hasUnreadCode: updatedFiles.isNotEmpty && state.activeTab != 1,
      );
    }
  }

  Future<void> _completeStream({required bool isStopped, String? error}) async {
    _stopWatchdog?.cancel();
    _stopWatchdog = null;
    final stoppedByLoop = _stoppedByLoopDetector;
    _stoppedByLoopDetector = false;
    final effectiveError = (error != null && error.trim().isNotEmpty)
        ? error.trim()
        : (stoppedByLoop
              ? 'Generation paused automatically: repetitive output loop detected.'
              : null);
    try {
      _genStopwatch.stop();
      final elapsedMs = _genStopwatch.elapsedMilliseconds;
      final firstTokenMs = _firstTokenMs;

      if (effectiveError != null) {
        AppLogger.instance.error(
          LogCategory.inference,
          'TokenStream',
          effectiveError,
        );
      } else {
        AppLogger.instance.info(
          LogCategory.inference,
          'TokenStream',
          'Stream finished in ${(elapsedMs / 1000).toStringAsFixed(2)}s (firstToken=${firstTokenMs != null ? "${(firstTokenMs / 1000).toStringAsFixed(2)}s" : "n/a"}, stopped=$isStopped, files=${_streamingFiles.length})',
        );
      }
      final project = _streamingProject ?? state.activeProject;
      final msgId = state.streamingMessageId;
      final isViewingTarget =
          project != null && state.activeProject?.id == project.id;
      final sourceMessages =
          _streamingMessages.isNotEmpty ? _streamingMessages : state.messages;

      String nextRollingSummary(Project p, List<ChatMessage> allMsgs) {
        if (allMsgs.length <= 12) return p.memorySummary;
        final older = allMsgs.sublist(0, allMsgs.length - 10);
        return MemoryManager.buildRollingSummary(
          olderMessages: older,
          existingSummary: p.memorySummary,
        );
      }

      if (!_streamingIsBuilder && msgId != null) {
        final finalMessages = sourceMessages.map((m) {
          if (m.id != msgId) return m;
          final resolved = resolveStreamCompletion(
            isBuilder: false,
            rawContent: m.content,
            writtenFilesCount: 0,
            recoveredCode: false,
            docsSubfolder: null,
            isStopped: isStopped,
            effectiveError: effectiveError,
            tokenCount: _tokenCounter,
          );
          return m.copyWith(
            content: resolved.content,
            status: resolved.status,
            responseTimeMs: elapsedMs,
            firstTokenMs: firstTokenMs,
            tokenCount: _tokenCounter > 0 ? _tokenCounter : null,
          );
        }).toList();
        for (final m in finalMessages.where((m) => m.id == msgId)) {
          await AppDatabase.instance.upsertMessage(m);
        }
        var refreshedProjects = state.projects;
        var touchedProject = project;
        if (project != null) {
          touchedProject = project.copyWith(
            memorySummary: nextRollingSummary(project, finalMessages),
            updatedAt: DateTime.now(),
          );
          await AppDatabase.instance.upsertProject(touchedProject);
          refreshedProjects = await AppDatabase.instance.listProjects();
        }
        if (isViewingTarget) {
          state = state.copyWith(
            projects: refreshedProjects,
            activeProject: touchedProject,
            messages: finalMessages,
            isGenerating: false,
            clearStreamingFile: true,
            clearStreamingSession: true,
          );
        } else {
          state = state.copyWith(
            projects: refreshedProjects,
            isGenerating: false,
            clearStreamingFile: true,
            clearStreamingSession: true,
          );
          if (project != null && !isStopped && effectiveError == null) {
            ref.read(toastProvider.notifier).show(
              'Reply ready in "${project.name}"',
              kind: NimoToastKind.success,
            );
          }
        }
        if (ref.read(memoryProvider).enabled) {
          await ref.read(memoryProvider.notifier).reload();
        }
        return;
      }

      if (project != null && msgId != null) {
        var workingFiles = Map<String, String>.from(
          _streamingFiles.isNotEmpty || !isViewingTarget
              ? _streamingFiles
              : state.files,
        );
        var activePath =
            isViewingTarget ? state.activeFilePath : _streamingActiveFilePath;
        final assistantMessage = sourceMessages
            .where((message) => message.id == msgId)
            .firstOrNull;
        var writtenFiles = List<String>.from(
          assistantMessage?.writtenFiles ?? const [],
        );

        var recoveredCode = false;
        if (assistantMessage != null && writtenFiles.isEmpty) {
          final recovered = SentinelStreamParser.recoverCodeFences(
            assistantMessage.content,
            framework: project.framework,
          );
          if (recovered.isNotEmpty) {
            recoveredCode = true;
            workingFiles = {...workingFiles, ...recovered};
            writtenFiles = recovered.keys.toList();
          }
        }

        final hasGeneratedFiles = writtenFiles.isNotEmpty;
        String? firstErrorMessage;

        if (hasGeneratedFiles) {
          // Ensure Flutter projects always have valid package manifest & lint config
          // if Dart files were generated without them.
          if (project.type == ProjectType.flutter &&
              workingFiles.keys.any((k) => k.endsWith('.dart'))) {
            final pkgSlug = PromptBuilder.toDartPackageName(project.name);
            workingFiles.putIfAbsent(
              'pubspec.yaml',
              () => _buildDefaultFlutterPubspec(pkgSlug, project.name),
            );
            workingFiles.putIfAbsent(
              'analysis_options.yaml',
              () => 'include: package:flutter_lints/flutter.yaml\n',
            );
            if (!writtenFiles.contains('pubspec.yaml')) {
              writtenFiles.add('pubspec.yaml');
            }
          }

          final existingReadme = workingFiles['README.md']?.trim() ?? '';
          if (existingReadme.length < 80) {
            workingFiles['README.md'] = _buildReadme(project, workingFiles);
            if (!writtenFiles.contains('README.md')) {
              writtenFiles.add('README.md');
            }
          }

          activePath = _pickPreferredActiveFile(
            workingFiles,
            current: activePath,
            framework: project.framework,
          );

          for (final entry in workingFiles.entries) {
            await ProjectWorkspace.instance.writeSafeProjectFile(
              projectId: project.id,
              projectRoot: project.rootPath,
              relativePath: entry.key,
              content: entry.value,
              checkpointMessageId: msgId,
            );
          }

          await ProjectWorkspace.instance.syncProjectToDocuments(
            project: project,
            files: workingFiles,
            allProjects: state.projects,
          );

          // Run fast pre-flight static check
          final issues = PreflightValidator.validate(
            projectType: project.type,
            files: workingFiles,
            framework: project.framework,
          );
          firstErrorMessage = issues.where((i) => i.isError).firstOrNull?.message;
        }

        final docsSubfolder = ProjectWorkspace.instance.documentsFolderNameFor(
          project,
          allProjects: state.projects,
        );
        final finalMessages = sourceMessages.map((m) {
          if (m.id != msgId) return m;
          final resolved = resolveStreamCompletion(
            isBuilder: true,
            rawContent: m.content,
            writtenFilesCount: writtenFiles.length,
            recoveredCode: recoveredCode,
            docsSubfolder: docsSubfolder,
            isStopped: isStopped,
            effectiveError: effectiveError,
            tokenCount: _tokenCounter,
          );
          return m.copyWith(
            content: resolved.content,
            writtenFiles: writtenFiles,
            status: resolved.status,
            responseTimeMs: elapsedMs,
            firstTokenMs: firstTokenMs,
            tokenCount: _tokenCounter > 0 ? _tokenCounter : null,
            followUpChips:
                resolved.status == MessageStatus.complete && hasGeneratedFiles
                ? const [
                    'Add dark mode',
                    'Make buttons bigger',
                    'Save data offline',
                  ]
                : const [],
          );
        }).toList();

        for (final m in finalMessages.where((m) => m.id == msgId)) {
          await AppDatabase.instance.upsertMessage(m);
        }
        final touchedProject = project.copyWith(
          memorySummary: nextRollingSummary(project, finalMessages),
          updatedAt: DateTime.now(),
        );
        await AppDatabase.instance.upsertProject(touchedProject);
        final refreshedProjects = await AppDatabase.instance.listProjects();

        if (isViewingTarget) {
          state = state.copyWith(
            projects: refreshedProjects,
            activeProject: touchedProject,
            messages: finalMessages,
            files: hasGeneratedFiles ? workingFiles : state.files,
            activeFilePath: hasGeneratedFiles ? activePath : state.activeFilePath,
            isGenerating: false,
            clearStreamingFile: true,
            clearStreamingSession: true,
            hasUnreadCode: hasGeneratedFiles
                ? (workingFiles.isNotEmpty && state.activeTab != 1)
                : state.hasUnreadCode,
            hasUnreadPreview: hasGeneratedFiles
                ? (state.activeTab != 2)
                : state.hasUnreadPreview,
            previewVersion: hasGeneratedFiles
                ? state.previewVersion + 1
                : state.previewVersion,
            previewError: hasGeneratedFiles
                ? firstErrorMessage
                : state.previewError,
          );
        } else {
          state = state.copyWith(
            projects: refreshedProjects,
            isGenerating: false,
            clearStreamingFile: true,
            clearStreamingSession: true,
          );
          if (hasGeneratedFiles && !isStopped && effectiveError == null) {
            ref.read(toastProvider.notifier).show(
              'App files ready in "${project.name}"',
              kind: NimoToastKind.success,
            );
          }
        }
        if (ref.read(memoryProvider).enabled) {
          await ref.read(memoryProvider.notifier).reload();
        }
      } else {
        state = state.copyWith(
          isGenerating: false,
          clearStreamingFile: true,
          clearStreamingSession: true,
        );
      }
    } catch (e) {
      AppLogger.instance.error(
        LogCategory.inference,
        'Workspace',
        'Failed to complete generation: $e',
      );
      final msgId = state.streamingMessageId;
      if (msgId != null) {
        final finalMessages = state.messages.map((m) {
          if (m.id != msgId) return m;
          return m.copyWith(
            content: m.content.isEmpty
                ? 'Could not save the generated response.'
                : m.content,
            status: MessageStatus.error,
          );
        }).toList();
        for (final m in finalMessages.where((m) => m.id == msgId)) {
          try {
            await AppDatabase.instance.upsertMessage(m);
          } catch (_) {}
        }
        state = state.copyWith(
          messages: finalMessages,
          isGenerating: false,
          clearStreamingFile: true,
          clearStreamingSession: true,
          previewError: 'Could not save the generated response.',
        );
      } else {
        state = state.copyWith(
          isGenerating: false,
          clearStreamingFile: true,
          clearStreamingSession: true,
        );
      }
    } finally {
      _streamingProject = null;
      _streamingMessages = const [];
      _streamingFiles = const {};
      _streamingActiveFilePath = null;
      if (state.isGenerating) {
        state = state.copyWith(
          isGenerating: false,
          clearStreamingFile: true,
          clearStreamingSession: true,
        );
      }
    }
  }

  Future<void> _finishAssistantWithNotice(
    ChatMessage assistantMsg,
    String notice,
  ) async {
    final updated = assistantMsg.copyWith(
      content: notice,
      status: MessageStatus.complete,
    );
    await AppDatabase.instance.upsertMessage(updated);
    final nextMessages = state.messages
        .map((m) => m.id == updated.id ? updated : m)
        .toList();
    _streamingProject = null;
    _streamingMessages = const [];
    _streamingFiles = const {};
    state = state.copyWith(
      messages: nextMessages,
      isGenerating: false,
      clearStreamingFile: true,
      clearStreamingSession: true,
    );
  }

  String _deriveTitle(String prompt) {
    final words = prompt
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(3);
    final raw = words.join(' ');
    return raw.isEmpty ? 'New App' : raw;
  }

  String? _pickPreferredActiveFile(
    Map<String, String> files, {
    String? current,
    required String framework,
  }) {
    if (files.isEmpty) return null;
    if (current != null && files.containsKey(current)) return current;
    final candidates = switch (framework) {
      'flutter' => ['lib/main.dart', 'lib/app.dart', 'lib/views/home_view.dart', 'pubspec.yaml'],
      'react' => ['src/App.jsx', 'src/App.tsx', 'index.html', 'package.json'],
      'next' => ['app/page.tsx', 'app/page.jsx', 'package.json'],
      'kotlin' => ['app/src/main/java/com/nimo/app/MainActivity.kt'],
      _ => ['index.html', 'css/style.css', 'js/app.js', 'style.css', 'styles.css', 'app.js'],
    };
    for (final path in candidates) {
      if (files.containsKey(path)) return path;
    }
    return files.keys.first;
  }

  String _buildDefaultFlutterPubspec(String pkgSlug, String title) {
    return '''name: $pkgSlug
description: "$title — generated by Nimo AI."
publish_to: 'none'
version: 1.0.0+1

environment:
  sdk: ^3.5.0

dependencies:
  flutter:
    sdk: flutter
  cupertino_icons: ^1.0.8

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_lints: ^5.0.0

flutter:
  uses-material-design: true
''';
  }

  String _buildReadme(Project project, Map<String, String> files) {
    final sortedFiles = files.keys.where((k) => k != 'README.md').toList()
      ..sort();
    final fileList = sortedFiles.isEmpty
        ? '- `README.md`'
        : sortedFiles.map((f) => '- `$f`').join('\n');
    final docsFolder = ProjectWorkspace.instance.documentsFolderNameFor(project);

    final (stackLabel, prereqs, runInstructions, usageNotes) =
        switch (project.framework) {
          'flutter' => (
            'Flutter / Dart (`package:${PromptBuilder.toDartPackageName(project.name)}`)',
            '- Flutter SDK 3.x & Dart SDK\n- Android Studio / VS Code with Flutter extension (or connected device/emulator)',
            '1. Open the project folder (`Documents/NimoAI/$docsFolder`).\n'
                '2. Install packages:\n   ```bash\n   flutter pub get\n   ```\n'
                '3. Run the app:\n   ```bash\n   flutter run\n   ```\n'
                '4. Optional — run tests:\n   ```bash\n   flutter test\n   ```',
            '- Edit Dart files directly in the **Code** tab or externally in your IDE.\n'
                '- All internal imports use `package:${PromptBuilder.toDartPackageName(project.name)}/...`.',
          ),
          'react' => (
            'React (Vite / Node.js)',
            '- Node.js 18+ and npm',
            '1. Open the project folder (`Documents/NimoAI/$docsFolder`).\n'
                '2. Install dependencies:\n   ```bash\n   npm install\n   ```\n'
                '3. Start the dev server:\n   ```bash\n   npm run dev\n   ```\n'
                '4. Build for production:\n   ```bash\n   npm run build\n   ```',
            '- Inspect and edit components in the **Code** tab.\n'
                '- Export as ZIP from **Export App** to run locally with Node.js.',
          ),
          'next' => (
            'Next.js (React / TypeScript)',
            '- Node.js 18+ and npm',
            '1. Open the project folder (`Documents/NimoAI/$docsFolder`).\n'
                '2. Install dependencies:\n   ```bash\n   npm install\n   ```\n'
                '3. Start the dev server:\n   ```bash\n   npm run dev\n   ```\n'
                '4. Open `http://localhost:3000` in your browser.',
            '- Inspect and edit pages/layouts in the **Code** tab.\n'
                '- Export as ZIP from **Export App** to run with Next.js.',
          ),
          'kotlin' => (
            'Android Native (Kotlin / Jetpack Compose)',
            '- Android Studio (Ladybug or newer)\n- Android SDK 26+ & JDK 17',
            '1. Open `Documents/NimoAI/$docsFolder` in Android Studio.\n'
                '2. Allow Gradle sync to complete.\n'
                '3. Click **Run** to launch on an emulator or Android device.',
            '- Review Kotlin sources and Gradle dependencies in the **Code** tab.',
          ),
          _ => (
            'Static Web (HTML, CSS & JavaScript)',
            '- Any modern web browser (no build tools required)',
            '1. **In Nimo AI:** Tap the **Preview** tab to run the app offline immediately.\n'
                '2. **On your device/PC:** Open `Documents/NimoAI/$docsFolder/index.html` in a browser, or run a local static server:\n   ```bash\n   npx serve .\n   ```',
            '- Use **Tap to Edit** in the Preview tab to visually tweak elements.\n'
                '- Use **Export App** to package as an Android APK, AAB, or ZIP.',
          ),
        };

    return '''# ${project.name}

Generated locally on-device by **Nimo AI**.

## Stack & Package

- **Framework:** $stackLabel
- **Package ID:** `${project.packageId}`
- **Saved Location:** `Documents/NimoAI/$docsFolder`

## Prerequisites

$prereqs

## Setup & Run

$runInstructions

## Project Structure

$fileList
- `README.md`

## How to Use

$usageNotes
''';
  }

  String _inferFramework(String prompt) {
    final lower = prompt.toLowerCase();
    if (lower.contains('flutter') || lower.contains('dart')) return 'flutter';
    if (lower.contains('next.js') ||
        lower.contains('nextjs') ||
        lower.contains('next js')) {
      return 'next';
    }
    if (lower.contains('react')) return 'react';
    if (lower.contains('kotlin') ||
        lower.contains('jetpack compose') ||
        lower.contains('android xml')) {
      return 'kotlin';
    }
    return 'html';
  }

  ProjectType _projectTypeForFramework(String framework) {
    return switch (framework) {
      'flutter' => ProjectType.flutter,
      'kotlin' => ProjectType.androidNative,
      _ => ProjectType.web,
    };
  }
}
