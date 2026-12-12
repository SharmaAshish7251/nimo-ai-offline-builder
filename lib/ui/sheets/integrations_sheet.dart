import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/publish_service.dart';
import '../../state/app_providers.dart';
import '../widgets/nimo_toast.dart';

Future<void> showIntegrationsSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _IntegrationsContent(),
  );
}

class _IntegrationsContent extends ConsumerStatefulWidget {
  const _IntegrationsContent();

  @override
  ConsumerState<_IntegrationsContent> createState() =>
      _IntegrationsContentState();
}

class _IntegrationsContentState extends ConsumerState<_IntegrationsContent> {
  final _publish = PublishService();
  final _ghTokenCtrl = TextEditingController();
  final _vercelTokenCtrl = TextEditingController();
  GitHubDeviceCode? _deviceCode;
  Timer? _pollTimer;
  bool _busy = false;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _ghTokenCtrl.dispose();
    _vercelTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _startGitHubDeviceFlow() async {
    setState(() => _busy = true);
    try {
      final code = await _publish.startGitHubDeviceFlow();
      if (!mounted) return;
      setState(() {
        _deviceCode = code;
        _busy = false;
      });
      await Clipboard.setData(ClipboardData(text: code.userCode));
      await launchUrl(
        Uri.parse(code.verificationUri),
        mode: LaunchMode.externalApplication,
      );

      _pollTimer?.cancel();
      _pollTimer = Timer.periodic(
        Duration(seconds: code.intervalSeconds.clamp(5, 15)),
        (t) async {
          final res = await _publish.pollGitHubDeviceToken(code);
          if (res.connected) {
            t.cancel();
            await ref.read(integrationsProvider.notifier).refresh();
            if (mounted) {
              setState(() => _deviceCode = null);
              ref.read(toastProvider.notifier).show(
                'Connected GitHub as ${res.login}',
                kind: NimoToastKind.success,
              );
            }
          }
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ref.read(toastProvider.notifier).show(
          'Could not start GitHub sign-in. You can paste a Personal Access Token below.',
          kind: NimoToastKind.warning,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(integrationsProvider);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FaIcon(FontAwesomeIcons.plug, size: 17, color: scheme.primary),
                const SizedBox(width: 10),
                Text(
                  'Publish Integrations (Optional)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Tokens stay encrypted in Android Keystore and are never uploaded unless you click Push or Deploy.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const FaIcon(FontAwesomeIcons.github, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.githubConnected
                                ? 'GitHub (@${state.githubLogin})'
                                : 'GitHub',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (state.githubConnected)
                          TextButton(
                            onPressed: () => ref
                                .read(integrationsProvider.notifier)
                                .disconnectGitHub(),
                            child: const Text('Disconnect'),
                          ),
                      ],
                    ),
                    if (!state.githubConnected) ...[
                      const SizedBox(height: 10),
                      if (_deviceCode != null)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Code copied: ${_deviceCode!.userCode} — waiting for browser approval…',
                          ),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : _startGitHubDeviceFlow,
                          icon: const FaIcon(FontAwesomeIcons.github, size: 14),
                          label: const Text('Connect with GitHub Device Code'),
                        ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ghTokenCtrl,
                              obscureText: true,
                              decoration: const InputDecoration(
                                labelText: 'Or paste GitHub Token (repo scope)',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () async {
                              final res = await _publish.connectGitHubWithToken(
                                _ghTokenCtrl.text,
                              );
                              if (!mounted) return;
                              if (res.connected) {
                                _ghTokenCtrl.clear();
                                await ref
                                    .read(integrationsProvider.notifier)
                                    .refresh();
                                ref.read(toastProvider.notifier).show(
                                  'Connected GitHub (@${res.login})',
                                  kind: NimoToastKind.success,
                                );
                              } else {
                                ref.read(toastProvider.notifier).show(
                                  res.error ?? 'Failed',
                                  kind: NimoToastKind.error,
                                );
                              }
                            },
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const FaIcon(FontAwesomeIcons.rocket, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.vercelConnected
                                ? 'Vercel (${state.vercelLogin})'
                                : 'Vercel',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (state.vercelConnected)
                          TextButton(
                            onPressed: () => ref
                                .read(integrationsProvider.notifier)
                                .disconnectVercel(),
                            child: const Text('Disconnect'),
                          ),
                      ],
                    ),
                    if (!state.vercelConnected) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _vercelTokenCtrl,
                              obscureText: true,
                              decoration: const InputDecoration(
                                labelText: 'Vercel Access Token',
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () async {
                              final res = await _publish.connectVercelWithToken(
                                _vercelTokenCtrl.text,
                              );
                              if (!mounted) return;
                              if (res.connected) {
                                _vercelTokenCtrl.clear();
                                await ref
                                    .read(integrationsProvider.notifier)
                                    .refresh();
                                ref.read(toastProvider.notifier).show(
                                  'Connected Vercel (${res.login})',
                                  kind: NimoToastKind.success,
                                );
                              } else {
                                ref.read(toastProvider.notifier).show(
                                  res.error ?? 'Failed',
                                  kind: NimoToastKind.error,
                                );
                              }
                            },
                            child: const Text('Save'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
