import 'package:flutter/material.dart';

import '../tokens.dart';
import 'icon_tile_button.dart';

/// Small logo tile + "Servis AI" wordmark.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Servis AI',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const IconTile(icon: Icons.auto_awesome_rounded, size: 36),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              'Servis AI',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ],
      ),
    );
  }
}
