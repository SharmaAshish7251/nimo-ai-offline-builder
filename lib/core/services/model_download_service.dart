import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:background_downloader/background_downloader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../data/db/app_database.dart';
import '../../data/models/entities.dart';
import '../../data/repositories/project_workspace.dart';
import 'app_logger.dart';

class ModelDownloadUpdate {
  const ModelDownloadUpdate({
    required this.modelId,
    required this.progress,
    required this.isDownloading,
    required this.isPaused,
    this.localPath,
    this.error,
  });

  final String modelId;
  final double progress;
  final bool isDownloading;
  final bool isPaused;
  final String? localPath;
  final String? error;
}

class ModelDownloadService {
  ModelDownloadService._();
  static final ModelDownloadService instance = ModelDownloadService._();

  static const String modelGroup = 'nimo_models';
  static const int defaultRetries = 5;

  final _controller = StreamController<ModelDownloadUpdate>.broadcast();
  final Map<String, double> _lastProgress = {};
  Future<void>? _initFuture;

  Stream<ModelDownloadUpdate> get updates => _controller.stream;

  Future<void> initialize() {
    return _initFuture ??= _doInitialize().catchError((Object e, StackTrace st) {
      _initFuture = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<void> _doInitialize() async {
    FileDownloader().registerCallbacks(
      group: modelGroup,
      taskStatusCallback: _onStatus,
      taskProgressCallback: _onProgress,
    );
    FileDownloader().configureNotificationForGroup(
      modelGroup,
      running: const TaskNotification(
        'Downloading {displayName}',
        '{progress} • {networkSpeed} • {timeRemaining}',
      ),
      complete: const TaskNotification(
        'Model ready',
        '{displayName} downloaded and verified',
      ),
      error: const TaskNotification(
        'Model download failed',
        'Tap to open Nimo AI and retry {displayName}',
      ),
      paused: const TaskNotification(
        'Download paused',
        '{displayName} ({progress})',
      ),
      progressBar: true,
    );
    await FileDownloader().configure(
      globalConfig: [
        (Config.requestTimeout, const Duration(seconds: 60)),
      ],
      androidConfig: [
        (Config.runInForeground, Config.always),
        (Config.useCacheDir, Config.never),
      ],
    );
    await FileDownloader().trackTasksInGroup(modelGroup);
    await FileDownloader().resumeFromBackground();
  }

  @visibleForTesting
  static DownloadTask buildDownloadTask({
    required LocalModelInfo model,
    required String modelsDir,
    String? hfToken,
  }) {
    final headers = <String, String>{};
    if (hfToken != null && hfToken.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${hfToken.trim()}';
    }

    return DownloadTask(
      taskId: model.id,
      displayName: model.displayName,
      url: model.downloadUrl,
      filename: model.filename,
      directory: modelsDir,
      baseDirectory: BaseDirectory.root,
      group: modelGroup,
      headers: headers,
      allowPause: true,
      retries: defaultRetries,
      updates: Updates.statusAndProgress,
      metaData: model.sha256,
    );
  }

  @visibleForTesting
  static String? formatFailureMessage(String? rawDescription) {
    if (rawDescription == null || rawDescription.trim().isEmpty) {
      return null;
    }
    final lower = rawDescription.toLowerCase();
    if (lower.contains('software caused connection abort') ||
        lower.contains('socketexception') ||
        lower.contains('connection reset') ||
        lower.contains('broken pipe')) {
      return 'Connection dropped during download ($rawDescription). Check your network and tap Pull & Use to resume or retry.';
    }
    return rawDescription;
  }

  Future<bool> enqueueModelDownload({
    required LocalModelInfo model,
    String? hfToken,
  }) async {
    await initialize();
    final modelsDir = await ProjectWorkspace.instance.modelsDirPath();
    final task = buildDownloadTask(
      model: model,
      modelsDir: modelsDir,
      hfToken: hfToken,
    );

    _lastProgress[model.id] = 0.01;
    _controller.add(
      ModelDownloadUpdate(
        modelId: model.id,
        progress: 0.01,
        isDownloading: true,
        isPaused: false,
      ),
    );
    AppLogger.instance.info(
      LogCategory.model,
      'ModelDownload',
      'Enqueued ${model.displayName} (${model.filename})',
      detail: model.downloadUrl,
    );
    return FileDownloader().enqueue(task);
  }

  Future<void> pauseDownload(String modelId) async {
    await initialize();
    final task = await FileDownloader().taskForId(modelId);
    if (task is DownloadTask) {
      await FileDownloader().pause(task);
    }
  }

  Future<bool> resumeDownload(String modelId) async {
    await initialize();
    final task = await FileDownloader().taskForId(modelId);
    if (task is DownloadTask) {
      final resumed = await FileDownloader().resume(task);
      if (resumed) {
        _controller.add(
          ModelDownloadUpdate(
            modelId: modelId,
            progress: _lastProgress[modelId] ?? 0.01,
            isDownloading: true,
            isPaused: false,
          ),
        );
        return true;
      }
    }
    return false;
  }

  Future<void> cancelDownload(String modelId) async {
    await initialize();
    _lastProgress.remove(modelId);
    await FileDownloader().cancelTaskWithId(modelId);
    _controller.add(
      ModelDownloadUpdate(
        modelId: modelId,
        progress: 0,
        isDownloading: false,
        isPaused: false,
      ),
    );
  }

  Future<String> computeFileSha256(File file) async {
    final path = file.path;
    return Isolate.run(() async {
      final digest = await sha256.bind(File(path).openRead()).first;
      return digest.toString();
    });
  }

  Future<bool> importCustomGguf({
    required String sourceFilePath,
    required String modelId,
  }) async {
    final src = File(sourceFilePath);
    if (!src.existsSync() || !sourceFilePath.toLowerCase().endsWith('.gguf')) {
      return false;
    }
    // Validate GGUF magic header ('GGUF')
    final raf = await src.open();
    try {
      final header = await raf.read(4);
      if (header.length < 4 ||
          String.fromCharCodes(header) != 'GGUF') {
        return false;
      }
    } finally {
      await raf.close();
    }

    final modelsDir = await ProjectWorkspace.instance.modelsDirPath();
    final dest = File(p.join(modelsDir, p.basename(sourceFilePath)));
    if (src.path != dest.path) {
      await src.copy(dest.path);
    }

    await AppDatabase.instance.saveModelState(
      id: modelId,
      localPath: dest.path,
      isVerified: false, // User-imported GGUFs are badged unverified
      isActive: true,
    );
    return true;
  }

  Future<void> _onStatus(TaskStatusUpdate update) async {
    final modelId = update.task.taskId;
    final destPath = await update.task.filePath();

    switch (update.status) {
      case TaskStatus.complete:
        _lastProgress.remove(modelId);
        final file = File(destPath);
        final expectedSha = update.task.metaData;
        var verified = true;
        if (expectedSha.length == 64 && file.existsSync()) {
          final actual = await computeFileSha256(file);
          verified = actual.toLowerCase() == expectedSha.toLowerCase();
        }
        if (!verified) {
          if (file.existsSync()) await file.delete();
          AppLogger.instance.error(
            LogCategory.model,
            'ModelDownload',
            'SHA-256 mismatch for $modelId; file removed.',
            detail: 'expected=$expectedSha',
          );
          _controller.add(
            ModelDownloadUpdate(
              modelId: modelId,
              progress: 0,
              isDownloading: false,
              isPaused: false,
              error: 'SHA-256 verification failed. File removed safely.',
            ),
          );
          return;
        }
        AppLogger.instance.info(
          LogCategory.model,
          'ModelDownload',
          'Completed & verified $modelId',
          detail: destPath,
        );
        await AppDatabase.instance.saveModelState(
          id: modelId,
          localPath: destPath,
          isVerified: true,
          isActive: true,
        );
        _controller.add(
          ModelDownloadUpdate(
            modelId: modelId,
            progress: 1.0,
            isDownloading: false,
            isPaused: false,
            localPath: destPath,
          ),
        );
      case TaskStatus.paused:
        _controller.add(
          ModelDownloadUpdate(
            modelId: modelId,
            progress: _lastProgress[modelId] ?? 0.0,
            isDownloading: false,
            isPaused: true,
          ),
        );
      case TaskStatus.waitingToRetry:
        AppLogger.instance.warn(
          LogCategory.model,
          'ModelDownload',
          'Connection interrupted for $modelId; retrying automatically…',
          detail: update.exception?.description,
        );
        _controller.add(
          ModelDownloadUpdate(
            modelId: modelId,
            progress: _lastProgress[modelId] ?? 0.01,
            isDownloading: true,
            isPaused: false,
          ),
        );
      case TaskStatus.failed:
      case TaskStatus.notFound:
      case TaskStatus.canceled:
        _lastProgress.remove(modelId);
        AppLogger.instance.log(
          level: update.status == TaskStatus.canceled
              ? LogLevel.warn
              : LogLevel.error,
          category: LogCategory.model,
          source: 'ModelDownload',
          message: 'Download ${update.status.name} for $modelId',
          detail: update.exception?.description,
        );
        _controller.add(
          ModelDownloadUpdate(
            modelId: modelId,
            progress: 0,
            isDownloading: false,
            isPaused: false,
            error: update.status == TaskStatus.canceled
                ? null
                : formatFailureMessage(update.exception?.description),
          ),
        );
      case TaskStatus.enqueued:
      case TaskStatus.running:
        break;
    }
  }

  void _onProgress(TaskProgressUpdate update) {
    if (!update.progress.isFinite || update.progress < 0) return;
    final clamped = update.progress.clamp(0.0, 1.0);
    _lastProgress[update.task.taskId] = clamped;
    _controller.add(
      ModelDownloadUpdate(
        modelId: update.task.taskId,
        progress: clamped,
        isDownloading: true,
        isPaused: false,
      ),
    );
  }
}
