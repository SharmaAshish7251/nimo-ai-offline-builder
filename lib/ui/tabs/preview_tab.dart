import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/web_preview_server.dart';
import '../../data/models/entities.dart';
import '../../state/app_providers.dart';
import '../sheets/export_publish_sheet.dart';
import '../widgets/nimo_toast.dart';

enum _PreviewViewport { phone, tablet, desktop }

class PreviewTab extends ConsumerStatefulWidget {
  const PreviewTab({super.key});

  @override
  ConsumerState<PreviewTab> createState() => _PreviewTabState();
}

class _PreviewTabState extends ConsumerState<PreviewTab> {
  InAppWebViewController? _webController;
  _PreviewViewport _viewport = _PreviewViewport.phone;
  bool _landscape = false;
  bool _showConsoleDetails = false;
  final String _selectedPage = 'index.html';
  String? _loadedProjectId;
  bool _tapHandlerRegistered = false;
  int _lastLoadedVersion = -1;
  final List<String> _consoleLogs = [];

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final theme = ref.watch(themeProvider);
    final profile = ref.watch(deviceProfileProvider);
    final scheme = Theme.of(context).colorScheme;
    final project = ws.activeProject;

    if (project?.id != _loadedProjectId) {
      _loadedProjectId = project?.id;
      _tapHandlerRegistered = false;
      _consoleLogs.clear();
    }

    if (project == null || ws.files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(
                FontAwesomeIcons.mobileScreen,
                size: 38,
                color: scheme.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'Nothing to preview yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Pick a Starter App or describe an idea in Chat to see it running here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (project.type == ProjectType.androidNative) {
      return _NativeAndroidPreviewView(
        project: project,
        onExportTap: () => showExportPublishSheet(context, ref),
      );
    }

    if (project.framework == 'react' || project.framework == 'next') {
      return _SourceOnlyPreviewView(
        title:
            '${project.framework == 'react' ? 'React' : 'Next.js'} source project',
        message:
            'The source files are ready in Code. Install the framework runtime and dependencies to run this project.',
        onOpenCode: () => ref.read(workspaceProvider.notifier).selectTab(1),
      );
    }

    if (project.type == ProjectType.flutter) {
      return _SourceOnlyPreviewView(
        title: 'Flutter source project',
        message:
            'Files are ready in Code. A Flutter SDK is required to run or build this project.',
        onOpenCode: () => ref.read(workspaceProvider.notifier).selectTab(1),
      );
    }

    // Trigger reload when project files update (unless 4 GB streaming is active)
    final canReload =
        !(profile.tier == DeviceRamTier.low4Gb &&
            ws.isGeneratingInCurrentProject);
    if (canReload &&
        _webController != null &&
        _lastLoadedVersion != ws.previewVersion) {
      _lastLoadedVersion = ws.previewVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reloadPreview());
    }

    final targetUrl = WebPreviewService.virtualEntryUrl(
      project.id,
      page: _selectedPage,
    );

