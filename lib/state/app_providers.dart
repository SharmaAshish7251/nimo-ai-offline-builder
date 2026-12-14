import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/ai/loop_detector.dart';
import '../core/ai/prompt_builder.dart';
import '../core/ai/sentinel_stream_parser.dart';
import '../core/l10n/app_strings.dart';
import '../core/security/secure_vault.dart';
import '../core/services/app_logger.dart';
import '../core/services/model_download_service.dart';
import '../core/services/native_bridge.dart';
import '../core/services/notifications_service.dart';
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
  @override
  DeviceProfile build() {
    _runSilent();
    return DeviceProfile.fallback4Gb();
  }

  Future<void> _runSilent() async {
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
      Future<void>.delayed(const Duration(milliseconds: 500), () {
        ensureLoaded(active);
      });
    }
  }

  /// Ensures [model] is loaded into native llama.cpp memory (safe to call on startup
  /// or right before generation).
  Future<({bool ok, String message})> ensureLoaded(LocalModelInfo model) async {
    final path = model.localPath;
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      return (
        ok: false,
        message:
            'Model file for ${model.displayName} is missing on device. Re-download it from Model Manager.',
      );
    }

    final status = await NativeBridge.instance.getServiceStatus();
    if (status?['nativeAvailable'] != true) {
      return (
        ok: false,
        message:
            '${model.displayName} is downloaded, but the native llama.cpp engine (libnimo_llama.so) is not compiled in this APK yet. Bundle llama.cpp in android/app/src/main/cpp/llama.cpp and rebuild.',
      );
    }
    if (status?['modelLoaded'] == true) {
      return (ok: true, message: '${model.displayName} ready');
    }

    final profile = ref.read(deviceProfileProvider);
    final res = await NativeBridge.instance.loadModel(
      modelPath: path,
      nCtx: profile.recommendedCtx,
      nThreads: profile.recommendedThreads,
      isLowRam4Gb: profile.tier == DeviceRamTier.low4Gb,
    );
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
    ref
        .read(toastProvider.notifier)
        .show(
          'Removed ${model.displayName} from device',
          kind: NimoToastKind.info,
        );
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

class WorkspaceState {
  const WorkspaceState({
    this.projects = const [],
    this.activeProject,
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
    this.previewVersion = 0,
    this.previewError,
    this.tapToEditMode = false,
    this.matchThemeOnPreview = true,
    this.assistantMode = AssistantMode.chat,
    this.isBuilderTurn = false,
  });

  final List<Project> projects;
  final Project? activeProject;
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
  final int previewVersion;
  final String? previewError;
  final bool tapToEditMode;
  final bool matchThemeOnPreview;
  final AssistantMode assistantMode;
  final bool isBuilderTurn;

