import 'package:flutter/material.dart';

import '../design/design.dart';
import '../models/request_understanding.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Turns "ac_repair" / "biryani" into "AC repair" / "Biryani".
String? _humanize(String? raw) {
  if (raw == null) return null;
  final words = raw
      .replaceAll('_', ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w.toLowerCase() == 'ac' ? 'AC' : w)
      .toList();
  if (words.isEmpty) return null;
  final joined = words.join(' ');
  return joined[0].toUpperCase() + joined.substring(1);
}

/// One-line summary of the request, e.g. "Biryani near Bahria Town Phase 8",
/// or "Biryani near you" for a current-location search.
/// Null when there is nothing useful to show.
String? requestHeadline(RequestUnderstanding d) {
  final item = _humanize(d.searchItem) ?? _humanize(d.serviceType);
  final rawPlace = d.usedCurrentLocation
      ? 'you'
      : d.resolvedLocation?.label ?? d.location;
  final place = (rawPlace == null || rawPlace.trim().isEmpty)
      ? null
      : rawPlace.trim();
  if (item != null && place != null) return '$item near $place';
  if (item != null) return item;
  if (place != null) return 'Near $place';
  return null;
}

/// "Searching near your current location", or null for prompt-location
/// searches.
String? currentLocationNote(RequestUnderstanding d) =>
    d.usedCurrentLocation ? 'Searching near your current location' : null;

/// 'Used your current location instead of "F-8"' when the typed place was
/// overridden by the current location. Null otherwise.
String? overriddenLocationNote(RequestUnderstanding d) {
  final typed = d.promptLocation;
  if (!d.usedCurrentLocation || typed == null) return null;
  return 'Used your current location instead of "$typed"';
}

/// Note shown when the backend could only place the search at area level.
String? areaNote(RequestUnderstanding d) {
  final loc = d.resolvedLocation;
  if (loc == null || !loc.isAreaOnly) return null;
  if (loc.note != null) return loc.note;
  final where = loc.label ?? 'the area';
  return "We couldn't find the exact spot, so distances are measured from "
      '$where.';
}

/// Short summary of what the user asked for, shown at the top of the
/// results. It replaces the earlier detailed request breakdown.
class RequestUnderstandingCard extends StatelessWidget {
  const RequestUnderstandingCard({
    super.key,
    required this.data,
    this.resultCount,
  });

  final RequestUnderstanding data;

  /// Number of results shown below, if any.
  final int? resultCount;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final headline = requestHeadline(data);
    final note = areaNote(data);
    final count = resultCount;
    final locationNote = currentLocationNote(data);
    final overrideNote = overriddenLocationNote(data);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (headline != null)
          Semantics(
            header: true,
            child: Text(
              headline,
              style: Responsive.isMobile(context)
                  ? text.headlineMedium
                  : text.headlineLarge,
            ),
          ),
        if (count != null && count > 0) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(
            count == 1 ? '1 result' : '$count results',
            style: text.bodyMedium!.copyWith(color: c.textMuted),
          ),
        ],
        if (locationNote != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Row(
            key: const ValueKey('current-location-note'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  PhosphorIconsRegular.crosshair,
                  size: 16,
                  color: c.primary,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      locationNote,
                      style: text.bodyMedium!.copyWith(color: c.textPrimary),
                    ),
                    if (overrideNote != null)
                      Text(
                        overrideNote,
                        style: text.bodySmall!.copyWith(color: c.textMuted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
        if (note != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.all(AppSpacing.sm),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: AppRadii.smAll,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    PhosphorIconsRegular.info,
                    size: 16,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    note,
                    style: text.bodySmall!.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
