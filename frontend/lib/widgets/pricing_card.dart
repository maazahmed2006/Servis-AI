import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../design/design.dart';
import '../models/pricing.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Price estimate for home services. Shows the price, the expected range and
/// a short breakdown of the user-relevant parts (visit fee, travel, discount).
class PricingCard extends StatelessWidget {
  const PricingCard({super.key, required this.pricing});

  final Pricing pricing;

  static final NumberFormat _amount = NumberFormat('#,##0');

  static String _fmt(dynamic v) => v is num ? _amount.format(v) : '$v';

  /// "PKR 1,500", or "1,500" when the response has no currency.
  static String _money(String? currency, dynamic v) =>
      currency == null ? _fmt(v) : '$currency ${_fmt(v)}';

  /// Currency sent with the price, else the one on the range. Never a
  /// default: a missing code shows plain amounts.
  String? get _currency {
    final rangeCurrency = pricing.range?['currency'];
    return pricing.currency ??
        (rangeCurrency is String && rangeCurrency.trim().isNotEmpty
            ? rangeCurrency.trim()
            : null);
  }

  List<MapEntry<String, String>> _breakdownLines(String? currency) {
    final b = pricing.breakdown;
    if (b == null) return const [];
    final lines = <MapEntry<String, String>>[];
    final base = b['base_rate'];
    if (base is num) {
      lines.add(MapEntry('Visit fee', _money(currency, base)));
    }
    final travel = b['travel_fee'];
    if (travel is num) {
      final km = b['distance_km'];
      final label = km is num
          ? 'Travel (${km.toStringAsFixed(1)} km)'
          : 'Travel';
      lines.add(MapEntry(label, _money(currency, travel)));
    }
    final discount = b['budget_discount'];
    if (discount is num && discount > 0) {
      lines.add(MapEntry('Discount', '- ${_money(currency, discount)}'));
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final currency = _currency;
    final min = pricing.range?['min'];
    final max = pricing.range?['max'];
    final lines = _breakdownLines(currency);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(icon: PhosphorIconsRegular.money, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Estimated price', style: text.titleSmall)),
            ],
          ),
          if (pricing.price != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(_money(currency, pricing.price), style: text.headlineLarge),
          ],
          if (min != null && max != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              'Usually ${_money(currency, min)} to ${_fmt(max)}',
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ],
          if (lines.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            const Divider(),
            const SizedBox(height: AppSpacing.sm),
            for (final line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        line.key,
                        style: text.bodyMedium!.copyWith(
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    Text(line.value, style: text.labelLarge),
                  ],
                ),
              ),
          ] else if (pricing.summary != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              pricing.summary!,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}
