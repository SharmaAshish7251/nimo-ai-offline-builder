import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/editor/custom_syntax_highlighter.dart';

void main() {
  group('CustomSyntaxHighlighter', () {
    test('detects languages from file extensions', () {
      expect(SyntaxLanguage.fromFileName('index.html'), SyntaxLanguage.htmlXml);
      expect(SyntaxLanguage.fromFileName('styles.css'), SyntaxLanguage.css);
      expect(SyntaxLanguage.fromFileName('App.jsx'), SyntaxLanguage.js);
      expect(SyntaxLanguage.fromFileName('MainActivity.kt'), SyntaxLanguage.kotlin);
      expect(SyntaxLanguage.fromFileName('App.java'), SyntaxLanguage.java);
      expect(SyntaxLanguage.fromFileName('package.json'), SyntaxLanguage.json);
      expect(SyntaxLanguage.fromFileName('build.gradle'), SyntaxLanguage.gradle);
    });

    test('tokenizes HTML tags, attributes, and strings cleanly', () {
      final tokens = CustomSyntaxHighlighter.tokenize(
        '<button class="primary">Tap</button>',
        SyntaxLanguage.htmlXml,
      );
      expect(
        tokens.any((t) => t.type == SyntaxTokenType.tag && t.text == '<button'),
        isTrue,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.attribute && t.text == 'class',
        ),
        isTrue,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.string && t.text == '"primary"',
        ),
        isTrue,
      );
    });

    test('tokenizes Kotlin keywords, annotations, and comments', () {
      final tokens = CustomSyntaxHighlighter.tokenize(
        '@Composable fun App() { val x = 42 // comment\n}',
        SyntaxLanguage.kotlin,
      );
      expect(
        tokens.any(
          (t) =>
              t.type == SyntaxTokenType.annotation && t.text == '@Composable',
        ),
        isTrue,
      );
      expect(
        tokens.any((t) => t.type == SyntaxTokenType.keyword && t.text == 'fun'),
        isTrue,
      );
      expect(
        tokens.any((t) => t.type == SyntaxTokenType.number && t.text == '42'),
        isTrue,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.comment && t.text == '// comment',
        ),
        isTrue,
      );
    });

    test('tokenizes JSON keys vs string values and booleans', () {
      final tokens = CustomSyntaxHighlighter.tokenize(
        '{"name": "Nimo", "local": true}',
        SyntaxLanguage.json,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.attribute && t.text == '"name"',
        ),
        isTrue,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.string && t.text == '"Nimo"',
        ),
        isTrue,
      );
      expect(
        tokens.any(
          (t) => t.type == SyntaxTokenType.keyword && t.text == 'true',
        ),
        isTrue,
      );
    });
  });
}
