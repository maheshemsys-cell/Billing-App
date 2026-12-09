import 'package:flutter/material.dart';

import 'app_colors.dart';

ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;

  // ====================================================
  // COLOR SCHEME
  // ====================================================

  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,

    brightness: brightness,

    primary: dark
        ? AppColors.primaryLight
        : AppColors.primary,

    onPrimary: AppColors.white,

    secondary: dark
        ? AppColors.secondary
        : AppColors.secondaryDark,

    surface: dark
        ? AppColors.surfaceDark
        : AppColors.surfaceLight,

    error: AppColors.danger,
  );

  // ====================================================
  // APPLICATION THEME
  // ====================================================

  return ThemeData(
    useMaterial3: true,

    brightness: brightness,

    colorScheme: scheme,

    // ==================================================
    // SCAFFOLD
    // ==================================================

    scaffoldBackgroundColor: dark
        ? AppColors.surfaceDeepest
        : AppColors.surfaceLightAlt,

    // ==================================================
    // TEXT THEME
    // ==================================================

    textTheme: (
        dark
            ? ThemeData.dark()
            : ThemeData.light()
    ).textTheme.apply(
      bodyColor: dark
          ? AppColors.textOnDark
          : AppColors.textOnLight,

      displayColor: dark
          ? AppColors.textOnDark
          : AppColors.textOnLight,
    ),

    // ==================================================
    // APP BAR THEME
    // ==================================================

    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.transparent,

      foregroundColor: dark
          ? AppColors.textOnDark
          : AppColors.textOnLight,

      elevation: 0,

      centerTitle: false,
    ),

    // ==================================================
    // INPUT DECORATION THEME
    // ==================================================

    inputDecorationTheme: InputDecorationTheme(
      filled: true,

      fillColor: dark
          ? AppColors.white.withValues(alpha: 0.06)
          : AppColors.white.withValues(alpha: 0.58),

      hintStyle: TextStyle(
        color: dark
            ? AppColors.textOnDarkMuted
            : AppColors.textOnLightSecondary,
      ),

      labelStyle: TextStyle(
        color: dark
            ? AppColors.textOnDarkSecondary
            : AppColors.textOnLightSecondary,
      ),

      // DEFAULT BORDER

      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),

        borderSide: BorderSide(
          color: dark
              ? AppColors.glassBorderDark
              : AppColors.borderLight,
        ),
      ),

      // ENABLED BORDER

      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),

        borderSide: BorderSide(
          color: dark
              ? AppColors.glassBorderDark
              : AppColors.borderLight,
        ),
      ),

      // FOCUSED BORDER

      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),

        borderSide: BorderSide(
          color: scheme.primary,
          width: 1.5,
        ),
      ),
    ),

    // ==================================================
    // DIVIDER THEME
    // ==================================================

    dividerColor: dark
        ? AppColors.glassBorderDark
        : AppColors.borderLight,

    // ==================================================
    // CHIP THEME
    // ==================================================

    chipTheme: ChipThemeData(
      selectedColor: scheme.primary,

      side: BorderSide(
        color: scheme.outlineVariant,
      ),

      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
    ),
  );
}