import 'package:chatbotui/design/design.dart';
import 'package:chatbotui/login_page.dart';
import 'package:chatbotui/widgets/agent_stages.dart';
import 'package:flutter/material.dart';

/// Pre-login landing page.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  static const _exampleRequest =
      'I need an electrician in Bahria Town Rawalpindi to fix a faulty '
      'circuit. My budget is Rs. 3,000.';

  void _openLogin(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = Responsive.sizeOf(context);
    final isDesktop = size == ScreenSize.desktop;
    final c = context.appColors;

    final header = _TopBar(onSignIn: () => _openLogin(context));
    final hero = _Hero(
      size: size,
      onGetStarted: isDesktop ? () => _openLogin(context) : null,
    );
    const example = _ExampleCard(text: _exampleRequest);
    const stages = _HowItWorksCard();

    if (isDesktop) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              header,
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
                  child: ContentWidth(
                    maxWidth: 1200,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 11,
                          child: Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.xl),
                            child: hero,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xxl + AppSpacing.md),
                        const Expanded(
                          flex: 9,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              example,
                              SizedBox(height: AppSpacing.md),
                              stages,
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

    // Mobile and tablet: single column with a floating bottom CTA.
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                header,
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.only(
                      top: size == ScreenSize.tablet
                          ? AppSpacing.xxl
                          : AppSpacing.lg,
                      // Leaves room for the floating CTA.
                      bottom: 120,
                    ),
                    child: ContentWidth(
                      maxWidth: 720,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          hero,
                          const SizedBox(height: AppSpacing.xl),
                          example,
                          const SizedBox(height: AppSpacing.md),
                          stages,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [c.background.withValues(alpha: 0), c.background],
                    stops: const [0, 0.45],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.only(
                    top: AppSpacing.xl,
                    bottom: AppSpacing.md,
                  ),
                  child: ContentWidth(
                    maxWidth: 560,
                    child: PillButton(
                      label: 'Get started',
                      expand: true,
                      floating: true,
                      onPressed: () => _openLogin(context),
                    ),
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

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    return ContentWidth(
      maxWidth: 1200,
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            const Expanded(
              child: Align(alignment: Alignment.centerLeft, child: BrandMark()),
            ),
            const SizedBox(width: AppSpacing.xs),
            TextButton(onPressed: onSignIn, child: const Text('Sign in')),
          ],
        ),
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.size, this.onGetStarted});

  final ScreenSize size;

  /// Shown as an inline button when not null (desktop). Mobile and tablet
  /// use the floating bottom CTA instead.
  final VoidCallback? onGetStarted;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final display = switch (size) {
      ScreenSize.mobile => text.displaySmall!,
      ScreenSize.tablet => text.displayMedium!,
      ScreenSize.desktop => text.displayLarge!,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const StatusPill(
          label: 'Multi-agent service assistant',
          tone: StatusTone.accent,
        ),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'One prompt.\n'),
                TextSpan(
                  text: 'Multiple intelligent agents.\n',
                  style: TextStyle(color: c.primary),
                ),
                const TextSpan(text: 'The right service provider.'),
              ],
            ),
            style: display,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Text(
            'Describe the service you need in English, Urdu or Roman Urdu. '
            'Servis AI\'s agents understand your request, find nearby '
            'professionals, compare them and prepare a price estimate. '
            'Nothing is booked until you confirm.',
            style: text.bodyLarge!.copyWith(color: c.textMuted),
          ),
        ),
        if (onGetStarted != null) ...[
          const SizedBox(height: AppSpacing.xl),
          PillButton(
            label: 'Get started',
            floating: true,
            onPressed: onGetStarted,
          ),
        ],
      ],
    );
  }
}

class _ExampleCard extends StatelessWidget {
  const _ExampleCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.appColors;
    return AppCard(
      elevated: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const IconTile(icon: Icons.chat_bubble_outline_rounded, size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'A request can be as simple as',
                  style: t.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text('“$text”', style: t.headlineSmall),
          const SizedBox(height: AppSpacing.md),
          const Divider(),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Roman Urdu works too: “Mera AC kharab hai, G-13 Islamabad mein '
            'repair chahiye.”',
            style: t.bodySmall!.copyWith(color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _HowItWorksCard extends StatelessWidget {
  const _HowItWorksCard();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('How it works', style: t.titleMedium),
          const SizedBox(height: AppSpacing.md + AppSpacing.xxs),
          const AgentStageList(stages: [...kOrchestrateStages, kBookingStage]),
        ],
      ),
    );
  }
}
