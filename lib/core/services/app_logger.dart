import 'dart:async';

import 'package:flutter/foundation.dart';

enum LogLevel {
  debug,
  info,
  warn,
  error;

  String get tag => switch (this) {
    LogLevel.debug => 'DBG',
    LogLevel.info => 'INFO',
    LogLevel.warn => 'WARN',
    LogLevel.error => 'ERR',
  };
}

enum LogCategory {
  system,
  model,
  inference,
  native,
  chat,
  build,
  preview,
  publish,
  network,
  ui;

  String get label => switch (this) {
    LogCategory.system => 'System',
    LogCategory.model => 'Model',
    LogCategory.inference => 'Inference',
    LogCategory.native => 'Native',
    LogCategory.chat => 'Chat',
    LogCategory.build => 'Build',
    LogCategory.preview => 'Preview',
    LogCategory.publish => 'Publish',
    LogCategory.network => 'Network',
    LogCategory.ui => 'UI',
  };
}

class LogEntry {
  const LogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.category,
    required this.source,
    required this.message,
    this.detail,
  });

  final int id;
  final DateTime timestamp;
  final LogLevel level;
  final LogCategory category;
  final String source;
  final String message;
  final String? detail;

  String get formattedTimestamp {
    final hh = timestamp.hour.toString().padLeft(2, '0');
    final mm = timestamp.minute.toString().padLeft(2, '0');
    final ss = timestamp.second.toString().padLeft(2, '0');
    final ms = timestamp.millisecond.toString().padLeft(3, '0');
    return '$hh:$mm:$ss.$ms';
  }

  String toLine() {
    final base =
        '[$formattedTimestamp] [${level.tag}] [${category.label}/$source] $message';
    if (detail == null || detail!.trim().isEmpty) return base;
    return '$base\n  -> ${detail!.trim().replaceAll('\n', '\n     ')}';
  }
}

/// Lightweight ring-buffer logger (500 entries max for 4 GB RAM safety)
/// tracing Dart/Flutter, model downloads, native llama.cpp, preview, & build logs.
class AppLogger {
  AppLogger._();
  static final AppLogger instance = AppLogger._();

  static const int maxEntries = 500;

  final List<LogEntry> _entries = <LogEntry>[];
  final Set<int> _seenNativeIds = <int>{};
  final StreamController<List<LogEntry>> _controller =
      StreamController<List<LogEntry>>.broadcast();

  int _nextId = 1;
  bool _hooksInstalled = false;
  bool _reentrancyGuard = false;

  List<LogEntry> get entries => List<LogEntry>.unmodifiable(_entries);
  Stream<List<LogEntry>> get stream => _controller.stream;

  int get errorCount =>
      _entries.where((e) => e.level == LogLevel.error).length;

  void installGlobalHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      error(
        LogCategory.ui,
        'FlutterError',
        details.exceptionAsString(),
        detail: details.stack?.toString(),
      );
      if (previousFlutterError != null) {
        previousFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object err, StackTrace stack) {
      error(
        LogCategory.system,
        'UncaughtAsync',
        err.toString(),
        detail: stack.toString(),
      );
      if (previousPlatformError != null) {
        return previousPlatformError(err, stack);
      }
      return false;
    };

    final previousDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.trim().isNotEmpty && !_reentrancyGuard) {
        _reentrancyGuard = true;
        try {
          debug(LogCategory.system, 'debugPrint', message);
        } finally {
          _reentrancyGuard = false;
        }
      }
      previousDebugPrint(message, wrapWidth: wrapWidth);
    };

    info(
      LogCategory.system,
      'AppLogger',
      'Global Flutter, async, and debugPrint log hooks initialized.',
    );
  }

  void log({
    required LogLevel level,
    required LogCategory category,
    required String source,
    required String message,
    String? detail,
    DateTime? timestamp,
  }) {
    final entry = LogEntry(
      id: _nextId++,
      timestamp: timestamp ?? DateTime.now(),
      level: level,
      category: category,
      source: source,
      message: message,
      detail: detail,
    );
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    if (!_controller.isClosed) {
      _controller.add(entries);
    }
  }

  void debug(
    LogCategory category,
    String source,
    String message, {
    String? detail,
  }) =>
      log(
        level: LogLevel.debug,
        category: category,
        source: source,
        message: message,
        detail: detail,
      );

  void info(
    LogCategory category,
    String source,
    String message, {
    String? detail,
  }) =>
      log(
        level: LogLevel.info,
        category: category,
        source: source,
        message: message,
        detail: detail,
      );

  void warn(
    LogCategory category,
    String source,
    String message, {
    String? detail,
  }) =>
      log(
        level: LogLevel.warn,
        category: category,
        source: source,
        message: message,
        detail: detail,
      );

  void error(
    LogCategory category,
    String source,
    String message, {
    String? detail,
  }) =>
      log(
        level: LogLevel.error,
        category: category,
        source: source,
        message: message,
        detail: detail,
      );

  void ingestNativePayload(Map<String, dynamic> map) {
    final nativeId = (map['nativeId'] as num?)?.toInt();
    if (nativeId != null && !_seenNativeIds.add(nativeId)) {
      return;
    }
    if (_seenNativeIds.length > maxEntries * 2) {
      _seenNativeIds.remove(_seenNativeIds.first);
    }

    final levelStr = (map['level'] as String? ?? 'info').toLowerCase();
    final catStr = (map['category'] as String? ?? 'native').toLowerCase();
    final tsMs = (map['timestampMs'] as num?)?.toInt();

    final level = switch (levelStr) {
      'debug' => LogLevel.debug,
      'warn' => LogLevel.warn,
      'error' => LogLevel.error,
      _ => LogLevel.info,
    };

    final category = LogCategory.values.where((c) => c.name == catStr).firstOrNull ??
        LogCategory.native;

    log(
      level: level,
      category: category,
      source: (map['source'] as String?) ?? 'Android',
      message: (map['message'] as String?) ?? '',
      detail: map['detail'] as String?,
      timestamp: tsMs != null
          ? DateTime.fromMillisecondsSinceEpoch(tsMs)
          : DateTime.now(),
    );
  }

  void clear() {
    _entries.clear();
    _seenNativeIds.clear();
    if (!_controller.isClosed) {
      _controller.add(const []);
    }
  }

  String exportPlainText({List<LogEntry>? subset}) {
    final target = subset ?? _entries;
    if (target.isEmpty) return '(No logs recorded)';
    final buf = StringBuffer()
      ..writeln('=== Nimo AI Diagnostic Logs (${target.length} entries) ===');
    for (final entry in target) {
      buf.writeln(entry.toLine());
    }
    return buf.toString();
  }
}
