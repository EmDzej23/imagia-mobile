import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Interface type scale in Geist (the web's Pro tool typeface, 2026-12-08), bundled
/// (see pubspec `fonts:`), falling back to Inter for anything Geist lacks. Word art
/// and video keep drawing with Inter by name. Numbers use tabular figures so they
/// don't jitter while sliders move.
abstract final class AppTypography {
  static const String fontFamily = 'Geist';
  static const List<String> fontFamilyFallback = ['Inter'];
  static const _tabular = [FontFeature.tabularFigures()];

  /// Screen headline in the body (flow steps, sign-in): big, tight, confident.
  static TextStyle get largeTitle => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 28,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: -0.7,
    color: AppColors.textPrimary,
  );

  /// Section and app-bar titles.
  static TextStyle get headline => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 17,
    fontWeight: FontWeight.w600,
    height: 1.3,
    letterSpacing: -0.2,
    color: AppColors.textPrimary,
  );

  /// Small caps-style label above a group ("STEP 1 OF 2", "MODE").
  static TextStyle get overline => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: 0.9,
    color: AppColors.textMuted,
  );

  /// Text on the big buttons.
  static TextStyle get button => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: -0.1,
    color: AppColors.textPrimary,
  );

  static TextStyle get display => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 28,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: -0.7,
    color: AppColors.textPrimary,
  );

  static TextStyle get title => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 1.3,
    letterSpacing: -0.3,
    color: AppColors.textPrimary,
  );

  static TextStyle get body => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 16,
    fontWeight: FontWeight.w400,
    height: 1.4,
    color: AppColors.textPrimary,
  );

  static TextStyle get label => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    height: 1.3,
    color: AppColors.textPrimary,
  );

  static TextStyle get caption => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.35,
    color: AppColors.textSecondary,
  );

  /// Tabular variant for live numeric values (counts, density, percentages).
  static TextStyle number(TextStyle base) =>
      base.copyWith(fontFeatures: _tabular);
}
