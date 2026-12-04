import 'package:flutter/material.dart';

/// Dark-first palette. The app is read in lecture halls and on buses, so the
/// surfaces are low-glare and the accent carries all the emphasis.
class AppColors {
  static const bg = Color(0xFF0B0D10);
  static const surface = Color(0xFF15181D);
  static const surfaceAlt = Color(0xFF1D2127);
  static const border = Color(0xFF272C34);
  static const textPrimary = Color(0xFFE8EAED);
  static const textSecondary = Color(0xFF9BA1AC);
  static const textMuted = Color(0xFF6B7280);
  static const accent = Color(0xFF6C8CFF);
  static const success = Color(0xFF3DD68C);
  static const warning = Color(0xFFF2A33C);
  static const danger = Color(0xFFF2555A);

  /// One colour per category so the feed is scannable without reading labels.
  static const categoryColors = <String, Color>{
    'hackathon': Color(0xFF6C8CFF),
    'contest': Color(0xFFF2A33C),
    'quiz': Color(0xFFCB7BFF),
    'internship': Color(0xFF3DD68C),
    'scholarship': Color(0xFF4ECDC4),
    'research': Color(0xFF7CA8FF),
    'workshop': Color(0xFFFF8FA3),
    'conference': Color(0xFFFFC857),
    'news': Color(0xFF9BA1AC),
  };

  static Color forCategory(String key) =>
      categoryColors[key] ?? AppColors.textSecondary;
}

const categoryIcons = <String, IconData>{
  'hackathon': Icons.code_rounded,
  'contest': Icons.emoji_events_rounded,
  'quiz': Icons.quiz_rounded,
  'internship': Icons.work_outline_rounded,
  'scholarship': Icons.school_rounded,
  'research': Icons.science_rounded,
  'workshop': Icons.build_rounded,
  'conference': Icons.groups_rounded,
  'news': Icons.public_rounded,
};

IconData iconForCategory(String key) =>
    categoryIcons[key] ?? Icons.bolt_rounded;

ThemeData buildTheme() {
  final base = ThemeData.dark(useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: AppColors.accent,
      secondary: AppColors.success,
      surface: AppColors.surface,
      error: AppColors.danger,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: AppColors.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: AppColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surfaceAlt,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.accent, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.danger),
      ),
      labelStyle: const TextStyle(color: AppColors.textSecondary),
      hintStyle: const TextStyle(color: AppColors.textMuted),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AppColors.accent),
    ),
    dividerTheme: const DividerThemeData(color: AppColors.border, space: 1),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.surfaceAlt,
      contentTextStyle: const TextStyle(color: AppColors.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      backgroundColor: AppColors.surface,
      selectedItemColor: AppColors.accent,
      unselectedItemColor: AppColors.textMuted,
      type: BottomNavigationBarType.fixed,
      elevation: 0,
    ),
  );
}
