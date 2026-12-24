import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/lifecycle_event.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Progress of a booked job, from assignment to the feedback request.
class LifecycleTimeline extends StatelessWidget {
  final Lifecycle lifecycle;
  const LifecycleTimeline({super.key, required this.lifecycle});

  static const List<String> _stages = [
    'Technician assigned',
    'On the way',
    'Arrived',
    'Service in progress',
    'Completed',
    'Feedback requested',
  ];

  Map<int, LifecycleEvent> _mapEventsToStages(List<LifecycleEvent>? events) {
    final map = <int, LifecycleEvent>{};
    if (events == null) return map;

    for (final evt in events) {
      final type = evt.event?.toLowerCase() ?? '';
      if (type.contains('technician_assigned') || type.contains('assigned')) {
        map[0] = evt;
      } else if (type.contains('on_the_way') || type.contains('way')) {
        map[1] = evt;
      } else if (type.contains('arrived')) {
        map[2] = evt;
      } else if (type.contains('service_started') ||
          type.contains('in_progress')) {
        map[3] = evt;
      } else if (type.contains('service_completed') ||
          type.contains('completed')) {
        map[4] = evt;
      } else if (type.contains('feedback_requested') ||
          type.contains('feedback')) {
        map[5] = evt;
      }
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    final stageMap = _mapEventsToStages(lifecycle.events);
    var maxIndex = -1;
    if (stageMap.isNotEmpty) {
      maxIndex = stageMap.keys.reduce((a, b) => a > b ? a : b);
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(icon: PhosphorIconsRegular.listBullets, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Service progress', style: text.titleSmall)),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (var idx = 0; idx < _stages.length; idx++)
            _stageRow(
              context,
              title: _stages[idx],
              details: stageMap[idx]?.details ?? '',
              isLast: idx == _stages.length - 1,
              isCompleted: idx < maxIndex,
              isActive: idx == maxIndex,
              textTheme: text,
              c: c,
            ),
        ],
      ),
    );
  }

  Widget _stageRow(
    BuildContext context, {
    required String title,
    required String details,
    required bool isLast,
    required bool isCompleted,
    required bool isActive,
    required TextTheme textTheme,
    required AppColors c,
  }) {
    final isFuture = !isCompleted && !isActive;
    final dotColor = isCompleted
        ? c.success
        : isActive
        ? c.primary
        : c.border;
    final lineColor = isCompleted ? c.success.withValues(alpha: 0.5) : c.border;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 14,
          child: Column(
            children: [
              Container(
                width: isActive ? 14 : 10,
                height: isActive ? 14 : 10,
                margin: EdgeInsets.only(top: isActive ? 2 : 4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotColor,
                  border: isActive
                      ? Border.all(
                          color: c.primary.withValues(alpha: 0.3),
                          width: 3,
                        )
                      : null,
                ),
              ),
              if (!isLast)
                Container(
                  width: 2,
                  height: details.isNotEmpty ? 40 : 24,
                  color: lineColor,
                ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.titleSmall!.copyWith(
                    color: isFuture ? c.textSecondary : c.textPrimary,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details,
                    style: textTheme.bodySmall!.copyWith(
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
