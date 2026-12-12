import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/services/app_logger.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.instance.installGlobalHooks();
  runApp(
    const ProviderScope(
      child: NimoAiApp(),
    ),
  );
}
