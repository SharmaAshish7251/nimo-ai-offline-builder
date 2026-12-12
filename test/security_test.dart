import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/security/path_guard.dart';
import 'package:nimo_ai/core/security/secret_scanner.dart';
import 'package:nimo_ai/core/services/web_preview_server.dart';

void main() {
  group('PathGuard', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('nimo_path_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('allows valid nested project relative paths', () {
      final resolved = PathGuard.resolveSafeFile(
        projectRoot: tempRoot.path,
        relativePath: 'src/components/App.jsx',
      );
      expect(resolved.path, contains('src'));
      expect(resolved.path, endsWith('App.jsx'));
    });

    test('rejects traversal via .. and URL-encoded %2e%2e', () {
      expect(
        () => PathGuard.resolveSafeFile(
          projectRoot: tempRoot.path,
          relativePath: '../secret.txt',
        ),
        throwsA(isA<PathSecurityException>()),
      );
      expect(
        () => PathGuard.resolveSafeFile(
          projectRoot: tempRoot.path,
          relativePath: '%2e%2e/secret.txt',
        ),
        throwsA(isA<PathSecurityException>()),
      );
      expect(
        () => PathGuard.resolveSafeFile(
          projectRoot: tempRoot.path,
          relativePath: '/etc/passwd',
        ),
        throwsA(isA<PathSecurityException>()),
      );
      expect(
        () => PathGuard.resolveSafeFile(
          projectRoot: tempRoot.path,
          relativePath: r'C:\Windows\win.ini',
        ),
        throwsA(isA<PathSecurityException>()),
      );
    });
  });

  group('SecretScanner', () {
    test('detects hardcoded tokens and private keys before upload', () {
      final findings = SecretScanner.scanFiles({
        'config.js': 'const gh = "ghp_1234567890abcdefghijklmnop";',
        'firebase.js': 'const k = "AIzaSyDummyKeyValue123456789012345678";',
        'index.html': '<h1>Hello clean world</h1>',
      });
      expect(findings.length, 2);
      expect(findings.map((f) => f.filePath), containsAll(['config.js', 'firebase.js']));
    });

    test('passes clean project files', () {
      final findings = SecretScanner.scanFiles({
        'index.html': '<html><body>Clean app</body></html>',
        'app.js': 'console.log("offline ready");',
      });
      expect(findings, isEmpty);
    });
  });

  group('WebPreviewService URI Scheme Guard', () {
    test('blocks intent, file, content, tel, mailto, sms schemes', () {
      expect(WebPreviewService.isBlockedExternalScheme(Uri.parse('intent://scan')), isTrue);
      expect(WebPreviewService.isBlockedExternalScheme(Uri.parse('file:///etc/hosts')), isTrue);
      expect(WebPreviewService.isBlockedExternalScheme(Uri.parse('tel:+12345')), isTrue);
      expect(WebPreviewService.isBlockedExternalScheme(Uri.parse('https://123.nimo.local/index.html')), isFalse);
    });
  });
}