    return Column(
      children: [
        if (ws.previewError != null)
          _FriendlyErrorBanner(
            errorMessage: ws.previewError!,
            showDetails: _showConsoleDetails,
            consoleLogs: _consoleLogs,
            onToggleDetails: () =>
                setState(() => _showConsoleDetails = !_showConsoleDetails),
            onFixAutomatically: () => ref
                .read(workspaceProvider.notifier)
                .triggerAutoFix(ws.previewError!),
          ),
        Expanded(
          child: Center(
            child: _ViewportFrame(
              viewport: _viewport,
              landscape: _landscape,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: InAppWebView(
                  key: ValueKey('webview_${project.id}'),
                  initialUrlRequest: URLRequest(url: WebUri(targetUrl)),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    allowFileAccess: false,
                    allowFileAccessFromFileURLs: false,
                    allowUniversalAccessFromFileURLs: false,
                    domStorageEnabled: true,
                    mediaPlaybackRequiresUserGesture: true,
                  ),
                  onWebViewCreated: (controller) {
                    _webController = controller;
                    _lastLoadedVersion = ws.previewVersion;
                  },
                  shouldInterceptRequest: (controller, request) {
                    return WebPreviewService.instance.interceptRequest(
                      projectId: project.id,
                      projectRoot: project.rootPath,
                      request: request,
                      carryOverAccentHex: ws.matchThemeOnPreview
                          ? theme.accentHex
                          : null,
                    );
                  },
                  shouldOverrideUrlLoading: (controller, navAction) async {
                    final uri = navAction.request.url;
                    if (WebPreviewService.isBlockedExternalScheme(uri)) {
                      return NavigationActionPolicy.CANCEL;
                    }
                    return NavigationActionPolicy.ALLOW;
                  },
                  onPermissionRequest: (controller, request) async {
                    return PermissionResponse(
                      resources: request.resources,
                      action: PermissionResponseAction.DENY,
                    );
                  },
                  onConsoleMessage: (controller, msg) {
                    final levelLabel =
                        msg.messageLevel == ConsoleMessageLevel.ERROR
                        ? 'ERROR'
                        : 'LOG';
                    final text = '[$levelLabel] ${msg.message}';
                    _consoleLogs.add(text);
                    if (msg.messageLevel == ConsoleMessageLevel.ERROR) {
                      ref
                          .read(workspaceProvider.notifier)
                          .reportPreviewError(msg.message);
                    }
                  },
                  onLoadStop: (controller, url) async {
                    if (ws.tapToEditMode) {
                      await _injectTapToEditScript(controller);
                    }
                  },
                ),
              ),
            ),
          ),
        ),
        // Simple 3-button bottom bar + overflow menu
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Refresh preview',
                  onPressed: _reloadPreview,
                  icon: const FaIcon(FontAwesomeIcons.arrowsRotate, size: 15),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  selected: ws.tapToEditMode,
                  avatar: const FaIcon(FontAwesomeIcons.handPointer, size: 13),
                  label: const Text('Tap to Edit'),
                  onSelected: (_) async {
                    ref.read(workspaceProvider.notifier).toggleTapToEdit();
                    await _reloadPreview();
                  },
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () => showExportPublishSheet(context, ref),
                  icon: const FaIcon(FontAwesomeIcons.rocket, size: 14),
                  label: const Text('Export App'),
                ),
                const SizedBox(width: 4),
                PopupMenuButton<String>(
                  icon: const FaIcon(
                    FontAwesomeIcons.ellipsisVertical,
                    size: 15,
                  ),
                  onSelected: (choice) => _handleOverflow(choice, project, ws),
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'rotate',
                      child: Text('Rotate screen'),
                    ),
                    const PopupMenuItem(
                      value: 'size_phone',
                      child: Text('Phone width'),
                    ),
                    const PopupMenuItem(
                      value: 'size_tablet',
                      child: Text('Tablet width'),
                    ),
                    const PopupMenuItem(
                      value: 'size_desktop',
                      child: Text('Desktop width'),
                    ),
                    PopupMenuItem(
                      value: 'toggle_theme_match',
                      child: Text(
                        ws.matchThemeOnPreview
                            ? 'Disable Match My Theme'
                            : 'Enable Match My Theme',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'reset_data',
                      child: Text('Reset App Data'),
                    ),
                    const PopupMenuItem(
                      value: 'open_browser',
                      child: Text('Open in browser'),
                    ),
                    const PopupMenuItem(
                      value: 'console',
                      child: Text('Toggle JS console'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _reloadPreview() async {
    final project = ref.read(workspaceProvider).activeProject;
    if (project == null || _webController == null) return;
    _consoleLogs.clear();
    ref.read(workspaceProvider.notifier).clearPreviewError();
    await _webController!.loadUrl(
      urlRequest: URLRequest(
        url: WebUri(
          WebPreviewService.virtualEntryUrl(project.id, page: _selectedPage),
        ),
      ),
    );
  }

  Future<void> _injectTapToEditScript(InAppWebViewController controller) async {
    if (!_tapHandlerRegistered) {
      _tapHandlerRegistered = true;
      controller.addJavaScriptHandler(
        handlerName: 'nimoTapSelect',
        callback: (args) {
          final snippet = args.isNotEmpty ? args.first.toString() : '';
          if (snippet.isNotEmpty) {
            ref.read(workspaceProvider.notifier).toggleTapToEdit();
            ref.read(workspaceProvider.notifier).selectTab(0);
            ref
                .read(toastProvider.notifier)
                .show(
                  'Selected element — describe your change in Chat',
                  kind: NimoToastKind.info,
                );
            ref
                .read(workspaceProvider.notifier)
                .sendPrompt('Update this selected UI element:\n$snippet');
          }
          return null;
        },
      );
    }
    await controller.evaluateJavascript(
      source: '''
        document.addEventListener('click', function(e) {
          e.preventDefault();
          e.stopPropagation();
          const el = e.target;
          const html = el.outerHTML.slice(0, 260);
          window.flutter_inappwebview.callHandler('nimoTapSelect', html);
        }, { once: true, capture: true });
      ''',
    );
  }

  Future<void> _handleOverflow(
    String choice,
    Project project,
    WorkspaceState ws,
  ) async {
    switch (choice) {
      case 'rotate':
        setState(() => _landscape = !_landscape);
      case 'size_phone':
        setState(() => _viewport = _PreviewViewport.phone);
      case 'size_tablet':
        setState(() => _viewport = _PreviewViewport.tablet);
      case 'size_desktop':
        setState(() => _viewport = _PreviewViewport.desktop);
      case 'toggle_theme_match':
        ref
            .read(workspaceProvider.notifier)
            .setMatchTheme(!ws.matchThemeOnPreview);
      case 'reset_data':
        await _webController?.evaluateJavascript(
          source: 'localStorage.clear(); sessionStorage.clear();',
        );
        await _reloadPreview();
        ref
            .read(toastProvider.notifier)
            .show('Cleared app storage', kind: NimoToastKind.success);
      case 'open_browser':
        final uri = await WebPreviewService.instance
            .startTemporaryBrowserServer(projectRoot: project.rootPath);
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      case 'console':
        setState(() => _showConsoleDetails = !_showConsoleDetails);
    }
  }
}

class _ViewportFrame extends StatelessWidget {
  const _ViewportFrame({
    required this.viewport,
    required this.landscape,
    required this.child,
  });

  final _PreviewViewport viewport;
  final bool landscape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final maxWidth = switch (viewport) {
      _PreviewViewport.phone => landscape ? 660.0 : 420.0,
      _PreviewViewport.tablet => landscape ? 900.0 : 680.0,
      _PreviewViewport.desktop => 1200.0,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _FriendlyErrorBanner extends StatelessWidget {
  const _FriendlyErrorBanner({
    required this.errorMessage,
    required this.showDetails,
    required this.consoleLogs,
    required this.onToggleDetails,
    required this.onFixAutomatically,
  });

  final String errorMessage;
  final bool showDetails;
  final List<String> consoleLogs;
  final VoidCallback onToggleDetails;
  final VoidCallback onFixAutomatically;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FaIcon(
                FontAwesomeIcons.triangleExclamation,
                size: 15,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Preview hit a snag',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: onToggleDetails,
                child: Text(showDetails ? 'Hide details' : 'View details'),
              ),
              FilledButton(
                onPressed: onFixAutomatically,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: const Text('Fix Automatically'),
              ),
            ],
          ),
          if (showDetails) ...[
            const SizedBox(height: 6),
            Text(
              consoleLogs.isEmpty ? errorMessage : consoleLogs.join('\n'),
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

class _NativeAndroidPreviewView extends StatelessWidget {
  const _NativeAndroidPreviewView({
    required this.project,
    required this.onExportTap,
  });

  final Project project;
  final VoidCallback onExportTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: scheme.primaryContainer,
                  child: FaIcon(
                    FontAwesomeIcons.android,
                    size: 26,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Native Android Project (${project.framework})',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Native Kotlin/Java apps cannot render inside WebView. Build an APK locally to install and run on your phone, or export as ZIP / push to GitHub.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: onExportTap,
                  icon: const FaIcon(FontAwesomeIcons.rocket, size: 14),
                  label: const Text('Export & Build App'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceOnlyPreviewView extends StatelessWidget {
  const _SourceOnlyPreviewView({
    required this.title,
    required this.message,
    required this.onOpenCode,
  });

  final String title;
  final String message;
  final VoidCallback onOpenCode;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: scheme.primaryContainer,
                    child: FaIcon(
                      FontAwesomeIcons.fileCode,
                      size: 24,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onOpenCode,
                    icon: const FaIcon(FontAwesomeIcons.code, size: 14),
                    label: const Text('Open Code'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
