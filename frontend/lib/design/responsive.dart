import 'package:flutter/material.dart';

import 'tokens.dart';

/// Small helpers for width-based layout decisions.
abstract final class Responsive {
  static ScreenSize sizeOf(BuildContext context) =>
      Breakpoints.of(MediaQuery.sizeOf(context).width);

  static bool isMobile(BuildContext context) =>
      sizeOf(context) == ScreenSize.mobile;

  static bool isDesktop(BuildContext context) =>
      sizeOf(context) == ScreenSize.desktop;

  /// Picks a value for the current screen size. [tablet] falls back to
  /// [mobile]; [desktop] falls back to [tablet] and then [mobile].
  static T value<T>(
    BuildContext context, {
    required T mobile,
    T? tablet,
    T? desktop,
  }) {
    switch (sizeOf(context)) {
      case ScreenSize.mobile:
        return mobile;
      case ScreenSize.tablet:
        return tablet ?? mobile;
      case ScreenSize.desktop:
        return desktop ?? tablet ?? mobile;
    }
  }

  /// Default horizontal page padding.
  static double pagePadding(BuildContext context) => value(
    context,
    mobile: AppSpacing.md + AppSpacing.xxs,
    tablet: AppSpacing.xl,
    desktop: AppSpacing.xxl,
  );
}

/// Centers [child] horizontally and caps its width, so tablet and desktop
/// layouts don't stretch mobile content edge to edge.
class ContentWidth extends StatelessWidget {
  const ContentWidth({
    super.key,
    required this.child,
    this.maxWidth = 760,
    this.padding,
  });

  final Widget child;
  final double maxWidth;

  /// Defaults to horizontal [Responsive.pagePadding].
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Padding(
          padding:
              padding ??
              EdgeInsets.symmetric(horizontal: Responsive.pagePadding(context)),
          child: child,
        ),
      ),
    );
  }
}
