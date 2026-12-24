import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/provider.dart';
import '../providers/customer_providers.dart';
import 'async_states.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Bookmark toggle for one provider. Hidden when the provider has no
/// `place_id` (CONTRACT.md: such providers cannot be saved). The change is
/// shown immediately and rolled back with a snackbar if the call fails.
class SaveProviderButton extends ConsumerWidget {
  const SaveProviderButton({super.key, required this.provider});

  final ProviderListing provider;

  static Future<void> toggle(
    BuildContext context,
    WidgetRef ref,
    ProviderListing provider,
  ) async {
    final notifier = ref.read(favoritesProvider.notifier);
    final wasSaved = notifier.isSaved(provider);
    final error = await notifier.toggle(provider, save: !wasSaved);
    if (!context.mounted) return;
    if (error != null) {
      showSnack(
        context,
        error.isAuth
            ? 'Sign in required to save providers.'
            : (wasSaved
                  ? "Couldn't remove. ${apiErrorMessage(error)}"
                  : "Couldn't save. ${apiErrorMessage(error)}"),
      );
    } else {
      showSnack(
        context,
        wasSaved ? 'Removed from My Providers' : 'Saved to My Providers',
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (provider.placeId == null) return const SizedBox.shrink();
    ref.watch(favoritesProvider);
    final saved = ref.read(favoritesProvider.notifier).isSaved(provider);
    final c = context.appColors;
    return IconButton(
      key: ValueKey('save-${provider.placeId}'),
      tooltip: saved ? 'Remove from My Providers' : 'Save provider',
      onPressed: () => toggle(context, ref, provider),
      icon: Icon(
        saved ? PhosphorIconsFill.bookmarkSimple : PhosphorIconsRegular.bookmarkSimple,
        color: saved ? c.primary : c.textSecondary,
      ),
    );
  }
}
