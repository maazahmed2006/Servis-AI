import 'package:flutter/material.dart';

import 'app_colors.dart';

/// Spacing scale (logical pixels).
abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Corner radii.
abstract final class AppRadii {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}

/// Very soft, warm shadows. Dark mode relies on borders more than shadows.
abstract final class AppShadows {
  /// Resting cards.
  static List<BoxShadow> soft(AppColors c, Brightness b) {
    final isDark = b == Brightness.dark;
    return [
      BoxShadow(
        color: c.shadow.withValues(alpha: isDark ? 0.24 : 0.05),
        blurRadius: 24,
        offset: const Offset(0, 8),
      ),
      BoxShadow(
        color: c.shadow.withValues(alpha: isDark ? 0.16 : 0.03),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
    ];
  }

  /// Elevated elements such as the prompt box and the floating CTA.
  static List<BoxShadow> raised(AppColors c, Brightness b) {
    final isDark = b == Brightness.dark;
    return [
      BoxShadow(
        color: c.shadow.withValues(alpha: isDark ? 0.36 : 0.08),
        blurRadius: 40,
        offset: const Offset(0, 16),
      ),
      BoxShadow(
        color: c.shadow.withValues(alpha: isDark ? 0.2 : 0.04),
        blurRadius: 6,
        offset: const Offset(0, 2),
      ),
    ];
  }
}

/// Width breakpoints: mobile < 600 <= tablet <= 1024 < desktop.
enum ScreenSize { mobile, tablet, desktop }

abstract final class Breakpoints {
  static const double tablet = 600;
  static const double desktop = 1024;

  static ScreenSize of(double width) {
    if (width < tablet) return ScreenSize.mobile;
    if (width <= desktop) return ScreenSize.tablet;
    return ScreenSize.desktop;
  }
}
