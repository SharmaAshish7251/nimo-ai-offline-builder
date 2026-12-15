import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/notifications_service.dart';
import '../../data/catalog/model_catalog.dart';
import '../../data/db/app_database.dart';
import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../screens/log_viewer_screen.dart';
import '../sheets/history_cleaner_screens.dart';
import '../sheets/integrations_sheet.dart';
import '../sheets/memory_manager_sheet.dart';
import '../sheets/model_manager_sheet.dart';
import '../sheets/skills_manager_sheet.dart';
import '../tabs/chat_tab.dart';
import '../tabs/code_tab.dart';
import '../tabs/preview_tab.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

class WorkspaceShell extends ConsumerStatefulWidget {
  const WorkspaceShell({super.key});

  @override
  ConsumerState<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends ConsumerState<WorkspaceShell> {
  bool _checkedDefaultModelPrompt = false;

  @override
  void initState() {
    super.initState();
    _scheduleDefaultModelCheck();
  }

  Future<void> _scheduleDefaultModelCheck() async {
    try {
      final saved = await AppDatabase.instance.loadModelStates();
      final hasAnyDownloaded = saved.values.any(
        (m) => m.localPath != null && m.localPath!.isNotEmpty,
      );
      if (!mounted || hasAnyDownloaded || _checkedDefaultModelPrompt) return;
      _checkedDefaultModelPrompt = true;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final models = ref.read(modelsProvider);
        if (models.any((m) => m.isDownloaded || m.isDownloading)) return;
        final profile = ref.read(deviceProfileProvider);
        final recommended = ModelCatalog.recommendedForTier(profile.tier);
        final ramGb = (profile.totalRamMb / 1024).round();

        final action = await showDownloadDefaultModelPopup(
          context: context,
          modelName: recommended.displayName,
          modelSize: recommended.sizeReadable,
          deviceRamLabel: '${ramGb}GB RAM',
        );
        if (!mounted) return;

        switch (action) {
          case DefaultModelPromptAction.pullRecommended:
            final prompted = await NotificationsService.instance
                .hasPromptedPermission();
            if (!prompted && mounted) {
              final allow = await showPrePermissionPopup(
                context: context,
                title: 'Notify when model finishes?',
                message:
                    'Allow notifications so Nimo AI alerts you when ${recommended.displayName} is ready.',
                allowLabel: 'Allow',
              );
              if (allow) {
                await NotificationsService.instance
                    .requestSystemNotificationPermission();
              } else {
                await NotificationsService.instance.markPermissionPrompted();
              }
            }
            await ref.read(modelsProvider.notifier).startDownload(recommended);
          case DefaultModelPromptAction.browseAll:
            await showModelManagerSheet(context, ref);
          case DefaultModelPromptAction.later:
            break;
        }
      });
    } catch (_) {
      // Ignore SQLite unavailability in isolated widget tests
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final models = ref.watch(modelsProvider);
    final customProviders = ref.watch(customProvidersProvider);
    final runtimeStatus = ref.watch(modelRuntimeStatusProvider);
    final strings = ref.watch(stringsProvider);
    final inbox = ref.watch(inboxProvider);
    final toast = ref.watch(toastProvider);
    final logEntries = ref.watch(logsProvider).value ?? const [];

    final activeCustom = customProviders.where((p) => p.isActive).firstOrNull;
    final activeModel = models
        .where((m) => m.isActive && m.isDownloaded)
        .firstOrNull;
    final downloading = models.where((m) => m.isDownloading).firstOrNull;
    final unreadInbox = inbox.where((i) => !i.isRead).length;
    final errorLogsCount = logEntries
        .where((e) => e.level.name == 'error')
        .length;
    final scheme = Theme.of(context).colorScheme;
    final statusColor = downloading != null
        ? scheme.primary
        : activeCustom != null
        ? (activeCustom.isLocalNetworkEndpoint
              ? Colors.green
              : Colors.lightBlue)
        : activeModel != null
        ? (runtimeStatus.modelLoaded
              ? Colors.green
              : runtimeStatus.fileExistsOnDisk
              ? Colors.amber
              : scheme.error)
        : scheme.outline;

    String chipLabel() {
      if (downloading != null) {
        return '${(downloading.downloadProgress * 100).toStringAsFixed(0)}%';
      }
      if (activeCustom != null) {
        final shortModel = activeCustom.modelId.split('/').last;
        return shortModel.length > 18 ? activeCustom.label : shortModel;
      }
      if (activeModel != null) {
        return activeModel.displayName.split(' ').take(2).join(' ');
      }
      return 'Get Model';
    }

    final isBuilderSection = ws.workspaceSection == WorkspaceSection.builder;

    return NimoToastOverlay(
      toast: toast,
      onDismiss: () => ref.read(toastProvider.notifier).dismiss(),
      child: Scaffold(
        drawer: _AppDrawer(
          projects: ws.projects,
          activeProjectId: ws.activeProject?.id,
          workspaceSection: ws.workspaceSection,
          unreadInboxCount: unreadInbox,
          errorLogsCount: errorLogsCount,
        ),
        appBar: AppBar(
          leading: Builder(
            builder: (ctx) => IconButton(
              tooltip: 'Menu',
              icon: const FaIcon(FontAwesomeIcons.bars, size: 18),
              onPressed: () => Scaffold.of(ctx).openDrawer(),
            ),
          ),
          titleSpacing: 4,
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                strings.appName,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: isBuilderSection
                      ? scheme.primaryContainer
                      : scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isBuilderSection ? 'Builder' : 'Chats',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isBuilderSection
                        ? scheme.onPrimaryContainer
                        : scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ActionChip(
                tooltip: activeCustom != null
                    ? 'Custom AI: ${activeCustom.label} (${activeCustom.modelId})'
                    : runtimeStatus.statusMessage,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                avatar: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (activeCustom != null) ...[
                      FaIcon(
                        activeCustom.isLocalNetworkEndpoint
                            ? FontAwesomeIcons.server
                            : FontAwesomeIcons.cloud,
                        size: 10,
                        color: statusColor,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      chipLabel(),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const FaIcon(FontAwesomeIcons.chevronDown, size: 9),
                  ],
                ),
                onPressed: () => showModelManagerSheet(context, ref),
              ),
            ),
          ],
          bottom: isBuilderSection
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(48),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: _CleanTabBar(
                      activeIndex: ws.activeTab,
                      chatLabel: strings.chatTab,
                      codeLabel: strings.codeTab,
                      previewLabel: strings.previewTab,
                      hasUnreadCode: ws.hasUnreadCode,
                      hasUnreadPreview: ws.hasUnreadPreview,
                      onSelect: (idx) =>
                          ref.read(workspaceProvider.notifier).selectTab(idx),
                    ),
                  ),
                )
              : null,
        ),
        body: isBuilderSection
            ? IndexedStack(
                index: ws.activeTab,
                children: const [ChatTab(), CodeTab(), PreviewTab()],
              )
            : const ChatTab(),
      ),
    );
  }
}

