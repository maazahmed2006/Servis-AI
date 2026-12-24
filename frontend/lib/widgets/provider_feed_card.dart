import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../design/design.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Messages sent to the provider after a booking (demo preview).
class ProviderFeedCard extends StatelessWidget {
  final List<Map<String, dynamic>> notifications;
  const ProviderFeedCard({super.key, required this.notifications});

  String _formatTimestamp(String? iso) {
    final format = DateFormat('hh:mm a · dd MMM yyyy');
    if (iso == null || iso.isEmpty) return format.format(DateTime.now());
    try {
      return format.format(DateTime.parse(iso).toLocal());
    } catch (_) {
      return iso;
    }
  }

  String? _channel(dynamic raw) {
    final value = raw?.toString().toLowerCase();
    if (value == null || value.isEmpty) return null;
    if (value.contains('whatsapp')) return 'WhatsApp';
    if (value.contains('sms')) return 'SMS';
    if (value.contains('email')) return 'Email';
    if (value.contains('in_app') || value.contains('app')) return 'In-app';
    return null;
  }

  String _formatMessage(String message) => message
      .replaceAll('. Location: ', '.\nLocation: ')
      .replaceAll('. Scheduled slot: ', '\nScheduled slot: ')
      .replaceAll('. Estimated price: ', '\nEstimated price: ')
      .replaceAll('. Booking ID: ', '\nBooking ID: ');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(icon: PhosphorIconsRegular.storefront, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text('Sent to the provider', style: text.titleSmall),
              ),
              const StatusPill(label: 'Demo'),
            ],
          ),
          for (final n in notifications) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: AppRadii.smAll,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    n['title']?.toString() ?? 'Message',
                    style: text.labelLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      _channel(n['channel']),
                      _formatTimestamp(n['created_at']?.toString()),
                    ].whereType<String>().join(' · '),
                    style: text.bodySmall,
                  ),
                  if ((n['message']?.toString() ?? '').isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      _formatMessage(n['message'].toString()),
                      style: text.bodyMedium!.copyWith(color: c.textPrimary),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
