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
    String? framework,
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
      if (framework == 'react') {
        if (!files.containsKey('package.json')) {
          issues.add(
            const ValidationIssue(
              filePath: 'package.json',
              message: 'Missing React package manifest package.json.',
            ),
          );
        }
        if (!files.containsKey('src/App.jsx') &&
            !files.containsKey('src/App.tsx')) {
          issues.add(
            const ValidationIssue(
              filePath: 'src/App.jsx',
              message: 'Missing React entry component.',
            ),
          );
        }
      } else if (framework == 'next') {
        if (!files.containsKey('package.json')) {
          issues.add(
            const ValidationIssue(
              filePath: 'package.json',
              message: 'Missing Next.js package manifest package.json.',
            ),
          );
        }
        if (!files.containsKey('app/page.tsx') &&
            !files.containsKey('app/page.jsx')) {
          issues.add(
            const ValidationIssue(
              filePath: 'app/page.tsx',
              message: 'Missing Next.js page entry.',
            ),
          );
        }
      } else if (!files.containsKey('index.html')) {
        issues.add(
          const ValidationIssue(
            filePath: 'index.html',
            message: 'Missing entry point index.html.',
          ),
        );
      }

      if (!files.containsKey('README.md')) {
        issues.add(
          const ValidationIssue(
            filePath: 'README.md',
            message: 'Missing project setup instructions in README.md.',
          ),
        );
      }

      for (final entry in files.entries) {
        final lower = entry.key.toLowerCase();
        if (lower.endsWith('.html')) {
          _validateHtml(entry.key, entry.value, files, issues);
        } else if (lower.endsWith('.js') || lower.endsWith('.jsx')) {
          _validateBalancedBraces(entry.key, entry.value, issues);
          _validateJsRelativeImports(entry.key, entry.value, files, issues);
        }
      }
    } else if (projectType == ProjectType.androidNative) {
      _validateAndroidNative(files, issues);
    } else if (projectType == ProjectType.flutter) {
      if (!files.containsKey('pubspec.yaml')) {
        issues.add(
          const ValidationIssue(
            filePath: 'pubspec.yaml',
            message: 'Missing Flutter package manifest pubspec.yaml.',
          ),
        );
      }
      if (!files.containsKey('lib/main.dart')) {
        issues.add(
          const ValidationIssue(
            filePath: 'lib/main.dart',
            message: 'Missing Flutter entry point lib/main.dart.',
          ),
        );
      }
      if (!files.containsKey('README.md')) {
        issues.add(
          const ValidationIssue(
            filePath: 'README.md',
            message: 'Missing project setup instructions in README.md.',
          ),
        );
      }
      _validateFlutterPackageImports(files, issues);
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
    final refRegex = RegExp(r'''(?:src|href)\s*=\s*["']([^"']+)["']''');
    for (final match in refRegex.allMatches(html)) {
      final rawRef = match.group(1)!.trim();
      if (rawRef.startsWith('http://') ||
          rawRef.startsWith('https://') ||
          rawRef.startsWith('data:') ||
          rawRef.startsWith('#') ||
          rawRef.startsWith('/vendor/')) {
        if (rawRef.startsWith('https://') || rawRef.startsWith('http://')) {
          issues.add(
            ValidationIssue(
              filePath: path,
              message: 'External CDN link "$rawRef" is blocked offline.',
              isError: false,
            ),
          );
        }
        continue;
      }
      var cleanRef = rawRef.split('?').first.split('#').first.trim();
      while (cleanRef.startsWith('./') || cleanRef.startsWith('/')) {
        cleanRef = cleanRef.startsWith('./')
            ? cleanRef.substring(2)
            : cleanRef.substring(1);
      }
      if (cleanRef.isEmpty) continue;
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

  static void _validateJsRelativeImports(
    String path,
    String code,
    Map<String, String> allFiles,
    List<ValidationIssue> issues,
  ) {
    final importRe = RegExp(
      r'''import\s+(?:[\s\S]*?\s+from\s+)?["'](\.\.?/[^"']+)["']''',
    );
    final normPath = path.replaceAll('\\', '/');
    final slash = normPath.lastIndexOf('/');
    final baseSegments = slash > 0
        ? normPath.substring(0, slash).split('/')
        : <String>[];

    for (final m in importRe.allMatches(code)) {
      final rel = m.group(1)!.split('?').first.split('#').first;
      final stack = List<String>.from(baseSegments);
      for (final seg in rel.split('/')) {
        if (seg.isEmpty || seg == '.') continue;
        if (seg == '..') {
          if (stack.isNotEmpty) stack.removeLast();
        } else {
          stack.add(seg);
        }
      }
      final resolved = stack.join('/');
      if (!allFiles.containsKey(resolved) &&
          !allFiles.containsKey('$resolved.js') &&
          !allFiles.containsKey('$resolved.jsx')) {
        issues.add(
          ValidationIssue(
            filePath: path,
            message: 'Missing JS module import "$rel" (resolved: $resolved).',
          ),
        );
      }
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

  static void _validateFlutterPackageImports(
    Map<String, String> files,
    List<ValidationIssue> issues,
  ) {
    final pubspec = files['pubspec.yaml'];
    if (pubspec == null) return;

    final nameMatch = RegExp(
      r'^\s*name\s*:\s*([a-zA-Z0-9_]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    final packageName = nameMatch?.group(1);
    if (packageName == null || packageName.isEmpty) return;

    final importRegex = RegExp(
      'import\\s+[\'"]package:$packageName/([^\'"]+)[\'"]',
    );
    for (final entry in files.entries) {
      if (!entry.key.endsWith('.dart')) continue;
      for (final match in importRegex.allMatches(entry.value)) {
        final rel = 'lib/${match.group(1)!}';
        if (!files.containsKey(rel)) {
          issues.add(
            ValidationIssue(
              filePath: entry.key,
              message: 'Missing imported Flutter file "$rel".',
              isError: false,
            ),
          );
        }
      }
    }
  }
}
