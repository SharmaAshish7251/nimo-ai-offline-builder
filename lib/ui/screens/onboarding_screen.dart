import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/catalog/model_catalog.dart';
import '../../state/app_providers.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const _onboardingDoneKey = 'nimo_onboarding_done';
  static const _userNameKey = 'nimo_user_display_name';

  final PageController _pageCtrl = PageController();
  final TextEditingController _nameCtrl = TextEditingController();
  int _pageIndex = 0;

  @override
  void dispose() {
    _pageCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish({bool downloadRecommended = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardingDoneKey, true);
    final trimmedName = _nameCtrl.text.trim();
    if (trimmedName.isNotEmpty) {
      await prefs.setString(_userNameKey, trimmedName);
    }

    if (downloadRecommended) {
      final profile = ref.read(deviceProfileProvider);
      final recommended = ModelCatalog.recommendedForTier(profile.tier);
      ref.read(modelsProvider.notifier).startDownload(recommended);
    }

    if (!mounted) return;
    context.go('/');
  }

  void _nextPage() {
    if (_pageIndex < 2) {
      _pageCtrl.nextPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final profile = ref.watch(deviceProfileProvider);
    final recommended = ModelCatalog.recommendedForTier(profile.tier);
    final ramGb = (profile.totalRamMb / 1024).round();

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/images/nimo_logo.png',
                          width: 28,
                          height: 28,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'Nimo AI',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => _finish(),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageCtrl,
                onPageChanged: (i) => setState(() => _pageIndex = i),
                children: [
                  _SlideShell(
                    visual: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: Image.asset(
                        'assets/images/nimo_logo.png',
                        width: 112,
                        height: 112,
                      ),
                    ),
                    title: '100% Private Local AI',
                    subtitle:
                        'Run AI directly on your phone with zero cloud API keys, zero tracking, and offline speed tuned for 4 GB+ RAM devices.',
                    highlights: const [
                      (FontAwesomeIcons.shieldHalved, 'Runs offline on-device'),
                      (FontAwesomeIcons.gaugeHigh, '4 GB RAM memory guard'),
                    ],
                  ),
                  _SlideShell(
                    visual: Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Center(
                        child: FaIcon(
                          FontAwesomeIcons.comments,
                          size: 40,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    title: 'Chat & App Builder',
                    subtitle:
                        'Use Chat for fast everyday answers, or switch to Builder to generate offline web & Kotlin apps with live preview.',
                    highlights: const [
                      (FontAwesomeIcons.comments, 'Chat: Quick local answers'),
                      (FontAwesomeIcons.hammer, 'Builder: Live Code & Preview'),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 84,
                              height: 84,
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: Center(
                                child: FaIcon(
                                  FontAwesomeIcons.microchip,
                                  size: 34,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'Personalize & Pick a Model',
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Detected ${ramGb}GB RAM. You can pull models from Hugging Face, Ollama, or ModelScope anytime.',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 18),
                          TextField(
                            controller: _nameCtrl,
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              labelText: 'Your Name (optional)',
                              hintText: 'Guest',
                              prefixIcon: const Padding(
                                padding: EdgeInsets.all(12),
                                child: FaIcon(FontAwesomeIcons.user, size: 14),
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: scheme.primary.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: scheme.primaryContainer,
                                  child: FaIcon(
                                    FontAwesomeIcons.bolt,
                                    size: 14,
                                    color: scheme.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Recommended: ${recommended.displayName}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        '${recommended.sizeReadable} • ${recommended.tierLabel}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(3, (i) {
                      final active = i == _pageIndex;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: active ? 22 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: active
                              ? scheme.primary
                              : scheme.outlineVariant,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 16),
                  if (_pageIndex < 2)
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _nextPage,
                        icon: const FaIcon(
                          FontAwesomeIcons.arrowRight,
                          size: 14,
                        ),
                        label: const Text('Continue'),
                      ),
                    )
                  else ...[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _finish(downloadRecommended: true),
                        icon: const FaIcon(
                          FontAwesomeIcons.download,
                          size: 14,
                        ),
                        label: Text(
                          'Download ${recommended.displayName.split(' ').take(2).join(' ')} & Start',
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => _finish(),
                        child: const Text('Enter App Without Downloading'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SlideShell extends StatelessWidget {
  const _SlideShell({
    required this.visual,
    required this.title,
    required this.subtitle,
    required this.highlights,
  });

  final Widget visual;
  final String title;
  final String subtitle;
  final List<(FaIconData, String)> highlights;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          visual,
          const SizedBox(height: 28),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 24),
          ...highlights.map(
            (h) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  FaIcon(h.$1, size: 14, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      h.$2,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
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
