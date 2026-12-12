import '../../data/catalog/model_catalog.dart';
import '../../data/models/entities.dart';

class ValidationIssue {
  const ValidationIssue({
    required this.filePath,
    required this.message,
    this.isError = true,
  });

  final String filePath;
  final String message;
  final bool isError;
}

/// Fast (<200ms) static pre-flight validator run before WebView Preview or APK/Gradle builds.
class PreflightValidator {
  static List<ValidationIssue> validate({
    required ProjectType projectType,
    required Map<String, String> files,
  }) {
    final issues = <ValidationIssue>[];
    if (files.isEmpty) {
      issues.add(
        const ValidationIssue(
          filePath: 'project',
          message: 'Project has no source files yet.',
        ),
      );
      return issues;
    }

    if (projectType == ProjectType.web) {
      if (!files.containsKey('index.html')) {
        issues.add(
          const ValidationIssue(
            filePath: 'index.html',
            message: 'Missing entry point index.html.',
          ),
        );
      }

      for (final entry in files.entries) {
        final lower = entry.key.toLowerCase();
        if (lower.endsWith('.html')) {
          _validateHtml(entry.key, entry.value, files, issues);
        } else if (lower.endsWith('.js') || lower.endsWith('.jsx')) {
          _validateBalancedBraces(entry.key, entry.value, issues);
        }
      }
    } else if (projectType == ProjectType.androidNative) {
      _validateAndroidNative(files, issues);
    }

    return issues;
  }

  static void _validateHtml(
    String path,
    String html,
    Map<String, String> allFiles,
    List<ValidationIssue> issues,
  ) {
    final lower = html.toLowerCase();
    if (lower.contains('<script') && !lower.contains('</script>')) {
      issues.add(
        ValidationIssue(
          filePath: path,
          message: 'Unclosed <script> tag detected.',
        ),
      );
    }
    if (lower.contains('<style') && !lower.contains('</style>')) {
      issues.add(
        ValidationIssue(
          filePath: path,
          message: 'Unclosed <style> tag detected.',
        ),
      );
    }

    // Check local src/href references exist (skip /vendor/ offline assets & data:/http:)
    final refRegex = RegExp(r'(?:src|href)="([^"]+)"');
    for (final match in refRegex.allMatches(html)) {
      final ref = match.group(1)!;
      if (ref.startsWith('http://') ||
          ref.startsWith('https://') ||
          ref.startsWith('data:') ||
          ref.startsWith('#') ||
          ref.startsWith('/vendor/')) {
        if (ref.startsWith('https://') || ref.startsWith('http://')) {
          issues.add(
            ValidationIssue(
              filePath: path,
              message: 'External CDN link "$ref" is blocked offline.',
              isError: false,
            ),
          );
        }
        continue;
      }
      final cleanRef = ref.startsWith('./') ? ref.substring(2) : ref;
      if (!allFiles.containsKey(cleanRef)) {
        issues.add(
          ValidationIssue(
            filePath: path,
            message: 'Referenced local asset "$cleanRef" was not found.',
          ),
        );
      }
    }
  }

  static void _validateBalancedBraces(
    String path,
    String code,
    List<ValidationIssue> issues,
  ) {
    var braceDepth = 0;
    var inSingle = false;
    var inDouble = false;
    var inTemplate = false;
    var escaped = false;

    for (var i = 0; i < code.length; i++) {
      final c = code[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (c == '\\') {
        escaped = true;
        continue;
      }
      if (!inDouble && !inTemplate && c == '\'') {
        inSingle = !inSingle;
      } else if (!inSingle && !inTemplate && c == '"') {
        inDouble = !inDouble;
      } else if (!inSingle && !inDouble && c == '`') {
        inTemplate = !inTemplate;
      } else if (!inSingle && !inDouble && !inTemplate) {
        if (c == '{') braceDepth++;
        if (c == '}') braceDepth--;
        if (braceDepth < 0) {
          issues.add(
            ValidationIssue(
              filePath: path,
              message: 'Unexpected closing brace "}" detected.',
            ),
          );
          return;
        }
      }
    }

    if (braceDepth != 0) {
      issues.add(
        ValidationIssue(
          filePath: path,
          message: 'Unbalanced braces ("{" vs "}") in $path.',
        ),
      );
    }
  }

  static void _validateAndroidNative(
    Map<String, String> files,
    List<ValidationIssue> issues,
  ) {
    final allowPrefixes = ModelCatalog.offlineMavenAllowlist
        .map((dep) => dep.split(':').take(2).join(':'))
        .toSet();

    for (final entry in files.entries) {
      if (entry.key.endsWith('build.gradle') ||
          entry.key.endsWith('build.gradle.kts')) {
        final depRegex = RegExp(r'''implementation\s*\(?\s*["']([^"']+)["']''');
        for (final match in depRegex.allMatches(entry.value)) {
          final coord = match.group(1)!;
          final groupArtifact = coord.split(':').take(2).join(':');
          if (!allowPrefixes.contains(groupArtifact)) {
            issues.add(
              ValidationIssue(
                filePath: entry.key,
                message:
                    'Dependency "$coord" is not in the offline Maven cache allowlist.',
              ),
            );
          }
        }
      }
    }
  }
}
