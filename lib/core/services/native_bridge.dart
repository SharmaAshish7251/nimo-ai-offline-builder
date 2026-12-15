import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../data/models/entities.dart';
import 'app_logger.dart';

class InferenceTokenEvent {
  const InferenceTokenEvent({
    required this.sessionId,
    required this.seq,
    required this.token,
    required this.isDone,
    this.isStopped = false,
    this.error,
  });

  final String sessionId;
  final int seq;
  final String token;
  final bool isDone;
  final bool isStopped;
  final String? error;
}

class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _method = MethodChannel('com.nimo.ai/native');
  static const _tokenEvents = EventChannel('com.nimo.ai/inference_tokens');
  static const _actionEvents = EventChannel('com.nimo.ai/notification_actions');
  static const _nativeLogEvents = EventChannel('com.nimo.ai/native_logs');

  Stream<InferenceTokenEvent>? _cachedTokenStream;
  Stream<Map<String, dynamic>>? _cachedActionStream;
  StreamSubscription<dynamic>? _nativeLogSub;

  void initNativeLogListener() {
    if (_nativeLogSub != null) return;
    try {
      _nativeLogSub = _nativeLogEvents.receiveBroadcastStream().listen(
        (raw) {
          if (raw is Map) {
            AppLogger.instance.ingestNativePayload(
              Map<String, dynamic>.from(raw),
            );
          }
        },
        onError: (Object err) {
          AppLogger.instance.warn(
            LogCategory.native,
            'NativeLogStream',
            'Native log stream unavailable: $err',
          );
        },
      );
    } catch (e) {
      AppLogger.instance.debug(
        LogCategory.native,
        'NativeLogStream',
        'Skipped native log channel attach: $e',
      );
    }
  }

  Future<void> syncNativeLogs() async {
    try {
      final list = await _method.invokeListMethod<dynamic>('getNativeLogs');
      if (list == null) return;
      for (final item in list) {
        if (item is Map) {
          AppLogger.instance.ingestNativePayload(
            Map<String, dynamic>.from(item),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> clearNativeLogs() async {
    try {
      await _method.invokeMethod<void>('clearNativeLogs');
    } catch (_) {}
  }

  Future<({String name, List<int> bytes})?> pickSkillFile() async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>('pickSkillFile');
      if (res == null) return null;
      final name = (res['name'] as String?) ?? 'SKILL.md';
      final rawBytes = res['bytes'];
      if (rawBytes is Uint8List) {
        return (name: name, bytes: rawBytes);
      }
      if (rawBytes is List) {
        return (name: name, bytes: rawBytes.cast<int>());
      }
      return null;
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? 'Could not open skill file.');
    } catch (_) {
      return null;
    }
  }

  Future<bool> openAppBackgroundSettings() async {
    try {
      return await _method.invokeMethod<bool>('openAppBackgroundSettings') ??
          false;
    } on PlatformException catch (e) {
      AppLogger.instance.warn(
        LogCategory.native,
        'NativeBridge',
        'Could not open app background settings: ${e.message ?? e.code}',
      );
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> checkBatteryOptimization() async {
    try {
      return await _method.invokeMethod<bool>('checkBatteryOptimization') ??
          true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    try {
      return await _method.invokeMethod<bool>(
            'requestIgnoreBatteryOptimizations',
          ) ??
          false;
    } catch (e) {
      AppLogger.instance.warn(
        LogCategory.native,
        'NativeBridge',
        'Could not request battery optimization exemption: $e',
      );
      return false;
    }
  }

  Future<bool> checkMediaStoragePermission() async {
    try {
      return await _method.invokeMethod<bool>('checkMediaStoragePermission') ??
          true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> requestMediaStoragePermission() async {
    try {
      return await _method.invokeMethod<bool>(
            'requestMediaStoragePermission',
          ) ??
          false;
    } catch (e) {
      AppLogger.instance.warn(
        LogCategory.native,
        'NativeBridge',
        'Could not request media storage permission: $e',
      );
      return false;
    }
  }

  Future<({bool ok, String path, int writtenCount})>
  syncProjectFilesToDocuments({
    required String projectFolder,
    required Map<String, String> files,
  }) async {
    if (files.isEmpty) {
      return (ok: true, path: 'Documents/NimoAI/$projectFolder', writtenCount: 0);
    }
    try {
      final res = await _method.invokeMapMethod<String, dynamic>(
        'syncProjectFilesToDocuments',
        {'projectFolder': projectFolder, 'files': files},
      );
      return (
        ok: res?['ok'] == true,
        path: (res?['path'] as String?) ?? 'Documents/NimoAI/$projectFolder',
        writtenCount: (res?['writtenCount'] as num?)?.toInt() ?? 0,
      );
    } catch (e) {
      AppLogger.instance.warn(
        LogCategory.system,
        'DocumentsSync',
        'Skipped Documents/NimoAI sync: $e',
      );
      return (
        ok: false,
        path: 'Documents/NimoAI/$projectFolder',
        writtenCount: 0,
      );
    }
  }

  Future<({bool ok, String location, String? error})> saveFileToDownloads({
    required String sourcePath,
    required String fileName,
    String mimeType = 'application/zip',
  }) async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>(
        'saveFileToDownloads',
        {
          'sourcePath': sourcePath,
          'fileName': fileName,
          'mimeType': mimeType,
        },
      );
      return (
        ok: res?['ok'] == true,
        location: (res?['location'] as String?) ?? 'Downloads/$fileName',
        error: res?['error'] as String?,
      );
    } catch (e) {
      return (
        ok: false,
        location: 'Downloads/$fileName',
        error: e.toString(),
      );
    }
  }

  Future<DeviceProfile> runSilentBenchmark() async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>(
        'runDeviceBenchmark',
      );
      if (res == null) return DeviceProfile.fallback4Gb();
      final totalMb = (res['totalRamMb'] as num?)?.toInt() ?? 4096;
      final tier = totalMb >= 10240
          ? DeviceRamTier.highEnd12Gb
          : totalMb >= 5600
          ? DeviceRamTier.recommended6to8Gb
          : DeviceRamTier.low4Gb;

      return DeviceProfile(
        totalRamMb: totalMb,
        availableRamMb: (res['availableRamMb'] as num?)?.toInt() ?? 1800,
        freeStorageMb: (res['freeStorageMb'] as num?)?.toInt() ?? 6000,
        performanceCores: (res['performanceCores'] as num?)?.toInt() ?? 4,
        recommendedThreads: (res['recommendedThreads'] as num?)?.toInt() ?? 4,
        recommendedCtx: tier == DeviceRamTier.low4Gb ? 2048 : 4096,
        tier: tier,
        benchmarkDone: true,
      );
    } catch (e) {
      AppLogger.instance.warn(
        LogCategory.native,
        'DeviceBenchmark',
        'Benchmark fallback to 4GB profile ($e)',
      );
      return DeviceProfile.fallback4Gb();
    }
  }

  Future<({bool loaded, bool nativeReady, bool safeMode, String message})>
  loadModel({
    required String modelPath,
    required int nCtx,
    required int nThreads,
    required bool isLowRam4Gb,
  }) async {
    try {
      final res = await _method.invokeMapMethod<String, dynamic>('loadModel', {
        'modelPath': modelPath,
        'nCtx': nCtx,
        'nThreads': nThreads,
        'nBatch': isLowRam4Gb ? 128 : 256,
        'useMmap': true,
        'useMlock': false,
        'kvQuant': isLowRam4Gb ? 'q8_0' : 'f16',
      });
      final loaded = res?['loaded'] == true;
      final message = (res?['message'] as String?) ?? '';
      AppLogger.instance.log(
        level: loaded ? LogLevel.info : LogLevel.error,
        category: LogCategory.inference,
        source: 'NativeBridge',
        message:
            'loadModel(${File(modelPath).uri.pathSegments.lastOrNull ?? modelPath}) -> loaded=$loaded',
        detail: message,
      );
      return (
        loaded: loaded,
        nativeReady: res?['nativeReady'] == true,
        safeMode: res?['safeMode'] == true,
        message: message,
      );
    } on PlatformException catch (e) {
      return (
        loaded: false,
        nativeReady: false,
        safeMode: false,
        message: e.message ?? 'Native model load failed',
      );
    } catch (_) {
      return (
        loaded: false,
        nativeReady: false,
        safeMode: false,
        message: 'Native bridge unavailable on this platform.',
      );
    }
  }

  Future<void> unloadModel({String? kvSavePath}) async {
    try {
      await _method.invokeMethod<void>('unloadModel', {
        'kvSavePath': kvSavePath,
      });
    } catch (_) {}
  }

  Future<bool> startGeneration({
    required String sessionId,
    required String prompt,
    required int maxTokens,
    String? taskTitle,
    String taskMode = 'builder',
  }) async {
    try {
      final started = await _method.invokeMethod<bool>('startGeneration', {
        'sessionId': sessionId,
        'prompt': prompt,
        'maxTokens': maxTokens,
        'taskTitle': taskTitle ?? '',
        'taskMode': taskMode,
      });
      return started ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopGeneration({String? sessionId}) async {
    try {
      await _method.invokeMethod<void>('stopGeneration', {
        if (sessionId != null) 'sessionId': sessionId,
      });
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> getServiceStatus() async {
    try {
      return await _method.invokeMapMethod<String, dynamic>('getServiceStatus');
    } catch (_) {
      return null;
    }
  }

  /// Replays unseen `{seq, token}` entries from `/files/sessions/<sessionId>.jsonl`
  /// on Activity/Flutter re-attach without duplicating already committed Drift tokens.
  Future<List<InferenceTokenEvent>> replaySessionJournal({
    required String journalPath,
    required String sessionId,
    required int afterSeq,
  }) async {
    final file = File(journalPath);
    if (!file.existsSync()) return const [];
    final lines = await file.readAsLines();
    final events = <InferenceTokenEvent>[];
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final json = jsonDecode(line) as Map<String, dynamic>;
        final seq = (json['seq'] as num).toInt();
        if (seq <= afterSeq) continue;
        events.add(
          InferenceTokenEvent(
            sessionId: sessionId,
            seq: seq,
            token: (json['token'] as String?) ?? '',
            isDone: json['done'] == true,
            isStopped: json['stopped'] == true,
            error: json['error'] as String?,
          ),
        );
      } catch (_) {}
    }
    return events;
  }

  Future<({bool success, String outputPath, String log})>
  buildWebWrapperPackage({
    required String projectId,
    required String projectName,
    required String packageId,
    required String wwwDirPath,
    required String format, // 'apk' | 'aab'
    required String outputPath,
    required String iconGlyph,
    required String accentHex,
    String? keystorePath,
    String? keystorePassword,
  }) async {
    try {
      final res = await _method
          .invokeMapMethod<String, dynamic>('buildWebWrapperPackage', {
            'projectId': projectId,
            'projectName': projectName,
            'packageId': packageId,
            'wwwDirPath': wwwDirPath,
            'format': format,
            'outputPath': outputPath,
            'iconGlyph': iconGlyph,
            'accentHex': accentHex,
            'keystorePath': keystorePath,
            'keystorePassword': keystorePassword,
          });
      return (
        success: res?['success'] == true,
        outputPath: (res?['outputPath'] as String?) ?? outputPath,
        log: (res?['log'] as String?) ?? '',
      );
    } on PlatformException catch (e) {
      return (
        success: false,
        outputPath: outputPath,
        log: e.message ?? 'Local packaging failed',
      );
    } catch (e) {
      return (
        success: false,
        outputPath: outputPath,
        log: 'Native packager unavailable: $e',
      );
    }
  }

  Stream<InferenceTokenEvent> get tokenStream {
    _cachedTokenStream ??= _tokenEvents
        .receiveBroadcastStream()
        .map((raw) {
          final map = Map<String, dynamic>.from(raw as Map);
          return InferenceTokenEvent(
            sessionId: (map['sessionId'] as String?) ?? '',
            seq: (map['seq'] as num?)?.toInt() ?? 0,
            token: (map['token'] as String?) ?? '',
            isDone: map['done'] == true,
            isStopped: map['stopped'] == true,
            error: map['error'] as String?,
          );
        })
        .handleError((_) {});
    return _cachedTokenStream!;
  }

  Stream<Map<String, dynamic>> get notificationActionStream {
    _cachedActionStream ??= _actionEvents
        .receiveBroadcastStream()
        .map((raw) => Map<String, dynamic>.from(raw as Map))
        .handleError((_) {});
    return _cachedActionStream!;
  }
}
