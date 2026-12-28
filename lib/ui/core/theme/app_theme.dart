import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

/// Builds the Material themes for Mercy Chart.
abstract final class AppTheme {
  static ThemeData light() {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: AppColors.sage,
      onPrimary: Colors.white,
      primaryContainer: AppColors.sageSoft,
      onPrimaryContainer: AppColors.ink,
      secondary: AppColors.amber,
      onSecondary: AppColors.ink,
      secondaryContainer: AppColors.amberSoft,
      onSecondaryContainer: AppColors.ink,
      error: AppColors.terracotta,
      onError: Colors.white,
      errorContainer: AppColors.terracottaSoft,
      onErrorContainer: Color(0xFF6B231A),
      surface: AppColors.warmCream,
      onSurface: AppColors.ink,
      onSurfaceVariant: AppColors.inkMuted,
      outline: AppColors.borderLight,
      outlineVariant: AppColors.softSand,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: AppColors.warmCream,
      surfaceContainer: AppColors.softSand,
      surfaceContainerHigh: Color(0xFFEDE3D4),
      surfaceContainerHighest: Color(0xFFE4D8C6),
    );

    return _buildTheme(colorScheme, cardColor: AppColors.cardLight);
  }

  static ThemeData dark() {
    const colorScheme = ColorScheme(
      brightness: Brightness.dark,
      primary: AppColors.sageDark,
      onPrimary: Color(0xFF0E2B26),
      primaryContainer: Color(0xFF214A43),
      onPrimaryContainer: AppColors.inkLight,
      secondary: AppColors.amberDark,
      onSecondary: Color(0xFF3A2405),
      secondaryContainer: Color(0xFF4F3818),
      onSecondaryContainer: AppColors.inkLight,
      error: AppColors.terracottaDark,
      onError: Color(0xFF4A1912),
      errorContainer: Color(0xFF5A2A23),
      onErrorContainer: AppColors.inkLight,
      surface: AppColors.deepSlate,
      onSurface: AppColors.inkLight,
      onSurfaceVariant: AppColors.inkLightMuted,
      outline: AppColors.borderDark,
      outlineVariant: Color(0xFF283735),
      surfaceContainerLowest: Color(0xFF101716),
      surfaceContainerLow: AppColors.surfaceDark,
      surfaceContainer: AppColors.cardDark,
      surfaceContainerHigh: Color(0xFF2A3B38),
      surfaceContainerHighest: Color(0xFF334744),
    );

    return _buildTheme(colorScheme, cardColor: AppColors.cardDark);
  }

  static ThemeData _buildTheme(
    ColorScheme colorScheme, {
    required Color cardColor,
  }) {
    final textTheme = ThemeData(
      brightness: colorScheme.brightness,
      useMaterial3: true,
    ).textTheme;

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
      textTheme: textTheme.copyWith(
        displaySmall: textTheme.displaySmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: colorScheme.onSurface,
        ),
        headlineMedium: textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: colorScheme.onSurface,
        ),
        headlineSmall: textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: colorScheme.onSurface,
        ),
        titleLarge: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: colorScheme.onSurface,
        ),
        titleMedium: textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: colorScheme.onSurface,
        ),
        bodyLarge: textTheme.bodyLarge?.copyWith(
          height: 1.4,
          color: colorScheme.onSurface,
        ),
        bodyMedium: textTheme.bodyMedium?.copyWith(
          height: 1.4,
          color: colorScheme.onSurfaceVariant,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: colorScheme.outline, width: 1.2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 56),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 56),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          side: BorderSide(color: colorScheme.outline, width: 1.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}
