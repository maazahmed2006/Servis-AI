import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../design/design.dart';
import '../providers/location_provider.dart';
import '../providers/orchestration_provider.dart';
import '../providers/theme_provider.dart';
import '../services/dialing_region.dart';
import '../services/location_service.dart';
import '../widgets/agent_stages.dart';
import '../widgets/current_location.dart';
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

  static const List<String> _examples = [
    'AC repair in G-13',
    'Plumber chahiye F-8',
    'Electrician aaj subah',
    'I need an electrician in Bahria Town Rawalpindi to fix a faulty '
        'circuit. My budget is Rs. 3,000.',
  ];

  // Simulation flags
  bool _simulateMapsFailure = false;
  bool _simulateNoProviders = false;
  bool _simulateBookingFailure = false;
  bool _simulatePaymentFailure = false;
  bool _simulateProviderCancellation = false;

  bool get _anySimulationOn =>
      _simulateMapsFailure ||
      _simulateNoProviders ||
      _simulateBookingFailure ||
      _simulatePaymentFailure ||
      _simulateProviderCancellation;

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

    ref
        .read(orchestrationProvider.notifier)
        .sendRequest(
          text,
          simulateMapsFailure: _simulateMapsFailure,
          simulateNoProviders: _simulateNoProviders,
          simulateBookingFailure: _simulateBookingFailure,
          simulatePaymentFailure: _simulatePaymentFailure,
          simulateProviderCancellation: _simulateProviderCancellation,
          currentLocation: position,
        );

    final exit = await Navigator.push<ResultsExit>(
      context,
      MaterialPageRoute(builder: (_) => const ResultsScreen()),
    );
    if (exit == ResultsExit.focusPrompt) _focusPrompt();
  }

  Future<void> _confirmSignOut() async {
    final c = context.appColors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out'),
        content: const Text(
          'Are you sure you want to sign out of your account?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom(foregroundColor: c.textPrimary),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: c.error),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await Supabase.instance.client.auth.signOut();
    }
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
    final isDark = theme.brightness == Brightness.dark;
    final size = Responsive.sizeOf(context);
    final isMobile = size == ScreenSize.mobile;

    final tips = _InfoCard(
      icon: Icons.place_outlined,
      title: 'Tips for better matches',
      lines: const [
        'Add the area and the city, e.g. “Bahria Town Phase 4 Islamabad” '
            'rather than just “Bahria Town Phase 4”.',
        'Mention when you need it and your budget, if you have one.',
      ],
    );
    final next = AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('What happens when you send', style: text.titleSmall),
          const SizedBox(height: AppSpacing.md),
          const AgentStageList(showDescriptions: false),
        ],
      ),
    );

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            // Header (fixed at top)
            ContentWidth(
              maxWidth: 1040,
              child: SizedBox(
                height: 68,
                child: Row(
                  children: [
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: BrandMark(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Developer options',
                      onPressed: _showSettingsModal,
                      icon: Icon(
                        Icons.science_outlined,
                        size: 20,
                        color: c.textSecondary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xxs),
                    IconTileButton(
                      icon: isDark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      tooltip: isDark
                          ? 'Switch to light mode'
                          : 'Switch to dark mode',
                      onPressed: () =>
                          ref.read(themeProvider.notifier).toggleTheme(),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    IconTileButton(
                      icon: Icons.logout_rounded,
                      tooltip: 'Sign out',
                      onPressed: _confirmSignOut,
                    ),
                  ],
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
                        'Describe the problem and where you are, in English, '
                        'Urdu or Roman Urdu.',
                        style: text.bodyLarge!.copyWith(color: c.textMuted),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      if (_anySimulationOn) ...[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: StatusPill(
                            label: 'Developer simulation is on',
                            tone: StatusTone.warning,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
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
                        'TRY AN EXAMPLE',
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
                      const SizedBox(height: AppSpacing.xl),
                      if (isMobile) ...[
                        tips,
                        const SizedBox(height: AppSpacing.md),
                        next,
                      ] else
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: tips),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(child: next),
                            ],
                          ),
                        ),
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

  void _showSettingsModal() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final text = Theme.of(context).textTheme;
            final c = context.appColors;
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xs,
                  0,
                  AppSpacing.xs,
                  AppSpacing.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Developer options', style: text.headlineSmall),
                          const SizedBox(height: AppSpacing.xxs),
                          Text(
                            'Simulation toggles for testing failure paths. '
                            'They are sent with your next request.',
                            style: text.bodySmall!.copyWith(
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _toggle('Simulate Maps Failure', _simulateMapsFailure, (v) {
                      setModalState(() => _simulateMapsFailure = v);
                      setState(() => _simulateMapsFailure = v);
                    }),
                    _toggle('Simulate No Providers', _simulateNoProviders, (v) {
                      setModalState(() => _simulateNoProviders = v);
                      setState(() => _simulateNoProviders = v);
                    }),
                    _toggle(
                      'Simulate Booking Failure',
                      _simulateBookingFailure,
                      (v) {
                        setModalState(() => _simulateBookingFailure = v);
                        setState(() => _simulateBookingFailure = v);
                      },
                    ),
                    _toggle(
                      'Simulate Payment Failure',
                      _simulatePaymentFailure,
                      (v) {
                        setModalState(() => _simulatePaymentFailure = v);
                        setState(() => _simulatePaymentFailure = v);
                      },
                    ),
                    _toggle(
                      'Simulate Provider Cancellation',
                      _simulateProviderCancellation,
                      (v) {
                        setModalState(() => _simulateProviderCancellation = v);
                        setState(() => _simulateProviderCancellation = v);
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _toggle(String title, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      title: Text(title, style: Theme.of(context).textTheme.bodyMedium),
      value: value,
      onChanged: onChanged,
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.smAll),
    );
  }
}

/// Tappable example that fills the prompt. Wraps to two lines for long
/// examples instead of overflowing.
class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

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
              Icon(Icons.north_west_rounded, size: 14, color: c.primary),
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

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.lines,
  });

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(icon: icon, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(title, style: text.titleSmall)),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          for (final line in lines) ...[
            Text(
              line,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
            const SizedBox(height: AppSpacing.xs),
          ],
        ],
      ),
    );
  }
}
