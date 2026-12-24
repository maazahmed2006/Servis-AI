import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';

enum StatusTone { neutral, accent, success, warning, error }

/// Small rounded label with a coloured status dot, e.g. "● Active".
///
/// The label always uses the primary text colour so it stays readable; only
/// the dot carries the tone colour.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
  });

  final String label;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final dot = switch (tone) {
      StatusTone.neutral => c.textSecondary,
      StatusTone.accent => c.accent,
      StatusTone.success => c.success,
      StatusTone.warning => c.warning,
      StatusTone.error => c.error,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs + 2,
      ),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }
}
