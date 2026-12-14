import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../core/editor/custom_syntax_highlighter.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

class CodeTab extends ConsumerStatefulWidget {
  const CodeTab({super.key});

  @override
  ConsumerState<CodeTab> createState() => _CodeTabState();
}

class _CodeTabState extends ConsumerState<CodeTab> {
  late final SyntaxHighlightingController _controller;
  bool _showDiff = false;
  bool _readOnly = true;
  String? _loadedPath;
  String? _loadedContent;
  double _baseFontSize = 13.0;

  @override
  void initState() {
    super.initState();
    _controller = SyntaxHighlightingController(
      language: SyntaxLanguage.htmlXml,
      palette: SyntaxThemePalette.light,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final themeSettings = ref.watch(themeProvider);
    final scheme = Theme.of(context).colorScheme;
    final activePath = ws.activeFilePath;
    final currentContent = activePath != null ? (ws.files[activePath] ?? '') : '';
    final isLockedByStream =
        ws.isGenerating && ws.activeStreamingFile == activePath;

    if (activePath != _loadedPath || currentContent != _loadedContent) {
      _loadedPath = activePath;
      _loadedContent = currentContent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.text != currentContent) {
          _controller.text = currentContent;
        }
      });
    }

    if (ws.files.isEmpty || activePath == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(
                FontAwesomeIcons.fileCode,
                size: 38,
                color: scheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'No code generated yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Ask Nimo AI in Chat or launch a Starter App to view and edit files here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    final brightness = Theme.of(context).brightness;
    final syntaxPalette = AppThemeBuilder.codeThemeForBrightness(brightness);
    final syntaxLang = SyntaxLanguage.fromFileName(activePath);
    _controller.language = syntaxLang;
    _controller.palette = syntaxPalette;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
          child: Row(
            children: [
              Flexible(
                child: ActionChip(
                  avatar: FaIcon(
                    _fileIconFor(activePath),
                    size: 13,
                    color: scheme.primary,
                  ),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          activePath,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const FaIcon(FontAwesomeIcons.chevronDown, size: 11),
                    ],
                  ),
                  onPressed: () => _openFilePickerSheet(context, ws),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Search files',
                icon: const FaIcon(FontAwesomeIcons.magnifyingGlass, size: 14),
                onPressed: () => _openCodeSearchSheet(context, ws),
              ),
              IconButton(
                tooltip: 'Download ZIP',
                icon: const FaIcon(FontAwesomeIcons.fileZipper, size: 14),
                onPressed: isLockedByStream
                    ? null
                    : () => ref
                          .read(workspaceProvider.notifier)
                          .downloadActiveProjectZip(),
              ),
              IconButton(
                tooltip: 'Copy file',
                icon: const FaIcon(FontAwesomeIcons.copy, size: 15),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: currentContent));
                  ref.read(toastProvider.notifier).show(
                    'Copied $activePath',
                    kind: NimoToastKind.success,
                  );
                },
              ),
              IconButton(
                tooltip: 'Undo last edit',
                icon: const FaIcon(FontAwesomeIcons.arrowRotateLeft, size: 15),
                onPressed: isLockedByStream
                    ? null
                    : () => ref
                        .read(workspaceProvider.notifier)
                        .undoActiveFile(),
              ),
              PopupMenuButton<String>(
                icon: const FaIcon(FontAwesomeIcons.ellipsisVertical, size: 15),
                onSelected: (action) => _handleOverflow(
                  action,
                  themeSettings.codeFontSize,
                ),
                itemBuilder: (ctx) => [
                  PopupMenuItem(
                    value: 'toggle_edit',
                    child: Text(
                      _readOnly ? 'Enable manual editing' : 'Switch to read-only',
                    ),
                  ),
                  PopupMenuItem(
                    value: 'toggle_diff',
                    child: Text(_showDiff ? 'Hide +/- diff view' : 'Show +/- diff view'),
                  ),
                  PopupMenuItem(
                    value: 'undo_turn',
                    enabled: !isLockedByStream,
                    child: const Text('Undo last AI turn'),
                  ),
                  const PopupMenuItem(value: 'zoom_in', child: Text('Zoom in code')),
                  const PopupMenuItem(value: 'zoom_out', child: Text('Zoom out code')),
                ],
              ),
            ],
          ),
        ),
        if (!_readOnly && !isLockedByStream)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: scheme.primaryContainer.withValues(alpha: 0.45),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Editing mode active',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () async {
                    await ref
                        .read(workspaceProvider.notifier)
                        .saveManualFileEdit(activePath, _controller.text);
                    if (!mounted) return;
                    setState(() => _readOnly = true);
                    ref.read(toastProvider.notifier).show(
                      'Saved $activePath',
                      kind: NimoToastKind.success,
                    );
                  },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        Expanded(
          child: _showDiff
              ? _InlineDiffView(
                  previous: ws.previousFiles[activePath] ?? '',
                  current: currentContent,
                  fontSize: themeSettings.codeFontSize,
                )
              : GestureDetector(
                  onScaleStart: (_) => _baseFontSize = themeSettings.codeFontSize,
                  onScaleUpdate: (details) {
                    if (details.pointerCount >= 2) {
                      ref
                          .read(themeProvider.notifier)
                          .setCodeFontSize(_baseFontSize * details.scale);
                    }
                  },
                  child: _readOnly || isLockedByStream
                      ? _VirtualizedCodeViewer(
                          source: currentContent,
                          language: syntaxLang,
                          palette: syntaxPalette,
                          fontSize: themeSettings.codeFontSize,
                        )
                      : Container(
                          color: syntaxPalette.background,
                          padding: const EdgeInsets.all(12),
                          child: TextField(
                            controller: _controller,
                            maxLines: null,
                            expands: true,
                            keyboardType: TextInputType.multiline,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: themeSettings.codeFontSize,
                              height: 1.45,
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              filled: false,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ),
                ),
        ),
      ],
    );
  }

  FaIconData _fileIconFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.html')) return FontAwesomeIcons.html5;
    if (lower.endsWith('.css')) return FontAwesomeIcons.css3Alt;
    if (lower.endsWith('.js') || lower.endsWith('.jsx')) {
      return FontAwesomeIcons.js;
    }
    if (lower.endsWith('.kt') || lower.endsWith('.java')) {
      return FontAwesomeIcons.android;
    }
    return FontAwesomeIcons.fileCode;
  }

  void _handleOverflow(String action, double currentSize) {
    switch (action) {
      case 'toggle_edit':
        setState(() {
          _showDiff = false;
          _readOnly = !_readOnly;
        });
      case 'toggle_diff':
        setState(() => _showDiff = !_showDiff);
      case 'undo_turn':
        ref.read(workspaceProvider.notifier).undoLastAiTurn();
      case 'zoom_in':
        ref.read(themeProvider.notifier).setCodeFontSize(currentSize + 1.5);
      case 'zoom_out':
        ref.read(themeProvider.notifier).setCodeFontSize(currentSize - 1.5);
    }
  }

  Future<void> _openFilePickerSheet(
    BuildContext context,
    WorkspaceState ws,
  ) async {
    final files = ws.files.keys.toList()..sort();
    final grouped = <String, List<String>>{};
    for (final path in files) {
      final slash = path.lastIndexOf('/');
      final folder = slash > 0 ? path.substring(0, slash) : '(root)';
      grouped.putIfAbsent(folder, () => []).add(path);
    }
    final folders = grouped.keys.toList()
      ..sort((a, b) {
        if (a == '(root)') return -1;
        if (b == '(root)') return 1;
        return a.compareTo(b);
      });

    final rows = <_PickerRow>[];
    for (final folder in folders) {
      if (folders.length > 1 || folder != '(root)') {
        rows.add(_PickerRow.header(folder));
      }
      for (final path in grouped[folder]!) {
        rows.add(_PickerRow.file(path));
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      'Project Files (${files.length})',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _promptCreateFile();
                      },
                      icon: const FaIcon(FontAwesomeIcons.plus, size: 13),
                      label: const Text('New File'),
                    ),
                  ],
                ),
                const Divider(),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final row = rows[i];
                      if (row.isHeader) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                          child: Row(
                            children: [
                              FaIcon(
                                FontAwesomeIcons.folderOpen,
                                size: 12,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                row.value,
                                style: Theme.of(ctx).textTheme.labelSmall
                                    ?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ],
                          ),
                        );
                      }
                      final path = row.value;
                      final selected = path == ws.activeFilePath;
                      final slash = path.lastIndexOf('/');
                      final displayName =
                          slash > 0 ? path.substring(slash + 1) : path;
                      return ListTile(
                        dense: true,
                        leading: FaIcon(_fileIconFor(path), size: 16),
                        title: Text(
                          displayName,
                          style: TextStyle(
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                        subtitle: slash > 0
                            ? Text(
                                path,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx).textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              )
                            : null,
                        trailing: files.length > 1
                            ? IconButton(
                                icon: const FaIcon(
                                  FontAwesomeIcons.trash,
                                  size: 13,
                                ),
                                onPressed: () async {
                                  Navigator.of(ctx).pop();
                                  final ok = await showConfirmPopup(
                                    context: context,
                                    title: 'Delete $path?',
                                    message:
                                        'A checkpoint will be saved so you can undo later.',
                                    confirmLabel: 'Delete',
                                    destructive: true,
                                  );
                                  if (ok) {
                                    await ref
                                        .read(workspaceProvider.notifier)
                                        .deleteProjectFile(path);
                                  }
                                },
                              )
                            : null,
                        onTap: () {
                          ref
                              .read(workspaceProvider.notifier)
                              .setActiveFile(path);
                          Navigator.of(ctx).pop();
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openCodeSearchSheet(
    BuildContext context,
    WorkspaceState ws,
  ) async {
    var query = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final q = query.trim().toLowerCase();
            final matches = <({String path, int lineNumber, String preview})>[];
            if (q.isNotEmpty) {
              final sortedPaths = ws.files.keys.toList()..sort();
              for (final path in sortedPaths) {
                final lines = (ws.files[path] ?? '').split('\n');
                for (var i = 0; i < lines.length; i++) {
                  if (lines[i].toLowerCase().contains(q) ||
                      path.toLowerCase().contains(q)) {
                    matches.add((
                      path: path,
                      lineNumber: i + 1,
                      preview: lines[i].trim(),
                    ));
                    if (matches.length >= 60) break;
                  }
                }
                if (matches.length >= 60) break;
              }
            }
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  10,
                  16,
                  16 + MediaQuery.of(ctx).viewInsets.bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      autofocus: true,
                      onChanged: (v) => setModalState(() => query = v),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'Search across project files',
                        hintText: 'Function, CSS class, variable, or file name',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: q.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(20),
                                child: Text('Type to search code across all MVC folders.'),
                              ),
                            )
                          : matches.isEmpty
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(20),
                                child: Text('No matches found.'),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: matches.length,
                              itemBuilder: (_, i) {
                                final m = matches[i];
                                return ListTile(
                                  dense: true,
                                  title: Text(
                                    '${m.path}:${m.lineNumber}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  subtitle: Text(
                                    m.preview,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11.5,
                                    ),
                                  ),
                                  onTap: () {
                                    ref
                                        .read(workspaceProvider.notifier)
                                        .setActiveFile(m.path);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _promptCreateFile() async {
    final controller = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New File'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            hintText: 'e.g. css/style.css or js/models/appModel.js',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (created != null && created.isNotEmpty) {
      await ref.read(workspaceProvider.notifier).createNewFile(created);
    }
  }
}

/// Virtualized 60fps read-only code viewer that only tokenizes visible lines.
class _VirtualizedCodeViewer extends StatelessWidget {
  const _VirtualizedCodeViewer({
    required this.source,
    required this.language,
    required this.palette,
    required this.fontSize,
  });

  final String source;
  final SyntaxLanguage language;
  final SyntaxThemePalette palette;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final lines = source.split('\n');
    final gutterWidth = '${lines.length}'.length * 9.5 + 16;
    final baseStyle = TextStyle(
      fontFamily: 'monospace',
      fontSize: fontSize,
      height: 1.45,
    );

    return Container(
      color: palette.background,
      child: SelectionArea(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 10),
          itemCount: lines.length,
          itemBuilder: (_, index) {
            final line = lines[index];
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: gutterWidth,
                      child: Text(
                        '${index + 1}',
                        textAlign: TextAlign.right,
                        style: baseStyle.copyWith(color: palette.lineNumber),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text.rich(
                      CustomSyntaxHighlighter.buildTextSpan(
                        source: line,
                        language: language,
                        palette: palette,
                        baseStyle: baseStyle,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _InlineDiffView extends StatelessWidget {
  const _InlineDiffView({
    required this.previous,
    required this.current,
    required this.fontSize,
  });

  final String previous;
  final String current;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final oldLines = previous.split('\n');
    final newLines = current.split('\n');
    final oldSet = oldLines.toSet();
    final newSet = newLines.toSet();

    final rows = <({String prefix, String text, Color? bg})>[];
    for (final line in oldLines) {
      if (!newSet.contains(line) && line.isNotEmpty) {
        rows.add((
          prefix: '-',
          text: line,
          bg: const Color(0x24EF4444),
        ));
      }
    }
    for (final line in newLines) {
      final isAdded = !oldSet.contains(line) && previous.isNotEmpty;
      rows.add((
        prefix: isAdded ? '+' : ' ',
        text: line,
        bg: isAdded ? const Color(0x2622C55E) : null,
      ));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: rows.length,
      itemBuilder: (_, index) {
        final row = rows[index];
        return Container(
          color: row.bg,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Text(
            '${row.prefix} ${row.text}',
            style: TextStyle(fontFamily: 'monospace', fontSize: fontSize),
          ),
        );
      },
    );
  }
}

class _PickerRow {
  const _PickerRow._(this.isHeader, this.value);

  const _PickerRow.header(String folder) : this._(true, folder);
  const _PickerRow.file(String path) : this._(false, path);

  final bool isHeader;
  final String value;
}
