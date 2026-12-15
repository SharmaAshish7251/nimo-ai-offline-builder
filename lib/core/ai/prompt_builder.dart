import '../../data/catalog/model_catalog.dart';
import '../../data/models/entities.dart';
import 'memory_manager.dart';
import 'skill_manager.dart';
import 'symbol_indexer.dart';

enum AssistantMode { chat, builder }

typedef PromptTurn = ({String role, String content});
typedef StructuredPrompt = ({
  String system,
  List<PromptTurn> turns,
  String user,
});

class PromptBuilder {
  static const systemMarker = '<<NIMO_SYS>>';
  static const userMarker = '<<NIMO_USER>>';
  static const turnUserMarker = '<<NIMO_TURN_USER>>';
  static const turnAssistantMarker = '<<NIMO_TURN_ASSISTANT>>';

  static ({String system, String user}) splitSystemAndUser(String prompt) {
    final structured = splitStructuredPrompt(prompt);
    if (structured.turns.isEmpty) {
      return (system: structured.system, user: structured.user);
    }
    final buf = StringBuffer('Recent conversation:\n');
    for (final t in structured.turns) {
      final speaker = t.role == 'assistant' ? 'Assistant' : 'User';
      buf.writeln('$speaker: ${t.content}');
    }
    buf
      ..writeln()
      ..write(structured.user);
    return (system: structured.system, user: buf.toString().trim());
  }

  /// Splits a prompt into system instructions, historical `{role, content}` turns,
  /// and the final active user turn for native templates & multi-turn remote APIs.
  static StructuredPrompt splitStructuredPrompt(String prompt) {
    final sysIdx = prompt.indexOf(systemMarker);
    final userIdx = prompt.indexOf(userMarker);
    String sys = '';
    String body = prompt.trim();
    if (sysIdx != -1 && userIdx != -1 && userIdx > sysIdx) {
      sys = prompt.substring(sysIdx + systemMarker.length, userIdx).trim();
      body = prompt.substring(userIdx + userMarker.length).trim();
    }

    final markerRe = RegExp(
      '(${RegExp.escape(turnUserMarker)}|${RegExp.escape(turnAssistantMarker)})',
    );
    final matches = markerRe.allMatches(body).toList();
    if (matches.isEmpty) {
      return (system: sys, turns: const [], user: body);
    }

    final prefixNotes = body.substring(0, matches.first.start).trim();
    final turns = <PromptTurn>[];
    for (var i = 0; i < matches.length; i++) {
      final marker = matches[i].group(0)!;
      final role = marker == turnAssistantMarker ? 'assistant' : 'user';
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : body.length;
      final content = body.substring(start, end).trim();
      if (content.isNotEmpty) {
        turns.add((role: role, content: content));
      }
    }

    if (turns.isEmpty) {
      return (system: sys, turns: const [], user: body);
    }

    // Separate final user message while preserving prior history turns.
    String finalUser;
    if (turns.last.role == 'user') {
      finalUser = turns.removeLast().content;
    } else {
      finalUser = body;
    }
    if (prefixNotes.isNotEmpty) {
      finalUser = '$prefixNotes\n\n$finalUser';
    }
    return (system: sys, turns: turns, user: finalUser);
  }

