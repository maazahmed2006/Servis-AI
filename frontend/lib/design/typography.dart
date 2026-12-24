import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';

/// Type scale.
///
/// * display / headline: Instrument Serif (light, slightly condensed serif)
///   for large headings and key numbers. The family ships a single 400 weight.
/// * title / body / label: Inter.
///
/// [useGoogleFonts] is false only in widget tests, where google_fonts would
/// try to download font files over the network. The sizes stay the same.
abstract final class AppTypography {
  static TextTheme textTheme(AppColors c, {bool useGoogleFonts = true}) {
    TextStyle serif(double size, double height, double tracking) {
      final base = TextStyle(
        fontSize: size,
        height: height,
        letterSpacing: tracking,
        fontWeight: FontWeight.w400,
        color: c.textPrimary,
      );
      return useGoogleFonts
          ? GoogleFonts.instrumentSerif(textStyle: base)
          : base;
    }

    TextStyle sans(
      double size,
      FontWeight weight,
      double height, {
      double tracking = 0,
      Color? color,
    }) {
      final base = TextStyle(
        fontSize: size,
        fontWeight: weight,
        height: height,
        letterSpacing: tracking,
        color: color ?? c.textPrimary,
      );
      return useGoogleFonts ? GoogleFonts.inter(textStyle: base) : base;
    }

    return TextTheme(
      displayLarge: serif(64, 1.02, -1.0),
      displayMedium: serif(52, 1.04, -0.8),
      displaySmall: serif(42, 1.08, -0.5),
      headlineLarge: serif(36, 1.1, -0.4),
      headlineMedium: serif(30, 1.15, -0.2),
      headlineSmall: serif(26, 1.2, 0),
      titleLarge: sans(20, FontWeight.w600, 1.3, tracking: -0.2),
      titleMedium: sans(16, FontWeight.w600, 1.35, tracking: -0.1),
      titleSmall: sans(14, FontWeight.w600, 1.4),
      bodyLarge: sans(16, FontWeight.w400, 1.55),
      bodyMedium: sans(14, FontWeight.w400, 1.5),
      bodySmall: sans(12, FontWeight.w400, 1.45, color: c.textMuted),
      labelLarge: sans(14, FontWeight.w600, 1.2, tracking: 0.1),
      labelMedium: sans(12, FontWeight.w500, 1.2, tracking: 0.2),
      labelSmall: sans(11, FontWeight.w500, 1.2, tracking: 0.4),
    );
  }
}
