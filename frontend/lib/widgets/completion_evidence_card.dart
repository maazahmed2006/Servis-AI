import 'package:flutter/material.dart';

import '../design/design.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Completion checklist for a booked job.
class CompletionEvidenceCard extends StatelessWidget {
  final Map<String, dynamic> evidence;
  const CompletionEvidenceCard({super.key, required this.evidence});

  static const Map<String, String> _labels = {
    'provider_arrived': 'Provider arrived',
    'service_completed': 'Service completed',
    'customer_confirmed': 'You confirmed the work',
    'issue_resolved': 'Issue resolved',
    'payment_confirmed': 'Payment confirmed',
  };

  static String _label(String key) {
    final known = _labels[key];
    if (known != null) return known;
    final words = key.replaceAll('_', ' ').trim();
    return words.isEmpty ? key : words[0].toUpperCase() + words.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final checklist = evidence['completion_checklist'];
    final photoNeeded = evidence['photo_evidence_required'] == true;
    if (checklist is! Map && !photoNeeded) return const SizedBox.shrink();

    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(icon: PhosphorIconsRegular.listChecks, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text('Completion checklist', style: text.titleSmall),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (checklist is Map)
            for (final entry in checklist.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  children: [
                    Icon(
                      entry.value == true
                          ? PhosphorIconsRegular.checkCircle
                          : PhosphorIconsRegular.circle,
                      size: 18,
                      color: entry.value == true ? c.success : c.textSecondary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        _label('${entry.key}'),
                        style: text.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          if (photoNeeded) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'A photo of the finished work is needed to close the job.',
              style: text.bodySmall!.copyWith(color: c.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
