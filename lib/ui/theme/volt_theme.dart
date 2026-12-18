import 'package:flutter/material.dart';

class VoltColors {
  VoltColors._();

  static const Color background = Color(0xFF090C11);
  static const Color sidebar = Color(0xFF0D1119);
  static const Color surfaceMuted = Color(0xFF0B0F17);
  static const Color surface = Color(0xFF121824);
  static const Color surfaceElevated = Color(0xFF172030);
  static const Color surfaceCardHover = Color(0xFF1D283C);
  static const Color border = Color(0xFF1F2A3E);
  static const Color borderSubtle = Color(0xFF172030);
  static const Color borderStrong = Color(0xFF2D3C57);
  static const Color borderActive = Color(0x66FFB020);
  static const Color borderEmeraldActive = Color(0x6622C55E);

  static const Color accentAmber = Color(0xFFFFB020);
  static const Color accentEmerald = Color(0xFF22C55E);
  static const Color accentCyan = Color(0xFF38BDF8);
  static const Color accentCoral = Color(0xFFF43F5E);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF64748B);

  static const Color bg70 = Color(0xB3090C11);
  static const Color amber08 = Color(0x14FFB020);
  static const Color amber10 = Color(0x1AFFB020);
  static const Color amber12 = Color(0x1FFFB020);
  static const Color amber14 = Color(0x24FFB020);
  static const Color amber16 = Color(0x29FFB020);
  static const Color amber18 = Color(0x2EFFB020);
  static const Color amber28 = Color(0x47FFB020);
  static const Color amber35 = Color(0x59FFB020);
  static const Color amber50 = Color(0x80FFB020);
  static const Color amber65 = Color(0xA6FFB020);

  static const Color cyan08 = Color(0x1438BDF8);
  static const Color cyan12 = Color(0x1F38BDF8);
  static const Color cyan14 = Color(0x2438BDF8);
  static const Color cyan18 = Color(0x2E38BDF8);
  static const Color cyan28 = Color(0x4738BDF8);
  static const Color cyan40 = Color(0x6638BDF8);
  static const Color cyan70 = Color(0xB338BDF8);

  static const Color emerald08 = Color(0x1422C55E);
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

  static const Color windowFrame = Color(0xFF1A2436);
  static const Color windowSkyTop = Color(0x660EA5E9);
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
      dividerColor: VoltColors.borderSubtle,
      splashFactory: InkSparkle.splashFactory,
      hoverColor: VoltColors.surfaceCardHover.withValues(alpha: 0.45),
      fontFamilyFallback: const [
        'Noto Sans',
        'Cantarell',
        'Inter',
        'DejaVu Sans',
        'sans-serif',
      ],
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: VoltColors.textPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.25,
          fontFeatures: [FontFeature.tabularFigures()],
          color: VoltColors.textPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          fontFeatures: [FontFeature.tabularFigures()],
          color: VoltColors.textPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          color: VoltColors.textSecondary,
        ),
        labelLarge: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        labelMedium: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: VoltColors.accentAmber,
          foregroundColor: const Color(0xFF090C12),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: VoltColors.textPrimary,
          side: const BorderSide(color: VoltColors.border),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          minimumSize: const Size(0, 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: VoltColors.textSecondary,
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          minimumSize: const Size(0, 34),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: VoltColors.surfaceMuted,
        isDense: true,
        labelStyle: const TextStyle(
          color: VoltColors.textSecondary,
          fontSize: 12.5,
        ),
        hintStyle: const TextStyle(
          color: VoltColors.textMuted,
          fontSize: 12.5,
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: VoltColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: VoltColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide:
              const BorderSide(color: VoltColors.accentAmber, width: 1.3),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(999),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.dragged)) {
            return VoltColors.borderStrong;
          }
          return VoltColors.border.withValues(alpha: 0.75);
        }),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 350),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        textStyle: const TextStyle(
          color: VoltColors.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        decoration: BoxDecoration(
          color: VoltColors.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: VoltColors.borderStrong),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: VoltColors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: VoltColors.borderStrong),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: VoltColors.surfaceElevated,
        elevation: 6,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: VoltColors.borderStrong),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: VoltColors.accentCyan,
        inactiveTrackColor: VoltColors.border,
        thumbColor: VoltColors.accentCyan,
        overlayColor: VoltColors.cyan18,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
      ),
    );
  }
}
