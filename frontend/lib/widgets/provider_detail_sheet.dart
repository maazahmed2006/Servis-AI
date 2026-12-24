import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../models/provider.dart';
import '../providers/customer_providers.dart';
import '../providers/orchestration_provider.dart';
import '../screens/review_form_screen.dart';
import '../services/auth_session.dart';
import 'async_states.dart';
import 'community_widgets.dart';
import 'provider_actions.dart';
import 'provider_details.dart';
import 'report_sheet.dart';
import 'save_provider_button.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Shares plain text through the platform share sheet. Overridden in tests.
typedef TextSharer = Future<void> Function(String text, {String? subject});

final textSharerProvider = Provider<TextSharer>(
  (ref) =>
      (text, {subject}) async =>
          SharePlus.instance.share(ShareParams(text: text, subject: subject)),
);

/// Opens the full-screen details page for one result or saved provider.
Future<void> showProviderDetails(
  BuildContext context, {
  required ProviderListing provider,
  String? category,
  String? reason,
  bool isBestMatch = false,
}) {
  return Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => ProviderDetailsView(
        provider: provider,
        category: category,
        reason: reason,
        isBestMatch: isBestMatch,
      ),
    ),
  );
}

/// Text for the share sheet. Missing values are left out.
String shareTextFor(ProviderListing p) {
  final lines = <String>[
    p.name ?? 'Unnamed place',
    ?p.categoryLabel,
    ?p.address,
    if ((p.phoneInternational ?? p.phone) != null)
      'Phone: ${p.phoneInternational ?? p.phone}',
    if (formatVerifiedRating(p) != null)
      'Google rating: ${formatRatingLine(p)}',
    if (formatCommunityRating(p.communityRating) != null)
      'Servis AI community: ${formatCommunityRating(p.communityRating)}',
    if (webUri(p.website) != null) p.website!,
    if (webUri(p.mapsUrl) != null) p.mapsUrl!,
  ];
  return '${lines.join('\n')}\n\nShared from Servis AI';
}

/// Everything known about one provider: Google details, the Servis AI
/// community section and the Save / Share / Review / Contact / Report
/// actions. Saving, reviewing and reporting need a `place_id`.
class ProviderDetailsView extends ConsumerStatefulWidget {
  const ProviderDetailsView({
    super.key,
    required this.provider,
    this.category,
    this.reason,
    this.isBestMatch = false,
  });

  final ProviderListing provider;
  final String? category;

  /// Why this result fits. Defaults to the provider's own match reason.
  final String? reason;
  final bool isBestMatch;

  @override
  ConsumerState<ProviderDetailsView> createState() =>
      _ProviderDetailsViewState();
}

