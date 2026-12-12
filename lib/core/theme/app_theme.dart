import 'package:flutter/material.dart';

import '../editor/custom_syntax_highlighter.dart';

enum AppAppearanceMode { system, light, dark, amoled }

enum AppAccentPalette {
  oceanBlue('Ocean Blue', Color(0xFF2563EB)),
  emeraldMint('Emerald Mint', Color(0xFF10B981)),
  royalIndigo('Royal Indigo', Color(0xFF6366F1)),
  sunsetCoral('Sunset Coral', Color(0xFFF97316)),
  amberGold('Amber Gold', Color(0xFFD97706));

  const AppAccentPalette(this.label, this.seedColor);
  final String label;
  final Color seedColor;
}

class ThemeSettingsState {
  const ThemeSettingsState({
    this.mode = AppAppearanceMode.system,
    this.palette = AppAccentPalette.oceanBlue,
    this.useDynamicColor = false,
    this.codeFontSize = 13.0,
  });

  final AppAppearanceMode mode;
  final AppAccentPalette palette;
  final bool useDynamicColor;
  final double codeFontSize;

  ThemeSettingsState copyWith({
    AppAppearanceMode? mode,
    AppAccentPalette? palette,
    bool? useDynamicColor,
    double? codeFontSize,
  }) {
    return ThemeSettingsState(
      mode: mode ?? this.mode,
      palette: palette ?? this.palette,
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      codeFontSize: codeFontSize ?? this.codeFontSize,
    );
  }

  ThemeMode get flutterThemeMode => switch (mode) {
    AppAppearanceMode.system => ThemeMode.system,
    AppAppearanceMode.light => ThemeMode.light,
    AppAppearanceMode.dark || AppAppearanceMode.amoled => ThemeMode.dark,
  };

  bool isDarkFor(BuildContext context) {
    return switch (mode) {
      AppAppearanceMode.light => false,
      AppAppearanceMode.dark || AppAppearanceMode.amoled => true,
      AppAppearanceMode.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark,
    };
  }

  String get accentHex {
    final argb = palette.seedColor.toARGB32();
    return '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }
}

class AppThemeBuilder {
  static ThemeData buildLight({
    required AppAccentPalette palette,
    ColorScheme? dynamicScheme,
  }) {
    final scheme =
        dynamicScheme ??
        ColorScheme.fromSeed(
          seedColor: palette.seedColor,
          brightness: Brightness.light,
        );

    return _baseTheme(
      scheme: scheme,
      scaffoldBg: const Color(0xFFF8FAFC),
      cardColor: Colors.white,
    );
  }

  static ThemeData buildDark({
    required AppAccentPalette palette,
    required bool amoled,
    ColorScheme? dynamicScheme,
  }) {
    final baseScheme =
        dynamicScheme ??
        ColorScheme.fromSeed(
          seedColor: palette.seedColor,
          brightness: Brightness.dark,
        );

    final scheme = amoled
        ? baseScheme.copyWith(
            surface: const Color(0xFF000000),
            surfaceContainerLowest: const Color(0xFF000000),
            surfaceContainerLow: const Color(0xFF09090B),
            surfaceContainer: const Color(0xFF111114),
            surfaceContainerHigh: const Color(0xFF18181B),
            surfaceContainerHighest: const Color(0xFF222226),
          )
        : baseScheme;

    return _baseTheme(
      scheme: scheme,
      scaffoldBg: amoled ? const Color(0xFF000000) : const Color(0xFF0B1120),
      cardColor: amoled ? const Color(0xFF0D0D10) : const Color(0xFF111827),
    );
  }

  static SyntaxThemePalette codeThemeForBrightness(Brightness brightness) {
    return brightness == Brightness.dark
        ? SyntaxThemePalette.dark
        : SyntaxThemePalette.light;
  }

  static ThemeData _baseTheme({
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardColor,
  }) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh.withValues(alpha: 0.55),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardColor,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
