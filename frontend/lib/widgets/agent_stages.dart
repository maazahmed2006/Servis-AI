import 'package:flutter/material.dart';

import '../design/design.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// One step of the Servis AI agent pipeline, described in plain language.
class AgentStage {
  const AgentStage(this.icon, this.title, this.description);

  final IconData icon;
  final String title;
  final String description;
}

/// The stages that run inside a single /orchestrate request.
const List<AgentStage> kOrchestrateStages = [
  AgentStage(
    PhosphorIconsRegular.translate,
    'Understanding your request',
    'Reads your request in English or Roman Urdu and works out what you need and where.',
  ),
  AgentStage(
    PhosphorIconsRegular.mapTrifold,
    'Finding places nearby',
    'Looks for businesses and professionals around the location you gave.',
  ),
  AgentStage(
    PhosphorIconsRegular.arrowsLeftRight,
    'Checking each match',
    'Keeps only places that clearly offer what you asked for, closest first.',
  ),
  AgentStage(
    PhosphorIconsRegular.money,
    'Estimating the price',
    'For home services, works out a rough price for the job.',
  ),
];

/// Booking happens in a separate step, only after the user confirms.
const AgentStage kBookingStage = AgentStage(
  PhosphorIconsRegular.calendarCheck,
  'Booking when you confirm',
  'Nothing is booked until you review the match and confirm.',
);

/// Vertical list of stages with icon tiles. Purely descriptive: it does not
/// show per-stage progress.
class AgentStageList extends StatelessWidget {
  const AgentStageList({
    super.key,
    this.stages = kOrchestrateStages,
    this.showDescriptions = true,
  });

  final List<AgentStage> stages;
  final bool showDescriptions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < stages.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: showDescriptions
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              IconTile(icon: stages[i].icon),
              const SizedBox(width: AppSpacing.sm + AppSpacing.xxs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showDescriptions) const SizedBox(height: 2),
                    Text(stages[i].title, style: text.titleSmall),
                    if (showDescriptions) ...[
                      const SizedBox(height: 2),
                      Text(
                        stages[i].description,
                        style: text.bodySmall!.copyWith(color: c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Indeterminate loading state shown while /orchestrate is in flight.
///
/// /orchestrate is one HTTP call, so the app cannot know which stage is
/// running. This shows what the agents will do plus one shared animated
/// indicator, without per-stage progress or checkmarks.
class AgentWorkingState extends StatelessWidget {
  const AgentWorkingState({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: ContentWidth(
        maxWidth: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: 'Working on it',
                tone: StatusTone.accent,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Semantics(
              liveRegion: true,
              child: Text('Finding the best options', style: text.headlineLarge),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Results appear here as soon as they are ready.',
              style: text.bodyMedium!.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: AppSpacing.lg),
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const LinearProgressIndicator(
                    minHeight: 3,
                    semanticsLabel: 'Processing your request',
                  ),
                  Padding(
                    padding: const EdgeInsets.all(
                      AppSpacing.lg - AppSpacing.xxs,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'WHAT HAPPENS IN THIS REQUEST',
                          style: text.labelSmall!.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const AgentStageList(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
