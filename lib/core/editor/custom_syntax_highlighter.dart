import 'package:flutter/material.dart';

enum SyntaxLanguage {
  htmlXml,
  css,
  js,
  kotlin,
  java,
  json,
  gradle,
  plain;

  static SyntaxLanguage fromFileName(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.html') ||
        lower.endsWith('.htm') ||
        lower.endsWith('.xml') ||
        lower.endsWith('.svg')) {
      return SyntaxLanguage.htmlXml;
    }
    if (lower.endsWith('.css')) return SyntaxLanguage.css;
    if (lower.endsWith('.js') ||
        lower.endsWith('.jsx') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.tsx') ||
        lower.endsWith('.mjs')) {
      return SyntaxLanguage.js;
    }
    if (lower.endsWith('.kt') || lower.endsWith('.kts')) {
      return SyntaxLanguage.kotlin;
    }
    if (lower.endsWith('.java')) return SyntaxLanguage.java;
    if (lower.endsWith('.json')) return SyntaxLanguage.json;
    if (lower.endsWith('.gradle')) return SyntaxLanguage.gradle;
    return SyntaxLanguage.plain;
  }
}

enum SyntaxTokenType {
  plain,
  keyword,
  string,
  comment,
  number,
  tag,
  attribute,
  annotation,
}

class SyntaxToken {
  const SyntaxToken(this.text, this.type);

  final String text;
  final SyntaxTokenType type;
}

class SyntaxThemePalette {
  const SyntaxThemePalette({
    required this.plain,
    required this.keyword,
    required this.string,
    required this.comment,
    required this.number,
    required this.tag,
    required this.attribute,
    required this.annotation,
    required this.lineNumber,
    required this.background,
  });

  final Color plain;
  final Color keyword;
  final Color string;
  final Color comment;
  final Color number;
  final Color tag;
  final Color attribute;
  final Color annotation;
  final Color lineNumber;
  final Color background;

  static const light = SyntaxThemePalette(
    plain: Color(0xFF1E293B),
    keyword: Color(0xFF7C3AED),
    string: Color(0xFF059669),
    comment: Color(0xFF94A3B8),
    number: Color(0xFFD97706),
    tag: Color(0xFF2563EB),
    attribute: Color(0xFF0284C7),
    annotation: Color(0xFFDB2777),
    lineNumber: Color(0xFF94A3B8),
    background: Color(0xFFFFFFFF),
  );

  static const dark = SyntaxThemePalette(
    plain: Color(0xFFE2E8F0),
    keyword: Color(0xFFC084FC),
    string: Color(0xFF34D399),
    comment: Color(0xFF64748B),
    number: Color(0xFFFBBF24),
    tag: Color(0xFF60A5FA),
    attribute: Color(0xFF38BDF8),
    annotation: Color(0xFFF472B6),
    lineNumber: Color(0xFF64748B),
    background: Color(0xFF0D1322),
  );

  Color colorFor(SyntaxTokenType type) => switch (type) {
    SyntaxTokenType.plain => plain,
    SyntaxTokenType.keyword => keyword,
    SyntaxTokenType.string => string,
    SyntaxTokenType.comment => comment,
    SyntaxTokenType.number => number,
    SyntaxTokenType.tag => tag,
    SyntaxTokenType.attribute => attribute,
    SyntaxTokenType.annotation => annotation,
  };
}

class CustomSyntaxHighlighter {
  static const _jsKeywords = {
    'const', 'let', 'var', 'function', 'return', 'import', 'export', 'from',
    'default', 'if', 'else', 'for', 'while', 'switch', 'case', 'break',
    'continue', 'async', 'await', 'class', 'extends', 'new', 'this', 'try',
    'catch', 'finally', 'throw', 'typeof', 'true', 'false', 'null', 'undefined',
    'interface', 'type',
  };

  static const _kotlinKeywords = {
    'package', 'import', 'class', 'object', 'interface', 'data', 'sealed',
    'enum', 'fun', 'val', 'var', 'override', 'private', 'public', 'protected',
    'internal', 'return', 'if', 'else', 'when', 'for', 'while', 'do', 'try',
    'catch', 'finally', 'throw', 'suspend', 'companion', 'by', 'is', 'as',
    'in', 'true', 'false', 'null', 'this', 'super', 'lateinit', 'const',
  };

  static const _javaKeywords = {
    'package', 'import', 'public', 'private', 'protected', 'class', 'interface',
    'extends', 'implements', 'static', 'final', 'void', 'int', 'long', 'double',
    'boolean', 'return', 'if', 'else', 'switch', 'case', 'for', 'while', 'new',
    'try', 'catch', 'finally', 'throw', 'true', 'false', 'null', 'this', 'super',
  };

  static const _gradleKeywords = {
    'plugins', 'id', 'version', 'apply', 'android', 'defaultConfig',
    'buildTypes', 'dependencies', 'implementation', 'testImplementation',
    'compileOptions', 'kotlin', 'packaging', 'true', 'false',
  };

  static List<SyntaxToken> tokenize(String source, SyntaxLanguage language) {
    if (source.isEmpty) return const [];
    if (language == SyntaxLanguage.plain) {
      return [SyntaxToken(source, SyntaxTokenType.plain)];
    }

    final pattern = _patternFor(language);
    final keywords = _keywordsFor(language);
    final tokens = <SyntaxToken>[];
    var cursor = 0;

    for (final match in pattern.allMatches(source)) {
      if (match.start > cursor) {
        tokens.add(
          SyntaxToken(
            source.substring(cursor, match.start),
            SyntaxTokenType.plain,
          ),
        );
      }

      final text = match.group(0)!;
      final type = _classifyMatch(text, match, language, keywords);
      tokens.add(SyntaxToken(text, type));
      cursor = match.end;
    }

    if (cursor < source.length) {
      tokens.add(
        SyntaxToken(source.substring(cursor), SyntaxTokenType.plain),
      );
    }

    return tokens;
  }

