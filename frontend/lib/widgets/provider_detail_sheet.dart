import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/provider.dart';
import 'provider_actions.dart';
import 'provider_details.dart';

/// Opens the details sheet for one result.
///
/// The sheet has its own [ScaffoldMessenger] so a "couldn't open" snackbar
/// shows above the sheet instead of behind it.
Future<void> showProviderDetails(
  BuildContext context, {
  required ProviderListing provider,
  String? category,
  String? reason,
  bool isBestMatch = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => ScaffoldMessenger(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: ProviderDetailsView(
            provider: provider,
            category: category,
            reason: reason,
            isBestMatch: isBestMatch,
            controller: controller,
          ),
        ),
      ),
    ),
  );
}

/// Everything known about one result, including the weekly hours.
class ProviderDetailsView extends StatelessWidget {
  const ProviderDetailsView({
    super.key,
    required this.provider,
    this.category,
    this.reason,
    this.isBestMatch = false,
    this.controller,
  });

  final ProviderListing provider;
  final String? category;

  /// Why this result fits. Defaults to the provider's own match reason.
  final String? reason;
  final bool isBestMatch;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final why = reason ?? provider.matchReason;
    final hours = provider.openingHours;
    final summary = provider.summary;

    final children = <Widget>[
      // Right padding leaves room for the pinned close button.
      Padding(
        padding: const EdgeInsets.only(right: 44 + AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isBestMatch) ...[
              const StatusPill(label: 'Best match', tone: StatusTone.accent),
              const SizedBox(height: AppSpacing.sm),
            ],
            Semantics(
              header: true,
              child: ProviderTitle(
                provider: provider,
                category: category,
                large: true,
              ),
            ),
          ],
        ),
      ),
      ProviderFacts(provider: provider),
      if (provider.services.isNotEmpty)
        ServiceChips(services: provider.services),
      if (summary != null) ProviderSummary(text: summary),
      if (why != null && why.trim().isNotEmpty) MatchReasonBox(reason: why),
      if (ProviderActions.hasAny(provider))
        ProviderActions(provider: provider, mapsLabel: 'Open in Google Maps'),
      if (hours != null && hours.isNotEmpty) ...[
        const Divider(),
        Text('Opening hours', style: text.titleSmall),
        _WeeklyHours(lines: hours, today: provider.hoursToday),
      ],
    ];

    return Stack(
      children: [
        ListView(
          controller: controller,
          padding: EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.md),
              children[i],
            ],
          ],
        ),
        Positioned(
          top: 0,
          right: AppSpacing.md,
          child: IconTileButton(
            icon: Icons.close_rounded,
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

/// Seven "Day: hours" lines laid out as two columns. Today's line is bold.
class _WeeklyHours extends StatelessWidget {
  const _WeeklyHours({required this.lines, this.today});

  final List<String> lines;
  final String? today;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxs + 2),
            child: Builder(
              builder: (context) {
                final (day, hours) = splitHoursLine(line);
                final isToday = today != null && today!.trim() == line.trim();
                final style = isToday
                    ? text.labelLarge!.copyWith(color: c.textPrimary)
                    : text.bodyMedium!.copyWith(color: c.textSecondary);
                if (day == null) return Text(hours, style: style);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 112,
                      child: Text(day, style: style),
                    ),
                    Expanded(child: Text(hours, style: style)),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
