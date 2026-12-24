import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../design/design.dart';
import '../models/provider.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Distance line for a result, or null when the distance is unknown.
///
/// * road:          "2.1 km by road · 6 min"
/// * straight_line: "About 1.7 km away"
/// * unknown type (older responses): "1.7 km away"
String? formatProviderDistance(ProviderListing p) {
  final km = p.distanceKm;
  if (km == null) return null;
  final d = km.toStringAsFixed(1);
  switch (p.distanceType) {
    case 'road':
      final t = p.travelTimeMin;
      return (t != null && t > 0) ? '$d km by road · $t min' : '$d km by road';
    case 'straight_line':
      return 'About $d km away';
    default:
      return '$d km away';
  }
}

final NumberFormat _count = NumberFormat('#,##0');

/// Rating value, e.g. "4.3", only when the backend marked it as verified.
String? formatVerifiedRating(ProviderListing p) {
  if (p.ratingVerified != true || p.rating == null) return null;
  return p.rating!.toStringAsFixed(1);
}

/// Full rating text, e.g. "4.3 ★ (1,541)" or "4.3 ★" without a count.
String? formatRatingLine(ProviderListing p) {
  final value = formatVerifiedRating(p);
  if (value == null) return null;
  final n = p.ratingCount;
  return n != null && n > 0 ? '$value ★ (${_count.format(n)})' : '$value ★';
}

final RegExp _dayPrefix = RegExp(
  r'^(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\s*:\s*(.+)$',
  caseSensitive: false,
);

/// Splits "Monday: 12:00 PM - 12:00 AM" into ("Monday", "12:00 PM - 12:00 AM").
/// Lines without a weekday prefix return (null, line).
(String?, String) splitHoursLine(String line) {
  final m = _dayPrefix.firstMatch(line.trim());
  if (m == null) return (null, line.trim());
  return (m.group(1), m.group(2)!.trim());
}

/// "Today: 12:00 PM - 12:00 AM" from `hours_today`, or null.
String? formatHoursToday(ProviderListing p) {
  final raw = p.hoursToday;
  if (raw == null) return null;
  final (day, hours) = splitHoursLine(raw);
  return day == null ? hours : 'Today: $hours';
}

/// "Inexpensive · Rs 500-1,000", either part alone, or null.
String? formatPrice(ProviderListing p) {
  final parts = [p.priceLevel, p.priceRange].whereType<String>().toList();
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Icon for the request category ("food", "home_service", "retail").
IconData categoryIcon(String? category) {
  switch (category) {
    case 'food':
      return PhosphorIconsRegular.forkKnife;
    case 'retail':
      return PhosphorIconsRegular.storefront;
    case 'home_service':
      return PhosphorIconsRegular.wrench;
    default:
      return PhosphorIconsRegular.mapPin;
  }
}

/// Name + category label header used by result cards.
class ProviderTitle extends StatelessWidget {
  const ProviderTitle({
    super.key,
    required this.provider,
    this.category,
    this.large = false,
  });

  final ProviderListing provider;
  final String? category;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconTile(icon: categoryIcon(category), size: large ? 44 : 36),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                provider.name ?? 'Unnamed place',
                style: large ? text.titleLarge : text.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (provider.categoryLabel != null) ...[
                const SizedBox(height: 2),
                Text(
                  provider.categoryLabel!,
                  style: text.bodySmall!.copyWith(color: c.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Rating, distance, price, open status, address and phone rows.
///
/// [compact] limits the address to two lines for list cards; the details
/// sheet shows everything.
class ProviderFacts extends StatelessWidget {
  const ProviderFacts({
    super.key,
    required this.provider,
    this.compact = false,
  });

  final ProviderListing provider;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final distance = formatProviderDistance(provider);
    final rating = formatVerifiedRating(provider);
    final ratingLine = formatRatingLine(provider);
    final price = formatPrice(provider);
    final hours = formatHoursToday(provider);
    final open = provider.openNow;
    final phone = provider.phone ?? provider.phoneInternational;
    final body = text.bodyMedium!.copyWith(color: c.textSecondary);

    final rows = <Widget>[
      if (distance != null || ratingLine != null || price != null)
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (ratingLine != null)
              Semantics(
                label: provider.ratingCount != null
                    ? 'Rated $rating out of 5 from '
                          '${_count.format(provider.ratingCount)} reviews'
                    : 'Rated $rating out of 5',
                excludeSemantics: true,
                child: _RatingText(line: ratingLine),
              ),
            if (distance != null)
              _Fact(
                icon: provider.distanceType == 'road'
                    ? PhosphorIconsRegular.car
                    : PhosphorIconsRegular.navigationArrow,
                child: Text(distance, style: body),
              ),
            if (price != null)
              _Fact(
                icon: PhosphorIconsRegular.money,
                child: Text(price, style: body),
              ),
          ],
        ),
      if (open != null || hours != null)
        _Fact(
          icon: PhosphorIconsRegular.clock,
          iconColor: open == null ? null : (open ? c.success : c.error),
          expand: true,
          child: Text.rich(
            TextSpan(
              children: [
                if (open != null)
                  TextSpan(
                    text: open ? 'Open now' : 'Closed now',
                    style: text.labelLarge!.copyWith(
                      color: open ? c.success : c.error,
                    ),
                  ),
                if (open != null && hours != null) const TextSpan(text: ' · '),
                if (hours != null) TextSpan(text: hours),
              ],
            ),
            style: body,
          ),
        ),
      if (provider.address != null)
        _Fact(
          icon: PhosphorIconsRegular.mapPin,
          expand: true,
          child: Text(
            provider.address!,
            style: body,
            maxLines: compact ? 2 : null,
            overflow: compact ? TextOverflow.ellipsis : null,
          ),
        ),
      if (phone != null)
        _Fact(
          icon: PhosphorIconsRegular.phone,
          expand: true,
          child: SelectableText(phone, style: body),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.xs),
          rows[i],
        ],
      ],
    );
  }
}