class _ProviderDetailsViewState extends ConsumerState<ProviderDetailsView> {
  ProviderListing get provider => widget.provider;
  late final ProviderRef? _ref = ProviderRef.fromListing(provider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(recentlyViewedProvider.notifier).record(provider);
    });
  }

  bool get _signedIn => ref.read(authUserIdProvider) != null;

  Future<void> _share() async {
    try {
      await ref.read(textSharerProvider)(
        shareTextFor(provider),
        subject: provider.name,
      );
    } catch (e) {
      debugPrint('share failed: $e');
      if (mounted) showSnack(context, "Couldn't open the share sheet.");
    }
  }

  Future<void> _writeReview(Review? existing) async {
    final r = _ref;
    if (r == null) return;
    if (!_signedIn) {
      showSnack(context, 'Sign in required to write a review.');
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ReviewFormScreen(provider: r, existing: existing),
      ),
    );
    if (saved == true && mounted) {
      _refreshAfterReviewChange(r.placeId);
      showSnack(context, existing == null ? 'Review posted' : 'Review updated');
    }
  }

  void _refreshAfterReviewChange(String placeId) {
    ref.invalidate(providerReviewsProvider(placeId));
    ref.invalidate(myReviewsProvider);
    // my_rating on saved providers comes from the user's review.
    ref.read(favoritesProvider.notifier).load();
  }

  Future<void> _deleteReview() async {
    final r = _ref;
    if (r == null) return;
    final c = context.appColors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete your review?'),
        content: const Text('This removes your rating and comment.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: c.textPrimary),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: c.error),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(apiServiceProvider).deleteMyReview(r.placeId);
      if (!mounted) return;
      _refreshAfterReviewChange(r.placeId);
      showSnack(context, 'Review deleted');
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't delete. ${apiErrorMessage(e)}");
    }
  }

  void _report() {
    final r = _ref;
    if (r == null) return;
    if (!_signedIn) {
      showSnack(context, 'Sign in required to report a listing.');
      return;
    }
    showReportSheet(context, provider: r);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final why = widget.reason ?? provider.matchReason;
    final summary = provider.summary;
    final placeId = _ref?.placeId;
    final reviews = placeId == null
        ? null
        : ref.watch(providerReviewsProvider(placeId));
    final myReview = reviews?.value?.myReview;
    ref.watch(favoritesProvider);
    final saved =
        placeId != null &&
        ref.read(favoritesProvider.notifier).isSaved(provider);

    final actions = Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        if (placeId != null)
          OutlinedButton.icon(
            key: const ValueKey('detail-save'),
            onPressed: () => SaveProviderButton.toggle(context, ref, provider),
            icon: Icon(
              saved
                  ? PhosphorIconsFill.bookmarkSimple
                  : PhosphorIconsRegular.bookmarkSimple,
              size: 18,
              color: c.primary,
            ),
            label: Text(saved ? 'Saved' : 'Save'),
          ),
        OutlinedButton.icon(
          key: const ValueKey('detail-share'),
          onPressed: _share,
          icon: Icon(PhosphorIconsRegular.export, size: 18, color: c.primary),
          label: const Text('Share'),
        ),
        if (placeId != null && reviews != null && !reviews.isLoading)
          OutlinedButton.icon(
            key: const ValueKey('detail-review'),
            onPressed: () => _writeReview(myReview),
            icon: Icon(
              PhosphorIconsRegular.notePencil,
              size: 18,
              color: c.primary,
            ),
            label: Text(myReview == null ? 'Write a review' : 'Edit review'),
          ),
        if (placeId != null)
          OutlinedButton.icon(
            key: const ValueKey('detail-report'),
            onPressed: _report,
            icon: Icon(PhosphorIconsRegular.flag, size: 18, color: c.primary),
            label: const Text('Report incorrect info'),
          ),
      ],
    );

    final children = <Widget>[
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.isBestMatch) ...[
            const StatusPill(label: 'Best match', tone: StatusTone.accent),
            const SizedBox(height: AppSpacing.sm),
          ],
          Semantics(
            header: true,
            child: ProviderTitle(
              provider: provider,
              category: widget.category,
              large: true,
            ),
          ),
        ],
      ),
      if (provider.personal?.reasons.isNotEmpty ?? false)
        PersonalReasonChips(reasons: provider.personal!.reasons),
      if (provider.services.isNotEmpty)
        ServiceChips(services: provider.services),
      if (summary != null) ProviderSummary(text: summary),
      if (why != null && why.trim().isNotEmpty) MatchReasonBox(reason: why),
      actions,
      if (ProviderActions.hasAny(provider)) ...[
        const SectionLabel('Contact'),
        ProviderActions(provider: provider, mapsLabel: 'Open in Google Maps'),
      ],
      _GoogleSection(provider: provider),
      if (placeId != null && reviews != null)
        _CommunitySection(
          placeId: placeId,
          reviews: reviews,
          onWrite: () => _writeReview(myReview),
          onDelete: _deleteReview,
        ),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ContentWidth(
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    const BackTileButton(),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        provider.name ?? 'Provider details',
                        style: text.titleLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  if (placeId == null) return;
                  try {
                    ref.invalidate(providerReviewsProvider(placeId));
                    await ref.read(providerReviewsProvider(placeId).future);
                  } catch (_) {
                    // The community section shows the error and a retry.
                  }
                },
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.only(
                    top: AppSpacing.sm,
                    bottom:
                        AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    ContentWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < children.length; i++) ...[
                            if (i > 0) const SizedBox(height: AppSpacing.md),
                            children[i],
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Facts from Google Places: rating and count, distance, open status,
/// address, phone, website, weekly hours and the source.
class _GoogleSection extends StatelessWidget {
  const _GoogleSection({required this.provider});

  final ProviderListing provider;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final hours = provider.openingHours;
    final site = webUri(provider.website);
    final fromGoogle = provider.placeId != null;
    final body = text.bodyMedium!.copyWith(color: c.textSecondary);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            fromGoogle ? 'From Google' : 'Listing details',
            style: text.titleSmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          ProviderFacts(provider: provider),
          if (formatVerifiedRating(provider) == null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text('Rating not available', style: body),
          ],
          if (site != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    PhosphorIconsRegular.globe,
                    size: 16,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(child: Text(site.host, style: body)),
              ],
            ),
          ],
          if (hours != null && hours.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            const Divider(),
            Text('Opening hours', style: text.titleSmall),
            const SizedBox(height: AppSpacing.xs),
            _WeeklyHours(lines: hours, today: provider.hoursToday),
          ],
          if (fromGoogle) ...[
            const SizedBox(height: AppSpacing.sm),
            Text('Source: Google Places', style: text.bodySmall),
          ],
        ],
      ),
    );
  }
}

