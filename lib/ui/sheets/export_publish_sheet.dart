import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/security/secret_scanner.dart';
import '../../core/security/secure_vault.dart';
import '../../core/services/native_bridge.dart';
import '../../core/services/notifications_service.dart';
import '../../core/services/publish_service.dart';
import '../../core/validation/preflight_validator.dart';
import '../../data/models/entities.dart';
import '../../data/repositories/project_workspace.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';
import 'integrations_sheet.dart';

const _uuid = Uuid();

Future<void> showExportPublishSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _ExportPublishContent(),
  );
}

class _ExportPublishContent extends ConsumerStatefulWidget {
  const _ExportPublishContent();

  @override
  ConsumerState<_ExportPublishContent> createState() =>
      _ExportPublishContentState();
}

class _ExportPublishContentState extends ConsumerState<_ExportPublishContent> {
  final _appNameCtrl = TextEditingController();
  final _repoNameCtrl = TextEditingController();
  final _commitCtrl = TextEditingController(
    text: 'Update app built with Nimo AI',
  );
  final _publish = PublishService();
  final _vault = SecureVault();

  String _selectedGlyph = 'N';
  bool _isPrivateRepo = true;
  bool _busy = false;
  String? _statusText;

  static const _glyphChoices = ['N', 'A', '★', '⚡', '♥', '</>'];

  @override
  void initState() {
    super.initState();
    final project = ref.read(workspaceProvider).activeProject;
    if (project != null) {
      _appNameCtrl.text = project.name;
      _repoNameCtrl.text = project.name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      if (_repoNameCtrl.text.isEmpty) _repoNameCtrl.text = 'nimo-app';
    }
  }

