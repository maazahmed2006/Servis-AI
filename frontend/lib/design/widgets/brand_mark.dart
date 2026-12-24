import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';

/// Small "S" monogram tile + "Servis AI" wordmark.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return Semantics(
      label: 'Servis AI',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.primaryTint,
              borderRadius: AppRadii.smAll,
            ),
            child: Text(
              'S',
              style: text.titleMedium!.copyWith(
                color: c.primary,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Flexible(
            child: Text(
              'Servis AI',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.headlineSmall,
            ),
          ),
        ],
      ),
    );
  }
}