/// "4.3 ★ (1,541)" with the Phosphor star icon, in the primary colour, in
/// place of the text glyph.
class _RatingText extends StatelessWidget {
  const _RatingText({required this.line});

  final String line;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final star = line.indexOf('★');
    final base = text.labelLarge!.copyWith(color: c.textPrimary);
    if (star < 0) return Text(line, style: base);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: line.substring(0, star)),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Icon(
              PhosphorIconsFill.star,
              size: (base.fontSize ?? 14) + 1,
              color: c.primary,
            ),
          ),
          TextSpan(
            text: line.substring(star + 1),
            style: text.bodyMedium!.copyWith(color: c.textSecondary),
          ),
        ],
      ),
      style: base,
      semanticsLabel: line.replaceFirst('★', 'stars'),
    );
  }
}

/// Small chips for services such as "Dine-in" and "Delivery".
class ServiceChips extends StatelessWidget {
  const ServiceChips({super.key, required this.services});

  final List<String> services;

  @override
  Widget build(BuildContext context) {
    if (services.isEmpty) return const SizedBox.shrink();
    final c = context.appColors;
    final style = Theme.of(
      context,
    ).textTheme.labelMedium!.copyWith(color: c.textPrimary);
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final s in services)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm - 2,
              vertical: AppSpacing.xxs,
            ),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadii.pillAll,
            ),
            child: Text(s, style: style),
          ),
      ],
    );
  }
}

/// Muted paragraph used for the place summary.
class ProviderSummary extends StatelessWidget {
  const ProviderSummary({super.key, required this.text, this.maxLines});

  final String text;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: t.bodyMedium!.copyWith(color: context.appColors.textSecondary),
    );
  }
}

/// Tinted box with a check icon explaining why a result fits.
class MatchReasonBox extends StatelessWidget {
  const MatchReasonBox({super.key, required this.reason, this.maxLines});

  final String reason;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(color: c.surface, borderRadius: AppRadii.smAll),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              PhosphorIconsRegular.checkCircle,
              size: 16,
              color: c.success,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              reason,
              maxLines: maxLines,
              overflow: maxLines == null ? null : TextOverflow.ellipsis,
              style: text.bodyMedium!.copyWith(color: c.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.child,
    this.iconColor,
    this.expand = false,
  });

  final IconData icon;
  final Widget child;
  final Color? iconColor;

  /// Let the text wrap across the full width (addresses, phone numbers).
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: iconColor ?? c.textSecondary),
        ),
        const SizedBox(width: AppSpacing.xs),
        if (expand) Expanded(child: child) else Flexible(child: child),
      ],
    );
  }
}
