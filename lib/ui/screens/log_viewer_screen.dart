import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/app_logger.dart';
import '../../core/services/native_bridge.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

class LogViewerScreen extends ConsumerStatefulWidget {
  const LogViewerScreen({super.key});

  @override
  ConsumerState<LogViewerScreen> createState() => _LogViewerScreenState();
}

class _LogViewerScreenState extends ConsumerState<LogViewerScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  LogLevel? _levelFilter;
  LogCategory? _categoryFilter;
  bool _newestFirst = true;
  String _query = '';
  int? _expandedId;

  @override
  void initState() {
    super.initState();
    NativeBridge.instance.syncNativeLogs();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<LogEntry> _applyFilters(List<LogEntry> raw) {
    final q = _query.trim().toLowerCase();
    final filtered = raw.where((entry) {
      if (_levelFilter != null && entry.level != _levelFilter) return false;
      if (_categoryFilter != null && entry.category != _categoryFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      return entry.message.toLowerCase().contains(q) ||
          entry.source.toLowerCase().contains(q) ||
          entry.category.label.toLowerCase().contains(q) ||
          (entry.detail?.toLowerCase().contains(q) ?? false);
    }).toList();

    if (_newestFirst) {
      return filtered.reversed.toList();
    }
    return filtered;
  }

  Future<void> _runDiagnostics() async {
    await NativeBridge.instance.syncNativeLogs();
    final status = await NativeBridge.instance.getServiceStatus();
    final profile = ref.read(deviceProfileProvider);
    final models = ref.read(modelsProvider);
    final active = models.where((m) => m.isActive).firstOrNull;
    final path = active?.localPath;
    final exists = path != null && path.isNotEmpty && File(path).existsSync();
    final bytes = exists ? File(path).lengthSync() : 0;

    AppLogger.instance.info(
      LogCategory.system,
      'Diagnostics',
      'RAM=${profile.totalRamMb}MB (${profile.tier.name}), nativeAvailable=${status?['nativeAvailable']}, modelLoaded=${status?['modelLoaded']}, serviceRunning=${status?['isRunning']}',
      detail: active == null
          ? 'No active model selected.'
          : 'active=${active.displayName}, path=$path, exists=$exists, size=$bytes bytes',
    );
  }

  Future<void> _copyLogs(List<LogEntry> visible) async {
    final text = AppLogger.instance.exportPlainText(subset: visible);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ref.read(toastProvider.notifier).show(
      'Copied ${visible.length} log entries to clipboard',
      kind: NimoToastKind.success,
    );
  }

  Future<void> _shareLogs(List<LogEntry> visible) async {
    try {
      final dir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final file = File(p.join(dir.path, 'nimo_ai_logs_$ts.log'));
      await file.writeAsString(
        AppLogger.instance.exportPlainText(subset: visible),
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          subject: 'Nimo AI Diagnostic Logs',
        ),
      );
    } catch (e) {
      AppLogger.instance.error(
        LogCategory.system,
        'LogExport',
        'Failed to export log file: $e',
      );
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showConfirmPopup(
      context: context,
      title: 'Clear all logs?',
      message: 'This clears the current Flutter and native ring-buffer logs.',
      confirmLabel: 'Clear',
      destructive: true,
    );
    if (!ok) return;
    AppLogger.instance.clear();
    await NativeBridge.instance.clearNativeLogs();
  }

  Color _levelColor(LogLevel level, ColorScheme scheme) {
    return switch (level) {
      LogLevel.error => scheme.error,
      LogLevel.warn => Colors.amber.shade700,
      LogLevel.info => scheme.primary,
      LogLevel.debug => scheme.onSurfaceVariant,
    };
  }

  @override
  Widget build(BuildContext context) {
    final asyncLogs = ref.watch(logsProvider);
    final entries = asyncLogs.value ?? AppLogger.instance.entries;
    final visible = _applyFilters(entries);
    final scheme = Theme.of(context).colorScheme;
    final errCount = entries.where((e) => e.level == LogLevel.error).length;
    final warnCount = entries.where((e) => e.level == LogLevel.warn).length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'System Logs',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            Text(
              '${visible.length} shown • $errCount errors • $warnCount warnings',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Run Diagnostics Snapshot',
            icon: const FaIcon(FontAwesomeIcons.stethoscope, size: 16),
            onPressed: _runDiagnostics,
          ),
          IconButton(
            tooltip: _newestFirst ? 'Newest first' : 'Oldest first',
            icon: FaIcon(
              _newestFirst
                  ? FontAwesomeIcons.arrowDownShortWide
                  : FontAwesomeIcons.arrowUpWideShort,
              size: 16,
            ),
            onPressed: () => setState(() => _newestFirst = !_newestFirst),
          ),
          IconButton(
            tooltip: 'Copy Filtered Logs',
            icon: const FaIcon(FontAwesomeIcons.copy, size: 16),
            onPressed: () => _copyLogs(visible),
          ),
          IconButton(
            tooltip: 'Share .log File',
            icon: const FaIcon(FontAwesomeIcons.shareNodes, size: 16),
            onPressed: () => _shareLogs(visible),
          ),
          IconButton(
            tooltip: 'Clear Logs',
            icon: const FaIcon(FontAwesomeIcons.trashCan, size: 16),
            onPressed: _confirmClear,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Search logs, errors, models, native bridge…',
                prefixIcon: const Padding(
                  padding: EdgeInsets.all(12),
                  child: FaIcon(FontAwesomeIcons.magnifyingGlass, size: 14),
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const FaIcon(FontAwesomeIcons.xmark, size: 14),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                FilterChip(
                  label: Text('All (${entries.length})'),
                  selected: _levelFilter == null,
                  onSelected: (_) => setState(() => _levelFilter = null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('Errors ($errCount)'),
                  selected: _levelFilter == LogLevel.error,
                  onSelected: (sel) => setState(
                    () => _levelFilter = sel ? LogLevel.error : null,
                  ),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('Warn ($warnCount)'),
                  selected: _levelFilter == LogLevel.warn,
                  onSelected: (sel) => setState(
                    () => _levelFilter = sel ? LogLevel.warn : null,
                  ),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Info'),
                  selected: _levelFilter == LogLevel.info,
                  onSelected: (sel) => setState(
                    () => _levelFilter = sel ? LogLevel.info : null,
                  ),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: const Text('Debug'),
                  selected: _levelFilter == LogLevel.debug,
                  onSelected: (sel) => setState(
                    () => _levelFilter = sel ? LogLevel.debug : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                ChoiceChip(
                  label: const Text('All Sources'),
                  selected: _categoryFilter == null,
                  onSelected: (_) => setState(() => _categoryFilter = null),
                ),
                for (final cat in LogCategory.values) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(cat.label),
                    selected: _categoryFilter == cat,
                    onSelected: (sel) => setState(
                      () => _categoryFilter = sel ? cat : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 12),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FaIcon(
                          FontAwesomeIcons.terminal,
                          size: 28,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'No matching logs yet.',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _runDiagnostics,
                          icon: const FaIcon(
                            FontAwesomeIcons.stethoscope,
                            size: 14,
                          ),
                          label: const Text('Capture Diagnostics Now'),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (ctx, idx) {
                      final entry = visible[idx];
                      final color = _levelColor(entry.level, scheme);
                      final hasDetail =
                          entry.detail != null && entry.detail!.trim().isNotEmpty;
                      final isExpanded = _expandedId == entry.id;

                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: hasDetail
                            ? () => setState(
                                () => _expandedId = isExpanded ? null : entry.id,
                              )
                            : null,
                        onLongPress: () async {
                          await Clipboard.setData(
                            ClipboardData(text: entry.toLine()),
                          );
                          if (!mounted) return;
                          ref.read(toastProvider.notifier).show(
                            'Log entry copied',
                            kind: NimoToastKind.info,
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: entry.level == LogLevel.error
                                ? scheme.errorContainer.withValues(alpha: 0.28)
                                : scheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: color.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      entry.level.tag,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    entry.formattedTimestamp,
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 10,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '${entry.category.label}/${entry.source}',
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (hasDetail)
                                    FaIcon(
                                      isExpanded
                                          ? FontAwesomeIcons.chevronUp
                                          : FontAwesomeIcons.chevronDown,
                                      size: 11,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              SelectableText(
                                entry.message,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                              if (hasDetail && isExpanded) ...[
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest
                                        .withValues(alpha: 0.55),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: SelectableText(
                                    entry.detail!.trim(),
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 11,
                                      height: 1.35,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