  @override
  void dispose() {
    _appNameCtrl.dispose();
    _repoNameCtrl.dispose();
    _commitCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final theme = ref.watch(themeProvider);
    final integrations = ref.watch(integrationsProvider);
    final project = ws.activeProject;
    final scheme = Theme.of(context).colorScheme;

    if (project == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Create or open a project first.'),
      );
    }

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) {
        return ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
          children: [
            Row(
              children: [
                FaIcon(
                  FontAwesomeIcons.rocket,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Text(
                  'Export & Publish',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _appNameCtrl,
              decoration: const InputDecoration(labelText: 'App Name'),
            ),
            const SizedBox(height: 12),
            Text(
              'Custom Launcher Icon',
              style: Theme.of(ctx).textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: _glyphChoices.map((g) {
                final selected = _selectedGlyph == g;
                return ChoiceChip(
                  selected: selected,
                  label: Text(g),
                  avatar: CircleAvatar(
                    backgroundColor: theme.palette.seedColor,
                    radius: 10,
                    child: Text(
                      g.substring(0, 1),
                      style: const TextStyle(fontSize: 10, color: Colors.white),
                    ),
                  ),
                  onSelected: (_) => setState(() => _selectedGlyph = g),
                );
              }).toList(),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Match My Nimo Theme Accent'),
              subtitle: Text('Carries ${theme.accentHex} into exported app'),
              value: ws.matchThemeOnPreview,
              onChanged: (v) =>
                  ref.read(workspaceProvider.notifier).setMatchTheme(v),
            ),
            if (_busy && _statusText != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(),
              const SizedBox(height: 6),
              Text(_statusText!, style: Theme.of(ctx).textTheme.bodySmall),
            ],
            const SizedBox(height: 14),
            Text(
              'ON-DEVICE EXPORT (100% OFFLINE)',
              style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            _ExportActionCard(
              icon: FontAwesomeIcons.android,
              title: 'Install / Share App (APK)',
              subtitle: 'Local WebView-wrapper APK built on your phone',
              onTap: _busy ? null : () => _exportPackage(project, 'apk'),
            ),
            _ExportActionCard(
              icon: FontAwesomeIcons.googlePlay,
              title: 'Play Store Bundle (AAB)',
              subtitle: 'Local App Bundle for Play Console distribution',
              onTap: _busy ? null : () => _exportPackage(project, 'aab'),
            ),
            _ExportActionCard(
              icon: FontAwesomeIcons.fileZipper,
              title: 'Compress & Download ZIP',
              subtitle: 'Packs MVC folder to Downloads & Share',
              onTap: _busy ? null : () => _exportZip(project),
            ),
            const SizedBox(height: 16),
            Text(
              'ONLINE PUBLISH & BACKUP (OPT-IN)',
              style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.9,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const FaIcon(FontAwesomeIcons.github, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            integrations.githubConnected
                                ? 'Push to GitHub (@${integrations.githubLogin})'
                                : 'Push to GitHub',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!integrations.githubConnected)
                          TextButton(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              showIntegrationsSheet(context, ref);
                            },
                            child: const Text('Connect'),
                          ),
                      ],
                    ),
                    if (integrations.githubConnected) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _repoNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Repository name',
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _commitCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Commit message',
                        ),
                      ),
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Private repository'),
                        value: _isPrivateRepo,
                        onChanged: (v) => setState(() => _isPrivateRepo = v),
                      ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.tonalIcon(
                          onPressed: _busy
                              ? null
                              : () => _pushGitHub(project, ws.files),
                          icon: const FaIcon(
                            FontAwesomeIcons.cloudArrowUp,
                            size: 14,
                          ),
                          label: const Text('Push Code to GitHub'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            _ExportActionCard(
              icon: FontAwesomeIcons.globe,
              title: integrations.vercelConnected
                  ? 'Deploy Live to Vercel (${integrations.vercelLogin})'
                  : 'Deploy Live to Vercel',
              subtitle: integrations.vercelConnected
                  ? 'Get an instant live https://*.vercel.app URL'
                  : 'Connect Vercel token in Integrations first',
              onTap: _busy
                  ? null
                  : () {
                      if (!integrations.vercelConnected) {
                        Navigator.of(ctx).pop();
                        showIntegrationsSheet(context, ref);
                      } else {
                        _deployVercel(project, ws.files);
                      }
                    },
            ),
          ],
        );
      },
    );
  }

  Future<void> _exportPackage(Project project, String format) async {
    if (project.type != ProjectType.web ||
        project.framework == 'react' ||
        project.framework == 'next') {
      ref
          .read(toastProvider.notifier)
          .show(
            'APK/AAB packaging is for Static HTML/CSS/JS apps. Use Source Code (ZIP) or GitHub for ${project.framework}.',
            kind: NimoToastKind.info,
          );
      return;
    }

    final ws = ref.read(workspaceProvider);
    final issues = PreflightValidator.validate(
      projectType: project.type,
      files: ws.files,
      framework: project.framework,
    ).where((i) => i.isError).toList();
    if (issues.isNotEmpty) {
      ref
          .read(toastProvider.notifier)
          .show(issues.first.message, kind: NimoToastKind.error);
      return;
    }

    final authed = await _vault.authenticateIfRequired(
      reason: 'Unlock signing to export ${format.toUpperCase()}',
    );
    if (!authed) return;

    setState(() {
      _busy = true;
      _statusText = 'Freeing RAM & packaging ${format.toUpperCase()} locally…';
    });

    // Mutual exclusion: unload LLM before local packaging
    await ref.read(modelsProvider.notifier).unloadActiveModel();

    final exportsPath = await ProjectWorkspace.instance.exportsDirPath();
    final safeName = project.name.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    final outPath = p.join(exportsPath, '$safeName.$format');
    final theme = ref.read(themeProvider);

    final res = await NativeBridge.instance.buildWebWrapperPackage(
      projectId: project.id,
      projectName: _appNameCtrl.text.trim().isEmpty
          ? project.name
          : _appNameCtrl.text.trim(),
      packageId: project.packageId,
      wwwDirPath: project.rootPath,
      format: format,
      outputPath: outPath,
      iconGlyph: _selectedGlyph,
      accentHex: theme.accentHex,
    );

    await ref
        .read(buildsProvider.notifier)
        .recordBuild(
          BuildRecord(
            id: _uuid.v4(),
            projectId: project.id,
            projectName: project.name,
            format: format == 'aab'
                ? BuildTargetFormat.aab
                : BuildTargetFormat.apk,
            pathUsed: 'web_wrapper',
            status: res.success ? 'success' : 'staged',
            outputPathOrUrl: res.outputPath,
            logSummary: res.log,
            createdAt: DateTime.now(),
          ),
        );

    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusText = null;
    });

    if (res.success) {
      await NotificationsService.instance.showOfflineTaskComplete(
        title: '${project.name} built',
        body: 'Tap to install or share your ${format.toUpperCase()}.',
        actionPayload: res.outputPath,
        isBuild: true,
      );
      if (!mounted) return;
      await showCelebrationPopup(
        context: context,
        title: 'Your App is Ready!',
        subtitle: 'Built ${format.toUpperCase()} 100% locally on your phone.',
        copyableValue: res.outputPath,
        primaryLabel: 'Share / Install ${format.toUpperCase()}',
        onPrimary: () => SharePlus.instance.share(
          ShareParams(
            files: [XFile(res.outputPath)],
            text: '${project.name} (${format.toUpperCase()})',
          ),
        ),
      );
    } else {
      ref
          .read(toastProvider.notifier)
          .show(
            'APK/AAB base template not bundled yet—use Source Code (ZIP), GitHub, or Vercel.',
            kind: NimoToastKind.warning,
          );
    }
  }

  Future<void> _exportZip(Project project) async {
    setState(() {
      _busy = true;
      _statusText = 'Compressing source ZIP…';
    });
    final ws = ref.read(workspaceProvider);
    final res = await ProjectWorkspace.instance.downloadProjectZip(
      project: project,
      allProjects: ws.projects,
      filesOverride: ws.files.isNotEmpty ? ws.files : null,
    );
    await ref
        .read(buildsProvider.notifier)
        .recordBuild(
          BuildRecord(
            id: _uuid.v4(),
            projectId: project.id,
            projectName: project.name,
            format: BuildTargetFormat.zip,
            pathUsed: 'zip',
            status: 'success',
            outputPathOrUrl: res.publicLocation,
            logSummary: 'Compressed MVC project into ${res.fileName}',
            createdAt: DateTime.now(),
          ),
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusText = null;
    });
    await showCelebrationPopup(
      context: context,
      title: res.savedToDownloads ? 'Saved to Downloads!' : 'Source ZIP Ready!',
      subtitle: res.savedToDownloads
          ? '${res.fileName} saved to Downloads with MVC folders & offline assets.'
          : 'Includes all MVC folders and offline assets.',
      copyableValue: res.publicLocation,
      primaryLabel: 'Share ZIP',
      onPrimary: () => SharePlus.instance.share(
        ShareParams(
          files: [XFile(res.zipPath)],
          text: '${project.name} Source (${res.fileName})',
        ),
      ),
    );
  }

  Future<void> _pushGitHub(Project project, Map<String, String> files) async {
    final secrets = SecretScanner.scanFiles(files);
    if (secrets.isNotEmpty) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Blocked: ${secrets.first.kind} found in ${secrets.first.filePath}',
            kind: NimoToastKind.error,
          );
      return;
    }

    final repo = _repoNameCtrl.text.trim();
    final consented = await showPublishConsentPopup(
      context: context,
      destination: 'GitHub',
      targetName: repo,
      files: files.keys.toList()..sort(),
    );
    if (!consented || !mounted) return;

    setState(() {
      _busy = true;
      _statusText = 'Pushing ${files.length} files to GitHub…';
    });

    final res = await _publish.pushToGitHub(
      repoName: repo,
      isPrivate: _isPrivateRepo,
      commitMessage: _commitCtrl.text.trim().isEmpty
          ? 'Built with Nimo AI'
          : _commitCtrl.text.trim(),
      files: files,
    );

    await ref
        .read(buildsProvider.notifier)
        .recordBuild(
          BuildRecord(
            id: _uuid.v4(),
            projectId: project.id,
            projectName: project.name,
            format: BuildTargetFormat.github,
            pathUsed: 'github_api',
            status: res.success ? 'success' : 'failed',
            outputPathOrUrl: res.url,
            logSummary: res.message,
            createdAt: DateTime.now(),
          ),
        );

    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusText = null;
    });

    if (res.success) {
      await showCelebrationPopup(
        context: context,
        title: 'Pushed to GitHub!',
        subtitle: res.message,
        copyableValue: res.url,
        primaryLabel: 'Open Repository',
        onPrimary: () =>
            launchUrl(Uri.parse(res.url), mode: LaunchMode.externalApplication),
      );
    } else {
      ref
          .read(toastProvider.notifier)
          .show(res.message, kind: NimoToastKind.error);
    }
  }

  Future<void> _deployVercel(Project project, Map<String, String> files) async {
    final secrets = SecretScanner.scanFiles(files);
    if (secrets.isNotEmpty) {
      ref
          .read(toastProvider.notifier)
          .show(
            'Blocked: ${secrets.first.kind} found in ${secrets.first.filePath}',
            kind: NimoToastKind.error,
          );
      return;
    }

    final consented = await showPublishConsentPopup(
      context: context,
      destination: 'Vercel',
      targetName: project.name,
      files: files.keys.toList()..sort(),
    );
    if (!consented || !mounted) return;

    setState(() {
      _busy = true;
      _statusText = 'Deploying live to Vercel…';
    });

    final res = await _publish.deployToVercel(
      projectName: project.name,
      files: files,
    );

    await ref
        .read(buildsProvider.notifier)
        .recordBuild(
          BuildRecord(
            id: _uuid.v4(),
            projectId: project.id,
            projectName: project.name,
            format: BuildTargetFormat.vercel,
            pathUsed: 'vercel_api',
            status: res.success ? 'success' : 'failed',
            outputPathOrUrl: res.url,
            logSummary: res.message,
            createdAt: DateTime.now(),
          ),
        );

    if (!mounted) return;
    setState(() {
      _busy = false;
      _statusText = null;
    });

    if (res.success) {
      await showCelebrationPopup(
        context: context,
        title: 'Live on Vercel!',
        subtitle: 'Your app is now deployed and shareable online.',
        copyableValue: res.url,
        primaryLabel: 'Open Live Site',
        onPrimary: () =>
            launchUrl(Uri.parse(res.url), mode: LaunchMode.externalApplication),
      );
    } else {
      ref
          .read(toastProvider.notifier)
          .show(res.message, kind: NimoToastKind.error);
    }
  }
}

class _ExportActionCard extends StatelessWidget {
  const _ExportActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final FaIconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          child: FaIcon(icon, size: 16, color: scheme.onPrimaryContainer),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle),
        trailing: const FaIcon(FontAwesomeIcons.chevronRight, size: 13),
        onTap: onTap,
      ),
    );
  }
}