/// Servis AI community reviews: average, sub-scores, resolved counts, the
/// user's own review and the latest reviews. All self-reported.
class _CommunitySection extends ConsumerWidget {
  const _CommunitySection({
    required this.placeId,
    required this.reviews,
    required this.onWrite,
    required this.onDelete,
  });

  final String placeId;
  final AsyncValue<ProviderReviews> reviews;
  final VoidCallback onWrite;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    final Widget content;
    if (reviews.isLoading && !reviews.hasValue) {
      content = const LoadingState(label: 'Loading reviews');
    } else if (reviews.hasError && !reviews.hasValue) {
      content = ErrorState(
        error: reviews.error!,
        onRetry: () => ref.invalidate(providerReviewsProvider(placeId)),
      );
    } else {
      final data = reviews.value!;
      final s = data.summary;
      final all = reviewsForDisplay(data);
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (s.count == 0 || s.average == null)
            Text(
              'No Servis AI reviews yet. Used this provider? Share how it '
              'went.',
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            )
          else ...[
            Row(
              children: [
                Text(s.average!.toStringAsFixed(1), style: text.headlineMedium),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StarRow(value: s.average!),
                      Text(
                        '${s.count} ${s.count == 1 ? 'review' : 'reviews'}',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final (label, value) in [
              ('Quality', s.quality),
              ('Professionalism', s.professionalism),
              ('Punctuality', s.punctuality),
              ('Pricing fairness', s.pricingFairness),
            ])
              if (value != null) _ScoreRow(label: label, value: value),
            if (s.resolvedYes + s.resolvedNo > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Problem resolved: ${s.resolvedYes} yes, '
                  '${s.resolvedNo} no',
                  style: text.bodyMedium!.copyWith(color: c.textSecondary),
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Reviews are self-reported by Servis AI users and are not '
            'verified.',
            style: text.bodySmall,
          ),
          for (final r in all) ...[
            const Divider(height: AppSpacing.lg),
            ReviewTile(
              key: ValueKey('review-${r.id ?? r.authorName}-${r.isMine}'),
              review: r,
              isMine: r.isMine,
              inList: true,
              trailing: r.isMine
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          key: const ValueKey('my-review-edit'),
                          onPressed: onWrite,
                          child: const Text('Edit'),
                        ),
                        TextButton(
                          key: const ValueKey('my-review-delete'),
                          onPressed: onDelete,
                          style: TextButton.styleFrom(foregroundColor: c.error),
                          child: const Text('Delete'),
                        ),
                      ],
                    )
                  : null,
            ),
          ],
        ],
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Servis AI community', style: text.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          content,
        ],
      ),
    );
  }
}

class _ScoreRow extends StatelessWidget {
  const _ScoreRow({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ),
          StarRow(value: value, size: 14),
          const SizedBox(width: AppSpacing.xs),
          Text(value.toStringAsFixed(1), style: text.labelLarge),
        ],
      ),
    );
  }
}

