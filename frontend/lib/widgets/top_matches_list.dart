import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/provider.dart';
import 'community_widgets.dart';
import 'provider_actions.dart';
import 'provider_detail_sheet.dart';
import 'provider_details.dart';
import 'save_provider_button.dart';

/// A list of results as separate tappable cards, in the given order.
class TopMatchesList extends StatelessWidget {
  const TopMatchesList({
    super.key,
    required this.matches,
    this.category,
    this.isBestMatch,
  });

  final List<ProviderListing> matches;

  /// Request category, used only to pick the icon.
  final String? category;

  /// Marks the result that gets the small "Best match" pill.
  final bool Function(ProviderListing p)? isBestMatch;

  @override
  Widget build(BuildContext context) {
    if (matches.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < matches.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          ProviderCard(
            key: ValueKey('provider-${matches[i].placeId ?? matches[i].name}'),
            provider: matches[i],
            category: category,
            bestMatch: isBestMatch?.call(matches[i]) ?? false,
          ),
        ],
      ],
    );
  }
}

/// One result in a list: compact facts, chips, reason and actions.
class ProviderCard extends StatelessWidget {
  const ProviderCard({
    super.key,
    required this.provider,
    this.category,
    this.bestMatch = false,
  });

  final ProviderListing provider;
  final String? category;
  final bool bestMatch;

  /// Name and category with the save toggle on the right.
  Widget _titleRow() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: ProviderTitle(provider: provider, category: category),
      ),
      SaveProviderButton(provider: provider),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final summary = provider.summary;
    final reason = provider.matchReason;

    final children = <Widget>[
      if (bestMatch)
        const Align(
          alignment: Alignment.centerLeft,
          child: StatusPill(label: 'Best match', tone: StatusTone.accent),
        ),
      _titleRow(),
      ProviderFacts(provider: provider, compact: true),
      if (provider.communityRating?.hasRatings ?? false)
        CommunityRatingLine(rating: provider.communityRating),
      if (provider.personal?.reasons.isNotEmpty ?? false)
        PersonalReasonChips(reasons: provider.personal!.reasons),
      if (provider.services.isNotEmpty)
        ServiceChips(services: provider.services),
      if (summary != null) ProviderSummary(text: summary, maxLines: 2),
      if (reason != null) MatchReasonBox(reason: reason, maxLines: 3),
      if (ProviderActions.hasAny(provider)) ProviderActions(provider: provider),
    ];

    return Semantics(
      hint: 'Opens details',
      child: AppCard(
        padding: const EdgeInsets.all(AppSpacing.md + AppSpacing.xxs),
        onTap: () => showProviderDetails(
          context,
          provider: provider,
          category: category,
          isBestMatch: bestMatch,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.sm),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
