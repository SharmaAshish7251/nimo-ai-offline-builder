import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/ai/prompt_builder.dart';
import '../../core/services/native_bridge.dart';
import '../../core/services/notifications_service.dart';
import '../../data/catalog/model_catalog.dart';
import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../sheets/skills_manager_sheet.dart';
import '../widgets/markdown_message_view.dart';
import '../widgets/milestone_card.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

class ChatTab extends ConsumerStatefulWidget {
  const ChatTab({super.key});

  @override
  ConsumerState<ChatTab> createState() => _ChatTabState();
}

enum _BuilderFramework {
  staticWeb('Static HTML, CSS & JS (Recommended)', 'html'),
  react('React', 'react'),
  next('Next.js', 'next'),
  flutter('Flutter', 'flutter'),
  kotlin('Kotlin / Android', 'kotlin');

  const _BuilderFramework(this.label, this.value);

  final String label;
  final String value;
}

class _ChatTabState extends ConsumerState<ChatTab> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final SpeechToText _speech = SpeechToText();
  bool _isListening = false;
  String? _slashQuery;
  static const _backgroundGuidanceSeenKey = 'nimo_background_guidance_seen';
  static const _mediaPermissionAskedKey = 'nimo_media_permission_asked';

  @override
  void initState() {
    super.initState();
    _inputController.addListener(_onInputTextChanged);
  }

  void _onInputTextChanged() {
    final text = _inputController.text;
    final trimmedLeft = text.trimLeft();
    String? nextQuery;
    if (trimmedLeft.startsWith('/') && !trimmedLeft.contains(' ')) {
      nextQuery = trimmedLeft.substring(1).toLowerCase();
    }
    if (nextQuery != _slashQuery) {
      setState(() => _slashQuery = nextQuery);
    }
  }

  @override
  void dispose() {
    _inputController.removeListener(_onInputTextChanged);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _toggleMic() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }

    final available = await _speech.initialize(
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
      onStatus: (status) {
        if (status == 'done' && mounted) {
          setState(() => _isListening = false);
        }
      },
    );

    if (!available) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Voice input is not available on this device.',
            kind: NimoToastKind.warning,
          );
      return;
    }

    setState(() => _isListening = true);
    await _speech.listen(
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _inputController.text = result.recognizedWords;
          _inputController.selection = TextSelection.fromPosition(
            TextPosition(offset: _inputController.text.length),
          );
        });
      },
    );
  }

  Future<void> _submit() async {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;
    await _dispatchPrompt(text, clearInput: true);
  }

  Future<void> _dispatchPrompt(
    String text, {
    AssistantMode? overrideMode,
    bool clearInput = false,
  }) async {
    final workspace = ref.read(workspaceProvider);
    final mode =
        overrideMode ??
        (workspace.workspaceSection == WorkspaceSection.builder
            ? AssistantMode.builder
            : AssistantMode.chat);
    final isBuilder = mode == AssistantMode.builder;

    if (isBuilder && !(await _ensureCloudBuilderConsent())) {
      return;
    }
    if (!mounted) return;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      if (isBuilder) {
        await _ensureBuilderPermissions();
      } else {
        await _ensureNotificationPermission();
      }
      if (!mounted) return;
    }

    String? framework;
    if (isBuilder &&
        (workspace.activeProject == null ||
            workspace.activeProject!.type == ProjectType.chatOnly ||
            workspace.files.isEmpty) &&
        !_mentionsFramework(text)) {
      framework = await _showFrameworkPicker();
      if (!mounted || framework == null) return;
    }

    if (!mounted) return;
    HapticFeedback.lightImpact();
    if (clearInput) {
      _inputController.clear();
    }
    await ref
        .read(workspaceProvider.notifier)
        .sendPrompt(text, overrideMode: mode, framework: framework);
    _scrollToBottom();
  }

  Future<void> _openPromptInBuilder(String userPrompt) async {
    if (!(await _ensureCloudBuilderConsent())) {
      return;
    }
    if (!mounted) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _ensureBuilderPermissions();
      if (!mounted) return;
    }
    String? framework;
    if (!_mentionsFramework(userPrompt)) {
      framework = await _showFrameworkPicker();
      if (!mounted || framework == null) return;
    }
    if (!mounted) return;
    HapticFeedback.lightImpact();
    await ref
        .read(workspaceProvider.notifier)
        .openInBuilderFromChat(userPrompt, framework: framework);
    _scrollToBottom();
  }

  Future<bool> _ensureCloudBuilderConsent() async {
    final activeCustom = ref
        .read(customProvidersProvider)
        .where((p) => p.isActive)
        .firstOrNull;
    if (activeCustom == null || activeCustom.isLocalNetworkEndpoint) {
      return true;
    }
    final prefs = await SharedPreferences.getInstance();
    final consentKey = 'nimo_cloud_builder_consent_${activeCustom.id}';
    if (prefs.getBool(consentKey) == true) {
      return true;
    }
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Send project code to cloud API?'),
        content: Text(
          'Builder mode is active with "${activeCustom.label}" '
          '(${activeCustom.baseUrl}). Your prompt and current project files '
          'will be sent to this external provider using your API key.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Send to Cloud'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await prefs.setBool(consentKey, true);
      return true;
    }
    return false;
  }

  bool _looksLikeBuildRequest(String userPrompt, String replyContent) {
    final lower = userPrompt.toLowerCase();
    const buildWords = [
      'build ',
      'create ',
      'make ',
      'generate ',
      'web app',
      'website',
      'landing page',
      'flutter',
      'react',
      'next.js',
      'nextjs',
      'html',
      'app with',
      'tracker',
      'calculator',
      'dashboard',
    ];
    return buildWords.any(lower.contains) || replyContent.contains('```');
  }

  Future<void> _ensureNotificationPermission() async {
    final prompted = await NotificationsService.instance
        .hasPromptedPermission();
    if (!prompted && mounted) {
      final allow = await showPrePermissionPopup(
        context: context,
        title: 'Show live background task status?',
        message:
            'Allow notifications so Nimo AI can display active task progress, timestamps, and completion alerts while running in the background.',
        allowLabel: 'Allow',
      );
      if (allow) {
        await NotificationsService.instance
            .requestSystemNotificationPermission();
      } else {
        await NotificationsService.instance.markPermissionPrompted();
      }
    }
  }

  Future<void> _ensureBuilderPermissions() async {
    await _ensureNotificationPermission();
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();

    final hasMedia = await NativeBridge.instance.checkMediaStoragePermission();
    final askedMedia = prefs.getBool(_mediaPermissionAskedKey) ?? false;
    if (!hasMedia && !askedMedia && mounted) {
      final allowMedia = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Allow media & file access?'),
          content: const Text(
            'Nimo AI saves your generated app files and README.md into '
            'Documents/NimoAI so you can view, copy, and use them anywhere. '
            'Grant media & storage permission before writing project files.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Allow access'),
            ),
          ],
        ),
      );
      await prefs.setBool(_mediaPermissionAskedKey, true);
      if (allowMedia == true) {
        await NativeBridge.instance.requestMediaStoragePermission();
      }
      if (!mounted) return;
    }

    final batteryIgnored =
        await NativeBridge.instance.checkBatteryOptimization();
    final seenBattery = prefs.getBool(_backgroundGuidanceSeenKey) ?? false;
    if (!batteryIgnored && !seenBattery && mounted) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Keep generation running in the background?'),
          content: const Text(
            'Android battery optimization can pause local AI file generation '
            'when the screen turns off or you switch apps. Allow unrestricted '
            'battery use so Nimo AI finishes building your project reliably.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Continue anyway'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Allow unrestricted'),
            ),
          ],
        ),
      );
      await prefs.setBool(_backgroundGuidanceSeenKey, true);
      if (!mounted) return;
      if (choice == true) {
        final opened = await NativeBridge.instance
            .requestIgnoreBatteryOptimizations();
        if (!opened && mounted) {
          ref
              .read(toastProvider.notifier)
              .show(
                'Could not open battery optimization settings.',
                kind: NimoToastKind.warning,
              );
        }
      }
    }
  }

  bool _mentionsFramework(String text) {
    final lower = text.toLowerCase();
    return lower.contains('flutter') ||
        lower.contains('dart') ||
        lower.contains('react') ||
        lower.contains('next.js') ||
        lower.contains('nextjs') ||
        lower.contains('next js') ||
        lower.contains('static html') ||
        lower.contains('html, css') ||
        lower.contains('kotlin') ||
        lower.contains('jetpack compose') ||
        lower.contains('android xml');
  }

  Future<String?> _showFrameworkPicker() {
    final scheme = Theme.of(context).colorScheme;
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        backgroundColor: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CHOOSE PROJECT TYPE',
                  style: Theme.of(dialogContext).textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'How should Nimo build it?',
                  style: Theme.of(dialogContext).textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Static HTML, CSS & JS runs live in Preview right away. React, Next.js, Flutter, and Kotlin generate full project folders in Documents/NimoAI with README.md.',
                  style: Theme.of(dialogContext).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                ..._BuilderFramework.values.map(
                  (choice) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () =>
                            Navigator.of(dialogContext).pop(choice.value),
                        style: OutlinedButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          minimumSize: const Size.fromHeight(48),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(choice.label),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final strings = ref.watch(stringsProvider);
    final activeCustom = ref
        .watch(customProvidersProvider)
        .where((p) => p.isActive)
        .firstOrNull;
    final hasLocalDownloaded = ref
        .watch(modelsProvider)
        .any((m) => m.isDownloaded);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      color: scheme.surfaceContainerLowest,
      child: Column(
        children: [
          Expanded(
            child: ws.messages.isEmpty
                ? _EmptyWorkspaceState(
                    mode: ws.assistantMode,
                    headline: strings.emptyHeadline,
                    subhead: strings.emptySubhead,
                    onStarterTap: (s) {
                      HapticFeedback.selectionClick();
                      ref.read(workspaceProvider.notifier).launchStarterApp(s);
                    },
                    onQuickPrompt: (prompt, mode) {
                      _dispatchPrompt(prompt, overrideMode: mode);
                    },
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    itemCount: ws.messages.length,
                    itemBuilder: (ctx, index) {
                      final msg = ws.messages[index];
                      final isLast = index == ws.messages.length - 1;
                      final prevUserPrompt =
                          index > 0 && ws.messages[index - 1].role == 'user'
                          ? ws.messages[index - 1].content
                          : '';
                      final canOpenInBuilder =
                          ws.workspaceSection == WorkspaceSection.chat &&
                          msg.role == 'assistant' &&
                          !ws.isGenerating &&
                          msg.status == MessageStatus.complete &&
                          prevUserPrompt.isNotEmpty &&
                          _looksLikeBuildRequest(prevUserPrompt, msg.content);
                      return _MessageBubble(
                        message: msg,
                        isStreamingLast:
                            isLast && ws.isGeneratingInCurrentProject,
                        isBuilderTurn: ws.isBuilderTurn,
                        isGeneratingAny: ws.isGeneratingInCurrentProject,
                        activeFile: ws.activeStreamingFile,
                        activeLines: ws.activeStreamingLines,
                        completedFiles: ws.completedStreamingFiles,
                        onOpenPreview: () =>
                            ref.read(workspaceProvider.notifier).selectTab(2),
                        onOpenCode: () =>
                            ref.read(workspaceProvider.notifier).selectTab(1),
                        onDownloadZip: msg.writtenFiles.isNotEmpty
                            ? () => ref
                                  .read(workspaceProvider.notifier)
                                  .downloadActiveProjectZip()
                            : null,
                        onOpenInBuilder: canOpenInBuilder
                            ? () => _openPromptInBuilder(prevUserPrompt)
                            : null,
                        onFollowUpTap: (chip) {
                          HapticFeedback.lightImpact();
                          ref
                              .read(workspaceProvider.notifier)
                              .sendPrompt(
                                chip,
                                overrideMode: AssistantMode.builder,
                              );
                        },
                        onCopy: () async {
                          await Clipboard.setData(
                            ClipboardData(text: msg.content),
                          );
                          if (!mounted) return;
                          ref
                              .read(toastProvider.notifier)
                              .show(
                                'Response copied',
                                kind: NimoToastKind.success,
                              );
                        },
                        onRegenerate: () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(workspaceProvider.notifier)
                              .regenerateFor(msg.id);
                        },
                        onRetryOffline:
                            msg.status == MessageStatus.error &&
                                hasLocalDownloaded &&
                                (activeCustom != null ||
                                    msg.content.contains('API error') ||
                                    msg.content.contains('timed out'))
                            ? () {
                                HapticFeedback.selectionClick();
                                ref
                                    .read(workspaceProvider.notifier)
                                    .regenerateFor(
                                      msg.id,
                                      forceOfflineLocal: true,
                                    );
                              }
                            : null,
                      );
                    },
                  ),
          ),
          if (ws.isGeneratingElsewhere)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 2),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Running in "${ws.streamingProjectTitle ?? "another thread"}"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(workspaceProvider.notifier)
                          .openStreamingProject(),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Open'),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(workspaceProvider.notifier)
                          .stopGeneration(),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: scheme.error,
                      ),
                      child: Text(strings.stop),
                    ),
                  ],
                ),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Builder(
                builder: (context) {
                  final skillsState = ref.watch(skillsProvider);
                  final isBuilderSection =
                      ws.workspaceSection == WorkspaceSection.builder;
                  final enabledSkills = skillsState.skills.where((s) {
                    if (!s.isEnabled) return false;
                    if (s.modeScope == SkillModeScope.both) return true;
                    return isBuilderSection
                        ? s.modeScope == SkillModeScope.builder
                        : s.modeScope == SkillModeScope.chat;
                  }).toList();
                  final slashMatches = _slashQuery == null
                      ? const <AiSkill>[]
                      : enabledSkills
                            .where(
                              (s) =>
                                  _slashQuery!.isEmpty ||
                                  s.slug.toLowerCase().contains(_slashQuery!) ||
                                  s.title.toLowerCase().contains(_slashQuery!),
                            )
                            .take(4)
                            .toList();
                  final pinnedSkills = skillsState.pinnedSkills;

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_slashQuery != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Material(
                              color: scheme.surfaceContainerHigh,
                              child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                              for (final s in slashMatches)
                                ListTile(
                                  dense: true,
                                  leading: FaIcon(
                                    FontAwesomeIcons.wandMagicSparkles,
                                    size: 13,
                                    color: scheme.primary,
                                  ),
                                  title: Text(
                                    '/${s.slug}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    s.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () {
                                    if (!skillsState.pinnedSkillIds
                                        .contains(s.id)) {
                                      ref
                                          .read(skillsProvider.notifier)
                                          .toggleComposerPin(s.id);
                                    }
                                    _inputController.clear();
                                  },
                                ),
                              ListTile(
                                dense: true,
                                leading: FaIcon(
                                  FontAwesomeIcons.plus,
                                  size: 13,
                                  color: scheme.primary,
                                ),
                                title: Text(
                                  'Create Custom Skill',
                                  style: TextStyle(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onTap: () async {
                                  _inputController.clear();
                                  final created =
                                      await showCustomSkillEditorSheet(
                                        context,
                                        ref,
                                      );
                                  if (created != null && mounted) {
                                    ref
                                        .read(skillsProvider.notifier)
                                        .toggleComposerPin(created.id);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 2, 6, 4),
                              child: Row(
                                children: [
                                  FaIcon(
                                    isBuilderSection
                                        ? FontAwesomeIcons.hammer
                                        : FontAwesomeIcons.comments,
                                    size: 11,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      isBuilderSection
                                          ? (activeCustom != null
                                                ? 'Builder • ${activeCustom.label}'
                                                : 'Builder • Creates offline app files')
                                          : (activeCustom != null
                                                ? 'Chats • ${activeCustom.label}'
                                                : 'Chats • General offline Q&A (no code context)'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () =>
                                        showSkillsManagerSheet(context, ref),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainerLowest
                                            .withValues(alpha: 0.55),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          FaIcon(
                                            FontAwesomeIcons.wandMagicSparkles,
                                            size: 10,
                                            color: skillsState.enabled
                                                ? scheme.primary
                                                : scheme.onSurfaceVariant,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            pinnedSkills.isEmpty
                                                ? '+ Skill'
                                                : 'Skills (${pinnedSkills.length})',
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color: skillsState.enabled
                                                      ? scheme.primary
                                                      : scheme.onSurfaceVariant,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (pinnedSkills.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                                child: SizedBox(
                                  height: 28,
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    children: pinnedSkills.map((s) {
                                      return Container(
                                        margin: const EdgeInsets.only(right: 6),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.primaryContainer,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '/${s.slug}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall
                                                  ?.copyWith(
                                                    color: scheme
                                                        .onPrimaryContainer,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            const SizedBox(width: 5),
                                            GestureDetector(
                                              onTap: () => ref
                                                  .read(skillsProvider.notifier)
                                                  .toggleComposerPin(s.id),
                                              child: FaIcon(
                                                FontAwesomeIcons.xmark,
                                                size: 10,
                                                color:
                                                    scheme.onPrimaryContainer,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  onPressed: ws.isGeneratingInCurrentProject
                                      ? null
                                      : _toggleMic,
                                  tooltip: 'Voice input',
                                  icon: FaIcon(
                                    _isListening
                                        ? FontAwesomeIcons.microphoneLines
                                        : FontAwesomeIcons.microphone,
                                    size: 16,
                                    color: _isListening
                                        ? scheme.error
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                                Expanded(
                                  child: TextField(
                                    controller: _inputController,
                                    minLines: 1,
                                    maxLines: 4,
                                    textInputAction: TextInputAction.send,
                                    onSubmitted: (_) {
                                      if (!ws.isGeneratingInCurrentProject) {
                                        _submit();
                                      }
                                    },
                                    decoration: InputDecoration(
                                      hintText:
                                          ws.assistantMode ==
                                              AssistantMode.builder
                                          ? strings.inputHint
                                          : strings.chatInputHint,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 8,
                                          ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                if (ws.isGeneratingInCurrentProject)
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: scheme.error,
                                      foregroundColor: scheme.onError,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                    ),
                                    onPressed: () => ref
                                        .read(workspaceProvider.notifier)
                                        .stopGeneration(),
                                    icon: const FaIcon(
                                      FontAwesomeIcons.stop,
                                      size: 12,
                                    ),
                                    label: Text(strings.stop),
                                  )
                                else
                                  IconButton.filled(
                                    onPressed: _submit,
                                    tooltip: strings.send,
                                    icon: const FaIcon(
                                      FontAwesomeIcons.paperPlane,
                                      size: 14,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyWorkspaceState extends StatelessWidget {
  const _EmptyWorkspaceState({
    required this.mode,
    required this.headline,
    required this.subhead,
    required this.onStarterTap,
    required this.onQuickPrompt,
  });

  final AssistantMode mode;
  final String headline;
  final String subhead;
  final ValueChanged<StarterAppTemplate> onStarterTap;
  final void Function(String prompt, AssistantMode mode) onQuickPrompt;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isBuilder = mode == AssistantMode.builder;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      child: ListView(
        key: ValueKey(mode),
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Center(
                child: FaIcon(
                  isBuilder
                      ? FontAwesomeIcons.hammer
                      : FontAwesomeIcons.wandMagicSparkles,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            isBuilder ? headline : 'Ask anything offline',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            isBuilder
                ? subhead
                : 'Chat normally with your local model, or switch to Builder anytime to generate apps.',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          if (!isBuilder) ...[
            _QuickPromptCard(
              icon: FontAwesomeIcons.handSparkles,
              title: 'Say hi & check active model',
              prompt:
                  'Hi! Confirm you are running offline and tell me what you can help with.',
              onTap: (p) => onQuickPrompt(p, AssistantMode.chat),
            ),
            _QuickPromptCard(
              icon: FontAwesomeIcons.lightbulb,
              title: 'Brainstorm 3 tiny app ideas',
              prompt:
                  'Give me 3 simple offline mobile app ideas I can build today.',
              onTap: (p) => onQuickPrompt(p, AssistantMode.chat),
            ),
            _QuickPromptCard(
              icon: FontAwesomeIcons.code,
              title: 'Explain Flutter vs HTML preview',
              prompt: 'Briefly explain how Nimo AI previews web apps offline.',
              onTap: (p) => onQuickPrompt(p, AssistantMode.chat),
            ),
          ] else ...[
            Text(
              'INSTANT PLAYABLE STARTERS',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 108,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: ModelCatalog.starterApps.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (ctx, idx) {
                  final starter = ModelCatalog.starterApps[idx];
                  return SizedBox(
                    width: 210,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => onStarterTap(starter),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  FaIcon(
                                    FontAwesomeIcons.play,
                                    size: 12,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      starter.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                starter.subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'QUICK BUILD PROMPTS',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const FaIcon(FontAwesomeIcons.bolt, size: 12),
                  label: const Text('Habit Tracker'),
                  onPressed: () => onQuickPrompt(
                    'Create a calm Habit Streak Tracker web app with daily check-ins saved offline.',
                    AssistantMode.builder,
                  ),
                ),
                ActionChip(
                  avatar: const FaIcon(FontAwesomeIcons.calculator, size: 12),
                  label: const Text('Tip Splitter'),
                  onPressed: () => onQuickPrompt(
                    'Build a sleek bill & tip splitter web app for mobile screens.',
                    AssistantMode.builder,
                  ),
                ),
                ActionChip(
                  avatar: const FaIcon(FontAwesomeIcons.android, size: 12),
                  label: const Text('Kotlin Counter'),
                  onPressed: () => onQuickPrompt(
                    'Create a simple Kotlin Jetpack Compose counter app with a reset button.',
                    AssistantMode.builder,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _QuickPromptCard extends StatelessWidget {
  const _QuickPromptCard({
    required this.icon,
    required this.title,
    required this.prompt,
    required this.onTap,
  });

  final FaIconData icon;
  final String title;
  final String prompt;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          leading: CircleAvatar(
            radius: 16,
            backgroundColor: scheme.primaryContainer,
            child: FaIcon(icon, size: 13, color: scheme.onPrimaryContainer),
          ),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          trailing: FaIcon(
            FontAwesomeIcons.arrowRight,
            size: 12,
            color: scheme.onSurfaceVariant,
          ),
          onTap: () => onTap(prompt),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isStreamingLast,
    required this.isBuilderTurn,
    required this.isGeneratingAny,
    required this.activeFile,
    required this.activeLines,
    required this.completedFiles,
    required this.onOpenPreview,
    required this.onOpenCode,
    this.onDownloadZip,
    this.onOpenInBuilder,
    required this.onFollowUpTap,
    required this.onCopy,
    required this.onRegenerate,
    this.onRetryOffline,
  });

  final ChatMessage message;
  final bool isStreamingLast;
  final bool isBuilderTurn;
  final bool isGeneratingAny;
  final String? activeFile;
  final int activeLines;
  final List<String> completedFiles;
  final VoidCallback onOpenPreview;
  final VoidCallback onOpenCode;
  final VoidCallback? onDownloadZip;
  final VoidCallback? onOpenInBuilder;
  final ValueChanged<String> onFollowUpTap;
  final VoidCallback onCopy;
  final VoidCallback onRegenerate;
  final VoidCallback? onRetryOffline;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final scheme = Theme.of(context).colorScheme;

    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            message.content,
            style: TextStyle(color: scheme.onPrimary),
          ),
        ),
      );
    }

    final showMilestone =
        (isStreamingLast && isBuilderTurn) || message.writtenFiles.isNotEmpty;
    final steps = _buildMilestoneSteps();

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 6),
          child: child,
        ),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14, right: 16),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (message.content.isNotEmpty)
                MarkdownMessageView(
                  content: message.content,
                  isStreaming: isStreamingLast,
                  textStyle: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(height: 1.45),
                )
              else if (isStreamingLast && activeFile == null)
                _ThinkingPhraseTicker(isBuilderTurn: isBuilderTurn),
              if (showMilestone)
                LiveMilestoneCard(
                  steps: steps,
                  isComplete:
                      !isStreamingLast &&
                      message.status == MessageStatus.complete,
                  onOpenPreview: onOpenPreview,
                  onOpenCode: message.writtenFiles.isNotEmpty
                      ? onOpenCode
                      : null,
                  onDownloadZip: message.writtenFiles.isNotEmpty
                      ? onDownloadZip
                      : null,
                ),
              if (!isStreamingLast &&
                  (message.responseTimeMs != null ||
                      message.content.isNotEmpty)) ...[
                const SizedBox(height: 6),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    if (message.responseTimeMs != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FaIcon(
                            FontAwesomeIcons.stopwatch,
                            size: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _formatResponseTime(
                              message.responseTimeMs!,
                              message.firstTokenMs,
                              message.tokenCount,
                            ),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    if (message.content.isNotEmpty)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: onCopy,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FaIcon(
                                FontAwesomeIcons.copy,
                                size: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Copy',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!isGeneratingAny)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: onRegenerate,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FaIcon(
                                FontAwesomeIcons.rotateRight,
                                size: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Retry',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (!isGeneratingAny && onRetryOffline != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: onRetryOffline,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FaIcon(
                                FontAwesomeIcons.microchip,
                                size: 11,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Retry Offline',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (onOpenInBuilder != null) ...[
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: onOpenInBuilder,
                  icon: const FaIcon(FontAwesomeIcons.hammer, size: 12),
                  label: const Text('Open in Builder'),
                ),
              ],
              if (!isStreamingLast && message.followUpChips.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: message.followUpChips.map((chip) {
                    return ActionChip(
                      side: BorderSide.none,
                      backgroundColor: scheme.surfaceContainerHigh,
                      avatar: FaIcon(
                        FontAwesomeIcons.wandMagicSparkles,
                        size: 11,
                        color: scheme.primary,
                      ),
                      label: Text(chip),
                      onPressed: () => onFollowUpTap(chip),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<MilestoneStep> _buildMilestoneSteps() {
    final steps = <MilestoneStep>[
      const MilestoneStep(label: 'Understanding your idea', isDone: true),
    ];

    final filesToShow = isStreamingLast
        ? {...completedFiles, ?activeFile}.toList()
        : message.writtenFiles;

    for (final file in filesToShow) {
      final isActive = isStreamingLast && file == activeFile;
      steps.add(
        MilestoneStep(
          label: isActive
              ? 'Writing $file ($activeLines lines)…'
              : 'Wrote $file',
          isDone: !isActive,
          isActive: isActive,
        ),
      );
    }

    if (!isStreamingLast && message.status == MessageStatus.complete) {
      steps.add(const MilestoneStep(label: 'App ready!', isDone: true));
    } else if (!isStreamingLast && message.status == MessageStatus.stopped) {
      steps.add(const MilestoneStep(label: 'Stopped by user', isDone: true));
    } else if (!isStreamingLast && message.status == MessageStatus.error) {
      steps.add(const MilestoneStep(label: 'Paused with error', isDone: true));
    }
    return steps;
  }

  String _formatResponseTime(
    int totalMs,
    int? firstTokenMs,
    int? tokenCount,
  ) {
    String fmt(int ms) {
      if (ms < 1000) return '${ms}ms';
      return '${(ms / 1000).toStringAsFixed(1)}s';
    }

    final parts = <String>[fmt(totalMs)];
    if (firstTokenMs != null && firstTokenMs > 0) {
      parts.add('1st token ${fmt(firstTokenMs)}');
    }
    if (tokenCount != null && tokenCount > 0) {
      parts.add('$tokenCount tokens');
    }
    return parts.join(' • ');
  }
}

class _ThinkingPhraseTicker extends StatefulWidget {
  const _ThinkingPhraseTicker({required this.isBuilderTurn});

  final bool isBuilderTurn;

  @override
  State<_ThinkingPhraseTicker> createState() => _ThinkingPhraseTickerState();
}

class _ThinkingPhraseTickerState extends State<_ThinkingPhraseTicker> {
  static const _chatPhrases = [
    'Warming up local model…',
    'Reading your prompt…',
    'Connecting thoughts…',
    'Shaping a clear reply…',
    'Almost ready…',
  ];

  static const _builderPhrases = [
    'Understanding your idea…',
    'Sketching app structure…',
    'Planning clean components…',
    'Preparing offline layout…',
    'Drafting initial code…',
  ];

  late int _index;
  Timer? _timer;

  List<String> get _phrases =>
      widget.isBuilderTurn ? _builderPhrases : _chatPhrases;

  @override
  void initState() {
    super.initState();
    _index = Random().nextInt(_phrases.length);
    _timer = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      if (!mounted) return;
      setState(() => _index = (_index + 1) % _phrases.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phrase = _phrases[_index % _phrases.length];
    return Row(
      children: [
        SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: scheme.primary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.2),
                  end: Offset.zero,
                ).animate(anim),
                child: child,
              ),
            ),
            child: Align(
              key: ValueKey(phrase),
              alignment: Alignment.centerLeft,
              child: Text(
                phrase,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
