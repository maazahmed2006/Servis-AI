import 'package:flutter/material.dart';

import 'design/app_colors.dart';
import 'design/tokens.dart';
import 'design/typography.dart';

/// App-wide ThemeData built from the Servis AI design tokens in `lib/design/`.
///
/// `AppTheme.lightTheme` / `AppTheme.darkTheme` stay the entry points used by
/// `main.dart`; [build] exists so tests can build the same theme without
/// google_fonts network fetches.
class AppTheme {
  // Legacy purple brand colours. Not used by the new design system; kept so
  // any code still referencing them keeps compiling. Do not use in new code.
  static const Color kPurple900 = Color(0xFF1E1B4B);
  static const Color kPurple700 = Color(0xFF4C1D95);
  static const Color kPurple400 = Color(0xFF7C3AED);
  static const Color kPurple300 = Color(0xFFA78BFA);
  static const Color kPurple200 = Color(0xFFC4B5FD);
  static const Color kPurple100 = Color(0xFFDDD6FE);
  static const Color kPurple50 = Color(0xFFEDE9FE);

  static final ThemeData lightTheme = build(Brightness.light);
  static final ThemeData darkTheme = build(Brightness.dark);

  static ThemeData build(Brightness brightness, {bool useGoogleFonts = true}) {
    final isDark = brightness == Brightness.dark;
    final c = isDark ? AppColors.dark : AppColors.light;
    final text = AppTypography.textTheme(c, useGoogleFonts: useGoogleFonts);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primaryTint,
      onPrimaryContainer: c.onPrimaryTint,
      secondary: c.accent,
      onSecondary: c.onAccent,
      secondaryContainer: c.primaryTint,
      onSecondaryContainer: c.onPrimaryTint,
      tertiary: c.success,
      onTertiary: isDark ? c.background : Colors.white,
      error: c.error,
      onError: c.onError,
      surface: c.card,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLowest: c.card,
      surfaceContainerLow: c.background,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surface,
      surfaceContainerHighest: c.surface,
      outline: c.border,
      outlineVariant: c.border,
      shadow: c.shadow,
      scrim: Colors.black,
      inverseSurface: c.textPrimary,
      onInverseSurface: c.background,
      inversePrimary: isDark ? AppColors.light.primary : AppColors.dark.primary,
      surfaceTint: Colors.transparent,
    );

    const pill = StadiumBorder();
    const buttonPadding = EdgeInsets.symmetric(
      horizontal: AppSpacing.lg,
      vertical: AppSpacing.md,
    );
    final buttonText = text.labelLarge!.copyWith(fontSize: 15);

    OutlineInputBorder inputBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: AppRadii.mdAll,
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.background,
      canvasColor: c.background,
      dividerColor: c.border,
      shadowColor: c.shadow,
      textTheme: text,
      primaryTextTheme: text,
      iconTheme: IconThemeData(color: c.textPrimary, size: 22),
      extensions: [c],
      appBarTheme: AppBarTheme(
        backgroundColor: c.background,
        foregroundColor: c.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
        iconTheme: IconThemeData(color: c.textPrimary),
      ),
      cardTheme: CardThemeData(
        color: c.card,
        surfaceTintColor: Colors.transparent,
        shadowColor: c.shadow.withValues(alpha: isDark ? 0.3 : 0.06),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdAll,
          side: BorderSide(color: c.border),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          disabledBackgroundColor: c.surface,
          disabledForegroundColor: c.textSecondary,
          elevation: 0,
          shadowColor: Colors.transparent,
          padding: buttonPadding,
          shape: pill,
          textStyle: buttonText,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          disabledBackgroundColor: c.surface,
          disabledForegroundColor: c.textSecondary,
          padding: buttonPadding,
          shape: pill,
          textStyle: buttonText,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.textPrimary,
          backgroundColor: c.card,
          side: BorderSide(color: c.border),
          padding: buttonPadding,
          shape: pill,
          textStyle: buttonText,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.primary,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          shape: pill,
          textStyle: text.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: c.textPrimary),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.card,
        hintStyle: text.bodyMedium!.copyWith(color: c.textSecondary),
        labelStyle: text.bodyMedium!.copyWith(color: c.textSecondary),
        floatingLabelStyle: text.bodyMedium!.copyWith(color: c.primary),
        helperStyle: text.bodySmall!.copyWith(color: c.textSecondary),
        prefixIconColor: c.textSecondary,
        suffixIconColor: c.textSecondary,
        border: inputBorder(c.border),
        enabledBorder: inputBorder(c.border),
        focusedBorder: inputBorder(c.primary, 1.5),
        errorBorder: inputBorder(c.error),
        focusedErrorBorder: inputBorder(c.error, 1.5),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md + AppSpacing.xxs,
          vertical: AppSpacing.md,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.card,
        selectedColor: c.primaryTint,
        disabledColor: c.surface,
        side: BorderSide(color: c.border),
        shape: const StadiumBorder(),
        labelStyle: text.labelMedium!.copyWith(
          color: c.textPrimary,
          fontSize: 13,
        ),
        iconTheme: IconThemeData(color: c.primary, size: 16),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxs + 2,
        ),
        elevation: 0,
        pressElevation: 0,
        showCheckmark: false,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) =>
              s.contains(WidgetState.selected) ? c.onPrimary : c.textSecondary,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : c.surface,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.primary : c.border,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.primary,
        linearTrackColor: c.surface,
        circularTrackColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: c.card,
        elevation: 0,
        modalElevation: 0,
        dragHandleColor: c.border,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.lg),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.lgAll,
          side: BorderSide(color: c.border),
        ),
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium!.copyWith(color: c.textSecondary),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.textPrimary,
        contentTextStyle: text.bodyMedium!.copyWith(color: c.background),
        actionTextColor: isDark
            ? AppColors.light.primary
            : AppColors.dark.primary,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.smAll),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: c.textPrimary,
          borderRadius: AppRadii.smAll,
        ),
        textStyle: text.labelMedium!.copyWith(color: c.background),
      ),
    );
  }
}
