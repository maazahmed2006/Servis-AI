import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';

/// White rounded card with a 1px warm border and a very soft shadow.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.lg - AppSpacing.xxs),
    this.radius = AppRadii.lg,
    this.color,
    this.elevated = false,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Defaults to the theme's card colour.
  final Color? color;

  /// Uses the stronger [AppShadows.raised] shadow.
  final bool elevated;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final brightness = Theme.of(context).brightness;
    final borderRadius = BorderRadius.circular(radius);

    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = InkWell(
        onTap: onTap,
        borderRadius: borderRadius,
        child: content,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? c.card,
        borderRadius: borderRadius,
        border: Border.all(color: c.border),
        boxShadow: elevated
            ? AppShadows.raised(c, brightness)
            : AppShadows.soft(c, brightness),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );
  }
}
