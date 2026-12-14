import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../core/editor/custom_syntax_highlighter.dart';

/// Renders assistant responses with Markdown headings, lists, blockquotes,
/// inline formatting (`**bold**`, `*italic*`, `` `code` ``), and
/// syntax-highlighted fenced code blocks with per-block copy buttons.
class MarkdownMessageView extends StatelessWidget {
  const MarkdownMessageView({
    super.key,
    required this.content,
    required this.isStreaming,
    this.textStyle,
  });

  final String content;
  final bool isStreaming;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(content);
    if (blocks.isEmpty) {
      return SelectableText(
        isStreaming ? '▌' : '',
        style: textStyle ?? const TextStyle(fontSize: 15, height: 1.45),
      );
    }

    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final isLast = i == blocks.length - 1;
      if (block is _CodeBlock) {
        children.add(
          _CodeBlockCard(
            language: block.language,
            code: isLast && isStreaming ? '${block.code} ▌' : block.code,
          ),
        );
      } else if (block is _ProseBlock) {
        children.add(
          _ProseSegment(
            lines: block.lines,
            appendCursor: isLast && isStreaming,
            baseStyle:
                textStyle ??
                TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
          ),
        );
      }
      if (!isLast) {
        children.add(const SizedBox(height: 8));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  List<_MdBlock> _parseBlocks(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final blocks = <_MdBlock>[];
    final proseBuffer = <String>[];
    final codeBuffer = <String>[];
    var inCode = false;
    var codeLang = '';

    void flushProse() {
      // Trim trailing/leading blank lines inside prose blocks cleanly.
      while (proseBuffer.isNotEmpty && proseBuffer.first.trim().isEmpty) {
        proseBuffer.removeAt(0);
      }
      while (proseBuffer.isNotEmpty && proseBuffer.last.trim().isEmpty) {
        proseBuffer.removeLast();
      }
      if (proseBuffer.isNotEmpty) {
        blocks.add(_ProseBlock(List<String>.from(proseBuffer)));
        proseBuffer.clear();
      }
    }

    for (final line in lines) {
      final trimmed = line.trimLeft();
      if (trimmed.startsWith('```')) {
        if (!inCode) {
          flushProse();
          inCode = true;
          codeLang = trimmed.substring(3).trim();
          codeBuffer.clear();
        } else {
          blocks.add(_CodeBlock(codeLang, codeBuffer.join('\n')));
          codeBuffer.clear();
          inCode = false;
          codeLang = '';
        }
        continue;
      }

      if (inCode) {
        codeBuffer.add(line);
      } else {
        proseBuffer.add(line);
      }
    }

    if (inCode) {
      blocks.add(_CodeBlock(codeLang, codeBuffer.join('\n')));
    } else {
      flushProse();
    }

    return blocks;
  }
}

sealed class _MdBlock {}

class _ProseBlock extends _MdBlock {
  _ProseBlock(this.lines);
  final List<String> lines;
}

class _CodeBlock extends _MdBlock {
  _CodeBlock(this.language, this.code);
  final String language;
  final String code;
}

class _ProseSegment extends StatelessWidget {
  const _ProseSegment({
    required this.lines,
    required this.appendCursor,
    required this.baseStyle,
  });

  final List<String> lines;
  final bool appendCursor;
  final TextStyle baseStyle;

  static final _orderedRe = RegExp(r'^(\d+)\.\s+(.*)$');
  static final _headingRe = RegExp(r'^(#{1,4})\s+(.*)$');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final widgets = <Widget>[];

    for (var i = 0; i < lines.length; i++) {
      final rawLine = lines[i];
      final trimmed = rawLine.trim();
      final isLastLine = i == lines.length - 1;
      final lineText = (isLastLine && appendCursor) ? '$rawLine ▌' : rawLine;

      if (trimmed.isEmpty) {
        widgets.add(const SizedBox(height: 6));
        continue;
      }

      if (trimmed == '---' || trimmed == '***' || trimmed == '___') {
        widgets.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
        );
        continue;
      }

