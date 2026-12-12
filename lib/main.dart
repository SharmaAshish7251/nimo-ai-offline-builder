import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/services/app_logger.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.instance.installGlobalHooks();
  var onboardingDone = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    onboardingDone = prefs.getBool('nimo_onboarding_done') ?? false;
  } catch (_) {}
  runApp(
    ProviderScope(
      child: NimoAiApp(showOnboarding: !onboardingDone),
    ),
  );
}