  static TextSpan buildTextSpan({
    required String source,
    required SyntaxLanguage language,
    required SyntaxThemePalette palette,
    required TextStyle baseStyle,
  }) {
    final tokens = tokenize(source, language);
    return TextSpan(
      style: baseStyle.copyWith(color: palette.plain),
      children: tokens.map((token) {
        return TextSpan(
          text: token.text,
          style: baseStyle.copyWith(
            color: palette.colorFor(token.type),
            fontStyle: token.type == SyntaxTokenType.comment
                ? FontStyle.italic
                : null,
            fontWeight: token.type == SyntaxTokenType.keyword
                ? FontWeight.w600
                : null,
          ),
        );
      }).toList(),
    );
  }

  static RegExp _patternFor(SyntaxLanguage language) {
    return switch (language) {
      SyntaxLanguage.htmlXml => RegExp(
        r'<!--[\s\S]*?-->|<\/?[A-Za-z][A-Za-z0-9:-]*|\/?>|"[^"]*"|\x27[^\x27]*\x27|\b[A-Za-z_:][A-Za-z0-9_.:-]*(?==)',
      ),
      SyntaxLanguage.css => RegExp(
        r'\/\*[\s\S]*?\*\/|"[^"]*"|\x27[^\x27]*\x27|#[0-9a-fA-F]{3,8}|\b[a-z-]+(?=\s*:)|\b\d+(?:\.\d+)?(?:px|rem|em|%|vh|vw|s|ms)?\b',
      ),
      SyntaxLanguage.json => RegExp(
        r'"(?:\\.|[^"\\])*"(?=\s*:)|"(?:\\.|[^"\\])*"|\b(?:true|false|null)\b|-?\d+(?:\.\d+)?',
      ),
      _ => RegExp(
        r'\/\/[^\n]*|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\])*"|\x27(?:\\.|[^\x27\\])*\x27|`(?:\\.|[^`\\])*`|@[A-Za-z_][A-Za-z0-9_]*|\b\d+(?:\.\d+)?\b|\b[A-Za-z_][A-Za-z0-9_]*\b',
      ),
    };
  }

  static Set<String> _keywordsFor(SyntaxLanguage language) => switch (language) {
    SyntaxLanguage.js => _jsKeywords,
    SyntaxLanguage.kotlin => _kotlinKeywords,
    SyntaxLanguage.java => _javaKeywords,
    SyntaxLanguage.gradle => _gradleKeywords,
    _ => const {},
  };

  static SyntaxTokenType _classifyMatch(
    String text,
    RegExpMatch match,
    SyntaxLanguage language,
    Set<String> keywords,
  ) {
    if (language == SyntaxLanguage.htmlXml) {
      if (text.startsWith('<!--')) return SyntaxTokenType.comment;
      if (text.startsWith('<') || text == '>' || text == '/>') {
        return SyntaxTokenType.tag;
      }
      if (text.startsWith('"') || text.startsWith("'")) {
        return SyntaxTokenType.string;
      }
      return SyntaxTokenType.attribute;
    }

    if (language == SyntaxLanguage.css) {
      if (text.startsWith('/*')) return SyntaxTokenType.comment;
      if (text.startsWith('"') || text.startsWith("'")) {
        return SyntaxTokenType.string;
      }
      if (text.startsWith('#') || RegExp(r'^\d').hasMatch(text)) {
        return SyntaxTokenType.number;
      }
      return SyntaxTokenType.attribute;
    }

    if (language == SyntaxLanguage.json) {
      if (text.startsWith('"')) {
        // Distinguish keys from string values by trailing colon lookahead
        final tail = match.input.substring(match.end);
        return RegExp(r'^\s*:').hasMatch(tail)
            ? SyntaxTokenType.attribute
            : SyntaxTokenType.string;
      }
      if (text == 'true' || text == 'false' || text == 'null') {
        return SyntaxTokenType.keyword;
      }
      return SyntaxTokenType.number;
    }

    if (text.startsWith('//') || text.startsWith('/*')) {
      return SyntaxTokenType.comment;
    }
    if (text.startsWith('"') || text.startsWith("'") || text.startsWith('`')) {
      return SyntaxTokenType.string;
    }
    if (text.startsWith('@')) {
      return SyntaxTokenType.annotation;
    }
    if (RegExp(r'^\d').hasMatch(text)) {
      return SyntaxTokenType.number;
    }
    if (keywords.contains(text)) {
      return SyntaxTokenType.keyword;
    }
    return SyntaxTokenType.plain;
  }
}

/// Native Flutter TextEditingController with zero-dependency syntax highlighting.
class SyntaxHighlightingController extends TextEditingController {
  SyntaxHighlightingController({
    super.text,
    required this.language,
    required this.palette,
  });

  SyntaxLanguage language;
  SyntaxThemePalette palette;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final effectiveStyle = style ?? const TextStyle(fontFamily: 'monospace');
    return CustomSyntaxHighlighter.buildTextSpan(
      source: text,
      language: language,
      palette: palette,
      baseStyle: effectiveStyle,
    );
  }
}
