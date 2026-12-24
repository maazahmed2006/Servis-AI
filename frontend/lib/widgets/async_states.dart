import 'package:flutter/material.dart';

import '../design/design.dart';
import '../services/api_service.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Loading, empty and error states shared by the customer-feature screens.

class LoadingState extends StatelessWidget {
  const LoadingState({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          if (label != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              label!,
              style: text.bodyMedium!.copyWith(
                color: context.appColors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Card with an icon, a title, a message and an optional action.
class MessageCard extends StatelessWidget {
  const MessageCard({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconTile(icon: icon),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(title, style: text.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            style: text.bodyMedium!.copyWith(color: c.textSecondary),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => MessageCard(
    icon: icon,
    title: title,
    message: message,
    actionLabel: actionLabel,
    onAction: onAction,
  );
}

/// Error card for a failed load: "Sign in required", "Could not reach
/// server" or a generic message, with "Try again" when [onRetry] is set.
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final e = error;
    if (e is ApiException && e.isAuth) {
      return const MessageCard(
        icon: PhosphorIconsRegular.lock,
        title: 'Sign in required',
        message: 'Sign in to see your saved providers, searches and reviews.',
      );
    }
    if (e is ApiException && e.isOffline) {
      return MessageCard(
        icon: PhosphorIconsRegular.wifiSlash,
        title: 'Could not reach server',
        message:
            "We couldn't connect. Check your internet connection and try "
            'again.',
        actionLabel: 'Try again',
        onAction: onRetry,
      );
    }
    return MessageCard(
      icon: PhosphorIconsRegular.warningCircle,
      title: 'Something went wrong',
      message: e is ApiException
          ? e.message
          : 'Something went wrong. Please try again.',
      actionLabel: 'Try again',
      onAction: onRetry,
    );
  }
}

/// Short user-facing text for a failed action (snackbars).
String apiErrorMessage(Object error) {
  if (error is ApiException) {
    if (error.isAuth) return 'Sign in required. Please sign in again.';
    if (error.isOffline) return 'Could not reach server. Please try again.';
    return error.message;
  }
  return 'Something went wrong. Please try again.';
}

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Uppercase section label, as on the results screen.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final title = Text(
      label.toUpperCase(),
      style: text.labelSmall!.copyWith(color: context.appColors.textMuted),
    );
    if (trailing == null) return title;
    return Row(
      children: [
        Expanded(child: title),
        trailing!,
      ],
    );
  }
}

/// "Today", "Yesterday" or "12 Mar", for list rows.
String formatShortDate(DateTime? d) {
  if (d == null) return '';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final m = months[d.month - 1];
  return d.year == now.year ? '${d.day} $m' : '${d.day} $m ${d.year}';
}

/// Page scaffold for tab pages and pushed pages: header row plus a
/// scrollable, width-capped body.
class PageFrame extends StatelessWidget {
  const PageFrame({
    super.key,
    required this.title,
    required this.children,
    this.leading,
    this.actions = const [],
    this.onRefresh,
  });

  final String title;
  final List<Widget> children;
  final Widget? leading;
  final List<Widget> actions;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget body = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xl),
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
    );
    if (onRefresh != null) {
      body = RefreshIndicator(onRefresh: onRefresh!, child: body);
    }
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            ContentWidth(
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    if (leading != null) ...[
                      leading!,
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: text.titleLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    for (final a in actions) ...[
                      const SizedBox(width: AppSpacing.xs),
                      a,
                    ],
                  ],
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// Back button used by pushed pages.
class BackTileButton extends StatelessWidget {
  const BackTileButton({super.key, this.tooltip = 'Back'});

  final String tooltip;

  @override
  Widget build(BuildContext context) => IconTileButton(
    icon: PhosphorIconsRegular.arrowLeft,
    tooltip: tooltip,
    onPressed: () => Navigator.of(context).maybePop(),
  );
}
