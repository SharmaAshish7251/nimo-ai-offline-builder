enum ParsedFileOp { writeWhole, searchReplace }

class ParsedFileUpdate {
  const ParsedFileUpdate({
    required this.path,
    required this.op,
    required this.content,
    this.isComplete = false,
  });

  final String path;
  final ParsedFileOp op;
  final String content;
  final bool isComplete;
}

class StreamParseSnapshot {
  const StreamParseSnapshot({
    required this.chatProse,
    required this.activeFilePath,
    required this.activeFileLines,
    required this.files,
  });

  final String chatProse;
  final String? activeFilePath;
  final int activeFileLines;
  final Map<String, ParsedFileUpdate> files;
}

/// Deterministic parser for Sentinel XML tags:
/// `<nimo_file path="index.html">...</nimo_file>` and
/// `<nimo_edit path="app.js">...</nimo_edit>`.
/// Completely immune to triple backticks inside generated code.
class SentinelStreamParser {
  final StringBuffer _rawBuffer = StringBuffer();
  int _committedCursor = 0;
  final StringBuffer _committedProse = StringBuffer();
  final Map<String, ParsedFileUpdate> _committedFiles = {};

  void reset() {
    _rawBuffer.clear();
    _committedCursor = 0;
    _committedProse.clear();
    _committedFiles.clear();
  }

  StreamParseSnapshot addChunk(String chunk) {
    _rawBuffer.write(chunk);
    final raw = _rawBuffer.toString();
    var tailSnap = _parseSlice(raw, _committedCursor);

    // Advance committed cursor past completed tags (or plain prose far from `<`).
    if (tailSnap.completedEndOffset > _committedCursor) {
      final slice = _parseSlice(
        raw,
        _committedCursor,
        limit: tailSnap.completedEndOffset,
      );
      if (slice.chatProseRaw.isNotEmpty) {
        _committedProse.write(slice.chatProseRaw);
      }
      _committedFiles.addAll(slice.files);
      _committedCursor = tailSnap.completedEndOffset;
      tailSnap = _parseSlice(raw, _committedCursor);
    } else if (tailSnap.activeFilePath == null) {
      final remaining = raw.length - _committedCursor;
      if (remaining > 96) {
        final safeCut = raw.length - 48;
        if (raw.indexOf('<', _committedCursor) == -1 ||
            (raw.lastIndexOf('<') < safeCut &&
                !raw.substring(_committedCursor, safeCut).contains('<nimo_'))) {
          _committedProse.write(raw.substring(_committedCursor, safeCut));
          _committedCursor = safeCut;
          tailSnap = _parseSlice(raw, _committedCursor);
        }
      }
    }

    final mergedFiles = Map<String, ParsedFileUpdate>.from(_committedFiles)
      ..addAll(tailSnap.files);
    final rawProse = '${_committedProse.toString()}${tailSnap.chatProseRaw}';
    final prose = _cleanProse(rawProse, hasFiles: mergedFiles.isNotEmpty);
    return StreamParseSnapshot(
      chatProse: prose,
      activeFilePath: tailSnap.activeFilePath,
      activeFileLines: tailSnap.activeFileLines,
      files: mergedFiles,
    );
  }

  static StreamParseSnapshot parseFull(String raw) {
    final res = _parseSlice(raw, 0);
    return StreamParseSnapshot(
      chatProse: _cleanProse(
        res.chatProseRaw,
        hasFiles: res.files.isNotEmpty,
      ),
      activeFilePath: res.activeFilePath,
      activeFileLines: res.activeFileLines,
      files: res.files,
    );
  }

  static String _cleanProse(String rawProse, {required bool hasFiles}) {
    var out = rawProse;
    if (hasFiles) {
      out = out.replaceAll(
        RegExp(r'```[a-zA-Z0-9_+-]*\s*```', multiLine: true),
        '',
      );
      out = out.replaceAll(
        RegExp(r'^\s*```[a-zA-Z0-9_+-]*\s*$', multiLine: true),
        '',
      );
    }
    return out.trim();
  }