class _CleanTabBar extends StatelessWidget {
  const _CleanTabBar({
    required this.activeIndex,
    required this.chatLabel,
    required this.codeLabel,
    required this.previewLabel,
    required this.hasUnreadCode,
    required this.hasUnreadPreview,
    required this.onSelect,
  });

  final int activeIndex;
  final String chatLabel;
  final String codeLabel;
  final String previewLabel;
  final bool hasUnreadCode;
  final bool hasUnreadPreview;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _TabPill(
            label: chatLabel,
            icon: FontAwesomeIcons.message,
            selected: activeIndex == 0,
            showDot: false,
            onTap: () => onSelect(0),
          ),
          _TabPill(
            label: codeLabel,
            icon: FontAwesomeIcons.code,
            selected: activeIndex == 1,
            showDot: hasUnreadCode,
            onTap: () => onSelect(1),
          ),
          _TabPill(
            label: previewLabel,
            icon: FontAwesomeIcons.play,
            selected: activeIndex == 2,
            showDot: hasUnreadPreview,
            onTap: () => onSelect(2),
          ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.showDot,
    required this.onTap,
  });

  final String label;
  final FaIconData icon;
  final bool selected;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? scheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FaIcon(
                icon,
                size: 13,
                color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
              if (showDot) ...[
                const SizedBox(width: 5),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: selected ? scheme.onPrimary : scheme.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AppDrawer extends ConsumerStatefulWidget {
  const _AppDrawer({
    required this.projects,
    required this.activeProjectId,
    required this.workspaceSection,
    required this.unreadInboxCount,
    required this.errorLogsCount,
  });

  final List<Project> projects;
  final String? activeProjectId;
  final WorkspaceSection workspaceSection;
  final int unreadInboxCount;
  final int errorLogsCount;

  @override
  ConsumerState<_AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends ConsumerState<_AppDrawer> {
  static const _settingsExpandedKey = 'nimo_drawer_settings_expanded';
  static const _userNameKey = 'nimo_user_display_name';
  bool _settingsExpanded = false;
  bool _loadedPref = false;
  String _userName = '';

  @override
  void initState() {
    super.initState();
    _loadSettingsPref();
  }

  Future<void> _loadSettingsPref() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _settingsExpanded = prefs.getBool(_settingsExpandedKey) ?? false;
      _userName = prefs.getString(_userNameKey) ?? '';
      _loadedPref = true;
    });
  }

  Future<void> _setSettingsExpanded(bool expanded) async {
    setState(() => _settingsExpanded = expanded);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_settingsExpandedKey, expanded);
  }

  Future<String?> _showStyledInputDialog({
    required FaIconData icon,
    required String title,
    required String subtitle,
    required String hintText,
    required String initialValue,
    required String confirmLabel,
    bool allowEmptyReset = false,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    final scheme = Theme.of(context).colorScheme;
    try {
      return await showDialog<String>(
        context: context,
        builder: (dCtx) => Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          backgroundColor: scheme.surfaceContainerHigh,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(15),
                        ),
                        child: Center(
                          child: FaIcon(
                            icon,
                            size: 18,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'LOCAL PROFILE',
                              style: Theme.of(dCtx).textTheme.labelSmall
                                  ?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              title,
                              style: Theme.of(dCtx).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: Theme.of(dCtx).textTheme.bodyMedium
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.of(dCtx).pop(),
                        icon: const FaIcon(FontAwesomeIcons.xmark, size: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    maxLength: 28,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (value) => Navigator.of(dCtx).pop(value),
                    decoration: InputDecoration(
                      labelText: 'Display name',
                      hintText: hintText,
                      helperText: 'Shown in your workspace drawer',
                      filled: true,
                      fillColor: scheme.surface.withValues(alpha: 0.7),
                      prefixIcon: const Padding(
                        padding: EdgeInsets.all(14),
                        child: FaIcon(FontAwesomeIcons.user, size: 15),
                      ),
                      suffixIcon: IconButton(
                        tooltip: 'Clear name',
                        icon: const FaIcon(FontAwesomeIcons.xmark, size: 13),
                        onPressed: ctrl.clear,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  if (allowEmptyReset)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => Navigator.of(dCtx).pop(''),
                        icon: const FaIcon(
                          FontAwesomeIcons.userMinus,
                          size: 13,
                        ),
                        label: const Text('Use guest profile'),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(dCtx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => Navigator.of(dCtx).pop(ctrl.text),
                        child: Text(confirmLabel),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _editUserName() async {
    final nextName = await _showStyledInputDialog(
      icon: FontAwesomeIcons.userPen,
      title: 'Your name',
      subtitle: 'Personalize your offline workspace.',
      hintText: 'Enter your name',
      initialValue: _userName,
      confirmLabel: 'Save',
      allowEmptyReset: true,
    );
    if (nextName == null) return;
    final trimmed = nextName.trim();
    setState(() => _userName = trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userNameKey, trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final projects = widget.projects;
    final activeProjectId = widget.activeProjectId;
    final unreadInboxCount = widget.unreadInboxCount;
    final errorLogsCount = widget.errorLogsCount;
    final strings = ref.watch(stringsProvider);
    final theme = ref.watch(themeProvider);
    final scheme = Theme.of(context).colorScheme;

    final builderProjects = projects
        .where((p) => p.type != ProjectType.chatOnly)
        .toList();
    final chatThreads = projects
        .where((p) => p.type == ProjectType.chatOnly)
        .toList();
    final isBuilder = widget.workspaceSection == WorkspaceSection.builder;

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/images/nimo_logo.png',
                      width: 34,
                      height: 34,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.appName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        Text(
                          '100% Local • On-device AI',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Column(
                children: [
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    selected: isBuilder,
                    selectedTileColor: scheme.primaryContainer.withValues(
                      alpha: 0.6,
                    ),
                    leading: const FaIcon(FontAwesomeIcons.hammer, size: 15),
                    title: const Text(
                      'Builder',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${builderProjects.length} app project(s)',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      tooltip: 'New App Project',
                      icon: const FaIcon(FontAwesomeIcons.plus, size: 13),
                      onPressed: () {
                        Navigator.of(context).pop();
                        ref
                            .read(workspaceProvider.notifier)
                            .startNewBuilderDraft();
                      },
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      ref
                          .read(workspaceProvider.notifier)
                          .switchWorkspaceSection(WorkspaceSection.builder);
                    },
                  ),
                  const SizedBox(height: 4),
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    selected: !isBuilder,
                    selectedTileColor: scheme.secondaryContainer.withValues(
                      alpha: 0.7,
                    ),
                    leading: const FaIcon(FontAwesomeIcons.comments, size: 15),
                    title: const Text(
                      'Chats',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${chatThreads.length} general chat(s)',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      tooltip: 'New Chat',
                      icon: const FaIcon(FontAwesomeIcons.plus, size: 13),
                      onPressed: () {
                        Navigator.of(context).pop();
                        ref.read(workspaceProvider.notifier).startNewChat();
                      },
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      ref
                          .read(workspaceProvider.notifier)
                          .switchWorkspaceSection(WorkspaceSection.chat);
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 8),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
                    child: Text(
                      'BUILDER PROJECTS',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (builderProjects.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
                      child: Text(
                        'No builder apps yet',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    ...builderProjects.map(
                      (p) => _buildDrawerItemTile(
                        context: context,
                        p: p,
                        selected: p.id == activeProjectId,
                        scheme: scheme,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: Text(
                      'GENERAL CHATS',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (chatThreads.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
                      child: Text(
                        'No chats yet',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    ...chatThreads.map(
                      (p) => _buildDrawerItemTile(
                        context: context,
                        p: p,
                        selected: p.id == activeProjectId,
                        scheme: scheme,
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: ValueKey('settings_tile_$_loadedPref'),
                initiallyExpanded: _settingsExpanded,
                onExpansionChanged: _setSettingsExpanded,
                leading: const FaIcon(FontAwesomeIcons.gear, size: 16),
                title: Text(
                  strings.settings,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                trailing: (unreadInboxCount + errorLogsCount) > 0
                    ? Badge.count(count: unreadInboxCount + errorLogsCount)
                    : null,
                childrenPadding: const EdgeInsets.only(left: 12),
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: (MediaQuery.sizeOf(context).height * 0.30)
                          .clamp(140.0, 240.0),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.microchip,
                              size: 15,
                            ),
                            title: Text(strings.modelManager),
                            onTap: () {
                              Navigator.of(context).pop();
                              showModelManagerSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.brain,
                              size: 15,
                            ),
                            title: const Text('AI Memory'),
                            onTap: () {
                              Navigator.of(context).pop();
                              showMemoryManagerSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.wandMagicSparkles,
                              size: 15,
                            ),
                            title: const Text('AI Skills'),
                            onTap: () {
                              Navigator.of(context).pop();
                              showSkillsManagerSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.bell,
                              size: 15,
                            ),
                            title: Text(strings.whatsNew),
                            trailing: unreadInboxCount > 0
                                ? Badge.count(count: unreadInboxCount)
                                : null,
                            onTap: () {
                              Navigator.of(context).pop();
                              showUpdatesInboxSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.plug,
                              size: 15,
                            ),
                            title: Text(
                              '${strings.integrations} (GitHub / Vercel)',
                            ),
                            onTap: () {
                              Navigator.of(context).pop();
                              showIntegrationsSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.clockRotateLeft,
                              size: 15,
                            ),
                            title: Text(strings.buildHistory),
                            onTap: () {
                              Navigator.of(context).pop();
                              showBuildHistorySheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.terminal,
                              size: 15,
                            ),
                            title: Text(strings.systemLogs),
                            trailing: errorLogsCount > 0
                                ? Badge.count(count: errorLogsCount)
                                : null,
                            onTap: () {
                              Navigator.of(context).pop();
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const LogViewerScreen(),
                                ),
                              );
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.broom,
                              size: 15,
                            ),
                            title: Text(strings.storageCleaner),
                            onTap: () {
                              Navigator.of(context).pop();
                              showStorageCleanerSheet(context, ref);
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.palette,
                              size: 15,
                            ),
                            title: Text(strings.appearance),
                            onTap: () {
                              Navigator.of(context).pop();
                              showThemePickerPopup(
                                context: context,
                                current: theme,
                                onModeChanged: (m) =>
                                    ref.read(themeProvider.notifier).setMode(m),
                                onPaletteChanged: (p) => ref
                                    .read(themeProvider.notifier)
                                    .setPalette(p),
                                onDynamicColorChanged: (d) => ref
                                    .read(themeProvider.notifier)
                                    .setDynamicColor(d),
                              );
                            },
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.language,
                              size: 15,
                            ),
                            title: Text(strings.languageLabel),
                            onTap: () =>
                                ref.read(languageProvider.notifier).toggle(),
                          ),
                          ListTile(
                            dense: true,
                            leading: const FaIcon(
                              FontAwesomeIcons.circleQuestion,
                              size: 15,
                            ),
                            title: Text(strings.help),
                            onTap: () {
                              Navigator.of(context).pop();
                              showHelpAndOemGuideSheet(context);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            InkWell(
              onTap: _editUserName,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: scheme.primaryContainer,
                      child: FaIcon(
                        FontAwesomeIcons.user,
                        size: 12,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _userName.isEmpty
                            ? strings.guestFooter
                            : '$_userName • Local on-device mode',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    FaIcon(
                      FontAwesomeIcons.pen,
                      size: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerItemTile({
    required BuildContext context,
    required Project p,
    required bool selected,
    required ColorScheme scheme,
  }) {
    final isChatOnly = p.type == ProjectType.chatOnly;
    final leadingIcon = p.isPinned
        ? FontAwesomeIcons.thumbtack
        : isChatOnly
        ? FontAwesomeIcons.message
        : p.type == ProjectType.androidNative
        ? FontAwesomeIcons.android
        : p.type == ProjectType.flutter
        ? FontAwesomeIcons.mobileScreen
        : FontAwesomeIcons.globe;

    return ListTile(
      dense: true,
      selected: selected,
      leading: FaIcon(
        leadingIcon,
        size: 14,
        color: p.isPinned ? scheme.primary : null,
      ),
      title: Text(p.name, overflow: TextOverflow.ellipsis),
      trailing: PopupMenuButton<String>(
        tooltip: isChatOnly ? 'Chat options' : 'Project options',
        icon: const FaIcon(FontAwesomeIcons.ellipsisVertical, size: 13),
        onSelected: (action) async {
          if (action == 'pin') {
            await ref.read(workspaceProvider.notifier).togglePinProject(p);
          } else if (action == 'rename') {
            final nextName = await _showStyledInputDialog(
              icon: FontAwesomeIcons.penToSquare,
              title: isChatOnly ? 'Rename Chat' : 'Rename Project',
              subtitle: 'Update how this item appears in your sidebar',
              hintText: isChatOnly ? 'Chat title' : 'Project name',
              initialValue: p.name,
              confirmLabel: 'Rename',
            );
            if (nextName != null && nextName.trim().isNotEmpty) {
              await ref
                  .read(workspaceProvider.notifier)
                  .renameProject(p, nextName);
            }
          } else if (action == 'delete') {
            final ok = await showConfirmPopup(
              context: context,
              title: 'Delete "${p.name}"?',
              message: isChatOnly
                  ? 'This removes this local chat history.'
                  : 'This removes the local project and its chat.',
              confirmLabel: 'Delete',
              destructive: true,
            );
            if (ok) {
              await ref.read(workspaceProvider.notifier).deleteProject(p);
            }
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'pin',
            child: Row(
              children: [
                FaIcon(
                  FontAwesomeIcons.thumbtack,
                  size: 13,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Text(p.isPinned ? 'Unpin' : 'Pin to top'),
              ],
            ),
          ),
          const PopupMenuItem(
            value: 'rename',
            child: Row(
              children: [
                FaIcon(FontAwesomeIcons.pen, size: 13),
                SizedBox(width: 10),
                Text('Rename'),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                FaIcon(FontAwesomeIcons.trash, size: 13, color: scheme.error),
                const SizedBox(width: 10),
                Text('Delete', style: TextStyle(color: scheme.error)),
              ],
            ),
          ),
        ],
      ),
      onTap: () {
        Navigator.of(context).pop();
        ref.read(workspaceProvider.notifier).openProject(p);
      },
    );
  }
}
