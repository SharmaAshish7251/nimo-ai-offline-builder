import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/theme/app_theme.dart';
import 'state/app_providers.dart';
import 'ui/screens/onboarding_screen.dart';
import 'ui/shell/workspace_shell.dart';

class NimoAiApp extends ConsumerStatefulWidget {
  const NimoAiApp({super.key, this.showOnboarding = false});

  final bool showOnboarding;

  @override
  ConsumerState<NimoAiApp> createState() => _NimoAiAppState();
}

class _NimoAiAppState extends ConsumerState<NimoAiApp> {
  Color? _dynamicSeedColor;
  late final GoRouter _router = GoRouter(
    initialLocation: widget.showOnboarding ? '/onboarding' : '/',
    routes: [
      GoRoute(
        path: '/onboarding',
        builder: (_, _) => const OnboardingScreen(),
      ),
      GoRoute(
        path: '/',
        builder: (_, _) => const WorkspaceShell(),
      ),
    ],
  );

  @override
  void initState() {
    super.initState();
    _loadDynamicSeed();
  }

  Future<void> _loadDynamicSeed() async {
    try {
      final corePalette = await DynamicColorPlugin.getCorePalette();
      if (corePalette != null && mounted) {
        setState(() {
          _dynamicSeedColor = Color(corePalette.primary.get(40));
        });
        return;
      }
      final accent = await DynamicColorPlugin.getAccentColor();
      if (accent != null && mounted) {
        setState(() => _dynamicSeedColor = accent);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final themeSettings = ref.watch(themeProvider);
    final isAmoled = themeSettings.mode == AppAppearanceMode.amoled;
    final dynamicSeed =
        themeSettings.useDynamicColor ? _dynamicSeedColor : null;

    final lightDynamic = dynamicSeed != null
        ? ColorScheme.fromSeed(
            seedColor: dynamicSeed,
            brightness: Brightness.light,
          )
        : null;
    final darkDynamic = dynamicSeed != null
        ? ColorScheme.fromSeed(
            seedColor: dynamicSeed,
            brightness: Brightness.dark,
          )
        : null;

    final lightTheme = AppThemeBuilder.buildLight(
      palette: themeSettings.palette,
      dynamicScheme: lightDynamic,
    );
    final darkTheme = AppThemeBuilder.buildDark(
      palette: themeSettings.palette,
      amoled: isAmoled,
      dynamicScheme: darkDynamic,
    );

    return MaterialApp.router(
      title: 'Nimo AI',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeSettings.flutterThemeMode,
      routerConfig: _router,
    );
  }
}