/// Every review to list on the details page: the viewer's own review first
/// (from `my_review`, or the item marked `is_mine`), then everyone else's in
/// the server's order (newest first). Nothing from `items` is dropped.
List<Review> reviewsForDisplay(ProviderReviews data) {
  Review? mine = data.myReview;
  final others = <Review>[];
  for (final r in data.items) {
    final sameAsMine =
        r.isMine || (mine != null && mine.id != null && r.id == mine.id);
    if (sameAsMine) {
      mine ??= r;
    } else {
      others.add(r);
    }
  }
  if (mine != null && !mine.isMine) {
    // my_review always belongs to the viewer, even if is_mine was missing.
    mine = Review(
      id: mine.id,
      placeId: mine.placeId,
      providerName: mine.providerName,
      categoryLabel: mine.categoryLabel,
      authorName: mine.authorName,
      isMine: true,
      overall: mine.overall,
      quality: mine.quality,
      professionalism: mine.professionalism,
      punctuality: mine.punctuality,
      pricingFairness: mine.pricingFairness,
      problemResolved: mine.problemResolved,
      body: mine.body,
      verification: mine.verification,
      createdAt: mine.createdAt,
      updatedAt: mine.updatedAt,
    );
  }
  return [?mine, ...others];
}

/// One community review, always labelled "Self-reported". The viewer's own
/// review also carries a "You" label.
class ReviewTile extends StatelessWidget {
  const ReviewTile({
    super.key,
    required this.review,
    this.title,
    this.trailing,
    this.isMine = false,
    this.inList = false,
  });

  final Review review;

  /// Replaces the author name, e.g. the provider name on the Activity tab.
  final String? title;
  final Widget? trailing;
  final bool isMine;

  /// True inside a list that already has a card around it and dividers
  /// between items: no fill, radius or padding of its own. False (Activity
  /// tab) keeps the filled surface box.
  final bool inList;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final subs = [
      if (review.quality != null) 'Quality ${review.quality}/5',
      if (review.professionalism != null)
        'Professionalism ${review.professionalism}/5',
      if (review.punctuality != null) 'Punctuality ${review.punctuality}/5',
      if (review.pricingFairness != null) 'Pricing ${review.pricingFairness}/5',
    ];
    final resolved = switch (review.problemResolved) {
      true => 'Problem resolved',
      false => 'Problem not resolved',
      null => null,
    };
    return Container(
      padding: inList ? EdgeInsets.zero : const EdgeInsets.all(AppSpacing.sm),
      decoration: inList
          ? null
          : BoxDecoration(color: c.surface, borderRadius: AppRadii.smAll),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  title ?? review.authorName ?? 'Servis AI user',
                  style: text.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isMine) ...[
                const SizedBox(width: AppSpacing.xs),
                const StatusPill(
                  key: ValueKey('review-you'),
                  label: 'You',
                  tone: StatusTone.accent,
                ),
              ],
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StarRow(value: review.overall, size: 14),
              Text(
                formatShortDate(review.updatedAt ?? review.createdAt),
                style: text.bodySmall,
              ),
              const StatusPill(label: 'Self-reported'),
            ],
          ),
          if (resolved != null || subs.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xxs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xxs,
              children: [
                for (final s in [?resolved, ...subs])
                  Text(s, style: text.bodySmall),
              ],
            ),
          ],
          if (review.body.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(review.body, style: text.bodyMedium),
          ],
        ],
      ),
    );
  }
}

/// Seven "Day: hours" lines laid out as two columns. Today's line is bold.
class _WeeklyHours extends StatelessWidget {
  const _WeeklyHours({required this.lines, this.today});

  final List<String> lines;
  final String? today;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xxs + 2),
            child: Builder(
              builder: (context) {
                final (day, hours) = splitHoursLine(line);
                final isToday = today != null && today!.trim() == line.trim();
                final style = isToday
                    ? text.labelLarge!.copyWith(color: c.textPrimary)
                    : text.bodyMedium!.copyWith(color: c.textSecondary);
                if (day == null) return Text(hours, style: style);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 112, child: Text(day, style: style)),
                    Expanded(child: Text(hours, style: style)),
                  ],
                );
              },
            ),
          ),
      ],
    );
  }
}
