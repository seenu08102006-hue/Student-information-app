import 'package:flutter/material.dart';

import 'tokens.dart';

/// Plus Jakarta Sans, bundled in assets/fonts (see pubspec.yaml).
const appFontFamily = 'PlusJakartaSans';

/// The type scale (DESIGN.md). Colours default to primary text; use
/// `.copyWith(color: ...)` for secondary text.
class AppText {
  static const display = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 28,
    height: 34 / 28,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.6,
    color: AppColors.textPrimary,
  );

  static const headline = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.4,
    color: AppColors.textPrimary,
  );

  static const title = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    color: AppColors.textPrimary,
  );

  static const cardTitle = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 15.5,
    height: 21 / 15.5,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.1,
    color: AppColors.textPrimary,
  );

  static const body = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 14,
    height: 21 / 14,
    fontWeight: FontWeight.w400,
    color: AppColors.textPrimary,
  );

  static const bodySecondary = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 14,
    height: 21 / 14,
    fontWeight: FontWeight.w400,
    color: AppColors.textSecondary,
  );

  static const label = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w600,
    color: AppColors.textPrimary,
  );

  static const caption = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
  );

  static const overline = TextStyle(
    fontFamily: appFontFamily,
    fontSize: 11,
    height: 14 / 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.8,
    color: AppColors.textMuted,
  );

  /// Material's slots, so stock widgets (dialogs, list tiles, text fields)
  /// match the custom ones.
  static TextTheme textTheme() => const TextTheme(
        displaySmall: display,
        headlineMedium: headline,
        headlineSmall: headline,
        titleLarge: title,
        titleMedium: cardTitle,
        titleSmall: label,
        bodyLarge: body,
        bodyMedium: body,
        bodySmall: caption,
        labelLarge: label,
        labelMedium: caption,
        labelSmall: overline,
      );
}
