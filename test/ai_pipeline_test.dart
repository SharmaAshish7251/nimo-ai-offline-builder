import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/ai/loop_detector.dart';
import 'package:nimo_ai/core/ai/memory_manager.dart';
import 'package:nimo_ai/core/ai/prompt_builder.dart';
import 'package:nimo_ai/core/ai/sentinel_stream_parser.dart';
import 'package:nimo_ai/core/ai/symbol_indexer.dart';
import 'package:nimo_ai/core/validation/autofix_guard.dart';
import 'package:nimo_ai/core/validation/preflight_validator.dart';
import 'package:nimo_ai/data/models/entities.dart';
import 'package:nimo_ai/data/repositories/project_workspace.dart';
import 'package:nimo_ai/state/app_providers.dart';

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
      'strips stray markdown fence wrappers left around sentinel tags',
      () {
        const sample =
            'Here is your Kotlin app:\n```xml\n<nimo_file path="MainActivity.kt">\nclass MainActivity {}\n</nimo_file>\n```';
        final snapshot = SentinelStreamParser.parseFull(sample);
        expect(snapshot.files['MainActivity.kt']?.content, 'class MainActivity {}');
        expect(snapshot.chatProse, 'Here is your Kotlin app:');
      },
    );

    test(
      'incremental addChunk matches parseFull across multi-chunk streams',
      () {
        final parser = SentinelStreamParser();
        const chunks = [
          'Building your app now. ',
          'Here is a longer intro sentence before any tags appear in the stream.\n',
          '<nimo_file path="index.html">\n<h1>Hi</h1>\n</nimo_file>\n',
          'Updating styles next.\n<nimo_edit path="style.css">\n<<<<<<< SEARCH\nbody{}\n=======\nbody{margin:0;}\n>>>>>>> REPLACE\n</nimo_edit>\nAll set!',
        ];
        late StreamParseSnapshot last;
        for (final c in chunks) {
          last = parser.addChunk(c);
        }
        final full = SentinelStreamParser.parseFull(chunks.join());
        expect(last.chatProse, full.chatProse);
        expect(last.files.keys, full.files.keys);
        expect(
          last.files['index.html']?.content,
          full.files['index.html']?.content,
        );
        expect(
          last.files['style.css']?.content,
          full.files['style.css']?.content,
        );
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

    test('recovers fenced project files when sentinel tags are omitted', () {
      final recovered = SentinelStreamParser.recoverCodeFences(
        'Here is the app:\n```html\n<html><body>Todos</body></html>\n```\n```css\nbody { color: navy; }\n```',
        framework: 'html',
      );

      expect(recovered['index.html'], '<html><body>Todos</body></html>');
      expect(recovered['css/style.css'], 'body { color: navy; }');
    });

    test('maps unhinted JS fences to MVC js/ subfolders cleanly', () {
      final recovered = SentinelStreamParser.recoverCodeFences(
        '```javascript\nconst save = () => localStorage.setItem("k", "1");\n```\n'
        '```javascript\nclass HabitView {}\n```\n'
        '```javascript\nclass HabitController {}\n```\n'
        '```javascript\nconsole.log("boot");\n```',
        framework: 'html',
      );
      expect(recovered.containsKey('js/models/appModel.js'), isTrue);
      expect(recovered.containsKey('js/views/appView.js'), isTrue);
      expect(recovered.containsKey('js/controllers/appController.js'), isTrue);
      expect(recovered.containsKey('js/app.js'), isTrue);
    });

    test('maps Flutter fenced files to a standard project structure', () {
      final recovered = SentinelStreamParser.recoverCodeFences(
        '```yaml\nname: todo_app\n```\n```dart\nvoid main() {}\n```\n```markdown\n# Todo app\n```',
        framework: 'flutter',
      );

      expect(recovered['pubspec.yaml'], 'name: todo_app');
      expect(recovered['lib/main.dart'], 'void main() {}');
      expect(recovered['README.md'], '# Todo app');
    });

    test('recovers explicit path hints and unclosed trailing fences', () {
      final recovered = SentinelStreamParser.recoverCodeFences(
        '1. **lib/main.dart**\n```dart\nvoid main() {}\n```\n'
        '2. **lib/screens/home_screen.dart**\n```dart\nclass HomeScreen {}\n```\n'
        '3. **styles.css**\n```css\nbody { margin: 0; }',
        framework: 'html',
      );

      expect(recovered['lib/main.dart'], 'void main() {}');
      expect(recovered['lib/screens/home_screen.dart'], 'class HomeScreen {}');
      expect(recovered['styles.css'], 'body { margin: 0; }');
    });

    test('requires Flutter entrypoint, manifest, and README', () {
      final issues = PreflightValidator.validate(
        projectType: ProjectType.flutter,
        files: {'lib/main.dart': 'void main() {}'},
      );

      expect(
        issues.map((issue) => issue.filePath),
        containsAll(['pubspec.yaml', 'README.md']),
      );
    });

    test('flags missing internal Flutter package imports', () {
      final issues = PreflightValidator.validate(
        projectType: ProjectType.flutter,
        files: {
          'pubspec.yaml': 'name: habit_app\n',
          'lib/main.dart': "import 'package:habit_app/app.dart';\nvoid main() {}",
          'README.md': '# Habit App\n',
        },
      );

      expect(
        issues.any((i) => i.message.contains('lib/app.dart')),
        isTrue,
      );
    });

    test('validates React and Next project structure', () {
      final reactIssues = PreflightValidator.validate(
        projectType: ProjectType.web,
        framework: 'react',
        files: {'src/App.jsx': 'export default function App() {}'},
      );
      final nextIssues = PreflightValidator.validate(
        projectType: ProjectType.web,
        framework: 'next',
        files: {'app/page.tsx': 'export default function Page() {}'},
      );

      expect(
        reactIssues.map((issue) => issue.filePath),
        containsAll(['package.json', 'README.md']),
      );
      expect(
        nextIssues.map((issue) => issue.filePath),
        containsAll(['package.json', 'README.md']),
      );
    });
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
        expect(prompt, contains('hi'));
        expect(prompt, isNot(contains('<nimo_file')));
        expect(prompt, isNot(contains('viewport')));
      },
    );

    test(
      'buildChatPrompt retains 20+ messages and formats structured turns & memory',
      () {
        final msgs = List.generate(22, (i) {
          return ChatMessage(
            id: 'm$i',
            projectId: 'chat1',
            role: i.isEven ? 'user' : 'assistant',
            content: 'Message number $i about project planning',
            status: MessageStatus.complete,
            createdAt: DateTime(2026),
          );
        });
        final prompt = PromptBuilder.buildChatPrompt(
          recentMessages: msgs,
          userMessage: 'Summarize point 0',
          isRemoteModel: true,
          memories: [
            MemoryFact(
              id: 'mem1',
              scope: MemoryScope.global,
              fact: 'Always answer concisely in bullet points.',
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
          ],
        );
        final structured = PromptBuilder.splitStructuredPrompt(prompt);
        expect(structured.turns.length, 22);
        expect(structured.turns.first.content, contains('Message number 0'));
        expect(structured.user, 'Summarize point 0');
        expect(
          structured.system,
          contains('Always answer concisely in bullet points.'),
        );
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

    test(
      'buildTurnPrompt reads multiple project files & enforces surgical edits on existing apps',
      () {
        final project = Project(
          id: 'p1',
          name: 'Counter App',
          type: ProjectType.web,
          framework: 'html',
          packageId: 'com.nimo.app.counter',
          rootPath: '/tmp/counter',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );
        final prompt = PromptBuilder.buildTurnPrompt(
          tier: DeviceRamTier.recommended6to8Gb,
          project: project,
          projectFiles: const {
            'index.html': '<button id="btn">+</button>',
            'app.js': 'let count = 0; function inc() { count++; }',
            'style.css': 'body { color: #fff; }',
          },
          activeFilePath: 'index.html',
          userInstruction: 'Fix the inc counter logic in app.js',
          recentMessages: [
            ChatMessage(
              id: 'u1',
              projectId: 'p1',
              role: 'user',
              content: 'Build counter',
              status: MessageStatus.complete,
              createdAt: DateTime(2026),
            ),
          ],
        );
        final structured = PromptBuilder.splitStructuredPrompt(prompt);
        expect(structured.system, contains('EXISTING project'));
        expect(structured.system, contains('Read ALL provided project files'));
        expect(structured.turns.length, 1);
        expect(structured.user, contains('--- FILE: app.js ---'));
        expect(structured.user, contains('--- FILE: index.html ---'));
        expect(structured.user, contains('--- FILE: style.css ---'));
      },
    );
  });

  group('MemoryManager & WorkspaceState scoping', () {
    test('extracts explicit remember rules and summarizes older turns', () {
      final facts = MemoryManager.extractExplicitFacts(
        'Always use Tailwind CSS and dark mode.\nJust a normal line.',
      );
      expect(facts.length, 1);
      expect(facts.first.fact, contains('Always use Tailwind CSS'));

      final summary = MemoryManager.buildRollingSummary(
        olderMessages: [
          ChatMessage(
            id: '1',
            projectId: 'c1',
            role: 'user',
            content: 'Create an invoice calculator',
            status: MessageStatus.complete,
            createdAt: DateTime(2026),
          ),
          ChatMessage(
            id: '2',
            projectId: 'c1',
            role: 'assistant',
            content: 'Built calculator',
            writtenFiles: const ['index.html', 'app.js'],
            status: MessageStatus.complete,
            createdAt: DateTime(2026),
          ),
        ],
      );
      expect(summary, contains('invoice calculator'));
      expect(summary, contains('index.html, app.js'));
    });

    test('WorkspaceState scopes stop/streaming indicator to streamingProjectId', () {
      final chat1 = Project(
        id: 'chat_1',
        name: 'Chat 1',
        type: ProjectType.chatOnly,
        framework: 'chat',
        packageId: 'p.1',
        rootPath: '',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      final chat2 = chat1.copyWith(name: 'Chat 2');
      final otherProj = Project(
        id: 'chat_2',
        name: 'Chat 2',
        type: ProjectType.chatOnly,
        framework: 'chat',
        packageId: 'p.2',
        rootPath: '',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      expect(chat2.id, 'chat_1');

      final viewingChat1 = WorkspaceState(
        activeProject: chat1,
        isGenerating: true,
        streamingProjectId: 'chat_1',
        streamingProjectTitle: 'Chat 1',
      );
      expect(viewingChat1.isGeneratingInCurrentProject, isTrue);
      expect(viewingChat1.isGeneratingElsewhere, isFalse);

      final viewingChat2 = viewingChat1.copyWith(activeProject: otherProj);
      expect(viewingChat2.isGeneratingInCurrentProject, isFalse);
      expect(viewingChat2.isGeneratingElsewhere, isTrue);

      final viewingNewDraft = viewingChat1.copyWith(clearActiveProject: true);
      expect(viewingNewDraft.isGeneratingInCurrentProject, isFalse);
      expect(viewingNewDraft.isGeneratingElsewhere, isTrue);
    });
  });

  group('MVC Folder Naming, Scaffold & Preflight Imports', () {
    test('formats clean NimoAI_<Name> folders and resolves collisions without UUID', () {
      final tracker = Project(
        id: '11111111-aaaa',
        name: 'tracker app',
        type: ProjectType.web,
        framework: 'html',
        packageId: 'com.nimo.t1',
        rootPath: '',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      final tracker2 = Project(
        id: '22222222-bbbb',
        name: 'Tracker',
        type: ProjectType.web,
        framework: 'html',
        packageId: 'com.nimo.t2',
        rootPath: '',
        createdAt: DateTime(2026, 1, 2),
        updatedAt: DateTime(2026, 1, 2),
      );
      final habit = Project(
        id: '33333333-cccc',
        name: 'Build Habit Streak Tracker',
        type: ProjectType.web,
        framework: 'html',
        packageId: 'com.nimo.h1',
        rootPath: '',
        createdAt: DateTime(2026, 1, 3),
        updatedAt: DateTime(2026, 1, 3),
      );

      final all = [tracker, tracker2, habit];
      expect(
        ProjectWorkspace.instance.documentsFolderNameFor(tracker, allProjects: all),
        'NimoAI_Tracker',
      );
      expect(
        ProjectWorkspace.instance.documentsFolderNameFor(tracker2, allProjects: all),
        'NimoAI_Tracker_2',
      );
      expect(
        ProjectWorkspace.instance.documentsFolderNameFor(habit, allProjects: all),
        'NimoAI_HabitStreakTracker',
      );

      expect(
        ProjectWorkspace.instance.mvcSubdirectoriesFor(tracker),
        containsAll(['css', 'js/models', 'js/views', 'js/controllers', 'components']),
      );
    });

    test('PreflightValidator resolves MVC HTML refs and validates relative JS module imports', () {
      final validIssues = PreflightValidator.validate(
        projectType: ProjectType.web,
        framework: 'html',
        files: {
          'index.html': "<link rel='stylesheet' href='/css/style.css'><script type='module' src='./js/app.js'></script>",
          'css/style.css': 'body{}',
          'js/models/trackerModel.js': 'export class TrackerModel {}',
          'js/app.js': "import { TrackerModel } from './models/trackerModel.js';",
          'README.md': '# Tracker',
        },
      );
      expect(validIssues.where((i) => i.isError), isEmpty);

      final brokenIssues = PreflightValidator.validate(
        projectType: ProjectType.web,
        framework: 'html',
        files: {
          'index.html': '<script type="module" src="js/app.js"></script>',
          'js/app.js': "import { Missing } from './controllers/missingController.js';",
          'README.md': '# Tracker',
        },
      );
      expect(
        brokenIssues.any((i) => i.message.contains('Missing JS module import')),
        isTrue,
      );
    });
  });

  group('resolveStreamCompletion stop & empty-response guards', () {
    test('system thermal/timeout abort does not masquerade as user stop or fabricate files', () {
      final res = resolveStreamCompletion(
        isBuilder: true,
        rawContent: '',
        writtenFilesCount: 0,
        recoveredCode: false,
        docsSubfolder: 'NimoAI_Counter',
        isStopped: true,
        effectiveError:
            'Paused automatically: device reached critical temperature.',
        tokenCount: 0,
      );
      expect(res.status, MessageStatus.error);
      expect(res.hasGeneratedFiles, isFalse);
      expect(res.content, contains('critical temperature'));
    });

    test('user stop with 0 files returns clear stop notice without fake files', () {
      final res = resolveStreamCompletion(
        isBuilder: true,
        rawContent: '',
        writtenFilesCount: 0,
        recoveredCode: false,
        docsSubfolder: 'NimoAI_Counter',
        isStopped: true,
        effectiveError: null,
        tokenCount: 0,
      );
      expect(res.status, MessageStatus.stopped);
      expect(res.hasGeneratedFiles, isFalse);
      expect(res.content, contains('before any files were created'));
    });

    test('0-token completion never leaves a blank builder or chat bubble', () {
      final builderRes = resolveStreamCompletion(
        isBuilder: true,
        rawContent: '',
        writtenFilesCount: 0,
        recoveredCode: false,
        docsSubfolder: 'NimoAI_Counter',
        isStopped: false,
        effectiveError: null,
        tokenCount: 0,
      );
      expect(builderRes.status, MessageStatus.error);
      expect(builderRes.hasGeneratedFiles, isFalse);
      expect(builderRes.content, contains('0 tokens'));

      final chatRes = resolveStreamCompletion(
        isBuilder: false,
        rawContent: '',
        writtenFilesCount: 0,
        recoveredCode: false,
        docsSubfolder: null,
        isStopped: false,
        effectiveError: null,
        tokenCount: 0,
      );
      expect(chatRes.status, MessageStatus.error);
      expect(chatRes.content, contains('0 tokens'));
    });

    test('partial builder stop after files were generated preserves files and stopped status', () {
      final res = resolveStreamCompletion(
        isBuilder: true,
        rawContent: 'Started writing your counter app.',
        writtenFilesCount: 2,
        recoveredCode: false,
        docsSubfolder: 'NimoAI_Counter',
        isStopped: true,
        effectiveError: null,
        tokenCount: 180,
      );
      expect(res.status, MessageStatus.stopped);
      expect(res.hasGeneratedFiles, isTrue);
      expect(res.content, 'Started writing your counter app.');
    });
  });
}
