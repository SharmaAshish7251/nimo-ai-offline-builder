import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/ai/loop_detector.dart';
import 'package:nimo_ai/core/ai/prompt_builder.dart';
import 'package:nimo_ai/core/ai/sentinel_stream_parser.dart';
import 'package:nimo_ai/core/ai/symbol_indexer.dart';
import 'package:nimo_ai/core/validation/autofix_guard.dart';
import 'package:nimo_ai/core/validation/preflight_validator.dart';
import 'package:nimo_ai/data/models/entities.dart';

void main() {
  group('SentinelStreamParser', () {
    test(
      'separates prose and code while immune to nested triple backticks',
      () {
        const sample = '''
Creating your markdown docs page now.
<nimo_file path="index.html">
<pre>```js
console.log("inside backticks");
```</pre>
</nimo_file>
All done!
''';
        final snapshot = SentinelStreamParser.parseFull(sample);
        expect(
          snapshot.chatProse,
          contains('Creating your markdown docs page now.'),
        );
        expect(snapshot.chatProse, contains('All done!'));
        expect(snapshot.files['index.html']?.isComplete, isTrue);
        expect(snapshot.files['index.html']?.content, contains('```js'));
      },
    );

    test(
      'applies unique search/replace edits and rejects ambiguous matches',
      () {
        const original = 'const title = "Old";\nconst count = 1;\n';
        const validEdit = '''
<<<<<<< SEARCH
const title = "Old";
=======
const title = "New";
>>>>>>> REPLACE
''';
        final patched = SentinelStreamParser.applyUniqueSearchReplace(
          original: original,
          editBlock: validEdit,
        );
        expect(patched, 'const title = "New";\nconst count = 1;\n');

        const dupOriginal = 'const x = 1;\nconst x = 1;\n';
        const dupEdit = '''
<<<<<<< SEARCH
const x = 1;
=======
const x = 2;
>>>>>>> REPLACE
''';
        expect(
          SentinelStreamParser.applyUniqueSearchReplace(
            original: dupOriginal,
            editBlock: dupEdit,
          ),
          isNull,
        );
      },
    );

    test(
      'recovers a single fenced web file when sentinel tags are omitted',
      () {
        final recovered = SentinelStreamParser.recoverSingleWebCodeFence(
          'Here is the app:\n```html\n<html><body>Todos</body></html>\n```',
        );

        expect(recovered?.path, 'index.html');
        expect(recovered?.content, '<html><body>Todos</body></html>');
        expect(
          SentinelStreamParser.recoverSingleWebCodeFence(
            '```html\n<a></a>```\n```css\nbody {}```',
          ),
          isNull,
        );
      },
    );
  });

  group('NGramLoopDetector & AutoFixGuard', () {
    test('detects repeated token loops', () {
      final detector = NGramLoopDetector(windowSize: 20, maxRepeats: 3);
      const chunk = 'repeating_pattern_123 ';
      expect(detector.feed(chunk), isFalse);
      expect(detector.feed(chunk), isFalse);
      expect(detector.feed(chunk), isTrue);
    });

    test('caps auto-fix retries at 2 per normalized error', () {
      final guard = AutoFixGuard(maxRetries: 2);
      const err = 'ReferenceError: foo is not defined';
      expect(guard.canAttemptFix(err), isTrue);
      guard.recordAttempt(err);
      expect(
        guard.canAttemptFix('ReferenceError:   foo is not defined '),
        isTrue,
      );
      guard.recordAttempt(err);
      expect(guard.canAttemptFix(err), isFalse);
    });
  });

  group('PreflightValidator & SymbolIndexer', () {
    test('catches missing index.html and unclosed script tags', () {
      final issues = PreflightValidator.validate(
        projectType: ProjectType.web,
        files: {'home.html': '<script>console.log(1)'},
      );
      expect(issues.any((i) => i.filePath == 'index.html'), isTrue);
      expect(
        issues.any((i) => i.message.contains('Unclosed <script>')),
        isTrue,
      );
    });

    test('blocks uncached Maven dependencies before Gradle runs', () {
      final issues = PreflightValidator.validate(
        projectType: ProjectType.androidNative,
        files: {
          'app/build.gradle.kts':
              'implementation("com.squareup.retrofit2:retrofit:2.11.0")',
        },
      );
      expect(issues.length, 1);
      expect(issues.first.message, contains('offline Maven cache allowlist'));
    });

    test('builds compact symbol outline', () {
      final outline = SymbolIndexer.buildCompactOutline({
        'index.html': '<div id="appRoot"></div>',
        'app.js': 'function renderChart() {}',
      });
      expect(outline, contains('#appRoot'));
      expect(outline, contains('renderChart'));
    });
  });

  group('PromptBuilder Chat vs Builder', () {
    test(
      'buildChatPrompt avoids sentinel XML file generation instructions',
      () {
        final prompt = PromptBuilder.buildChatPrompt(
          recentMessages: const [],
          userMessage: 'hi',
          activeModelName: 'Qwen 2.5 Coder 0.5B',
        );
        expect(prompt, contains('User: hi'));
        expect(prompt, isNot(contains('<nimo_file')));
        expect(prompt, isNot(contains('viewport')));
      },
    );

    test('buildBuilderPrompt includes sentinel XML and app builder rules', () {
      final project = Project(
        id: 'p1',
        name: 'Test App',
        type: ProjectType.web,
        framework: 'html',
        packageId: 'com.nimo.app.test',
        rootPath: '/tmp/test',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final prompt = PromptBuilder.buildBuilderPrompt(
        tier: DeviceRamTier.low4Gb,
        project: project,
        projectFiles: const {},
        activeFilePath: null,
        userInstruction: 'Build a timer app',
      );
      expect(prompt, contains('<nimo_file'));
      expect(prompt, contains('Build a timer app'));
    });
  });
}
