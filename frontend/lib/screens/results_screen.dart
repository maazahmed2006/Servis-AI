import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/orchestration_response.dart';
import '../models/customer.dart';
import '../models/provider.dart';
import '../providers/customer_providers.dart';
import '../providers/location_provider.dart';
import '../providers/orchestration_provider.dart';
import '../services/auth_session.dart';
import '../widgets/async_states.dart';
import '../widgets/recommendation_feedback_card.dart';
import 'compare_screen.dart';
import '../widgets/agent_stages.dart';
import '../widgets/booking_card.dart';
import '../widgets/completion_evidence_card.dart';
import '../widgets/current_location.dart';
import '../widgets/lifecycle_timeline.dart';
import '../widgets/notifications_card.dart';
import '../widgets/pricing_card.dart';
import '../widgets/provider_feed_card.dart';
import '../widgets/request_understanding_card.dart';
import '../widgets/selected_provider_card.dart';
import '../widgets/top_matches_list.dart';
import 'feedback_screen.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Value the results screen pops with. [focusPrompt] asks the request
/// screen to focus the prompt so the user can type a location.
enum ResultsExit { focusPrompt }

/// Best match plus the remaining results, in rank order, without duplicates.
class RankedResults {
  const RankedResults(this.topPick, this.others);

  final ProviderListing? topPick;
  final List<ProviderListing> others;

  bool get isEmpty => topPick == null;
  int get count => topPick == null ? 0 : 1 + others.length;

  /// `top_matches` lists every result and its first item is the selected
  /// provider, so the selected provider is removed from the list once.
  factory RankedResults.from(OrchestrationResponse d) {
    final matches = <ProviderListing>[...?d.topMatches];
    final ProviderListing? top =
        d.selectedProvider ?? (matches.isEmpty ? null : matches.first);
    if (top == null) return const RankedResults(null, []);
    final index = matches.indexWhere((m) => sameListing(m, top));
    if (index >= 0) matches.removeAt(index);
    return RankedResults(top, matches);
  }
}

/// True when [a] and [b] describe the same place. Uses `place_id` when both
/// have one, else the name and address.
bool sameListing(ProviderListing a, ProviderListing b) {
  if (identical(a, b)) return true;
  if (a.placeId != null && b.placeId != null) return a.placeId == b.placeId;
  return a.name == b.name &&
      (a.address == null || b.address == null || a.address == b.address);
}

enum ResultsTab { best, forYou, nearest, topRated }

/// Results arranged by `recommendations`: the best match plus the three
/// orders. Unknown place_ids are skipped.
class RecommendedResults {
  const RecommendedResults({
    required this.best,
    required this.reason,
    required this.others,
    required this.nearest,
    required this.topRated,
    required this.attribution,
    this.forYou = const [],
  });

  final ProviderListing best;
  final String? reason;

  /// `order_best` without [best].
  final List<ProviderListing> others;

  /// `order_distance`, including [best].
  final List<ProviderListing> nearest;

  /// `order_rating`, including [best].
  final List<ProviderListing> topRated;

  /// `order_for_you`, including [best]. Empty when the response has no
  /// personal order or it equals `order_best`.
  final List<ProviderListing> forYou;
  final String? attribution;

  bool isBest(ProviderListing p) => sameListing(p, best);

  /// Number of distinct places across the card and all three lists.
  int get count {
    final all = <ProviderListing>[best];
    for (final p in [...others, ...nearest, ...topRated, ...forYou]) {
      if (!all.any((q) => sameListing(p, q))) all.add(p);
    }
    return all.length;
  }

  List<ProviderListing> listFor(ResultsTab tab) => switch (tab) {
    ResultsTab.best => others,
    ResultsTab.forYou => forYou,
    ResultsTab.nearest => nearest,
    ResultsTab.topRated => topRated,
  };