  WorkspaceState copyWith({
    List<Project>? projects,
    Project? activeProject,
    bool clearActiveProject = false,
    int? activeTab,
    bool? hasUnreadCode,
    bool? hasUnreadPreview,
    List<ChatMessage>? messages,
    Map<String, String>? files,
    Map<String, String>? previousFiles,
    String? activeFilePath,
    bool? isGenerating,
    String? activeStreamingFile,
    bool clearStreamingFile = false,
    int? activeStreamingLines,
    List<String>? completedStreamingFiles,
    String? streamingMessageId,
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
      activeTab: activeTab ?? this.activeTab,
      hasUnreadCode: hasUnreadCode ?? this.hasUnreadCode,
      hasUnreadPreview: hasUnreadPreview ?? this.hasUnreadPreview,
      messages: messages ?? this.messages,
      files: files ?? this.files,
      previousFiles: previousFiles ?? this.previousFiles,
      activeFilePath: activeFilePath ?? this.activeFilePath,
      isGenerating: isGenerating ?? this.isGenerating,
      activeStreamingFile: clearStreamingFile
          ? null
          : (activeStreamingFile ?? this.activeStreamingFile),
      activeStreamingLines: activeStreamingLines ?? this.activeStreamingLines,
      completedStreamingFiles:
          completedStreamingFiles ?? this.completedStreamingFiles,
      streamingMessageId: streamingMessageId ?? this.streamingMessageId,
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

final workspaceProvider = NotifierProvider<WorkspaceController, WorkspaceState>(
  WorkspaceController.new,
);

class WorkspaceController extends Notifier<WorkspaceState> {
  final SentinelStreamParser _parser = SentinelStreamParser();
  final NGramLoopDetector _loopDetector = NGramLoopDetector();
  final AutoFixGuard _autoFixGuard = AutoFixGuard();

  StreamSubscription<InferenceTokenEvent>? _tokenSub;
  StreamSubscription<Map<String, dynamic>>? _actionSub;
  Timer? _batchTimer;
  final StringBuffer _pendingBatch = StringBuffer();
  final Stopwatch _genStopwatch = Stopwatch();
  int? _firstTokenMs;
  int _latestSeq = 0;

  @override
  WorkspaceState build() {
    ref.onDispose(() {
      _tokenSub?.cancel();
      _actionSub?.cancel();
      _batchTimer?.cancel();
    });
    _init();
    return const WorkspaceState();
  }

  Future<void> _init() async {
    NativeBridge.instance.initNativeLogListener();
    final projects = await AppDatabase.instance.listProjects();
    if (projects.isNotEmpty) {
      await openProject(projects.first);
    } else {
      final chatMsgs = await AppDatabase.instance.listMessages('__nimo_chat__');
      state = state.copyWith(projects: projects, messages: chatMsgs);
    }
    _tokenSub = NativeBridge.instance.tokenStream.listen(_onTokenEvent);
    _actionSub = NativeBridge.instance.notificationActionStream.listen((evt) {
      if (evt['action'] == 'open_preview') {
        selectTab(2);
      }
    });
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
        (isRunning ? activeSessionId : null) ?? streamingMessage?.id;

    if (sessionId == null ||
        sessionId.isEmpty ||
        sessionsDir == null ||
        sessionsDir.isEmpty) {
      return;
    }

    final message = state.messages.where((m) => m.id == sessionId).firstOrNull;
    _latestSeq = message?.lastAckedSeq ?? 0;
    _genStopwatch
      ..reset()
      ..start();
    _firstTokenMs = null;
    _parser.reset();
    _loopDetector.reset();
    _pendingBatch.clear();
    state = state.copyWith(
      isGenerating: isRunning,
      streamingMessageId: sessionId,
      isBuilderTurn: message?.writtenFiles.isNotEmpty == true,
    );

    final events = await NativeBridge.instance.replaySessionJournal(
      journalPath: p.join(sessionsDir, '$sessionId.jsonl'),
      sessionId: sessionId,
      afterSeq: _latestSeq,
    );
    for (final event in events) {
      _onTokenEvent(event);
    }

    if (!isRunning && events.isNotEmpty) {
      final doneEvent = events.where((event) => event.isDone).lastOrNull;
      if (doneEvent == null) {
        await _markRecoveredGenerationStopped(
          sessionId,
          'Generation stopped when the app was closed.',
        );
      }
    } else if (!isRunning && events.isEmpty && streamingMessage != null) {
      await _markRecoveredGenerationStopped(
        sessionId,
        'Generation did not finish before the app was closed.',
      );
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
    );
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
    final messages = await AppDatabase.instance.listMessages(project.id);
    final files = await ProjectWorkspace.instance.readProjectFiles(
      project.rootPath,
    );
    _autoFixGuard.reset();

    state = state.copyWith(
      projects: projects,
      activeProject: project,
      messages: messages,
      files: files,
      previousFiles: files,
      activeFilePath: files.containsKey('index.html')
          ? 'index.html'
          : (files.keys.isNotEmpty ? files.keys.first : null),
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
    await ProjectWorkspace.instance.deleteProjectRoot(
      projectId: project.id,
      projectRoot: project.rootPath,
    );
    await AppDatabase.instance.deleteProject(project.id);
    final remaining = await AppDatabase.instance.listProjects();
    if (remaining.isNotEmpty) {
      await openProject(remaining.first);
    } else {
      state = WorkspaceState(projects: remaining);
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

  Future<void> sendPrompt(
    String rawPrompt, {
    AssistantMode? overrideMode,
    String? framework,
  }) async {
    final text = rawPrompt.trim();
    if (text.isEmpty || state.isGenerating) return;

    final mode = overrideMode ?? state.assistantMode;
    final isBuilder = mode == AssistantMode.builder;

    var project = state.activeProject;
    if (isBuilder && project == null) {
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
    }

    final conversationId = project?.id ?? '__nimo_chat__';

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
    _pendingBatch.clear();
    _latestSeq = 0;
    _firstTokenMs = null;
    _genStopwatch
      ..reset()
      ..start();

    final projects = await AppDatabase.instance.listProjects();
    state = state.copyWith(
      projects: projects,
      activeProject: project,
      previousFiles: Map<String, String>.from(state.files),
      messages: [...state.messages, userMsg, assistantMsg],
      isGenerating: true,
      isBuilderTurn: isBuilder,
      assistantMode: mode,
      streamingMessageId: assistantId,
      completedStreamingFiles: const [],
      clearStreamingFile: true,
    );

    final models = ref.read(modelsProvider);
    final activeModel = models
        .where((m) => m.isActive && m.isDownloaded)
        .firstOrNull;
    if (activeModel == null) {
      await _finishAssistantWithNotice(
        assistantMsg,
        'No local AI model is downloaded yet. Open Model Manager to download Qwen 2.5 Coder (0.5B or 1.5B), or explore our 3 playable Starter Apps right now.',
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

    final profile = ref.read(deviceProfileProvider);
    final themeState = ref.read(themeProvider);
    final prompt = isBuilder
        ? PromptBuilder.buildBuilderPrompt(
            tier: profile.tier,
            project: project!,
            projectFiles: state.files,
            activeFilePath: state.activeFilePath,
            userInstruction: text,
            accentHex: themeState.accentHex,
            matchTheme: state.matchThemeOnPreview,
          )
        : PromptBuilder.buildChatPrompt(
            recentMessages: state.messages
                .where((m) => m.id != assistantId)
                .toList(),
            userMessage: text,
            activeModelName: activeModel.displayName,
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
    await NativeBridge.instance.stopGeneration();
  }

  Future<void> regenerateFor(String assistantMessageId) async {
    if (state.isGenerating) return;
    final idx = state.messages.indexWhere((m) => m.id == assistantMessageId);
    if (idx <= 0) return;
    for (var i = idx - 1; i >= 0; i--) {
      final candidate = state.messages[i];
      if (candidate.role == 'user' && candidate.content.trim().isNotEmpty) {
        final mode = state.messages[idx].writtenFiles.isNotEmpty
            ? AssistantMode.builder
            : state.assistantMode;
        await sendPrompt(candidate.content, overrideMode: mode);
        return;
      }
    }
  }

  void _onTokenEvent(InferenceTokenEvent evt) {
    if (evt.sessionId != state.streamingMessageId) return;
    if (evt.seq <= _latestSeq) return;
    _latestSeq = evt.seq;

    if (evt.token.isNotEmpty) {
      _firstTokenMs ??= _genStopwatch.elapsedMilliseconds;
      _pendingBatch.write(evt.token);
      if (_loopDetector.feed(evt.token)) {
        NativeBridge.instance.stopGeneration();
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

    if (!state.isBuilderTurn) {
      final updatedMessages = state.messages.map((m) {
        if (m.id != state.streamingMessageId) return m;
        return m.copyWith(
          content: snapshot.chatProse,
          lastAckedSeq: _latestSeq,
        );
      }).toList();
      state = state.copyWith(messages: updatedMessages);
      return;
    }

    final updatedFiles = Map<String, String>.from(state.files);
    final completed = <String>[];

    for (final entry in snapshot.files.entries) {
      if (entry.value.op == ParsedFileOp.writeWhole) {
        updatedFiles[entry.key] = entry.value.content;
      } else if (entry.value.isComplete) {
        final orig = updatedFiles[entry.key] ?? '';
        final patched = SentinelStreamParser.applyUniqueSearchReplace(
          original: orig,
          editBlock: entry.value.content,
        );
        if (patched != null) updatedFiles[entry.key] = patched;
      }
      if (entry.value.isComplete) completed.add(entry.key);
    }

    final updatedMessages = state.messages.map((m) {
      if (m.id != state.streamingMessageId) return m;
      return m.copyWith(
        content: snapshot.chatProse,
        lastAckedSeq: _latestSeq,
        writtenFiles: snapshot.files.keys.toList(),
      );
    }).toList();

    state = state.copyWith(
      messages: updatedMessages,
      files: updatedFiles,
      activeFilePath: snapshot.activeFilePath ?? state.activeFilePath,
      activeStreamingFile: snapshot.activeFilePath,
      activeStreamingLines: snapshot.activeFileLines,
      completedStreamingFiles: completed,
      hasUnreadCode: updatedFiles.isNotEmpty && state.activeTab != 1,
    );
  }

  Future<void> _completeStream({required bool isStopped, String? error}) async {
    try {
      _genStopwatch.stop();
      final elapsedMs = _genStopwatch.elapsedMilliseconds;
      final firstTokenMs = _firstTokenMs;

      if (error != null) {
        AppLogger.instance.error(LogCategory.inference, 'TokenStream', error);
      } else {
        AppLogger.instance.info(
          LogCategory.inference,
          'TokenStream',
          'Stream finished in ${(elapsedMs / 1000).toStringAsFixed(2)}s (firstToken=${firstTokenMs != null ? "${(firstTokenMs / 1000).toStringAsFixed(2)}s" : "n/a"}, stopped=$isStopped, files=${state.files.length})',
        );
      }
      final project = state.activeProject;
      final msgId = state.streamingMessageId;

      if (!state.isBuilderTurn && msgId != null) {
        final finalMessages = state.messages.map((m) {
          if (m.id != msgId) return m;
          return m.copyWith(
            content: error != null && m.content.isEmpty ? error : m.content,
            status: error != null
                ? MessageStatus.error
                : (isStopped ? MessageStatus.stopped : MessageStatus.complete),
            responseTimeMs: elapsedMs,
            firstTokenMs: firstTokenMs,
          );
        }).toList();
        for (final m in finalMessages.where((m) => m.id == msgId)) {
          await AppDatabase.instance.upsertMessage(m);
        }
        state = state.copyWith(
          messages: finalMessages,
          isGenerating: false,
          clearStreamingFile: true,
        );
        return;
      }

      if (project != null && msgId != null) {
        final files = Map<String, String>.from(state.files);
        files.putIfAbsent('README.md', () => _buildReadme(project));
        final assistantMessage = state.messages
            .where((message) => message.id == msgId)
            .firstOrNull;
        if (assistantMessage != null && assistantMessage.writtenFiles.isEmpty) {
          final recovered = SentinelStreamParser.recoverCodeFences(
            assistantMessage.content,
            framework: project.framework,
          );
          if (recovered.isNotEmpty) {
            final updatedMessages = state.messages.map((message) {
              if (message.id != msgId) return message;
              return message.copyWith(
                content: 'Created ${recovered.length} project files.',
                writtenFiles: recovered.keys.toList(),
              );
            }).toList();
            state = state.copyWith(
              messages: updatedMessages,
              files: {...files, ...recovered},
              activeFilePath: recovered.keys.contains('index.html')
                  ? 'index.html'
                  : recovered.keys.first,
            );
          } else {
            state = state.copyWith(files: files);
          }
        } else {
          state = state.copyWith(files: files);
        }

        for (final entry in state.files.entries) {
          await ProjectWorkspace.instance.writeSafeProjectFile(
            projectId: project.id,
            projectRoot: project.rootPath,
            relativePath: entry.key,
            content: entry.value,
            checkpointMessageId: msgId,
          );
        }

        // Run fast pre-flight static check
        final issues = PreflightValidator.validate(
          projectType: project.type,
          files: state.files,
          framework: project.framework,
        );
        final firstError = issues.where((i) => i.isError).firstOrNull;

        final finalMessages = state.messages.map((m) {
          if (m.id != msgId) return m;
          return m.copyWith(
            content: error != null && m.content.isEmpty ? error : m.content,
            status: error != null
                ? MessageStatus.error
                : (isStopped ? MessageStatus.stopped : MessageStatus.complete),
            responseTimeMs: elapsedMs,
            firstTokenMs: firstTokenMs,
            followUpChips: error == null && !isStopped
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

        state = state.copyWith(
          messages: finalMessages,
          isGenerating: false,
          clearStreamingFile: true,
          hasUnreadPreview: state.activeTab != 2,
          previewVersion: state.previewVersion + 1,
          previewError: firstError?.message,
        );
      } else {
        state = state.copyWith(isGenerating: false, clearStreamingFile: true);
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
          previewError: 'Could not save the generated response.',
        );
      } else {
        state = state.copyWith(isGenerating: false, clearStreamingFile: true);
      }
    } finally {
      if (state.isGenerating) {
        state = state.copyWith(isGenerating: false, clearStreamingFile: true);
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
    state = state.copyWith(
      messages: nextMessages,
      isGenerating: false,
      clearStreamingFile: true,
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

  String _buildReadme(Project project) {
    final runInstructions = switch (project.framework) {
      'flutter' =>
        '1. Install Flutter and Dart.\n2. Run `flutter pub get`.\n3. Run `flutter run`.',
      'react' =>
        '1. Install Node.js.\n2. Run `npm install`.\n3. Run `npm run dev`.',
      'next' =>
        '1. Install Node.js.\n2. Run `npm install`.\n3. Run `npm run dev`.',
      'kotlin' =>
        '1. Open this folder in Android Studio.\n2. Let Gradle sync.\n3. Run the app on an emulator or device.',
      _ =>
        '1. Open `index.html` in a browser, or serve this folder with a local static server.',
    };
    return '# ${project.name}\n\n'
        'Generated by Nimo AI.\n\n'
        '## Run\n\n'
        '$runInstructions\n\n'
        '## Project files\n\n'
        'The source files are stored in this project folder. '
        'Edit them in Nimo AI Code or in your preferred editor.\n';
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
