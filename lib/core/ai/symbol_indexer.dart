/// Extracts a compact (~150-token) symbol outline from project files so small
/// `n_ctx = 2048` 4 GB models understand the project without dumping full files.
class SymbolIndexer {
  static String buildCompactOutline(Map<String, String> files) {
    if (files.isEmpty) return '(empty project)';
    final lines = <String>[];
    final sortedPaths = files.keys.toList()..sort();

    for (final path in sortedPaths.take(12)) {
      final content = files[path] ?? '';
      final lineCount = '\n'.allMatches(content).length + 1;
      final symbols = _extractSymbols(path, content).take(8).toList();
      if (symbols.isEmpty) {
        lines.add('- $path ($lineCount lines)');
      } else {
        lines.add('- $path ($lineCount lines): ${symbols.join(", ")}');
      }
    }
    if (sortedPaths.length > 12) {
      lines.add('- ...and ${sortedPaths.length - 12} more files');
    }
    return lines.join('\n');
  }

  static List<String> _extractSymbols(String path, String content) {
    final lower = path.toLowerCase();
    final out = <String>[];

    if (lower.endsWith('.html')) {
      for (final m in RegExp(r'id=["\x27]([a-zA-Z0-9_-]+)["\x27]').allMatches(content)) {
        out.add('#${m.group(1)}');
      }
    } else if (lower.endsWith('.js') || lower.endsWith('.jsx') || lower.endsWith('.ts') || lower.endsWith('.tsx')) {
      for (final m in RegExp(r'\b(?:function|class|const)\s+([A-Za-z_][A-Za-z0-9_]*)').allMatches(content)) {
        out.add(m.group(1)!);
      }
    } else if (lower.endsWith('.dart')) {
      for (final m in RegExp(
        r'\b(?:class|enum|mixin|extension)\s+([A-Za-z_][A-Za-z0-9_]*)',
      ).allMatches(content)) {
        out.add(m.group(1)!);
      }
    } else if (lower.endsWith('.kt') || lower.endsWith('.java')) {
      for (final m in RegExp(r'\b(?:class|interface|object|fun)\s+([A-Za-z_][A-Za-z0-9_]*)').allMatches(content)) {
        out.add(m.group(1)!);
      }
    } else if (lower.endsWith('.css')) {
      for (final m in RegExp(r'\.([a-zA-Z_][a-zA-Z0-9_-]*)\s*\{').allMatches(content)) {
        out.add('.${m.group(1)}');
      }
    }
    return out.toSet().toList();
  }
}
