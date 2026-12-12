import 'dart:io';

import 'package:path/path.dart' as p;

class PathSecurityException implements Exception {
  const PathSecurityException(this.message);
  final String message;

  @override
  String toString() => 'PathSecurityException: $message';
}

class PathGuard {
  /// Canonicalizes [relativePath] inside [projectRoot] and throws if it escapes
  /// via `..`, URL-encoded `..`, absolute paths, Windows drive letters, or symlinks.
  static File resolveSafeFile({
    required String projectRoot,
    required String relativePath,
  }) {
    final decoded = _decodeSafe(relativePath).trim();
    if (decoded.isEmpty) {
      throw const PathSecurityException('Empty path is not allowed.');
    }

    final normalizedInput = decoded.replaceAll('\\', '/');
    if (normalizedInput.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(normalizedInput)) {
      throw PathSecurityException('Absolute path rejected: $relativePath');
    }

    final segments = normalizedInput
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty ||
        segments.any((s) => s == '..' || s == '.' || s.contains('\u0000'))) {
      throw PathSecurityException('Traversal segment rejected: $relativePath');
    }

    final rootDir = Directory(projectRoot);
    final rootCanonical = _canonicalizeExistingRoot(rootDir);
    final targetPath = p.normalize(p.joinAll([rootCanonical, ...segments]));

    if (!_isStrictlyInside(rootCanonical, targetPath)) {
      throw PathSecurityException('Escaped project root: $relativePath');
    }

    // Reject symlinks anywhere along existing ancestor directories or target file
    var probe = rootCanonical;
    for (final segment in segments) {
      probe = p.join(probe, segment);
      final type = FileSystemEntity.typeSync(probe, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw PathSecurityException('Symlink rejected: $relativePath');
      }
    }

    return File(targetPath);
  }

  static String sanitizeRelativeRoute(String rawRequestPath) {
    final withoutQuery = rawRequestPath.split('?').first.split('#').first;
    final decoded = _decodeSafe(withoutQuery);
    final trimmed = decoded.startsWith('/') ? decoded.substring(1) : decoded;
    return trimmed.isEmpty ? 'index.html' : trimmed;
  }

  static String _decodeSafe(String input) {
    try {
      return Uri.decodeFull(input);
    } catch (_) {
      return input;
    }
  }

  static String _canonicalizeExistingRoot(Directory dir) {
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return p.normalize(dir.resolveSymbolicLinksSync());
  }

  static bool _isStrictlyInside(String rootCanonical, String candidate) {
    final sep = p.separator;
    final normalizedRoot = rootCanonical.endsWith(sep)
        ? rootCanonical
        : '$rootCanonical$sep';
    return candidate.startsWith(normalizedRoot);
  }
}
