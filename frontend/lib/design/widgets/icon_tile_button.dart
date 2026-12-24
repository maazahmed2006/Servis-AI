import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';

/// Small rounded-square icon button: orange icon on a light tile.
///
/// [tooltip] is required so every icon-only control has an accessible label.
class IconTileButton extends StatelessWidget {
  const IconTileButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Tile edge length. 44 keeps the tap target at the recommended minimum.
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: Material(
          color: c.card,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.smAll,
            side: BorderSide(color: c.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: size * 0.45, color: c.primary),
            ),
          ),
        ),
      ),
    );
  }
}

/// Non-interactive rounded-square icon on the light orange tile. Used next
/// to list items and feature rows.
class IconTile extends StatelessWidget {
  const IconTile({super.key, required this.icon, this.size = 40});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.primaryTint,
        borderRadius: AppRadii.smAll,
      ),
      child: Icon(icon, size: size * 0.5, color: c.primary),
    );
  }
}