  static ({
    String chatProseRaw,
    String? activeFilePath,
    int activeFileLines,
    Map<String, ParsedFileUpdate> files,
    int completedEndOffset,
  })
  _parseSlice(String raw, int start, {int? limit}) {
    final endLimit = limit ?? raw.length;
    final chatBuffer = StringBuffer();
    final files = <String, ParsedFileUpdate>{};
    String? activeFile;
    var activeLines = 0;
    var completedEnd = start;

    var cursor = start;
    final openTagRegex = RegExp(
      r'''<(nimo_file|nimo_edit)\s+path=(?:"([^"]+)"|'([^']+)')\s*>''',
      caseSensitive: false,
    );

    while (cursor < endLimit) {
      final match = openTagRegex
          .allMatches(raw, cursor)
          .where((m) => m.end <= endLimit)
          .firstOrNull;
      if (match == null) {
        chatBuffer.write(raw.substring(cursor, endLimit));
        break;
      }

      if (match.start > cursor) {
        chatBuffer.write(raw.substring(cursor, match.start));
      }

      final tagName = match.group(1)!.toLowerCase();
      final filePath = (match.group(2) ?? match.group(3) ?? '').trim();
      if (filePath.isEmpty) {
        cursor = match.end;
        continue;
      }
      final bodyStart = match.end;
      final closeTag = '</$tagName>';
      final closeIndex = raw.indexOf(closeTag, bodyStart);

      final op = tagName == 'nimo_edit'
          ? ParsedFileOp.searchReplace
          : ParsedFileOp.writeWhole;

      if (closeIndex == -1 || closeIndex + closeTag.length > endLimit) {
        final partialContent = _trimLeadingNewline(
          raw.substring(bodyStart, endLimit),
        );
        activeFile = filePath;
        activeLines = _countLines(partialContent);
        files[filePath] = ParsedFileUpdate(
          path: filePath,
          op: op,
          content: partialContent,
          isComplete: false,
        );
        break;
      } else {
        final fullContent = _trimOuterNewlines(
          raw.substring(bodyStart, closeIndex),
        );
        files[filePath] = ParsedFileUpdate(
          path: filePath,
          op: op,
          content: fullContent,
          isComplete: true,
        );
        cursor = closeIndex + closeTag.length;
        completedEnd = cursor;
      }
    }

    return (
      chatProseRaw: chatBuffer.toString(),
      activeFilePath: activeFile,
      activeFileLines: activeLines,
      files: files,
      completedEndOffset: completedEnd,
    );
  }

  static Map<String, String> recoverCodeFences(
    String raw, {
    required String framework,
  }) {
    final closedRegex = RegExp(
      r'```([a-zA-Z0-9_+-]*)\s*\r?\n([\s\S]*?)```',
      caseSensitive: false,
    );
    final matches = closedRegex.allMatches(raw).toList();
    final files = <String, String>{};
    var lastEnd = 0;

    for (final match in matches) {
      final language = (match.group(1) ?? '').toLowerCase();
      final body = _trimOuterNewlines(match.group(2)!);
      final preceding = raw.substring(lastEnd, match.start);
      lastEnd = match.end;
      _assignRecoveredFence(
        files: files,
        language: language,
        body: body,
        precedingText: preceding,
        framework: framework,
      );
    }

    // Recover a trailing unclosed code fence if generation stopped at maxTokens.
    if (lastEnd < raw.length) {
      final tail = raw.substring(lastEnd);
      final openMatch = RegExp(
        r'```([a-zA-Z0-9_+-]*)\s*\r?\n([\s\S]+)$',
        caseSensitive: false,
      ).firstMatch(tail);
      if (openMatch != null) {
        final language = (openMatch.group(1) ?? '').toLowerCase();
        final body = _trimOuterNewlines(openMatch.group(2)!);
        if (body.trim().length >= 12) {
          final preceding = tail.substring(0, openMatch.start);
          _assignRecoveredFence(
            files: files,
            language: language,
            body: body,
            precedingText: preceding,
            framework: framework,
          );
        }
      }
    }

    return files;
  }

  static void _assignRecoveredFence({
    required Map<String, String> files,
    required String language,
    required String body,
    required String precedingText,
    required String framework,
  }) {
    if (body.trim().isEmpty) return;

    final hintedPath = _extractPathHint(precedingText, body);
    final path =
        hintedPath ?? _defaultPathForLanguage(language, body, framework, files);
    if (path == null) return;

    files[path] = body;
  }

  static String? _extractPathHint(String precedingText, String body) {
    final pathPattern = RegExp(
      r'([a-zA-Z0-9_./-]+\.(?:html?|css|js|jsx|ts|tsx|json|dart|ya?ml|md|markdown|kt|java|xml|kts|gradle))',
      caseSensitive: false,
    );

    // Check first line of code block for explicit comment like `// lib/app.dart`
    final firstLine = body.split('\n').first.trim();
    if (firstLine.startsWith('//') ||
        firstLine.startsWith('#') ||
        firstLine.startsWith('/*') ||
        firstLine.startsWith('<!--')) {
      final m = pathPattern.firstMatch(firstLine);
      if (m != null) {
        final candidate = _normalizeHintPath(m.group(1)!);
        if (candidate != null) return candidate;
      }
    }

    // Check trailing lines immediately before the fence (e.g. `**index.html**` or `### lib/main.dart`)
    final tailLines = precedingText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final recent = tailLines.length > 2
        ? tailLines.sublist(tailLines.length - 2).join(' ')
        : tailLines.join(' ');
    final matches = pathPattern.allMatches(recent).toList();
    if (matches.isNotEmpty) {
      final candidate = _normalizeHintPath(matches.last.group(1)!);
      if (candidate != null) return candidate;
    }

    return null;
  }