  static String toDartPackageName(String rawName) {
    var slug = rawName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.isEmpty || RegExp(r'^[0-9]').hasMatch(slug)) {
      slug = 'nimo_$slug'.replaceAll(RegExp(r'_+$'), '');
    }
    if (slug.isEmpty) return 'nimo_app';
    return slug;
  }

  /// Kept strictly immutable at token index 0 across turns so `llama.cpp`
  /// reuses its in-memory KV cache (`n_past` prefix hit).
  static String buildImmutableSystemPrefix({
    required DeviceRamTier tier,
    required ProjectType projectType,
    required String framework,
    String projectName = 'nimo_app',
    bool hasExistingFiles = false,
  }) {
    final allowlist = ModelCatalog.offlineMavenAllowlist.join(', ');
    final packageSlug = toDartPackageName(projectName);
    final editRule = hasExistingFiles
        ? (tier == DeviceRamTier.low4Gb
              ? 'IMPORTANT: You are modifying an EXISTING project. Read ALL provided project files carefully first. Output ONLY the files you changed or added using <nimo_file path="relative/path">...</nimo_file> tags—never delete or rewrite unchanged files from scratch.'
              : 'IMPORTANT: You are modifying an EXISTING project. Read ALL provided project files carefully first. Make surgical updates ONLY to affected files using <nimo_edit path="relative/path"> with <<<<<<< SEARCH / ======= / >>>>>>> REPLACE blocks, or <nimo_file path="..."> for new files. Never regenerate or erase unrelated working files from scratch.')
        : (tier == DeviceRamTier.low4Gb
              ? 'Always output complete files using <nimo_file path="relative/path">...</nimo_file> tags.'
              : 'Use <nimo_edit path="relative/path"> with <<<<<<< SEARCH / ======= / >>>>>>> REPLACE for small changes, or <nimo_file path="..."> for new files.');

    final platformRule = switch (projectType) {
      ProjectType.androidNative =>
        'Target native Android (Kotlin/XML/Compose). Only import from offline Maven allowlist: [$allowlist].',
      ProjectType.flutter =>
        'Target Flutter/Dart with package name "$packageSlug". Follow a clean MVC + modular folder structure:\n'
        '- pubspec.yaml (with name: $packageSlug, environment sdk, flutter dependency, cupertino_icons, and all used packages)\n'
        '- analysis_options.yaml\n'
        '- lib/main.dart (entry point importing package:$packageSlug/app.dart)\n'
        '- lib/app.dart (MaterialApp, theme, routes)\n'
        '- lib/models/ (data classes & serialization)\n'
        '- lib/views/ (screens/pages) & lib/widgets/ (reusable components)\n'
        '- lib/controllers/ (state & business logic)\n'
        '- test/widget_test.dart\n'
        'Always import internal files using package:$packageSlug/... (for example: import \'package:$packageSlug/views/home_view.dart\';) and only use packages declared in pubspec.yaml.',
      ProjectType.web when framework == 'react' =>
        'Target React with MVC/modular folders: package.json, index.html, src/main.jsx, src/App.jsx, src/styles/styles.css, src/models/, src/views/, src/controllers/, src/components/, and README.md. Do not use external CDN scripts.',
      ProjectType.web when framework == 'next' =>
        'Target Next.js with modular MVC folders: package.json, app/layout.tsx, app/page.tsx, app/globals.css, src/models/, src/views/, src/controllers/, src/components/, tsconfig.json, next.config.mjs, and README.md. Do not use external CDN scripts.',
      ProjectType.web =>
        'Target a responsive offline web app using Static HTML, CSS, and JavaScript arranged in clean MVC folders:\n'
        '- index.html (root page linking css/style.css and js/app.js)\n'
        '- css/style.css (plus css/components.css if needed)\n'
        '- js/models/ (e.g. js/models/appModel.js for data & localStorage)\n'
        '- js/views/ (e.g. js/views/appView.js for DOM/UI rendering)\n'
        '- js/controllers/ (e.g. js/controllers/appController.js for events & state coordination)\n'
        '- js/app.js (entry wiring Model, View, Controller cleanly using ES modules or defer scripts in order)\n'
        '- components/ (optional reusable UI templates/modules if required)\n'
        '- README.md\n'
        'Never use external https:// CDN links; use /vendor/lucide-icons.js or inline SVGs for icons.',
      ProjectType.chatOnly => 'Do not generate project files.',
    };

    final exampleBlock = switch (projectType) {
      ProjectType.flutter => '''    <nimo_file path="lib/main.dart">
    import 'package:flutter/material.dart';
    import 'package:$packageSlug/app.dart';
    ...
    </nimo_file>''',
      ProjectType.web when framework == 'react' => '''    <nimo_file path="src/App.jsx">
    export default function App() { ... }
    </nimo_file>''',
      ProjectType.web when framework == 'next' => '''    <nimo_file path="app/page.tsx">
    export default function HomePage() { ... }
    </nimo_file>''',
      ProjectType.androidNative => '''    <nimo_file path="app/src/main/java/com/nimo/app/MainActivity.kt">
    package com.nimo.app
    ...
    </nimo_file>''',
      _ => '''    <nimo_file path="index.html">
    <!doctype html>
    ...
    </nimo_file>''',
    };

    return '''You are Nimo AI Builder, an expert app builder.
You MUST generate actual runnable source files immediately—never output only a project outline or tutorial.
Write a brief 1-2 sentence summary outside code tags.
$editRule
$platformRule
${hasExistingFiles ? 'Keep README.md and working files intact unless changes require updating them.' : 'Every project MUST include a complete README.md with Overview, Features, Project Structure, Prerequisites, Setup & Run commands, Packages/Dependencies, and How to Use instructions.'}
For each file, use this exact sentinel XML format. Do not output source code as plain text or inside markdown code fences:
$exampleBlock
Never wrap <nimo_file> or <nimo_edit> XML tags inside markdown triple-backtick fences.''';
  }

  /// Normal conversational prompt with multi-turn memory and optional rolling digest.
  static String buildChatPrompt({
    required List<ChatMessage> recentMessages,
    required String userMessage,
    String? activeModelName,
    bool isRemoteModel = false,
    DeviceRamTier tier = DeviceRamTier.recommended6to8Gb,
    List<MemoryFact> memories = const [],
    String memorySummary = '',
    bool memoryEnabled = true,
    List<AiSkill> alwaysSkills = const [],
    List<AiSkill> perTurnSkills = const [],
  }) {
    final modelLine = activeModelName != null && activeModelName.isNotEmpty
        ? (isRemoteModel
              ? ' You are currently assisting via $activeModelName.'
              : ' You are currently running locally on-device using $activeModelName.')
        : '';

    final history = recentMessages
        .where(
          (m) =>
              (m.role == 'user' || m.role == 'assistant') &&
              m.content.trim().isNotEmpty,
        )
        .toList();

    final maxTurns = isRemoteModel
        ? 36
        : (tier == DeviceRamTier.low4Gb ? 12 : 24);
    final maxHistoryChars = isRemoteModel
        ? 24000
        : (tier == DeviceRamTier.low4Gb ? 3200 : 8500);

    final selectedTurns = <ChatMessage>[];
    var usedChars = 0;
    for (var i = history.length - 1; i >= 0; i--) {
      if (selectedTurns.length >= maxTurns) break;
      final candidate = history[i];
      final len = candidate.content.trim().length;
      if (selectedTurns.isNotEmpty && usedChars + len > maxHistoryChars) {
        break;
      }
      selectedTurns.insert(0, candidate);
      usedChars += len;
    }

    final droppedCount = history.length - selectedTurns.length;
    final effectiveSummary = memorySummary.trim().isNotEmpty
        ? memorySummary.trim()
        : (droppedCount > 0
              ? MemoryManager.buildRollingSummary(
                  olderMessages: history.sublist(0, droppedCount),
                )
              : '');

    final memBlock = memoryEnabled
        ? MemoryManager.formatMemoryBlock(
            facts: memories,
            rollingSummary: effectiveSummary,
            maxChars: isRemoteModel ? 2400 : 1100,
          )
        : '';

    final compactSkills = !isRemoteModel && tier == DeviceRamTier.low4Gb;
    final alwaysSkillBlock = SkillManager.formatSkillsBlock(
      alwaysSkills,
      compact: compactSkills,
      isSystemBlock: true,
    );
    final perTurnSkillBlock = SkillManager.formatSkillsBlock(
      perTurnSkills,
      compact: compactSkills,
      isSystemBlock: false,
    );

    final buf = StringBuffer()
      ..writeln(systemMarker)
      ..writeln(
        'You are Nimo AI, a helpful, friendly, and concise AI assistant.$modelLine Answer the user directly in plain conversational text without generating app project files unless asked.',
      );
    if (memBlock.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(memBlock);
    }
    if (alwaysSkillBlock.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(alwaysSkillBlock);
    }

    buf.writeln(userMarker);
    for (final msg in selectedTurns) {
      final marker = msg.role == 'assistant'
          ? turnAssistantMarker
          : turnUserMarker;
      buf
        ..writeln(marker)
        ..writeln(msg.content.trim());
    }

    buf.writeln(turnUserMarker);
    if (perTurnSkillBlock.isNotEmpty) {
      buf
        ..writeln(perTurnSkillBlock)
        ..writeln();
    }
    buf.writeln(userMessage.trim());
    return buf.toString();
  }

  /// Builder prompt for generating or editing complete app files.
  static String buildBuilderPrompt({
    required DeviceRamTier tier,
    required Project project,
    required Map<String, String> projectFiles,
    required String? activeFilePath,
    required String userInstruction,
    String? accentHex,
    bool matchTheme = false,
    List<ChatMessage> recentMessages = const [],
    bool isRemoteModel = false,
    List<MemoryFact> memories = const [],
    String memorySummary = '',
    bool memoryEnabled = true,
    List<AiSkill> alwaysSkills = const [],
    List<AiSkill> perTurnSkills = const [],
  }) => buildTurnPrompt(
    tier: tier,
    project: project,
    projectFiles: projectFiles,
    activeFilePath: activeFilePath,
    userInstruction: userInstruction,
    accentHex: accentHex,
    matchTheme: matchTheme,
    recentMessages: recentMessages,
    isRemoteModel: isRemoteModel,
    memories: memories,
    memorySummary: memorySummary,
    memoryEnabled: memoryEnabled,
    alwaysSkills: alwaysSkills,
    perTurnSkills: perTurnSkills,
  );

  /// Dynamic per-turn suffix appended after the immutable prefix.
  static String buildTurnPrompt({
    required DeviceRamTier tier,
    required Project project,
    required Map<String, String> projectFiles,
    required String? activeFilePath,
    required String userInstruction,
    String? accentHex,
    bool matchTheme = false,
    List<ChatMessage> recentMessages = const [],
    bool isRemoteModel = false,
    List<MemoryFact> memories = const [],
    String memorySummary = '',
    bool memoryEnabled = true,
    List<AiSkill> alwaysSkills = const [],
    List<AiSkill> perTurnSkills = const [],
  }) {
    final prefix = buildImmutableSystemPrefix(
      tier: tier,
      projectType: project.type,
      framework: project.framework,
      projectName: project.name,
      hasExistingFiles: projectFiles.isNotEmpty,
    );
    final outline = SymbolIndexer.buildCompactOutline(projectFiles);
    final memBlock = memoryEnabled
        ? MemoryManager.formatMemoryBlock(
            facts: memories,
            rollingSummary: memorySummary,
            maxChars: isRemoteModel ? 1800 : 800,
          )
        : '';
    final compactSkills = !isRemoteModel && tier == DeviceRamTier.low4Gb;
    final alwaysSkillBlock = SkillManager.formatSkillsBlock(
      alwaysSkills,
      compact: compactSkills,
      isSystemBlock: true,
    );
    final perTurnSkillBlock = SkillManager.formatSkillsBlock(
      perTurnSkills,
      compact: compactSkills,
      isSystemBlock: false,
    );

    final buf = StringBuffer()
      ..writeln(systemMarker)
      ..writeln(prefix);
    if (memBlock.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(memBlock);
    }
    if (alwaysSkillBlock.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(alwaysSkillBlock);
    }
    buf.writeln(userMarker);

    // Include recent Builder chat turns so follow-up bug fixes stay contextual.
    final builderHistory = recentMessages
        .where(
          (m) =>
              (m.role == 'user' || m.role == 'assistant') &&
              m.content.trim().isNotEmpty,
        )
        .toList();
    final historyBudget = isRemoteModel ? 6000 : 1400;
    final selectedTurns = <ChatMessage>[];
    var histChars = 0;
    for (var i = builderHistory.length - 1; i >= 0; i--) {
      if (selectedTurns.length >= 6) break;
      final m = builderHistory[i];
      final trimmed = m.content.trim();
      final clipped = trimmed.length > 900
          ? '${trimmed.substring(0, 897)}...'
          : trimmed;
      if (selectedTurns.isNotEmpty && histChars + clipped.length > historyBudget) {
        break;
      }
      selectedTurns.insert(0, m.copyWith(content: clipped));
      histChars += clipped.length;
    }
    for (final msg in selectedTurns) {
      final marker = msg.role == 'assistant'
          ? turnAssistantMarker
          : turnUserMarker;
      buf
        ..writeln(marker)
        ..writeln(msg.content);
    }

    final currentTurn = StringBuffer()
      ..writeln('Project: ${project.name} (${project.framework})')
      ..writeln('Files outline:')
      ..writeln(outline);

    if (projectFiles.isNotEmpty) {
      final fileSnippets = _selectFilesForTurnPrompt(
        projectFiles: projectFiles,
        activeFilePath: activeFilePath,
        userInstruction: userInstruction,
        tier: tier,
        isRemoteModel: isRemoteModel,
      );
      if (fileSnippets.isNotEmpty) {
        currentTurn.writeln('\nCurrent project files:');
        for (final entry in fileSnippets) {
          currentTurn
            ..writeln('--- FILE: ${entry.path} ---')
            ..writeln(entry.content)
            ..writeln('--- END FILE: ${entry.path} ---');
        }
      }
    }

    final enrichedInstruction = _enrichPrompt(
      userInstruction,
      accentHex: matchTheme ? accentHex : null,
      projectType: project.type,
    );

    if (perTurnSkillBlock.isNotEmpty) {
      currentTurn
        ..writeln()
        ..writeln(perTurnSkillBlock);
    }

    currentTurn
      ..writeln('\nUser request:')
      ..writeln(enrichedInstruction);

    buf
      ..writeln(turnUserMarker)
      ..writeln(currentTurn.toString().trim());

    return buf.toString();
  }

  static List<({String path, String content})> _selectFilesForTurnPrompt({
    required Map<String, String> projectFiles,
    required String? activeFilePath,
    required String userInstruction,
    required DeviceRamTier tier,
    required bool isRemoteModel,
  }) {
    final totalBudget = isRemoteModel
        ? 36000
        : (tier == DeviceRamTier.low4Gb ? 3800 : 9500);
    final perFileCap = isRemoteModel
        ? 16000
        : (tier == DeviceRamTier.low4Gb ? 2200 : 5000);

    final lowerPrompt = userInstruction.toLowerCase();
    const entrypointOrder = [
      'index.html',
      'js/app.js',
      'css/style.css',
      'app.js',
      'style.css',
      'lib/main.dart',
      'lib/app.dart',
      'pubspec.yaml',
      'src/App.jsx',
      'src/main.jsx',
      'app/page.tsx',
      'app/layout.tsx',
      'package.json',
    ];

    int priorityFor(String path) {
      final lowerPath = path.toLowerCase();
      final base = lowerPath.split('/').last;
      if (lowerPrompt.contains(lowerPath) ||
          (base.length >= 4 && lowerPrompt.contains(base))) {
        return 0;
      }
      if (path == activeFilePath) return 1;
      if (entrypointOrder.contains(path)) return 2;
      if (base == 'readme.md') return 4;
      return 3;
    }

    final sortedPaths = projectFiles.keys.toList()
      ..sort((a, b) {
        final pa = priorityFor(a);
        final pb = priorityFor(b);
        if (pa != pb) return pa.compareTo(pb);
        return a.compareTo(b);
      });

    final result = <({String path, String content})>[];
    var used = 0;
    for (final path in sortedPaths) {
      final raw = projectFiles[path] ?? '';
      if (raw.isEmpty) continue;
      final remaining = totalBudget - used;
      if (remaining < 160 && result.isNotEmpty) break;
      final cap = remaining < perFileCap ? remaining : perFileCap;
      final snippet = raw.length > cap
          ? '${raw.substring(0, cap)}\n/* truncated (${raw.length - cap} chars omitted) */'
          : raw;
      result.add((path: path, content: snippet));
      used += snippet.length;
    }
    return result;
  }

  static String _enrichPrompt(
    String raw, {
    String? accentHex,
    required ProjectType projectType,
  }) {
    final trimmed = raw.trim();
    if (projectType != ProjectType.web) return trimmed;

    final hints = <String>[
      if (!trimmed.toLowerCase().contains('responsive'))
        'Ensure clean mobile-first responsive layout with <meta name="viewport" content="width=device-width, initial-scale=1.0">.',
      if (accentHex != null)
        'Use primary accent color $accentHex (--nimo-accent).',
    ];
    if (hints.isEmpty) return trimmed;
    return '$trimmed\n[${hints.join(' ')}]';
  }
}
