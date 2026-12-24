import 'package:flutter/material.dart';

/// Servis AI colour tokens.
///
/// Registered on [ThemeData.extensions] so widgets can read the full palette
/// (including tokens Material's [ColorScheme] has no slot for, such as
/// semantic success/warning) with `context.appColors`.
///
/// Mapping to [ColorScheme] (see `AppTheme`):
/// * [background] -> scaffoldBackgroundColor (warm canvas)
/// * [card]       -> colorScheme.surface (white cards, sheets, dialogs)
/// * [surface]    -> colorScheme.surfaceContainerHighest (warm tinted panels)
/// * [border]     -> colorScheme.outline / outlineVariant / dividerColor
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.onAccent,
    required this.primaryTint,
    required this.onPrimaryTint,
    required this.background,
    required this.surface,
    required this.card,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.success,
    required this.warning,
    required this.error,
    required this.onError,
    required this.shadow,
  });

  /// Brand primary. Filled buttons, active states, send button.
  final Color primary;
  final Color onPrimary;

  /// Secondary orange accent. Used sparingly (dots, highlights).
  final Color accent;
  final Color onAccent;

  /// Light orange tile behind small icons (IconTileButton, stage icons).
  final Color primaryTint;
  final Color onPrimaryTint;

  /// Page canvas.
  final Color background;

  /// Tinted panel colour (one step darker than [background] in light mode).
  final Color surface;

  /// Card / sheet / dialog colour.
  final Color card;

  /// 1px hairline borders and dividers.
  final Color border;

  final Color textPrimary;

  /// Secondary text. Meets WCAG AA (4.5:1) on [card]; use [textMuted] for
  /// small text placed directly on [background] or [surface].
  final Color textSecondary;

  /// AA-safe secondary text for small sizes on [background] and [surface].
  final Color textMuted;

  final Color success;
  final Color warning;
  final Color error;
  final Color onError;

  /// Base colour for soft shadows.
  final Color shadow;

  static const AppColors light = AppColors(
    primary: Color(0xFFB54F28),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFFE97836),
    onAccent: Color(0xFF252522),
    primaryTint: Color(0xFFFBEFE8),
    onPrimaryTint: Color(0xFF7A3218),
    background: Color(0xFFF7F5F1),
    surface: Color(0xFFF0EDE7),
    card: Color(0xFFFFFFFF),
    border: Color(0xFFE8E4DE),
    textPrimary: Color(0xFF252522),
    textSecondary: Color(0xFF77736D),
    textMuted: Color(0xFF6E6A64),
    success: Color(0xFF3F7D58),
    warning: Color(0xFF9A6412),
    error: Color(0xFFB3362B),
    onError: Color(0xFFFFFFFF),
    shadow: Color(0xFF3A2A1A),
  );

  /// Warm dark variant. The accent orange is used as `primary` because
  /// #B54F28 is too dark to read as text on a near-black canvas.
  static const AppColors dark = AppColors(
    primary: Color(0xFFE97836),
    onPrimary: Color(0xFF1A0F08),
    accent: Color(0xFFF09458),
    onAccent: Color(0xFF1A0F08),
    primaryTint: Color(0xFF2E221B),
    onPrimaryTint: Color(0xFFF6C9AE),
    background: Color(0xFF141312),
    surface: Color(0xFF252220),
    card: Color(0xFF1E1C1A),
    border: Color(0xFF33302B),
    textPrimary: Color(0xFFF2EEE8),
    textSecondary: Color(0xFFA8A29A),
    textMuted: Color(0xFFA8A29A),
    success: Color(0xFF7FBF94),
    warning: Color(0xFFE0B25A),
    error: Color(0xFFEE8A7E),
    onError: Color(0xFF2A0D09),
    shadow: Color(0xFF000000),
  );

  @override
  AppColors copyWith({
    Color? primary,
    Color? onPrimary,
    Color? accent,
    Color? onAccent,
    Color? primaryTint,
    Color? onPrimaryTint,
    Color? background,
    Color? surface,
    Color? card,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? success,
    Color? warning,
    Color? error,
    Color? onError,
    Color? shadow,
  }) {
    return AppColors(
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      primaryTint: primaryTint ?? this.primaryTint,
      onPrimaryTint: onPrimaryTint ?? this.onPrimaryTint,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      card: card ?? this.card,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
      onError: onError ?? this.onError,
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      accent: l(accent, other.accent),
      onAccent: l(onAccent, other.onAccent),
      primaryTint: l(primaryTint, other.primaryTint),
      onPrimaryTint: l(onPrimaryTint, other.onPrimaryTint),
      background: l(background, other.background),
      surface: l(surface, other.surface),
      card: l(card, other.card),
      border: l(border, other.border),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textMuted: l(textMuted, other.textMuted),
      success: l(success, other.success),
      warning: l(warning, other.warning),
      error: l(error, other.error),
      onError: l(onError, other.onError),
      shadow: l(shadow, other.shadow),
    );
  }
}

extension AppColorsContext on BuildContext {
  /// Servis AI palette for the current theme. Falls back to the built-in
  /// palette matching the brightness if the extension is missing.
  AppColors get appColors {
    final theme = Theme.of(this);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light);
  }
}