  static String? _normalizeHintPath(String rawPath) {
    var clean = rawPath.trim().replaceAll('\\', '/');
    while (clean.startsWith('./')) {
      clean = clean.substring(2);
    }
    if (clean.isEmpty || clean.startsWith('/') || clean.contains('..')) {
      return null;
    }
    return clean;
  }

  static String? _defaultPathForLanguage(
    String language,
    String body,
    String framework,
    Map<String, String> existing,
  ) {
    switch (language) {
      case 'html' || 'htm':
        return 'index.html';
      case 'css':
        return switch (framework) {
          'react' => 'src/styles/styles.css',
          'next' => 'app/globals.css',
          _ => existing.containsKey('css/style.css')
              ? 'css/components.css'
              : 'css/style.css',
        };
      case 'javascript' || 'js':
        if (framework == 'react' || framework == 'next') {
          return 'src/app.js';
        }
        final lowerBody = body.toLowerCase();
        if (lowerBody.contains('localstorage') &&
            !existing.containsKey('js/models/appModel.js')) {
          return 'js/models/appModel.js';
        }
        if ((lowerBody.contains('class ') && lowerBody.contains('view')) &&
            !existing.containsKey('js/views/appView.js')) {
          return 'js/views/appView.js';
        }
        if ((lowerBody.contains('class ') && lowerBody.contains('controller')) &&
            !existing.containsKey('js/controllers/appController.js')) {
          return 'js/controllers/appController.js';
        }
        return 'js/app.js';
      case 'jsx':
        return framework == 'react' ? 'src/App.jsx' : 'app/page.jsx';
      case 'tsx' || 'typescript' || 'ts':
        return framework == 'next' ? 'app/page.tsx' : 'src/App.tsx';
      case 'json':
        return 'package.json';
      case 'dart':
        if (!existing.containsKey('lib/main.dart') ||
            RegExp(r'\bvoid\s+main\s*\(').hasMatch(body)) {
          return 'lib/main.dart';
        }
        if ((body.contains('MaterialApp') || body.contains('CupertinoApp')) &&
            !existing.containsKey('lib/app.dart')) {
          return 'lib/app.dart';
        }
        if (body.contains('Scaffold(') &&
            !existing.containsKey('lib/screens/home_screen.dart')) {
          return 'lib/screens/home_screen.dart';
        }
        var idx = 1;
        while (existing.containsKey('lib/widgets/component_$idx.dart')) {
          idx++;
        }
        return 'lib/widgets/component_$idx.dart';
      case 'yaml' || 'yml':
        return framework == 'flutter' ? 'pubspec.yaml' : 'config.yaml';
      case 'md' || 'markdown':
        return 'README.md';
      case 'kotlin' || 'kt':
        return 'app/src/main/java/com/nimo/app/MainActivity.kt';
      default:
        return null;
    }
  }

  /// Applies a `<nimo_edit>` block formatted with `<<<<<<< SEARCH`, `=======`, `>>>>>>> REPLACE`.
  /// Returns `null` if the search block does not match uniquely (triggering retry/rewrite).
  static String? applyUniqueSearchReplace({
    required String original,
    required String editBlock,
  }) {
    const searchMarker = '<<<<<<< SEARCH';
    const dividerMarker = '=======';
    const replaceMarker = '>>>>>>> REPLACE';

    final sIdx = editBlock.indexOf(searchMarker);
    final dIdx = editBlock.indexOf(dividerMarker);
    final rIdx = editBlock.indexOf(replaceMarker);
    if (sIdx == -1 ||
        dIdx == -1 ||
        rIdx == -1 ||
        !(sIdx < dIdx && dIdx < rIdx)) {
      return null;
    }

    final searchPart = _trimOuterNewlines(
      editBlock.substring(sIdx + searchMarker.length, dIdx),
    );
    final replacePart = _trimOuterNewlines(
      editBlock.substring(dIdx + dividerMarker.length, rIdx),
    );

    if (searchPart.isEmpty) return null;
    final firstMatch = original.indexOf(searchPart);
    if (firstMatch == -1) return null;
    // Enforce exact unique match
    if (original.indexOf(searchPart, firstMatch + searchPart.length) != -1) {
      return null;
    }

    return original.replaceRange(
      firstMatch,
      firstMatch + searchPart.length,
      replacePart,
    );
  }

  static String _trimLeadingNewline(String s) {
    if (s.startsWith('\r\n')) return s.substring(2);
    if (s.startsWith('\n')) return s.substring(1);
    return s;
  }

  static String _trimOuterNewlines(String s) {
    var out = _trimLeadingNewline(s);
    if (out.endsWith('\r\n')) {
      out = out.substring(0, out.length - 2);
    } else if (out.endsWith('\n')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  static int _countLines(String s) {
    if (s.isEmpty) return 0;
    return '\n'.allMatches(s).length + 1;
  }
}
