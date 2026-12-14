import '../../data/catalog/model_catalog.dart';
import '../../data/models/entities.dart';
import 'symbol_indexer.dart';

enum AssistantMode { chat, builder }

class PromptBuilder {
  static const systemMarker = '<<NIMO_SYS>>';
  static const userMarker = '<<NIMO_USER>>';

  static ({String system, String user}) splitSystemAndUser(String prompt) {
    final sysIdx = prompt.indexOf(systemMarker);
    final userIdx = prompt.indexOf(userMarker);
    if (sysIdx != -1 && userIdx != -1 && userIdx > sysIdx) {
      final sys = prompt
          .substring(sysIdx + systemMarker.length, userIdx)
          .trim();
      final usr = prompt.substring(userIdx + userMarker.length).trim();
      return (system: sys, user: usr);
    }
    return (system: '', user: prompt.trim());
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
  }) {
    final allowlist = ModelCatalog.offlineMavenAllowlist.join(', ');
    final packageSlug = toDartPackageName(projectName);
    final editRule = tier == DeviceRamTier.low4Gb
        ? 'Always output complete files using <nimo_file path="relative/path">...</nimo_file> tags.'
        : 'Use <nimo_edit path="relative/path"> with <<<<<<< SEARCH / ======= / >>>>>>> REPLACE for small changes, or <nimo_file path="..."> for new files.';

    final platformRule = switch (projectType) {
      ProjectType.androidNative =>
        'Target native Android (Kotlin/XML/Compose). Only import from offline Maven allowlist: [$allowlist].',
      ProjectType.flutter =>
        'Target Flutter/Dart with package name "$packageSlug". Create a complete, professional Flutter folder structure:\n'
        '- pubspec.yaml (with name: $packageSlug, environment sdk, flutter dependency, cupertino_icons, and all used packages)\n'
        '- analysis_options.yaml\n'
        '- lib/main.dart (entry point importing package:$packageSlug/app.dart)\n'
        '- lib/app.dart (MaterialApp, theme, routes)\n'
        '- lib/models/, lib/screens/, lib/widgets/ for clean modular separation\n'
        '- test/widget_test.dart\n'
        'Always import internal files using package:$packageSlug/... (for example: import \'package:$packageSlug/screens/home_screen.dart\';) and only use packages declared in pubspec.yaml.',
      ProjectType.web when framework == 'react' =>
        'Target React. Create package.json, index.html, src/main.jsx, src/App.jsx, src/styles.css, and README.md. Do not use external CDN scripts.',
      ProjectType.web when framework == 'next' =>
        'Target Next.js. Create package.json, app/layout.tsx, app/page.tsx, app/globals.css, tsconfig.json, next.config.mjs, and README.md. Do not use external CDN scripts.',
      ProjectType.web =>
        'Target a responsive offline web app using Static HTML, CSS, and JavaScript. Create index.html, style.css, app.js, and README.md. Link style.css and app.js from index.html. Never use external https:// CDN links; use /vendor/lucide-icons.js or inline SVGs for icons.',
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

    return '''You are Nimo AI Builder, an expert on-device app builder.
You MUST generate actual runnable source files immediately—never output only a project outline or tutorial.
Write a brief 1-2 sentence summary outside code tags.
$editRule
$platformRule
Every project MUST include a complete README.md with Overview, Features, Project Structure, Prerequisites, Setup & Run commands, Packages/Dependencies, and How to Use instructions.
For each file, use this exact sentinel XML format. Do not output source code as plain text or inside markdown code fences:
$exampleBlock
Never wrap <nimo_file> or <nimo_edit> XML tags inside markdown triple-backtick fences.''';
  }

  /// Normal conversational prompt for general questions, greetings, and help.
  static String buildChatPrompt({
    required List<ChatMessage> recentMessages,
    required String userMessage,
    String? activeModelName,
  }) {
    final modelLine = activeModelName != null && activeModelName.isNotEmpty
        ? ' You are currently running locally on-device using $activeModelName.'
        : '';
    final buf = StringBuffer()
      ..writeln(systemMarker)
      ..writeln(
        'You are Nimo AI, a helpful, friendly, and concise local AI assistant.$modelLine Answer the user directly in plain conversational text without generating app project files unless asked.',
      )
      ..writeln(userMarker);

    final history = recentMessages
        .where((m) => m.content.trim().isNotEmpty)
        .toList();
    final tail = history.length > 4
        ? history.sublist(history.length - 4)
        : history;
    if (tail.isNotEmpty) {
      buf.writeln('Recent conversation:');
      for (final msg in tail) {
        final speaker = msg.role == 'user' ? 'User' : 'Assistant';
        buf.writeln('$speaker: ${msg.content.trim()}');
      }
      buf.writeln();
    }

    buf.writeln('User: ${userMessage.trim()}');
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
  }) => buildTurnPrompt(
    tier: tier,
    project: project,
    projectFiles: projectFiles,
    activeFilePath: activeFilePath,
    userInstruction: userInstruction,
    accentHex: accentHex,
    matchTheme: matchTheme,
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
  }) {
    final prefix = buildImmutableSystemPrefix(
      tier: tier,
      projectType: project.type,
      framework: project.framework,
      projectName: project.name,
    );
    final outline = SymbolIndexer.buildCompactOutline(projectFiles);
    final buf = StringBuffer()
      ..writeln(systemMarker)
      ..writeln(prefix)
      ..writeln(userMarker)
      ..writeln('Project: ${project.name} (${project.framework})')
      ..writeln('Files outline:')
      ..writeln(outline);

    if (activeFilePath != null && projectFiles.containsKey(activeFilePath)) {
      final raw = projectFiles[activeFilePath]!;
      final maxChars = tier == DeviceRamTier.low4Gb ? 2400 : 6000;
      final snippet = raw.length > maxChars
          ? '${raw.substring(0, maxChars)}\n/* truncated */'
          : raw;
      buf
        ..writeln('\nActive file ($activeFilePath):')
        ..writeln(snippet);
    }

    final enrichedInstruction = _enrichPrompt(
      userInstruction,
      accentHex: matchTheme ? accentHex : null,
      projectType: project.type,
    );

    buf
      ..writeln('\nUser request:')
      ..writeln(enrichedInstruction);

    return buf.toString();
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