  /// Null when the response has no `recommendations` or no usable result.
  static RecommendedResults? from(OrchestrationResponse d) {
    final rec = d.recommendations;
    if (rec == null) return null;

    final matches = <ProviderListing>[...?d.topMatches];
    final selected = d.selectedProvider;
    final byId = <String, ProviderListing>{};
    for (final m in matches) {
      final id = m.placeId;
      if (id != null) byId.putIfAbsent(id, () => m);
    }
    // The selected provider is the same place as its top_matches entry.
    if (selected?.placeId != null) byId[selected!.placeId!] = selected;

    List<ProviderListing> resolve(List<String> ids) {
      final out = <ProviderListing>[];
      for (final id in ids) {
        final p = byId[id];
        if (p != null && !out.any((q) => sameListing(p, q))) out.add(p);
      }
      return out;
    }

    final orderBest = resolve(rec.orderBest);
    final best =
        byId[rec.bestMatchId] ??
        selected ??
        (orderBest.isNotEmpty ? orderBest.first : null) ??
        (matches.isNotEmpty ? matches.first : null);
    if (best == null) return null;

    final ranked = orderBest.isNotEmpty ? orderBest : matches;
    final forYouIds = rec.orderForYou;
    final forYou = forYouIds == null || listEquals(forYouIds, rec.orderBest)
        ? const <ProviderListing>[]
        : resolve(forYouIds);
    return RecommendedResults(
      best: best,
      reason: rec.bestMatchReason ?? best.matchReason ?? d.matchingReason,
      others: ranked.where((p) => !sameListing(p, best)).toList(),
      nearest: resolve(rec.orderDistance),
      topRated: resolve(rec.orderRating),
      attribution: rec.attribution,
      forYou: forYou,
    );
  }
}

/// True when the response carries any of the newer user-facing fields.
bool _hasNewFields(OrchestrationResponse d) {
  final ru = d.requestUnderstanding;
  if (ru?.category != null ||
      ru?.searchItem != null ||
      ru?.resolvedLocation != null) {
    return true;
  }
  bool has(ProviderListing p) =>
      p.matchReason != null ||
      p.categoryLabel != null ||
      p.distanceType != null ||
      p.ratingVerified != null;
  return (d.selectedProvider != null && has(d.selectedProvider!)) ||
      (d.topMatches ?? const <TopMatch>[]).any(has);
}

class ResultsScreen extends ConsumerStatefulWidget {
  const ResultsScreen({super.key});

  @override
  ConsumerState<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends ConsumerState<ResultsScreen>
    with TickerProviderStateMixin {
  bool _bookingConfirmed = false;
  ResultsTab _tab = ResultsTab.best;
  List<Map<String, dynamic>>? _providerNotifications;

  OverlayEntry? _toastEntry;
  AnimationController? _toastController;
  Timer? _toastTimer;

  @override
  void dispose() {
    _removeToast();
    super.dispose();
  }

  void _removeToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    _toastEntry?.remove();
    _toastEntry = null;
    _toastController?.dispose();
    _toastController = null;
  }

  void _extractProviderNotifications() {
    final response = ref.read(orchestrationProvider).response;
    final embeddedNotifications =
        response?.booking?.notifications?['notifications'];
    if (embeddedNotifications is List) {
      _providerNotifications = embeddedNotifications
          .where((n) => n is Map && n['recipient_type'] == 'provider')
          .map((n) => Map<String, dynamic>.from(n as Map))
          .toList();
    }
  }

  void _showTopNotification() {
    _removeToast();
    final controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    final slide = Tween<Offset>(
      begin: const Offset(0, -1.5),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: controller, curve: Curves.easeOutCubic));

