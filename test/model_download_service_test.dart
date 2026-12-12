import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/services/model_download_service.dart';
import 'package:nimo_ai/data/catalog/model_catalog.dart';

void main() {
  group('ModelDownloadService', () {
    test('buildDownloadTask enables retries, pause/resume, and displayName', () {
      final model = ModelCatalog.defaultModels[1]; // qwen2_5_coder_1_5b_q4
      final task = ModelDownloadService.buildDownloadTask(
        model: model,
        modelsDir: '/data/user/0/com.example.nimo_ai/files/models',
        hfToken: ' hf_secret_token ',
      );

      expect(task.taskId, model.id);
      expect(task.displayName, model.displayName);
      expect(task.url, model.downloadUrl);
      expect(task.filename, model.filename);
      expect(task.group, ModelDownloadService.modelGroup);
      expect(task.baseDirectory, BaseDirectory.root);
      expect(task.allowPause, isTrue);
      expect(task.retries, ModelDownloadService.defaultRetries);
      expect(task.retries, greaterThanOrEqualTo(5));
      expect(task.updates, Updates.statusAndProgress);
      expect(task.headers['Authorization'], 'Bearer hf_secret_token');
    });

    test('buildDownloadTask omits Authorization when hfToken is empty', () {
      final model = ModelCatalog.defaultModels.first;
      final task = ModelDownloadService.buildDownloadTask(
        model: model,
        modelsDir: '/tmp/models',
        hfToken: '   ',
      );

      expect(task.headers.containsKey('Authorization'), isFalse);
    });

    test('formatFailureMessage clarifies SocketException connection aborts', () {
      const raw = 'java.net.SocketException: Software caused connection abort';
      final formatted = ModelDownloadService.formatFailureMessage(raw);

      expect(formatted, isNotNull);
      expect(formatted, contains('Connection dropped during download'));
      expect(formatted, contains(raw));

      expect(
        ModelDownloadService.formatFailureMessage('HTTP 401 Unauthorized'),
        'HTTP 401 Unauthorized',
      );
      expect(ModelDownloadService.formatFailureMessage('  '), isNull);
      expect(ModelDownloadService.formatFailureMessage(null), isNull);
    });
  });
}
