import 'package:flutter/material.dart';

/// One full set of interface colours. [AppPalette.dark] is the "Pro tool" look shared with
/// the web app (2026-12-08, foto-mozaik `scripts/gen-ui-pro.mjs`): neutral zinc greys, ONE
/// orange accent for actions and selection, flat fills, no coloured glows.
/// [AppPalette.light] is the web's light version of the same look (zinc-100 ground, white
/// panels, deeper orange so it reads on white). Hex values are Tailwind's zinc/orange
/// steps, the same ones the web uses.
@immutable
class AppPalette {
  const AppPalette({
    required this.brightness,
    required this.background,
    required this.canvas,
    required this.surface,
    required this.surfaceRaised,
    required this.primary,
    required this.primaryBright,
    required this.accent,
    required this.onAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.error,
    required this.success,
    required this.warning,
    required this.gradientStart,
    required this.gradientEnd,
  });

  final Brightness brightness;
  final Color background,
      canvas,
      surface,
      surfaceRaised,
      primary,
      primaryBright,
      accent,
      onAccent,
      textPrimary,
      textSecondary,
      textMuted,
      border,
      error,
      success,
      warning,
      gradientStart,
      gradientEnd;

  static const dark = AppPalette(
    brightness: Brightness.dark,
    background: Color(0xFF0C0C0E),
    canvas: Color(0xFF070708),
    surface: Color(0xFF18181B), // zinc-900
    surfaceRaised: Color(0xFF27272A), // zinc-800
    primary: Color(0xFF3F3F46), // zinc-700
    primaryBright: Color(0xFF71717B), // zinc-500
    accent: Color(0xFFFF8904), // orange-400
    onAccent: Color(0xFF09090B), // zinc-950
    textPrimary: Color(0xFFFAFAFA), // zinc-50
    textSecondary: Color(0xFF9F9FA9), // zinc-400
    textMuted: Color(0xFF71717B), // zinc-500
    border: Color(0xFF2A2A2E),
    error: Color(0xFFFF637E), // rose-400
    success: Color(0xFF00D492), // emerald-400
    warning: Color(0xFFF2D28B), // pale amber
    gradientStart: Color(0xFFFF8904),
    gradientEnd: Color(0xFFFFB86A),
  );

  static const light = AppPalette(
    brightness: Brightness.light,
    background: Color(0xFFF4F4F5), // zinc-100, the web's light ground
    canvas: Color(0xFFE7E7EA), // web light `.ui-canvas`
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFEDEDEF), // tonal buttons, sheets: a step under white
    primary: Color(0xFFE4E4E7), // zinc-200: the chosen segment on a white track
    primaryBright: Color(0xFF71717B), // zinc-500
    accent: Color(0xFFD9480F), // web light accent
    onAccent: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF18181B), // zinc-900
    textSecondary: Color(0xFF52525C), // zinc-600
    textMuted: Color(0xFF71717B), // zinc-500
    border: Color(0xFFE4E4E7), // zinc-200
    error: Color(0xFFE7000B), // red-600
    success: Color(0xFF009966), // emerald-600
    warning: Color(0xFFB45309), // amber-700: the pale amber can't be read on white
    gradientStart: Color(0xFFD9480F),
    gradientEnd: Color(0xFFFF8904),
  );
}

/// The interface colours in use. Widgets must never hardcode colours — they read these,
/// which follow the active [AppPalette] (set by the app root from the Account setting
/// and the device's light/dark mode; see `theme/theme_mode.dart`). Because they are
/// read at build time they can't appear in `const` expressions.
abstract final class AppColors {
  static AppPalette _p = AppPalette.dark;

  static AppPalette get palette => _p;
  static bool get isLight => _p.brightness == Brightness.light;

  /// Switch palettes. Only the app root calls this (it then rebuilds every widget).
  static void use(AppPalette p) => _p = p;

  /// App canvas (web page ground).
  static Color get background => _p.background;

  /// Behind artwork (studio preview, the popup's zoom view): a step off the panels so
  /// the picture sits on its own ground (web `.ui-canvas`).
  static Color get canvas => _p.canvas;

  /// Cards, sheets, control panels.
  static Color get surface => _p.surface;

  /// Elevated elements, menus, dialogs, tonal buttons.
  static Color get surfaceRaised => _p.surfaceRaised;

  /// Selected chips / segments: a raised neutral, like the web's segmented control.
  /// Not the accent — the accent is for actions.
  static Color get primary => _p.primary;

  /// Selection borders, focus rings.
  static Color get primaryBright => _p.primaryBright;

  /// The one accent: primary actions, highlights, progress, links.
  static Color get accent => _p.accent;

  /// Text and icons on an [accent] fill.
  static Color get onAccent => _p.onAccent;

  /// Headings, primary body.
  static Color get textPrimary => _p.textPrimary;

  /// Secondary text, labels, captions.
  static Color get textSecondary => _p.textSecondary;

  /// Hints, metadata.
  static Color get textMuted => _p.textMuted;

  /// Hairline dividers, card edges.
  static Color get border => _p.border;

  /// Errors, destructive actions.
  static Color get error => _p.error;

  /// Confirmation, success toasts.
  static Color get success => _p.success;

  /// Gentle warnings (long phrases, invalid entries) — softer than [error].
  static Color get warning => _p.warning;

  // ── Accent pair (was the indigo → violet brand gradient) ──────────────────
  // Pro tool fills are flat ([AppGradients.brand] uses [accent] only); the pair is kept
  // for the loading shimmer's moving highlight.
  static Color get gradientStart => _p.gradientStart;
  static Color get gradientEnd => _p.gradientEnd;
}

/// Brand visual effects layered on top of [AppColors].
abstract final class AppGradients {
  /// Primary action fill — flat accent (a gradient object so existing call sites keep
  /// working).
  static LinearGradient get brand =>
      LinearGradient(colors: [AppColors.accent, AppColors.accent]);

  /// Card surface — flat, like the web panels.
  static LinearGradient get surface =>
      LinearGradient(colors: [AppColors.surface, AppColors.surface]);

  /// Light: a hairline lift like the web's light cards (`0 1px 3px`) — a big soft shadow
  /// reads as a grey smear under every card on a pale ground.
  static const _lightLift = [
    BoxShadow(color: Color(0x0F000000), blurRadius: 3, offset: Offset(0, 1)),
  ];

  /// Soft elevation shadow — depth without hard borders.
  static List<BoxShadow> elevation({double opacity = 0.35, double blur = 18}) =>
      AppColors.isLight ? _lightLift : [
        BoxShadow(
          color: Colors.black.withValues(alpha: opacity),
          blurRadius: blur,
          offset: Offset(0, blur * 0.4),
        ),
      ];

  /// Was a coloured glow; Pro tool uses neutral elevation only (coloured glows read as
  /// "generated"). [color] is ignored.
  static List<BoxShadow> glow(Color color, {double opacity = 0.45}) =>
      AppColors.isLight ? _lightLift : [
    BoxShadow(
      color: Colors.black.withValues(alpha: opacity * 0.6),
      blurRadius: 12,
      offset: const Offset(0, 4),
    ),
  ];
}