    final entry = OverlayEntry(
      builder: (ctx) {
        final c = ctx.appColors;
        final text = Theme.of(ctx).textTheme;
        return Positioned(
          top: MediaQuery.of(ctx).padding.top + AppSpacing.sm,
          left: AppSpacing.md,
          right: AppSpacing.md,
          child: SlideTransition(
            position: slide,
            child: Semantics(
              liveRegion: true,
              child: Material(
                color: c.textPrimary,
                borderRadius: AppRadii.mdAll,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm + AppSpacing.xxs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        PhosphorIconsRegular.checkCircle,
                        color: c.background,
                        size: 18,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'The provider has been notified.',
                          style: text.labelLarge!.copyWith(color: c.background),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    _toastController = controller;
    _toastEntry = entry;
    Overlay.of(context).insert(entry);
    controller.forward();
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (_toastController != controller) return;
      controller.reverse().then((_) {
        if (_toastController == controller) _removeToast();
      });
    });
  }

  Future<void> _handleConfirmBooking() async {
    final c = context.appColors;
    final name = ref
        .read(orchestrationProvider)
        .response
        ?.selectedProvider
        ?.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm booking'),
        content: Text(
          name == null
              ? 'We will send your request to the provider and reserve a '
                    'time slot.'
              : 'We will send your request to $name and reserve a time slot.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: c.textPrimary),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Book now'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    await ref.read(orchestrationProvider.notifier).confirmBooking();

    if (!mounted) return;

    final currentState = ref.read(orchestrationProvider);
    if (currentState.response?.booking != null && currentState.error == null) {
      setState(() => _bookingConfirmed = true);
      _extractProviderNotifications();
      _showTopNotification();
    }
  }

  /// Distinct results that have a place_id (needed to compare them).
  List<ProviderListing> _comparable(OrchestrationResponse d) {
    final out = <ProviderListing>[];
    for (final p in <ProviderListing>[?d.selectedProvider, ...?d.topMatches]) {
      if (p.placeId != null && !out.any((q) => sameListing(p, q))) out.add(p);
    }
    return out;
  }

  bool _hasResults(OrchestrationState state) {
    final d = state.response;
    if (state.isLoading || d == null) return false;
    if (d.status == 'clarification_needed' ||
        d.effectiveClarificationReason != null) {
      return false;
    }
    return RecommendedResults.from(d) != null || !RankedResults.from(d).isEmpty;
  }

  /// "Save this search" and "Compare" in the header, only with results.
  List<Widget> _headerActions(OrchestrationState state) {
    if (!_hasResults(state)) return const [];
    final query = ref.read(orchestrationProvider.notifier).lastMessage;
    final signedIn = ref.watch(authUserIdProvider) != null;
    final comparable = _comparable(state.response!);
    final saved = signedIn && query != null
        ? (ref.watch(savedSearchesProvider).value ?? const <SavedSearch>[]).any(
            (s) => s.queryText == query.trim(),
          )
        : false;
    return [
      if (signedIn && comparable.length >= 2) ...[
        const SizedBox(width: AppSpacing.xs),
        IconTileButton(
          key: const ValueKey('results-compare'),
          icon: PhosphorIconsRegular.arrowsLeftRight,
          tooltip: 'Compare providers',
          onPressed: () => showCompareSelection(
            context,
            providers: comparable,
            queryText: query,
          ),
        ),
      ],
      if (signedIn && query != null) ...[
        const SizedBox(width: AppSpacing.xs),
        IconTileButton(
          key: const ValueKey('results-save-search'),
          icon: saved
              ? PhosphorIconsFill.bookmarkSimple
              : PhosphorIconsRegular.bookmarkSimple,
          tooltip: saved ? 'Search saved' : 'Save this search',
          onPressed: saved || _savingSearch ? null : () => _saveSearch(query),
        ),
      ],
    ];
  }

  bool _savingSearch = false;

  Future<void> _saveSearch(String query) async {
    setState(() => _savingSearch = true);
    try {
      await ref.read(savedSearchesProvider.notifier).add(query);
      if (mounted) showSnack(context, 'Search saved to Activity');
    } catch (e) {
      if (mounted) showSnack(context, "Couldn't save. ${apiErrorMessage(e)}");
    } finally {
      if (mounted) setState(() => _savingSearch = false);
    }
  }

  /// Back to the request screen, which keeps the typed request.
  void _startNewSearch({bool focusPrompt = false}) {
    ref.read(orchestrationProvider.notifier).reset();
    Navigator.pop(context, focusPrompt ? ResultsExit.focusPrompt : null);
  }

  /// Back to the prompt with the cursor in it, to type a location.
  void _typeLocation() => _startNewSearch(focusPrompt: true);

  /// Response for which the "Location needed" dialog was already opened
  /// automatically (current_location_unavailable), so it opens only once.
  OrchestrationResponse? _unavailableDialogFor;

  /// Ticks "Use my current location" and sends the same request again,
  /// through the same checks as the request screen (Case E dialog).
  Future<void> _retryWithCurrentLocation({
    bool showUnavailableFirst = false,
  }) async {
    ref.read(useCurrentLocationProvider.notifier).set(true);
    final position = await ensureCurrentLocation(
      context,
      ref,
      onEnterManually: _typeLocation,
      showUnavailableFirst: showUnavailableFirst,
    );
    if (position == null || !mounted) return;
    await ref
        .read(orchestrationProvider.notifier)
        .resend(currentLocation: position);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(orchestrationProvider);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ContentWidth(
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    IconTileButton(
                      icon: PhosphorIconsRegular.arrowLeft,
                      tooltip: 'Back',
                      onPressed: _startNewSearch,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text('Results', style: text.titleLarge)),
                    ..._headerActions(state),
                  ],
                ),
              ),
            ),
            Expanded(child: _buildBody(context, state)),
          ],
        ),
      ),
    );
  }

  Widget _scroll(List<Widget> children) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xl),
      child: ContentWidth(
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
    );
  }

  Widget _buildBody(BuildContext context, OrchestrationState state) {
    if (state.isLoading) return const AgentWorkingState();

    final data = state.response;
    if (data == null) {
      if (state.error != null) return _buildErrorState(context, state.error!);
      return _buildMessageState(
        context,
        icon: PhosphorIconsRegular.magnifyingGlass,
        title: 'Nothing to show yet',
        message: 'Go back and describe what you need.',
        actionLabel: 'Back to your request',
      );
    }

    if (data.status == 'clarification_needed' ||
        data.effectiveClarificationReason != null) {
      return _scroll([_buildClarification(context, data)]);
    }

    final recommended = RecommendedResults.from(data);
    final results = RankedResults.from(data);
    final ru = data.requestUnderstanding;

    if (recommended == null && results.isEmpty) {
      return _scroll([
        if (ru != null) RequestUnderstandingCard(data: ru),
        _buildNoResults(context, data),
      ]);
    }

    final category = ru?.category;
    final bookingFailed =
        state.error != null && !_bookingConfirmed && data.booking == null;

    final Widget topCard;
    final List<Widget> moreOptions;
    final int count;
    if (recommended != null) {
      topCard = SelectedProviderCard(
        key: const ValueKey('best-match-card'),
        provider: recommended.best,
        reason: recommended.reason,
        category: category,
        label: 'Best match',
      );
      moreOptions = _buildRecommendedLists(recommended, category);
      count = recommended.count;
    } else {
      final top = results.topPick!;
      topCard = SelectedProviderCard(
        provider: top,
        reason:
            top.matchReason ??
            (_hasNewFields(data) ? data.matchingReason : null),
        category: category,
      );
      moreOptions = [
        if (results.others.isNotEmpty) ...[
          _SectionLabel('More options'),
          TopMatchesList(matches: results.others, category: category),
        ],
      ];
      count = results.count;
    }

    return _scroll([
      if (ru != null) RequestUnderstandingCard(data: ru, resultCount: count),
      if (data.personalization?.notes.isNotEmpty ?? false)
        _Notice(
          key: const ValueKey('personalization-notes'),
          icon: PhosphorIconsRegular.user,
          message: data.personalization!.notes.join('\n'),
        ),
      if (data.fallbackResponse != null &&
          data.fallbackResponse!['message'] != null)
        _Notice(
          icon: PhosphorIconsRegular.info,
          message: data.fallbackResponse!['message'].toString(),
        ),
      if (data.paymentFallback != null)
        _buildPaymentFallbackCard(context, data.paymentFallback!),
      topCard,

      // Home-service booking flow for the selected provider, kept right
      // under its card so it isn't buried below the other results.
      if (data.pricing != null) PricingCard(pricing: data.pricing!),

      if (bookingFailed && data.pricing != null)
        const _Notice(
          icon: PhosphorIconsRegular.warningCircle,
          tone: StatusTone.error,
          title: "We couldn't complete the booking",
          message: 'Please check your connection and try again.',
        ),

      // Booking confirmation gate: hidden when payment failed or booked.
      if (data.selectedProvider != null &&
          data.pricing != null &&
          !_bookingConfirmed &&
          data.booking == null &&
          data.paymentFallback == null)
        _buildConfirmBookingCard(context, state.isBooking),

      // Booking details only after confirmation.
      if (data.booking != null && _bookingConfirmed)
        BookingCard(booking: data.booking!),
      if (data.cancellationFallback != null && _bookingConfirmed)
        _buildCancellationFallbackCard(context, data.cancellationFallback!),
      if (data.lifecycle != null && _bookingConfirmed)
        LifecycleTimeline(lifecycle: data.lifecycle!),
      if (data.booking?.notifications != null && _bookingConfirmed)
        NotificationsCard(notifications: data.booking!.notifications!),
      if (_bookingConfirmed &&
          _providerNotifications != null &&
          _providerNotifications!.isNotEmpty)
        ProviderFeedCard(notifications: _providerNotifications!),
      if (data.completionEvidence != null && _bookingConfirmed)
        CompletionEvidenceCard(evidence: data.completionEvidence!),
      if (data.booking != null && _bookingConfirmed)
        OutlinedButton.icon(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const FeedbackScreen()),
          ),
          icon: const Icon(PhosphorIconsRegular.notePencil, size: 18),
          label: const Text('Leave feedback'),
        ),

      ...moreOptions,

      if (ref.watch(authUserIdProvider) != null)
        RecommendationFeedbackCard(
          key: ObjectKey(data),
          response: data,
          queryText: ref.read(orchestrationProvider.notifier).lastMessage,
        ),

      // Required by Google's terms when showing Places data without a map.
      if (recommended?.attribution == 'Google')
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text(
            'Ratings and business details from Google',
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.bodySmall!.copyWith(color: context.appColors.textMuted),
          ),
        ),
    ]);
  }

  /// Segmented "Best match / Nearest / Top rated" lists. Tabs without any
  /// result are hidden; with a single tab the list shows without tabs.
  List<Widget> _buildRecommendedLists(RecommendedResults r, String? category) {
    const labels = {
      ResultsTab.best: 'Best match',
      ResultsTab.forYou: 'For you',
      ResultsTab.nearest: 'Nearest',
      ResultsTab.topRated: 'Top rated',
    };
    final tabs = [
      ResultsTab.best,
      if (r.forYou.isNotEmpty) ResultsTab.forYou,
      if (r.nearest.isNotEmpty) ResultsTab.nearest,
      if (r.topRated.isNotEmpty) ResultsTab.topRated,
    ];
    if (r.count < 2) return const [];

    final tab = tabs.contains(_tab) ? _tab : ResultsTab.best;
    final list = r.listFor(tab);
    final text = Theme.of(context).textTheme;

    return [
      if (tabs.length > 1)
        SegmentedTabs<ResultsTab>(
          segments: [for (final t in tabs) (t, labels[t]!)],
          selected: tab,
          onChanged: (t) => setState(() => _tab = t),
        )
      else
        _SectionLabel('More options'),
      if (list.isEmpty)
        Text(
          'No other options for this search.',
          style: text.bodyMedium!.copyWith(color: context.appColors.textMuted),
        )
      else
        TopMatchesList(
          key: ValueKey('results-list-${tab.name}'),
          matches: list,
          category: category,
          // The best match is already the card above in the Best match tab.
          isBestMatch: tab == ResultsTab.best ? null : r.isBest,
        ),
    ];
  }

  // ─── Clarification ─────────────────────────────────────────
  Widget _buildClarification(BuildContext context, OrchestrationResponse d) {
    final text = Theme.of(context).textTheme;
    final question = d.requestUnderstanding?.clarificationQuestion;
    final reason = d.effectiveClarificationReason;

    // Same as the request screen's Case E: open the "Location needed"
    // dialog once for this answer.
    if (reason == 'current_location_unavailable' &&
        !identical(_unavailableDialogFor, d)) {
      _unavailableDialogFor = d;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _retryWithCurrentLocation(showUnavailableFirst: true);
      });
    }

    final String fallbackQuestion = switch (reason) {
      'location_missing' =>
        'Where do you need this? Type your area and city, or use your '
            'current location.',
      'location_ambiguous' =>
        'We found more than one place with that name. Please add the area '
            'and city.',
      'current_location_unavailable' =>
        "We couldn't use your current location. Try again, or type your "
            'area and city.',
      _ => 'Please add what you are looking for and your area.',
    };
    final offerCurrentLocation =
        reason == 'location_missing' ||
        reason == 'current_location_unavailable';
    final isLocationReason =
        offerCurrentLocation || reason == 'location_ambiguous';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconTile(
              icon: isLocationReason
                  ? PhosphorIconsRegular.mapPin
                  : PhosphorIconsRegular.question,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text('We need a little more detail', style: text.headlineSmall),
          const SizedBox(height: AppSpacing.xs),
          Text(
            (question == null || question.trim().isEmpty)
                ? fallbackQuestion
                : question,
            style: text.bodyLarge,
          ),
          const SizedBox(height: AppSpacing.lg),
          if (offerCurrentLocation) ...[
            PillButton(
              key: const ValueKey('clarification-use-current-location'),
              label: 'Use my current location',
              trailingIcon: PhosphorIconsRegular.crosshair,
              expand: true,
              onPressed: () => _retryWithCurrentLocation(),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              key: const ValueKey('clarification-type-location'),
              onPressed: _typeLocation,
              icon: const Icon(PhosphorIconsRegular.pencilSimple, size: 18),
              label: const Text('Type a location'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
          ] else
            PillButton(
              label: 'Edit request',
              trailingIcon: PhosphorIconsRegular.pencilSimple,
              expand: true,
              onPressed: isLocationReason ? _typeLocation : _startNewSearch,
            ),
        ],
      ),
    );
  }

  // ─── No results / search unavailable ───────────────────────
  Widget _buildNoResults(BuildContext context, OrchestrationResponse d) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final fallback = d.fallbackResponse;
    final unavailable =
        d.status == 'search_unavailable' ||
        fallback?['status'] == 'search_unavailable';
    final rawMessage = fallback?['message']?.toString();
    final message = (rawMessage == null || rawMessage.trim().isEmpty)
        ? (unavailable
              ? 'Search is not available right now. Please try again in a '
                    'few minutes.'
              : "We couldn't find a match for this request nearby.")
        : rawMessage;
    final alternatives = fallback?['alternatives'] is List
        ? (fallback!['alternatives'] as List)
              .map((a) => a?.toString().trim() ?? '')
              .where((a) => a.isNotEmpty)
              .toList()
        : const <String>[];

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconTile(
              icon: unavailable
                  ? PhosphorIconsRegular.cloudSlash
                  : PhosphorIconsRegular.magnifyingGlassMinus,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            unavailable ? 'Search is unavailable' : 'No matches found',
            style: text.headlineSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            style: text.bodyLarge!.copyWith(color: c.textSecondary),
          ),
          if (alternatives.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Text('You could try', style: text.titleSmall),
            const SizedBox(height: AppSpacing.xs),
            for (final alt in alternatives)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: c.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text(alt, style: text.bodyMedium)),
                  ],
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.lg),
          PillButton(
            label: 'Try another search',
            trailingIcon: PhosphorIconsRegular.magnifyingGlass,
            expand: true,
            onPressed: _startNewSearch,
          ),
        ],
      ),
    );
  }

  // ─── Errors ────────────────────────────────────────────────
  // The raw error is only logged (see OrchestrationNotifier); the user sees
  // a short message.
  Widget _buildErrorState(BuildContext context, String error) {
    final lower = error.toLowerCase();
    final String message;
    if (lower.contains('timed out')) {
      message = 'This is taking longer than usual. Please try again.';
    } else if (lower.contains('could not reach')) {
      message =
          "We couldn't connect. Check your internet connection and try again.";
    } else {
      message = 'Something went wrong while searching. Please try again.';
    }
    return _buildMessageState(
      context,
      icon: PhosphorIconsRegular.wifiSlash,
      title: "We couldn't load results",
      message: message,
      actionLabel: 'Back to your request',
    );
  }

  Widget _buildMessageState(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String message,
    required String actionLabel,
  }) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return _scroll([
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconTile(icon: icon),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(title, style: text.headlineSmall),
            const SizedBox(height: AppSpacing.xs),
            Text(
              message,
              style: text.bodyLarge!.copyWith(color: c.textSecondary),
            ),
            const SizedBox(height: AppSpacing.lg),
            PillButton(
              label: actionLabel,
              trailingIcon: null,
              expand: true,
              onPressed: _startNewSearch,
            ),
          ],
        ),
      ),
    ]);
  }

  // ─── Booking-flow cards ────────────────────────────────────
  Widget _buildPaymentFallbackCard(
    BuildContext context,
    Map<String, dynamic> fallback,
  ) {
    return _Notice(
      icon: PhosphorIconsRegular.creditCard,
      tone: StatusTone.error,
      title: 'Payment failed',
      message:
          fallback['message']?.toString() ??
          "We couldn't confirm your payment.",
      detail: fallback['recommended_action']?.toString(),
    );
  }

  Widget _buildCancellationFallbackCard(
    BuildContext context,
    Map<String, dynamic> fallback,
  ) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final cancelled = fallback['cancelled_provider']?.toString();
    final replacement = fallback['replacement_provider'];
    final replacementName = replacement is Map
        ? replacement['name']?.toString()
        : null;
    final message = fallback['message']?.toString() ?? '';

    Widget row(String label, String value, Color dot) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '$label: ',
            style: text.bodyMedium!.copyWith(color: c.textSecondary),
          ),
          Expanded(child: Text(value, style: text.labelLarge)),
        ],
      ),
    );

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(
                icon: PhosphorIconsRegular.arrowsLeftRight,
                size: 36,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  replacementName != null
                      ? 'Your provider cancelled. We found a replacement.'
                      : 'Your provider cancelled',
                  style: text.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (cancelled != null) row('Cancelled', cancelled, c.error),
          if (replacementName != null)
            row('Replacement', replacementName, c.success),
          if (message.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              message,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConfirmBookingCard(BuildContext context, bool isBooking) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(
                icon: PhosphorIconsRegular.calendarCheck,
                size: 36,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Ready to book?', style: text.titleMedium)),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Check the details above, then confirm your booking.',
            style: text.bodyMedium!.copyWith(color: c.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          PillButton(
            label: isBooking ? 'Booking…' : 'Confirm booking',
            trailingIcon: isBooking ? null : PhosphorIconsRegular.check,
            expand: true,
            onPressed: isBooking ? null : _handleConfirmBooking,
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(
        label,
        style: text.labelSmall!.copyWith(color: context.appColors.textMuted),
      ),
    );
  }
}

/// Small card with an icon, optional title, a message and optional detail.
class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.icon,
    required this.message,
    this.title,
    this.detail,
    this.tone = StatusTone.neutral,
  });

  final IconData icon;
  final String? title;
  final String message;
  final String? detail;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final iconColor = switch (tone) {
      StatusTone.error => c.error,
      StatusTone.warning => c.warning,
      StatusTone.success => c.success,
      StatusTone.accent => c.accent,
      StatusTone.neutral => c.textSecondary,
    };
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 20, color: iconColor),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(title!, style: text.titleSmall),
                  const SizedBox(height: 2),
                ],
                Text(
                  message,
                  style: text.bodyMedium!.copyWith(
                    color: title == null ? c.textPrimary : c.textSecondary,
                  ),
                ),
                if (detail != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(detail!, style: text.labelLarge),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
