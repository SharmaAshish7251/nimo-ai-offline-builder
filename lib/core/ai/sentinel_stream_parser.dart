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

  void reset() => _rawBuffer.clear();

  StreamParseSnapshot addChunk(String chunk) {
    _rawBuffer.write(chunk);
    return parseFull(_rawBuffer.toString());
  }

  static StreamParseSnapshot parseFull(String raw) {
    final chatBuffer = StringBuffer();
    final files = <String, ParsedFileUpdate>{};
    String? activeFile;
    var activeLines = 0;

    var cursor = 0;
    final openTagRegex = RegExp(
      r'<(nimo_file|nimo_edit)\s+path="([^"]+)"\s*>',
      caseSensitive: false,
    );

    while (cursor < raw.length) {
      final match = openTagRegex.firstMatch(raw.substring(cursor));
      if (match == null) {
        chatBuffer.write(raw.substring(cursor));
        break;
      }

      // Append prose before the tag
      if (match.start > 0) {
        chatBuffer.write(raw.substring(cursor, cursor + match.start));
      }

      final tagName = match.group(1)!.toLowerCase();
      final filePath = match.group(2)!.trim();
      final bodyStart = cursor + match.end;
      final closeTag = '</$tagName>';
      final closeIndex = raw.indexOf(closeTag, bodyStart);

      final op = tagName == 'nimo_edit'
          ? ParsedFileOp.searchReplace
          : ParsedFileOp.writeWhole;

      if (closeIndex == -1) {
        // Still streaming inside this file tag
        final partialContent = _trimLeadingNewline(raw.substring(bodyStart));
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
      }
    }

    return StreamParseSnapshot(
      chatProse: chatBuffer.toString().trim(),
      activeFilePath: activeFile,
      activeFileLines: activeLines,
      files: files,
    );
  }

  static Map<String, String> recoverCodeFences(
    String raw, {
    required String framework,
  }) {
    final matches = RegExp(
      r'```(html?|css|javascript|js|jsx|tsx|typescript|ts|json|dart|yaml|md|markdown)\s*\r?\n([\s\S]*?)```',
      caseSensitive: false,
    ).allMatches(raw).toList();
    final files = <String, String>{};

    for (final match in matches) {
      final language = match.group(1)!.toLowerCase();
      final path = switch (language) {
        'html' || 'htm' => 'index.html',
        'css' => 'style.css',
        'javascript' || 'js' => 'app.js',
        'jsx' => framework == 'react' ? 'src/App.jsx' : 'app/page.jsx',
        'tsx' => framework == 'next' ? 'app/page.tsx' : 'src/App.tsx',
        'typescript' ||
        'ts' => framework == 'next' ? 'app/page.tsx' : 'src/App.tsx',
        'json' => 'package.json',
        'dart' => 'lib/main.dart',
        'yaml' => framework == 'flutter' ? 'pubspec.yaml' : 'config.yaml',
        'md' || 'markdown' => 'README.md',
        _ => null,
      };
      if (path == null) continue;

      final content = _trimOuterNewlines(match.group(2)!);
      if (content.trim().isNotEmpty) {
        files[path] = content;
      }
    }
    return files;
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