      final headingMatch = _headingRe.firstMatch(trimmed);
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final headingBody =
            (isLastLine && appendCursor)
                ? '${headingMatch.group(2)!} ▌'
                : headingMatch.group(2)!;
        final headingSize = switch (level) {
          1 => 19.0,
          2 => 17.0,
          3 => 15.5,
          _ => 15.0,
        };
        widgets.add(
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6, bottom: 3),
            child: SelectableText.rich(
              TextSpan(
                children: _parseInlineSpans(
                  headingBody,
                  baseStyle.copyWith(
                    fontSize: headingSize,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                  scheme,
                ),
              ),
            ),
          ),
        );
        continue;
      }

      if (trimmed.startsWith('> ')) {
        final quoteText =
            (isLastLine && appendCursor)
                ? '${trimmed.substring(2)} ▌'
                : trimmed.substring(2);
        widgets.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: const EdgeInsets.fromLTRB(10, 4, 8, 4),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: scheme.primary, width: 3),
              ),
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: const BorderRadius.only(
                topRight: Radius.circular(6),
                bottomRight: Radius.circular(6),
              ),
            ),
            child: SelectableText.rich(
              TextSpan(
                children: _parseInlineSpans(
                  quoteText,
                  baseStyle.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
                  scheme,
                ),
              ),
            ),
          ),
        );
        continue;
      }

      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        final itemBody =
            (isLastLine && appendCursor)
                ? '${trimmed.substring(2)} ▌'
                : trimmed.substring(2);
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '•  ',
                  style: baseStyle.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Expanded(
                  child: SelectableText.rich(
                    TextSpan(
                      children: _parseInlineSpans(itemBody, baseStyle, scheme),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      final ordMatch = _orderedRe.firstMatch(trimmed);
      if (ordMatch != null) {
        final number = ordMatch.group(1)!;
        final itemBody =
            (isLastLine && appendCursor)
                ? '${ordMatch.group(2)!} ▌'
                : ordMatch.group(2)!;
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$number. ',
                  style: baseStyle.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Expanded(
                  child: SelectableText.rich(
                    TextSpan(
                      children: _parseInlineSpans(itemBody, baseStyle, scheme),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: SelectableText.rich(
            TextSpan(
              children: _parseInlineSpans(lineText, baseStyle, scheme),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  List<InlineSpan> _parseInlineSpans(
    String text,
    TextStyle base,
    ColorScheme scheme,
  ) {
    final tokenPattern = RegExp(
      r'(`[^`]+`|\*\*[^*]+\*\*|__[^_]+__|\*[^*\n]+\*)',
    );
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final match in tokenPattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start), style: base));
      }
      final token = match.group(0)!;
      if (token.startsWith('`') && token.endsWith('`') && token.length >= 2) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? 15) * 0.88,
              backgroundColor: scheme.surfaceContainerHighest,
              color: scheme.primary,
            ),
          ),
        );
      } else if ((token.startsWith('**') && token.endsWith('**')) ||
          (token.startsWith('__') && token.endsWith('__'))) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (token.startsWith('*') && token.endsWith('*') && token.length >= 2) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      } else {
        spans.add(TextSpan(text: token, style: base));
      }
      cursor = match.end;
    }

    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: base));
    }
    return spans;
  }
}

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({required this.language, required this.code});

  final String language;
  final String code;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  bool _copied = false;

  SyntaxLanguage _resolveLanguage(String langTag) {
    final normalized = langTag.trim().toLowerCase();
    return switch (normalized) {
      'html' || 'htm' || 'xml' || 'svg' => SyntaxLanguage.htmlXml,
      'css' || 'scss' => SyntaxLanguage.css,
      'js' ||
      'javascript' ||
      'jsx' ||
      'ts' ||
      'typescript' ||
      'tsx' => SyntaxLanguage.js,
      'kt' || 'kotlin' || 'dart' => SyntaxLanguage.kotlin,
      'java' => SyntaxLanguage.java,
      'json' => SyntaxLanguage.json,
      'gradle' => SyntaxLanguage.gradle,
      _ => SyntaxLanguage.fromFileName('file.$normalized'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final palette = isDark ? SyntaxThemePalette.dark : SyntaxThemePalette.light;
    final syntaxLang = _resolveLanguage(widget.language);
    final tokens = CustomSyntaxHighlighter.tokenize(widget.code, syntaxLang);
    final label = widget.language.isEmpty ? 'code' : widget.language;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(11),
              ),
              border: Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: widget.code));
                    if (!mounted) return;
                    setState(() => _copied = true);
                    Future.delayed(const Duration(seconds: 2), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FaIcon(
                          _copied
                              ? FontAwesomeIcons.check
                              : FontAwesomeIcons.copy,
                          size: 11,
                          color: _copied
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _copied
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText.rich(
              TextSpan(
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12.5,
                  height: 1.45,
                ),
                children: [
                  for (final token in tokens)
                    TextSpan(
                      text: token.text,
                      style: TextStyle(color: palette.colorFor(token.type)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
