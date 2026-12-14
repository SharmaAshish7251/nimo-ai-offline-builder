import '../../data/catalog/model_catalog.dart';
import '../../data/models/entities.dart';
import 'symbol_indexer.dart';

enum AssistantMode { chat, builder }

class PromptBuilder {
  /// Kept strictly immutable at token index 0 across turns so `llama.cpp`
  /// reuses its in-memory KV cache (`n_past` prefix hit).
  static String buildImmutableSystemPrefix({
    required DeviceRamTier tier,
    required ProjectType projectType,
    required String framework,
  }) {
    final allowlist = ModelCatalog.offlineMavenAllowlist.join(', ');
    final editRule = tier == DeviceRamTier.low4Gb
        ? 'Always output complete files using <nimo_file path="relative/path">...</nimo_file> tags.'
        : 'Use <nimo_edit path="relative/path"> with <<<<<<< SEARCH / ======= / >>>>>>> REPLACE for small changes, or <nimo_file path="..."> for new files.';

    final platformRule = switch (projectType) {
      ProjectType.androidNative =>
        'Target native Android (Kotlin/XML/Compose). Only import from offline Maven allowlist: [$allowlist].',
      ProjectType.flutter =>
        'Target Flutter/Dart. Create a runnable Flutter project with pubspec.yaml, lib/main.dart, and proper feature/widget folders when needed. Use only packages declared in pubspec.yaml.',
      ProjectType.web when framework == 'react' =>
        'Target React. Create package.json, index.html, src/main.jsx, src/App.jsx, src/styles.css, and README.md. Do not use external CDN scripts.',
      ProjectType.web when framework == 'next' =>
        'Target Next.js. Create package.json, app/layout.tsx, app/page.tsx, app/globals.css, tsconfig.json, next.config.mjs, and README.md. Do not use external CDN scripts.',
      ProjectType.web =>
        'Target a responsive static web app using HTML, CSS, and JavaScript. Create index.html, styles.css, app.js, and README.md. Never use external https:// CDN links; use /vendor/lucide-icons.js or inline SVGs for icons.',
      ProjectType.chatOnly => 'Do not generate project files.',
    };

    return '''You are Nimo AI Builder, an expert on-device mobile app builder.
Write concise explanations outside code tags.
$editRule
$platformRule
Every project must include README.md with setup, run, and usage instructions.
For each new file, use this exact sentinel format. For small changes, use the <nimo_edit> format specified above. Do not output source code as plain text or in markdown code fences:
    <nimo_file path="index.html">
    <!doctype html>
    ...
    </nimo_file>
    Never wrap sentinel XML tags in markdown triple-backtick fences.
''';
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
      ..writeln(
        'You are Nimo AI, a helpful, friendly, and concise local AI assistant.$modelLine Answer the user directly in plain conversational text without generating app project files unless asked.',
      );

    final history = recentMessages
        .where((m) => m.content.trim().isNotEmpty)
        .toList();
    final tail = history.length > 4
        ? history.sublist(history.length - 4)
        : history;
    if (tail.isNotEmpty) {
      buf.writeln('\nRecent conversation:');
      for (final msg in tail) {
        final speaker = msg.role == 'user' ? 'User' : 'Assistant';
        buf.writeln('$speaker: ${msg.content.trim()}');
      }
    }

    buf
      ..writeln('\nUser: ${userMessage.trim()}')
      ..writeln('Assistant:');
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
    );
    final outline = SymbolIndexer.buildCompactOutline(projectFiles);
    final buf = StringBuffer()
      ..writeln(prefix)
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
      ..writeln(enrichedInstruction)
      ..writeln('\nAssistant:');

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
