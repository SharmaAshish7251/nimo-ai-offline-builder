import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/services/app_logger.dart';

void main() {
  setUp(() {
    AppLogger.instance.clear();
  });

  test('AppLogger enforces 500-entry ring buffer cap', () {
    for (var i = 0; i < AppLogger.maxEntries + 35; i++) {
      AppLogger.instance.info(LogCategory.system, 'Test', 'msg $i');
    }
    final entries = AppLogger.instance.entries;
    expect(entries.length, AppLogger.maxEntries);
    expect(entries.first.message, 'msg 35');
    expect(entries.last.message, 'msg ${AppLogger.maxEntries + 34}');
  });

  test('AppLogger deduplicates native log events by nativeId', () {
    final payload = <String, dynamic>{
      'nativeId': 42,
      'timestampMs': 1700000000000,
      'level': 'error',
      'category': 'inference',
      'source': 'LlamaBridge',
      'message': 'Test native log',
      'detail': 'ctx=2048',
    };

    AppLogger.instance.ingestNativePayload(payload);
    AppLogger.instance.ingestNativePayload(payload);

    expect(AppLogger.instance.entries.length, 1);
    expect(AppLogger.instance.entries.first.level, LogLevel.error);
    expect(AppLogger.instance.entries.first.category, LogCategory.inference);
    expect(
      AppLogger.instance.exportPlainText(),
      contains('[ERR] [Inference/LlamaBridge] Test native log'),
    );
  });
}
