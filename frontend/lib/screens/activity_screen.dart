import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../providers/customer_providers.dart';
import '../providers/navigation_provider.dart';
import '../widgets/async_states.dart';
import '../widgets/provider_detail_sheet.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

enum ActivitySection { history, saved, reviews, viewed, feedback }

/// Activity tab: search history, saved searches, the user's reviews,
/// recently viewed providers (local) and recommendation feedback.
class ActivityScreen extends ConsumerStatefulWidget {
  const ActivityScreen({super.key});

  @override
  ConsumerState<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends ConsumerState<ActivityScreen> {
  ActivitySection _section = ActivitySection.history;

  static const _labels = {
    ActivitySection.history: 'History',
    ActivitySection.saved: 'Saved',
    ActivitySection.reviews: 'Reviews',
    ActivitySection.viewed: 'Viewed',
    ActivitySection.feedback: 'Feedback',
  };

  Future<void> _refresh() async {
    switch (_section) {
      case ActivitySection.history:
        ref.invalidate(historyProvider);
        await ref
            .read(historyProvider.future)
            .catchError((_) => <HistoryItem>[]);
      case ActivitySection.saved:
        ref.invalidate(savedSearchesProvider);
        await ref
            .read(savedSearchesProvider.future)
            .catchError((_) => <SavedSearch>[]);
      case ActivitySection.reviews:
        ref.invalidate(myReviewsProvider);
        await ref.read(myReviewsProvider.future).catchError((_) => <Review>[]);
      case ActivitySection.viewed:
        break;
      case ActivitySection.feedback:
        ref.invalidate(feedbackHistoryProvider);
        await ref
            .read(feedbackHistoryProvider.future)
            .catchError((_) => <FeedbackItem>[]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = switch (_section) {
      ActivitySection.history => _history(),
      ActivitySection.saved => _saved(),
      ActivitySection.reviews => _reviews(),
      ActivitySection.viewed => _viewed(),
      ActivitySection.feedback => _feedback(),
    };
    return PageFrame(
      title: 'Activity',
      onRefresh: _refresh,
      children: [
        SegmentedTabs<ActivitySection>(
          segments: [for (final s in ActivitySection.values) (s, _labels[s]!)],
          selected: _section,
          onChanged: (s) => setState(() => _section = s),
        ),
        ...body,
      ],
    );
  }

  /// Loading / error / empty handling shared by the server-backed lists.
  List<Widget> _async<T>(
    AsyncValue<List<T>> value, {
    required VoidCallback onRetry,
    required Widget empty,
    required List<Widget> Function(List<T> items) build,
  }) {
    if (value.hasError && !value.hasValue) {
      return [ErrorState(error: value.error!, onRetry: onRetry)];
    }
    if (!value.hasValue) return const [LoadingState()];
    final items = value.value!;
    if (items.isEmpty) return [empty];
    return build(items);
  }

  // ─── History ────────────────────────────────────────────────

  Future<void> _confirmClearHistory() async {
    final c = context.appColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear search history?'),
        content: const Text('This deletes all your past searches.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: c.textPrimary),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: c.error),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(historyProvider.notifier).clear();
      if (mounted) showSnack(context, 'Search history cleared');
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't clear. ${apiErrorMessage(e)}");
    }
  }

  Future<void> _deleteHistory(HistoryItem h) async {
    try {
      await ref.read(historyProvider.notifier).remove(h.id);
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't delete. ${apiErrorMessage(e)}");
    }
  }

  List<Widget> _history() {
    final text = Theme.of(context).textTheme;
    return _async<HistoryItem>(
      ref.watch(historyProvider),
      onRetry: () => ref.invalidate(historyProvider),
      empty: const EmptyState(
        icon: PhosphorIconsRegular.clockCounterClockwise,
        title: 'No searches yet',
        message: 'Your searches appear here so you can repeat them.',
      ),
      build: (items) => [
        SectionLabel(
          'Recent searches',
          trailing: TextButton(
            key: const ValueKey('history-clear'),
            onPressed: _confirmClearHistory,
            child: const Text('Clear all'),
          ),
        ),
        _ListCard(
          children: [
            for (final h in items)
              ListTile(
                key: ValueKey('history-${h.id}'),
                leading: const IconTile(icon: PhosphorIconsRegular.magnifyingGlass, size: 36),
                title: Text(
                  h.queryText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall,
                ),
                subtitle: Text(
                  [
                    ?h.locationText,
                    formatShortDate(h.createdAt),
                  ].where((s) => s.isNotEmpty).join(' · '),
                  style: text.bodySmall,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Search again',
                      onPressed: () => runSearch(ref, h.queryText),
                      icon: const Icon(PhosphorIconsRegular.arrowCounterClockwise),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: () => _deleteHistory(h),
                      icon: const Icon(PhosphorIconsRegular.trash),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ─── Saved searches ─────────────────────────────────────────

  Future<void> _deleteSaved(SavedSearch s) async {
    try {
      await ref.read(savedSearchesProvider.notifier).remove(s.id);
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't delete. ${apiErrorMessage(e)}");
    }
  }

  List<Widget> _saved() {
    final text = Theme.of(context).textTheme;
    return _async<SavedSearch>(
      ref.watch(savedSearchesProvider),
      onRetry: () => ref.invalidate(savedSearchesProvider),
      empty: const EmptyState(
        icon: PhosphorIconsRegular.bookmarkSimple,
        title: 'No saved searches',
        message:
            'On a results screen, tap "Save this search" to run it again '
            'with one tap.',
      ),
      build: (items) => [
        _ListCard(
          children: [
            for (final s in items)
              ListTile(
                key: ValueKey('saved-${s.id}'),
                leading: const IconTile(icon: PhosphorIconsRegular.bookmarkSimple, size: 36),
                title: Text(s.title, style: text.titleSmall),
                subtitle: s.label != null
                    ? Text(s.queryText, style: text.bodySmall)
                    : null,
                onTap: () => runSearch(ref, s.queryText),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Run search',
                      onPressed: () => runSearch(ref, s.queryText),
                      icon: const Icon(PhosphorIconsRegular.play),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: () => _deleteSaved(s),
                      icon: const Icon(PhosphorIconsRegular.trash),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ─── My reviews ─────────────────────────────────────────────

  List<Widget> _reviews() {
    return _async<Review>(
      ref.watch(myReviewsProvider),
      onRetry: () => ref.invalidate(myReviewsProvider),
      empty: const EmptyState(
        icon: PhosphorIconsRegular.notePencil,
        title: 'No reviews yet',
        message:
            'Open a provider and tap "Write a review" to share your '
            'experience.',
      ),
      build: (items) => [
        for (final r in items)
          AppCard(
            key: ValueKey('my-review-${r.id}'),
            padding: const EdgeInsets.all(AppSpacing.sm),
            onTap: r.placeId.isEmpty
                ? null
                : () => showProviderDetails(
                    context,
                    provider: SavedProviderListing(
                      Favorite(
                        placeId: r.placeId,
                        name: r.providerName ?? 'Unnamed place',
                        categoryLabel: r.categoryLabel,
                      ),
                      isFavorite: false,
                    ),
                  ),
            child: ReviewTile(review: r, title: r.providerName),
          ),
      ],
    );
  }

  // ─── Recently viewed ────────────────────────────────────────

  List<Widget> _viewed() {
    final text = Theme.of(context).textTheme;
    final items = ref.watch(recentlyViewedProvider);
    if (items.isEmpty) {
      return const [
        EmptyState(
          icon: PhosphorIconsRegular.eye,
          title: 'Nothing viewed yet',
          message: 'Providers you open appear here, on this device only.',
        ),
      ];
    }
    return [
      SectionLabel(
        'On this device',
        trailing: TextButton(
          onPressed: () => ref.read(recentlyViewedProvider.notifier).clear(),
          child: const Text('Clear'),
        ),
      ),
      _ListCard(
        children: [
          for (final r in items)
            ListTile(
              key: ValueKey('viewed-${r.provider.placeId}'),
              leading: const IconTile(icon: PhosphorIconsRegular.mapPin, size: 36),
              title: Text(r.provider.name, style: text.titleSmall),
              subtitle: Text(
                [
                  ?r.provider.categoryLabel,
                  formatShortDate(r.viewedAt),
                ].join(' · '),
                style: text.bodySmall,
              ),
              trailing: const Icon(PhosphorIconsRegular.caretRight),
              onTap: () => showProviderDetails(context, provider: r.listing),
            ),
        ],
      ),
    ];
  }

  // ─── Feedback ───────────────────────────────────────────────

  List<Widget> _feedback() {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return _async<FeedbackItem>(
      ref.watch(feedbackHistoryProvider),
      onRetry: () => ref.invalidate(feedbackHistoryProvider),
      empty: const EmptyState(
        icon: PhosphorIconsRegular.thumbsUp,
        title: 'No feedback yet',
        message:
            'After a search, tell us whether the recommendations fit. Your '
            'answers appear here.',
      ),
      build: (items) => [
        _ListCard(
          children: [
            for (final f in items)
              ListTile(
                key: ValueKey('feedback-${f.id}'),
                leading: IconTile(
                  icon: switch (f.verdict) {
                    FeedbackVerdict.relevant => PhosphorIconsRegular.thumbsUp,
                    FeedbackVerdict.notSuitable =>
                      PhosphorIconsRegular.thumbsDown,
                    _ => PhosphorIconsRegular.thumbsUp,
                  },
                  size: 36,
                ),
                title: Text(
                  f.verdict?.label ?? 'Feedback',
                  style: text.titleSmall,
                ),
                subtitle: Text(
                  [
                    f.queryText,
                    ?f.comment,
                    formatShortDate(f.createdAt),
                  ].where((s) => s.isNotEmpty).join('\n'),
                  style: text.bodySmall!.copyWith(color: c.textSecondary),
                ),
                isThreeLine: f.comment != null,
              ),
          ],
        ),
      ],
    );
  }
}

/// Card holding list tiles separated by dividers.
class _ListCard extends StatelessWidget {
  const _ListCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            children[i],
          ],
        ],
      ),
    );
  }
}
