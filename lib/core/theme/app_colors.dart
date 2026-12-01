import 'package:flutter/material.dart';

/// Rayna app color palette.
///
/// Minimalis modern — soft, warm, dan personal (Light & Dark Mode).
class AppColors {
  AppColors._();

  // ── Light palette ────────────────────────────────────────────────────
  static const Color softIvory = Color(0xFFF8F6F2);
  static const Color charcoal = Color(0xFF252525);
  static const Color dustyRose = Color(0xFFC98491);
  static const Color warmGray = Color(0xFFE8E3DC);
  static const Color softSage = Color(0xFFDCE8DF);
  static const Color white = Color(0xFFFFFFFF);

  // ── Dark palette (warm romantic charcoal) ────────────────────────────
  static const Color darkScaffold = Color(0xFF141214);
  static const Color darkCard = Color(0xFF1F1B1F);
  static const Color darkInputFill = Color(0xFF2A242A);
  static const Color darkDivider = Color(0xFF352E35);
  static const Color darkTextPrimary = Color(0xFFF5F0EC);
  static const Color darkTextSecondary = Color(0xFFB5ABB0);
  static const Color darkTextHint = Color(0xFF7D7479);
  static const Color dustyRoseDark = Color(0xFFDB95A2);

  // ── Functional colors ────────────────────────────────────────────────
  static const Color error = Color(0xFFD94F4F);
  static const Color success = Color(0xFF5CAB7D);
  static const Color warning = Color(0xFFE6A84C);
  static const Color info = Color(0xFF6BA3C9);

  // ── Derived / helper colors (Light defaults for backward compatibility)
  static const Color textPrimary = charcoal;
  static const Color textSecondary = Color(0xFF6B6B6B);
  static const Color textHint = Color(0xFFA0A0A0);
  static const Color divider = Color(0xFFE0DDD8);
  static const Color scaffoldBackground = softIvory;
  static const Color cardBackground = white;
  static const Color inputFill = Color(0xFFF2F0EC);

  // ── Brightness-aware helpers ─────────────────────────────────────────
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color surfaceOf(BuildContext context) =>
      isDark(context) ? darkScaffold : scaffoldBackground;

  static Color cardOf(BuildContext context) =>
      isDark(context) ? darkCard : cardBackground;

  static Color inputFillOf(BuildContext context) =>
      isDark(context) ? darkInputFill : inputFill;

  static Color dividerOf(BuildContext context) =>
      isDark(context) ? darkDivider : divider;

  static Color textPrimaryOf(BuildContext context) =>
      isDark(context) ? darkTextPrimary : textPrimary;

  static Color textSecondaryOf(BuildContext context) =>
      isDark(context) ? darkTextSecondary : textSecondary;

  static Color accentOf(BuildContext context) =>
      isDark(context) ? dustyRoseDark : dustyRose;
}
