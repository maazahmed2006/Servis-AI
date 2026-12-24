import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/community.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// "4.3 (12)" style text for a Servis AI community rating, or null when
/// there are no ratings yet.
String? formatCommunityRating(CommunityRating? r) {
  if (r == null || !r.hasRatings) return null;
  final n = r.count;
  return '${r.average!.toStringAsFixed(1)} from $n '
      '${n == 1 ? 'Servis AI user' : 'Servis AI users'}';
}

/// Small row: people icon plus the community rating. Never mixed with the
/// Google rating (CONTRACT.md).
class CommunityRatingLine extends StatelessWidget {
  const CommunityRatingLine({super.key, required this.rating});

  final CommunityRating? rating;

  @override
  Widget build(BuildContext context) {
    final label = formatCommunityRating(rating);
    if (label == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Row(
      children: [
        Icon(PhosphorIconsRegular.users, size: 16, color: c.primary),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            'Community: $label',
            style: text.bodySmall!.copyWith(color: c.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// `personal.reasons` as small chips, e.g. "Previously saved by you".
class PersonalReasonChips extends StatelessWidget {
  const PersonalReasonChips({super.key, required this.reasons});

  final List<PersonalReason> reasons;

  static IconData _icon(String code) => switch (code) {
    'saved_by_you' => PhosphorIconsRegular.bookmarkSimple,
    'rated_by_you' => PhosphorIconsRegular.star,
    'community_top' => PhosphorIconsRegular.users,
    _ => PhosphorIconsRegular.user,
  };

  @override
  Widget build(BuildContext context) {
    if (reasons.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final r in reasons)
          Container(
            key: ValueKey('reason-${r.code}'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xxs + 1,
            ),
            decoration: BoxDecoration(
              color: c.primaryTint,
              borderRadius: AppRadii.pillAll,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_icon(r.code), size: 14, color: c.primary),
                const SizedBox(width: AppSpacing.xxs),
                Flexible(
                  child: Text(
                    r.text,
                    style: text.labelMedium!.copyWith(color: c.onPrimaryTint),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Read-only row of 1-5 stars.
class StarRow extends StatelessWidget {
  const StarRow({super.key, required this.value, this.size = 16});

  final num value;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(
            value >= i
                ? PhosphorIconsFill.star
                : (value >= i - 0.5
                      ? PhosphorIconsFill.starHalf
                      : PhosphorIconsRegular.star),
            size: size,
            color: c.primary,
          ),
      ],
    );
  }
}
