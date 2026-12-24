import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Primary pill-shaped call to action. Optionally shows a trailing icon in a
/// small circle and/or a floating shadow (for bottom-pinned CTAs).
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.trailingIcon = PhosphorIconsRegular.arrowRight,
    this.expand = false,
    this.floating = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Set to null to hide the trailing icon.
  final IconData? trailingIcon;

  /// Stretch to the available width.
  final bool expand;

  /// Adds a raised shadow, for CTAs floating over content.
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final brightness = Theme.of(context).brightness;

    final button = FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 56),
        padding: EdgeInsets.only(
          left: AppSpacing.lg,
          right: trailingIcon == null ? AppSpacing.lg : AppSpacing.xs,
          top: AppSpacing.xs,
          bottom: AppSpacing.xs,
        ),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(label, overflow: TextOverflow.ellipsis, maxLines: 1),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: AppSpacing.sm),
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.onPrimary.withValues(alpha: 0.16),
              ),
              child: Icon(trailingIcon, size: 20, color: c.onPrimary),
            ),
          ],
        ],
      ),
    );

    final sized = expand
        ? SizedBox(width: double.infinity, child: button)
        : button;

    if (!floating) return sized;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: AppRadii.pillAll,
        boxShadow: [
          BoxShadow(
            color: c.primary.withValues(
              alpha: brightness == Brightness.dark ? 0.25 : 0.28,
            ),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: sized,
    );
  }
}
