import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/provider.dart';
import 'community_widgets.dart';
import 'provider_actions.dart';
import 'provider_detail_sheet.dart';
import 'provider_details.dart';
import 'save_provider_button.dart';

/// The top pick: the first and best result for the request. Tapping it
/// opens the details sheet.
class SelectedProviderCard extends StatelessWidget {
  const SelectedProviderCard({
    super.key,
    required this.provider,
    this.reason,
    this.category,
    this.label = 'Top pick',
  });

  final ProviderListing provider;

  /// Why this result fits. Defaults to the provider's own match reason.
  final String? reason;

  /// Request category, used only to pick the icon.
  final String? category;

  /// Pill text, "Top pick" (older responses) or "Best match".
  final String label;

  /// Name and category with the save toggle on the right.
  Widget _titleRow() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: ProviderTitle(
          provider: provider,
          category: category,
          large: true,
        ),
      ),
      SaveProviderButton(provider: provider),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final why = reason ?? provider.matchReason;
    final summary = provider.summary;

    final children = <Widget>[
      Align(
        alignment: Alignment.centerLeft,
        child: StatusPill(label: label, tone: StatusTone.accent),
      ),
      _titleRow(),
      ProviderFacts(provider: provider, compact: true),
      if (provider.communityRating?.hasRatings ?? false)
        CommunityRatingLine(rating: provider.communityRating),
      if (provider.personal?.reasons.isNotEmpty ?? false)
        PersonalReasonChips(reasons: provider.personal!.reasons),
      if (provider.services.isNotEmpty)
        ServiceChips(services: provider.services),
      if (summary != null) ProviderSummary(text: summary, maxLines: 3),
      if (why != null && why.trim().isNotEmpty) MatchReasonBox(reason: why),
      if (ProviderActions.hasAny(provider)) ProviderActions(provider: provider),
    ];

    return Semantics(
      hint: 'Opens details',
      child: AppCard(
        elevated: true,
        onTap: () => showProviderDetails(
          context,
          provider: provider,
          category: category,
          reason: why,
          isBestMatch: label == 'Best match',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.md),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
