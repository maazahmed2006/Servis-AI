import 'package:flutter/material.dart';

import '../design/design.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Updates sent to the user about their booking (title + message).
///
/// [notifications] is the booking's notifications object; its
/// `notifications` list holds the items. Provider-facing items are shown by
/// ProviderFeedCard instead.
class NotificationsCard extends StatelessWidget {
  final Map<String, dynamic> notifications;
  const NotificationsCard({super.key, required this.notifications});

  List<Map> get _userItems {
    final list = notifications['notifications'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .where((n) => n['recipient_type'] != 'provider')
        .where((n) => n['title'] != null || n['message'] != null)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final items = _userItems;
    if (items.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(icon: PhosphorIconsRegular.bell, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Updates', style: text.titleSmall)),
            ],
          ),
          for (final n in items) ...[
            const SizedBox(height: AppSpacing.md),
            if (n['title'] != null)
              Text('${n['title']}', style: text.labelLarge),
            if (n['message'] != null) ...[
              const SizedBox(height: 2),
              Text(
                '${n['message']}',
                style: text.bodyMedium!.copyWith(color: c.textSecondary),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
