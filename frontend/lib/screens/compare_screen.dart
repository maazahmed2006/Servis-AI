import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../models/provider.dart';
import '../providers/orchestration_provider.dart';
import '../widgets/async_states.dart';
import '../widgets/community_widgets.dart';
import '../widgets/provider_actions.dart';
import '../widgets/provider_details.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

const _notAvailable = 'Not available';

/// Lets the user tick 2 to 4 of [providers], then opens [CompareScreen].
Future<void> showCompareSelection(
  BuildContext context, {
  required List<ProviderListing> providers,
  String? queryText,
}) async {
  final picked = await showModalBottomSheet<List<ProviderListing>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _CompareSelectionSheet(providers: providers),
  );
  if (picked == null || picked.length < 2 || !context.mounted) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => CompareScreen(providers: picked, queryText: queryText),
    ),
  );
}

class _CompareSelectionSheet extends StatefulWidget {
  const _CompareSelectionSheet({required this.providers});

  final List<ProviderListing> providers;

  @override
  State<_CompareSelectionSheet> createState() => _CompareSelectionSheetState();
}

class _CompareSelectionSheetState extends State<_CompareSelectionSheet> {
  static const _min = 2;
  static const _max = 4;
  final _selected = <ProviderListing>[];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final n = _selected.length;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Compare providers', style: text.headlineSmall),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            'Choose 2 to 4 providers.',
            style: text.bodyMedium!.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final p in widget.providers)
            CheckboxListTile(
              key: ValueKey('compare-pick-${p.placeId}'),
              contentPadding: EdgeInsets.zero,
              value: _selected.contains(p),
              onChanged: !_selected.contains(p) && n >= _max
                  ? null
                  : (v) => setState(() {
                      if (v == true) {
                        _selected.add(p);
                      } else {
                        _selected.remove(p);
                      }
                    }),
              title: Text(p.name ?? 'Unnamed place', style: text.titleSmall),
              subtitle: p.address == null
                  ? null
                  : Text(
                      p.address!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
            ),
          const SizedBox(height: AppSpacing.md),
          PillButton(
            key: const ValueKey('compare-start'),
            label: n < _min ? 'Select at least $_min' : 'Compare $n providers',
            trailingIcon: n < _min
                ? null
                : PhosphorIconsRegular.arrowsLeftRight,
            expand: true,
            onPressed: n < _min
                ? null
                : () => Navigator.pop(context, List.of(_selected)),
          ),
        ],
      ),
    );
  }
}

/// One table row: a label and a value per provider (null = not available).
typedef _Criterion = (String label, String? Function(ProviderListing p));

final List<_Criterion> _criteria = [
  // The row label names the rating, so the cell drops the text star.
  ('Google rating', (p) => formatRatingLine(p)?.replaceFirst(' ★', '')),
  ('Community rating', (p) => formatCommunityRating(p.communityRating)),
  (
    'Your rating',
    (p) {
      final r = p.personal?.myRating;
      return r == null ? null : '$r/5';
    },
  ),
  ('Distance', formatProviderDistance),
  ('Price', formatPrice),
  (
    'Open now',
    (p) => switch (p.openNow) {
      true => 'Open',
      false => 'Closed',
      null => null,
    },
  ),
  ('Hours today', formatHoursToday),
  ('Services', (p) => p.services.isEmpty ? null : p.services.join(', ')),
  ('Phone', (p) => p.phoneInternational ?? p.phone),
  ('Website', (p) => webUri(p.website)?.host),
  ('Address', (p) => p.address),
];

/// Side-by-side table of 2 to 4 providers plus the POST /compare summary,
/// pros and cons. The table is built from the results and still shows when
/// the summary call fails.
class CompareScreen extends ConsumerStatefulWidget {
  const CompareScreen({super.key, required this.providers, this.queryText});

  final List<ProviderListing> providers;
  final String? queryText;

  @override
  ConsumerState<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends ConsumerState<CompareScreen> {
  late Future<CompareResult> _summary = _load();

  Future<CompareResult> _load() {
    final body = widget.providers
        .map(compareProviderJson)
        .whereType<Map<String, dynamic>>()
        .toList();
    return ref
        .read(apiServiceProvider)
        .compare(body, queryText: widget.queryText);
  }

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      title: 'Compare',
      leading: const BackTileButton(),
      children: [
        _CompareTable(providers: widget.providers),
        FutureBuilder<CompareResult>(
          future: _summary,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const LoadingState(label: 'Preparing a summary');
            }
            if (snap.hasError) {
              return MessageCard(
                icon: PhosphorIconsRegular.cloudSlash,
                title: 'Summary unavailable',
                message:
                    '${apiErrorMessage(snap.error!)} The table above uses '
                    'the details from your results.',
                actionLabel: 'Try again',
                onAction: () => setState(() => _summary = _load()),
              );
            }
            return _CompareSummary(
              result: snap.data!,
              providers: widget.providers,
            );
          },
        ),
      ],
    );
  }
}

class _CompareTable extends StatelessWidget {
  const _CompareTable({required this.providers});

  final List<ProviderListing> providers;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    const labelWidth = 128.0;
    const columnWidth = 168.0;

    Widget cell(String? value, {bool header = false}) => Padding(
      padding: const EdgeInsets.all(AppSpacing.xs),
      child: Text(
        value ?? _notAvailable,
        style: header
            ? text.titleSmall
            : (value == null
                  ? text.bodySmall!.copyWith(color: c.textMuted)
                  : text.bodyMedium),
      ),
    );

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const FixedColumnWidth(columnWidth),
          columnWidths: const {0: FixedColumnWidth(labelWidth)},
          border: TableBorder(horizontalInside: BorderSide(color: c.border)),
          defaultVerticalAlignment: TableCellVerticalAlignment.top,
          children: [
            TableRow(
              children: [
                cell('', header: true),
                for (final p in providers)
                  cell(p.name ?? 'Unnamed place', header: true),
              ],
            ),
            for (final (label, value) in _criteria)
              TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    child: Text(
                      label,
                      style: text.labelMedium!.copyWith(color: c.textSecondary),
                    ),
                  ),
                  for (final p in providers) cell(value(p)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _CompareSummary extends StatelessWidget {
  const _CompareSummary({required this.result, required this.providers});

  final CompareResult result;
  final List<ProviderListing> providers;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    Widget bullets(
      String title,
      List<String> items,
      IconData icon,
      Color color,
    ) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: text.labelLarge),
            for (final i in items)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xxs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 16, color: color),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(child: Text(i, style: text.bodyMedium)),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result.summary != null)
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Summary', style: text.titleSmall),
                const SizedBox(height: AppSpacing.xs),
                Text(result.summary!, style: text.bodyMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  result.generatedBy == 'llm'
                      ? 'Written by AI from the details above.'
                      : 'Based on the details above.',
                  style: text.bodySmall,
                ),
              ],
            ),
          ),
        for (final p in providers)
          if (result.entryFor(p.placeId ?? '') case final e?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: AppCard(
                key: ValueKey('compare-entry-${e.placeId}'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(p.name ?? 'Unnamed place', style: text.titleSmall),
                    bullets(
                      'Pros',
                      e.pros,
                      PhosphorIconsRegular.plusCircle,
                      c.success,
                    ),
                    bullets(
                      'Cons',
                      e.cons,
                      PhosphorIconsRegular.minusCircle,
                      c.error,
                    ),
                    if (e.unavailable.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Text(
                          'Not available: ${e.unavailable.join(', ')}',
                          style: text.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
