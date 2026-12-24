import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../providers/customer_providers.dart';
import '../providers/location_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/orchestration_provider.dart';
import '../services/auth_session.dart';
import '../services/dialing_region.dart';
import '../services/location_service.dart';
import '../widgets/async_states.dart';
import '../widgets/current_location.dart';
import '../widgets/provider_detail_sheet.dart';
import 'results_screen.dart';

class RequestScreen extends ConsumerStatefulWidget {
  const RequestScreen({super.key, this.username});

  /// Username from the `profiles` row AuthGate / UsernameScreen already have.
  /// Null shows a generic greeting.
  final String? username;

  @override
  ConsumerState<RequestScreen> createState() => _RequestScreenState();
}

class _RequestScreenState extends ConsumerState<RequestScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _promptFocus = FocusNode();

  /// True while the position for a "Use my current location" search is
  /// being obtained, so a second tap does not send twice.
  bool _locating = false;

  /// Prompt suggestions in English and Roman Urdu.
  static const List<String> _examples = [
    'Plumber chahiye in G-13',
    'Electrician near me',
    'AC repair Bahria Town Phase 7',
    'Mera AC kharab hai, F-8 Islamabad mein repair chahiye',
    'Carpenter chahiye kal subah, DHA Phase 2 Lahore',
  ];

  @override
  void initState() {
    super.initState();
    // First-launch location explanation, after this screen's first frame:
    // the user is signed in and on the screen where location is used, and
    // nothing else is competing for attention.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Warm the session's SIM / network / locale country (region_hint and
      // the Call button's dialing choice).
      ref.read(dialingRegionProvider);
      maybeShowLocationIntro(context, ref);
    });
  }

  void _focusPrompt() {
    if (!mounted) return;
    _promptFocus.requestFocus();
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _locating) return;

    // Case E: ticked but no permission / services off / no position.
    // The search is not sent; the dialog explains why.
    DevicePosition? position;
    if (ref.read(useCurrentLocationProvider)) {
      setState(() => _locating = true);
      try {
        position = await ensureCurrentLocation(
          context,
          ref,
          onEnterManually: _focusPrompt,
        );
      } finally {
        if (mounted) setState(() => _locating = false);
      }
      if (position == null || !mounted) return;
    }

    // Simulation flags are not sent from the UI; ApiService sends them as
    // false.
    ref
        .read(orchestrationProvider.notifier)
        .sendRequest(text, currentLocation: position);

    final exit = await Navigator.push<ResultsExit>(
      context,
      MaterialPageRoute(builder: (_) => const ResultsScreen()),
    );
    // The backend writes the history row after answering; reload it so the
    // recent-search chips include this search.
    if (mounted && ref.read(authUserIdProvider) != null) {
      ref.invalidate(historyProvider);
    }
    if (exit == ResultsExit.focusPrompt) _focusPrompt();
  }

  /// Fills the prompt with [text] and runs the normal search, e.g. from a
  /// recent-search chip, a saved search or another tab.
  Future<void> _runSearch(String text) async {
    if (_locating) return;
    _controller.text = text;
    await _submit();
  }

  String _greeting() {
    final hour = DateTime.now().hour;
    final part = hour < 12
        ? 'Good morning'
        : hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final name = widget.username?.trim();
    return (name == null || name.isEmpty) ? part : '$part, $name';
  }

  @override
  void dispose() {
    _controller.dispose();
    _promptFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final c = context.appColors;
    final size = Responsive.sizeOf(context);
    final isMobile = size == ScreenSize.mobile;

    // Searches started from other tabs (Explore, Activity) run here so they
    // use the same location check.
    ref.listen<SearchRequest?>(pendingSearchProvider, (_, next) {
      if (next == null) return;
      ref.read(pendingSearchProvider.notifier).clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch(next.text);
      });
    });

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            // Header (fixed at top). Theme and sign-out live on Profile.
            const ContentWidth(
              maxWidth: 1040,
              child: SizedBox(
                height: 68,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: BrandMark(),
                ),
              ),
            ),

            // Scrollable body
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  top: isMobile ? AppSpacing.lg : AppSpacing.xxl,
                  bottom: AppSpacing.xl,
                ),
                child: ContentWidth(
                  maxWidth: 820,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _greeting(),
                        style: text.titleMedium!.copyWith(color: c.textMuted),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Semantics(
                        header: true,
                        child: Text(
                          'What service do you need today?',
                          style: isMobile
                              ? text.displaySmall
                              : text.displayMedium,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Describe the problem and where you are, in English '
                        'or Roman Urdu.',
                        style: text.bodyLarge!.copyWith(color: c.textMuted),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      PromptInput(
                        controller: _controller,
                        focusNode: _promptFocus,
                        onSubmit: _submit,
                        sendTooltip: 'Find service',
                        minLines: isMobile ? 3 : 4,
                        hintText:
                            'e.g. Mera AC kharab hai, G-13 Islamabad mein '
                            'repair chahiye',
                        footer: Text(
                          'Include your area and city',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall!.copyWith(
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      CurrentLocationToggle(enabled: !_locating),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        'SUGGESTIONS',
                        style: text.labelSmall!.copyWith(color: c.textMuted),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: AppSpacing.xs,
                        runSpacing: AppSpacing.xs,
                        children: [
                          for (final example in _examples)
                            _SuggestionChip(
                              label: example,
                              onTap: () => _controller.text = example,
                            ),
                        ],
                      ),
                      _RecentAndSaved(onRun: _runSearch),
                      const _TrustedProvidersStrip(),
                      const SizedBox(height: AppSpacing.xl),
                      const _TipsCard(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tappable example that fills the prompt. Wraps to two lines for long
/// examples instead of overflowing.
class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({
    super.key,
    required this.label,
    required this.onTap,
    this.icon = PhosphorIconsRegular.arrowUpLeft,
  });

  final String label;
  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.mdAll,
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm + AppSpacing.xxs,
            vertical: AppSpacing.xs + 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: c.primary),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium!.copyWith(fontSize: 13, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Short, plain tips for writing a request that matches well.
class _TipsCard extends StatelessWidget {
  const _TipsCard();

  static const _tips = [
    'Mention the area and the city, e.g. "Bahria Town Phase 4 Islamabad" '
        'rather than just "Bahria Town Phase 4".',
    'Describe the problem, e.g. "AC is not cooling" or "kitchen tap leaking".',
    'Say when you need it, e.g. "today evening" or "kal subah".',
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Tips for better matches', style: text.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          for (final tip in _tips)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(
                      PhosphorIconsRegular.check,
                      size: 14,
                      color: c.primary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      tip,
                      style: text.bodyMedium!.copyWith(color: c.textSecondary),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Up to five saved (trusted) providers from GET /favorites. Tapping one
/// opens its details. Hidden when signed out or when nothing is saved.
class _TrustedProvidersStrip extends ConsumerWidget {
  const _TrustedProvidersStrip();

  static const _max = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(favoritesProvider);
    if (!state.signedIn || state.items.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final items = state.items.take(_max).toList();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'YOUR TRUSTED PROVIDERS',
                  style: text.labelSmall!.copyWith(color: c.textMuted),
                ),
              ),
              TextButton(
                key: const ValueKey('trusted-see-all'),
                onPressed: () => ref
                    .read(mainTabProvider.notifier)
                    .select(MainTab.myProviders),
                child: const Text('See all'),
              ),
            ],
          ),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final f in items)
                _SuggestionChip(
                  key: ValueKey('trusted-${f.placeId}'),
                  label: f.categoryLabel == null
                      ? f.name
                      : '${f.name} · ${f.categoryLabel}',
                  icon: PhosphorIconsRegular.bookmarkSimple,
                  onTap: () => showProviderDetails(
                    context,
                    provider: SavedProviderListing(f),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Recent searches (GET /history) and saved-search shortcuts below the
/// prompt. Tapping one runs it. Hidden when signed out.
class _RecentAndSaved extends ConsumerWidget {
  const _RecentAndSaved({required this.onRun});

  final ValueChanged<String> onRun;

  static const _maxRecent = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(authUserIdProvider) == null) return const SizedBox.shrink();
    final history = ref.watch(historyProvider);
    final saved = ref.watch(savedSearchesProvider);
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    // Distinct query texts, newest first.
    final recent = <String>[];
    for (final h in history.value ?? const <HistoryItem>[]) {
      if (!recent.contains(h.queryText)) recent.add(h.queryText);
      if (recent.length == _maxRecent) break;
    }
    final shortcuts = saved.value ?? const <SavedSearch>[];
    final failed = history.hasError || saved.hasError;
    final loading =
        (history.isLoading && !history.hasValue) ||
        (saved.isLoading && !saved.hasValue);

    Widget section(String label, List<Widget> chips) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: text.labelSmall!.copyWith(color: c.textMuted)),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: chips,
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (shortcuts.isNotEmpty)
          section('SAVED SEARCHES', [
            for (final s in shortcuts.take(6))
              _SuggestionChip(
                key: ValueKey('saved-search-${s.id}'),
                label: s.title,
                icon: PhosphorIconsRegular.bookmarkSimple,
                onTap: () => onRun(s.queryText),
              ),
          ]),
        if (recent.isNotEmpty)
          section('RECENT SEARCHES', [
            for (final q in recent)
              _SuggestionChip(
                key: ValueKey('recent-search-$q'),
                label: q,
                icon: PhosphorIconsRegular.clockCounterClockwise,
                onTap: () => onRun(q),
              ),
          ]),
        if (loading && recent.isEmpty && shortcuts.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.md),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (failed && recent.isEmpty && shortcuts.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Row(
              children: [
                Icon(
                  PhosphorIconsRegular.cloudSlash,
                  size: 16,
                  color: c.textMuted,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    apiErrorMessage(history.error ?? saved.error!),
                    style: text.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    ref.invalidate(historyProvider);
                    ref.invalidate(savedSearchesProvider);
                  },
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
