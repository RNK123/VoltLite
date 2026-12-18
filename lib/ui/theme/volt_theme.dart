import 'package:flutter/material.dart';

class VoltColors {
  VoltColors._();

  static const Color background = Color(0xFF080B10);
  static const Color surface = Color(0xFF111622);
  static const Color surfaceElevated = Color(0xFF192233);
  static const Color surfaceCardHover = Color(0xFF1F2A3E);
  static const Color border = Color(0xFF243045);
  static const Color borderSubtle = Color(0xFF1B2436);
  static const Color borderActive = Color(0x66FFB020);
  static const Color borderEmeraldActive = Color(0x6622C55E);

  static const Color accentAmber = Color(0xFFFFB020);
  static const Color accentEmerald = Color(0xFF22C55E);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentCoral = Color(0xFFF43F5E);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);

  static const Color bg70 = Color(0xB3080B10);
  static const Color amber10 = Color(0x1AFFB020);
  static const Color amber14 = Color(0x24FFB020);
  static const Color amber16 = Color(0x29FFB020);
  static const Color amber18 = Color(0x2EFFB020);
  static const Color amber28 = Color(0x47FFB020);
  static const Color amber35 = Color(0x59FFB020);
  static const Color amber50 = Color(0x80FFB020);
  static const Color amber65 = Color(0xA6FFB020);

  static const Color cyan12 = Color(0x1F38BDF8);
  static const Color cyan14 = Color(0x2438BDF8);
  static const Color cyan18 = Color(0x2E38BDF8);
  static const Color cyan28 = Color(0x4738BDF8);
  static const Color cyan40 = Color(0x6638BDF8);
  static const Color cyan70 = Color(0xB338BDF8);

  static const Color emerald12 = Color(0x1F22C55E);
  static const Color emerald14 = Color(0x2422C55E);
  static const Color emerald18 = Color(0x2E22C55E);
  static const Color emerald28 = Color(0x4722C55E);
  static const Color emerald40 = Color(0x6622C55E);
  static const Color emerald65 = Color(0xA622C55E);

  static const Color coral12 = Color(0x1FF43F5E);
  static const Color coral14 = Color(0x24F43F5E);
  static const Color coral28 = Color(0x47F43F5E);
  static const Color coral60 = Color(0x99F43F5E);

  static const Color windowFrame = Color(0xFF1E293B);
  static const Color windowSkyTop = Color(0x590EA5E9);
  static const Color shutterSlat = Color(0xFF475569);
}

class VoltTheme {
  VoltTheme._();

  static ThemeData buildDarkTheme() {
    const scheme = ColorScheme.dark(
      primary: VoltColors.accentAmber,
      onPrimary: Color(0xFF090C12),
      secondary: VoltColors.accentCyan,
      onSecondary: Color(0xFF090C12),
      tertiary: VoltColors.accentEmerald,
      surface: VoltColors.surface,
      onSurface: VoltColors.textPrimary,
      surfaceContainerHighest: VoltColors.surfaceElevated,
      onSurfaceVariant: VoltColors.textSecondary,
      outline: VoltColors.border,
      error: VoltColors.accentCoral,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: VoltColors.background,
      canvasColor: VoltColors.surface,
      dividerColor: VoltColors.border,
      fontFamilyFallback: const ['Inter', 'Roboto', 'Noto Sans', 'sans-serif'],
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.bold,
          letterSpacing: -0.5,
          color: VoltColors.textPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          fontFeatures: [FontFeature.tabularFigures()],
          color: VoltColors.textPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
          color: VoltColors.textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 14,
          color: VoltColors.textSecondary,
        ),
        labelLarge: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: VoltColors.surfaceElevated,
        labelStyle: const TextStyle(color: VoltColors.textSecondary, fontSize: 13),
        hintStyle: const TextStyle(color: Color(0x9994A3B8), fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VoltColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VoltColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VoltColors.accentAmber, width: 1.4),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: VoltColors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: VoltColors.border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: VoltColors.surfaceElevated,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: VoltColors.border),
        ),
      ),
    );
  }
}
