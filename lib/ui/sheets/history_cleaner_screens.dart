import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/notifications_service.dart';
import '../../data/db/app_database.dart';
import '../../data/models/entities.dart';
import '../../data/repositories/project_workspace.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_popups.dart';
import '../widgets/nimo_toast.dart';

Future<void> showBuildHistorySheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final builds = ref.watch(buildsProvider);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.65,
          builder: (_, scrollCtrl) => ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            children: [
              Text(
                'Build & Publish History',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              if (builds.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('No exports or deployments yet.'),
                )
              else
                ...builds.map((b) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: FaIcon(
                        switch (b.format) {
                          BuildTargetFormat.github => FontAwesomeIcons.github,
                          BuildTargetFormat.vercel => FontAwesomeIcons.globe,
                          BuildTargetFormat.zip => FontAwesomeIcons.fileZipper,
                          _ => FontAwesomeIcons.android,
                        },
                        size: 18,
                      ),
                      title: Text(
                        '${b.projectName} (${b.format.name.toUpperCase()})',
                      ),
                      subtitle: Text('${b.status} • ${b.logSummary}'),
                      trailing: IconButton(
                        icon: const FaIcon(
                          FontAwesomeIcons.shareNodes,
                          size: 15,
                        ),
                        onPressed: () {
                          if (b.outputPathOrUrl.startsWith('https://')) {
                            launchUrl(
                              Uri.parse(b.outputPathOrUrl),
                              mode: LaunchMode.externalApplication,
                            );
                          } else if (File(b.outputPathOrUrl).existsSync()) {
                            SharePlus.instance.share(
                              ShareParams(files: [XFile(b.outputPathOrUrl)]),
                            );
                          }
                        },
                      ),
                    ),
                  );
                }),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showUpdatesInboxSheet(BuildContext context, WidgetRef ref) async {
  await ref.read(inboxProvider.notifier).markAllRead();
  if (!context.mounted) return;
  final initialMuted = await NotificationsService.instance.isRemoteMuted();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        var muted = initialMuted;
        return Consumer(
          builder: (ctx, ref, _) {
            final items = ref.watch(inboxProvider);
            final profile = ref.watch(deviceProfileProvider);
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.65,
              builder: (_, scrollCtrl) => ListView(
                controller: scrollCtrl,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                children: [
                  Row(
                    children: [
                      const FaIcon(FontAwesomeIcons.bell, size: 17),
                      const SizedBox(width: 10),
                      Text(
                        "What's New (Live Updates)",
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mute remote Firebase updates'),
                    subtitle: const Text(
                      'Offline task completion alerts stay active',
                    ),
                    value: muted,
                    onChanged: (v) async {
                      await NotificationsService.instance.setRemoteMuted(
                        v,
                        tier: profile.tier,
                      );
                      setModalState(() => muted = v);
                    },
                  ),
                  const Divider(),
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        'No remote updates received yet. Offline build and generation alerts appear in your system tray.',
                      ),
                    )
                  else
                    ...items.map(
                      (item) => ListTile(
                        leading: const FaIcon(
                          FontAwesomeIcons.wandMagicSparkles,
                          size: 16,
                        ),
                        title: Text(item.title),
                        subtitle: Text(item.body),
                        onTap: () => showLiveUpdateHeroPopup(
                          context: ctx,
                          title: item.title,
                          body: item.body,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    ),
  );
}

Future<void> showStorageCleanerSheet(BuildContext context, WidgetRef ref) async {
  var audit = await ProjectWorkspace.instance.auditStorage();
  if (!context.mounted) return;

  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        String fmt(int bytes) =>
            '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const FaIcon(FontAwesomeIcons.broom, size: 17),
                    const SizedBox(width: 10),
                    Text(
                      'Storage Cleaner',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Local AI Models (.gguf)'),
                  trailing: Text(fmt(audit.modelsBytes)),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Reclaimable Session & Build Temp Files'),
                  trailing: Text(fmt(audit.reclaimableBytes)),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      final freed = await ProjectWorkspace.instance
                          .cleanTemporaryCaches();
                      audit = await ProjectWorkspace.instance.auditStorage();
                      setModalState(() {});
                      ref.read(toastProvider.notifier).show(
                        'Cleared ${(freed / (1024 * 1024)).toStringAsFixed(1)} MB of temp cache',
                        kind: NimoToastKind.success,
                      );
                    },
                    icon: const FaIcon(FontAwesomeIcons.broom, size: 14),
                    label: const Text('Clear Temp Cache'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: audit.modelsBytes == 0
                        ? null
                        : () async {
                            final ok = await showConfirmPopup(
                              context: ctx,
                              title: 'Delete all downloaded models?',
                              message:
                                  'This frees ${fmt(audit.modelsBytes)} by removing all local .gguf model files.',
                              confirmLabel: 'Delete Models',
                              destructive: true,
                            );
                            if (!ok) return;
                            final downloaded = ref
                                .read(modelsProvider)
                                .where((m) => m.isDownloaded)
                                .toList();
                            for (final m in downloaded) {
                              await ref
                                  .read(modelsProvider.notifier)
                                  .deleteLocalModel(m);
                            }
                            audit = await ProjectWorkspace.instance
                                .auditStorage();
                            if (ctx.mounted) setModalState(() {});
                          },
                    icon: const FaIcon(FontAwesomeIcons.microchip, size: 14),
                    label: Text('Delete All Models (${fmt(audit.modelsBytes)})'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(ctx).colorScheme.error,
                    ),
                    onPressed: () async {
                      final ok = await showConfirmPopup(
                        context: ctx,
                        title: 'Delete all chats & projects?',
                        message:
                            'This permanently deletes all local chats, projects, and generated files.',
                        confirmLabel: 'Delete All',
                        destructive: true,
                      );
                      if (!ok) return;
                      final projects =
                          List<Project>.from(ref.read(workspaceProvider).projects);
                      for (final p in projects) {
                        await ref
                            .read(workspaceProvider.notifier)
                            .deleteProject(p);
                      }
                      await AppDatabase.instance.deleteProject('__nimo_chat__');
                      await ref
                          .read(workspaceProvider.notifier)
                          .startNewBlankProject();
                      audit = await ProjectWorkspace.instance.auditStorage();
                      if (ctx.mounted) setModalState(() {});
                      ref.read(toastProvider.notifier).show(
                        'All chats & projects deleted',
                        kind: NimoToastKind.info,
                      );
                    },
                    icon: const FaIcon(FontAwesomeIcons.trashCan, size: 14),
                    label: const Text('Delete All Chats & Projects'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> showHelpAndOemGuideSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const FaIcon(FontAwesomeIcons.shieldHalved, size: 17),
                const SizedBox(width: 10),
                Text(
                  'Background Reliability & Help',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Nimo AI runs AI models and app builds locally using a foreground service so you can switch apps freely.',
            ),
            const SizedBox(height: 10),
            const Text(
              '• Xiaomi / Redmi / Poco: Enable Autostart & set Battery Saver to "No restrictions".\n'
              '• Oppo / Vivo / Realme: Allow Background Activity in App Info → Battery usage.\n'
              '• Samsung: Set Battery optimization for Nimo AI to "Unrestricted".',
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Got it'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
