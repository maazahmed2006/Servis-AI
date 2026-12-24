import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../providers/customer_providers.dart';
import '../providers/navigation_provider.dart';
import '../widgets/async_states.dart';
import '../widgets/community_widgets.dart';
import '../widgets/provider_actions.dart';
import '../widgets/provider_detail_sheet.dart';
import '../widgets/provider_details.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// My Providers tab: saved (trusted) providers with a category filter,
/// notes, the user's own rating and the community rating.
class MyProvidersScreen extends ConsumerStatefulWidget {
  const MyProvidersScreen({super.key});

  @override
  ConsumerState<MyProvidersScreen> createState() => _MyProvidersScreenState();
}

class _MyProvidersScreenState extends ConsumerState<MyProvidersScreen> {
  /// Selected category label; null shows all.
  String? _category;

  static const _otherCategory = 'Other';

  String _categoryOf(Favorite f) => f.categoryLabel ?? _otherCategory;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(favoritesProvider);
    final notifier = ref.read(favoritesProvider.notifier);

    final List<Widget> children;
    if (!state.signedIn) {
      children = [const ErrorState(error: signInRequired)];
    } else if (!state.loaded && state.error != null) {
      children = [ErrorState(error: state.error!, onRetry: notifier.load)];
    } else if (!state.loaded && state.byId.isEmpty) {
      children = [const LoadingState(label: 'Loading your providers')];
    } else if (state.byId.isEmpty) {
      children = [
        EmptyState(
          icon: PhosphorIconsRegular.bookmarkSimple,
          title: 'No saved providers yet',
          message:
              'Tap the bookmark on a search result to keep providers you '
              'trust here.',
          actionLabel: 'Explore services',
          onAction: () =>
              ref.read(mainTabProvider.notifier).select(MainTab.explore),
        ),
      ];
    } else {
      final categories = <String>{
        for (final f in state.items) _categoryOf(f),
      }.toList()..sort();
      final selected = categories.contains(_category) ? _category : null;
      final items = state.items
          .where((f) => selected == null || _categoryOf(f) == selected)
          .toList();
      children = [
        if (categories.length > 1)
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              ChoiceChip(
                key: const ValueKey('filter-all'),
                label: const Text('All'),
                selected: selected == null,
                onSelected: (_) => setState(() => _category = null),
              ),
              for (final cat in categories)
                ChoiceChip(
                  key: ValueKey('filter-$cat'),
                  label: Text(cat),
                  selected: selected == cat,
                  onSelected: (_) => setState(() => _category = cat),
                ),
            ],
          ),
        for (final f in items) _FavoriteCard(favorite: f),
      ];
    }

    return PageFrame(
      title: 'My Providers',
      onRefresh: state.signedIn ? notifier.load : null,
      children: children,
    );
  }
}

class _FavoriteCard extends ConsumerWidget {
  const _FavoriteCard({required this.favorite});

  final Favorite favorite;

  Future<void> _editNotes(BuildContext context, WidgetRef ref) async {
    final notes = await showDialog<String>(
      context: context,
      builder: (_) => _NotesDialog(initial: favorite.notes),
    );
    if (notes == null || notes == favorite.notes) return;
    final error = await ref
        .read(favoritesProvider.notifier)
        .updateNotes(favorite.placeId, notes);
    if (!context.mounted) return;
    showSnack(
      context,
      error == null
          ? 'Notes saved'
          : "Couldn't save notes. ${apiErrorMessage(error)}",
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(favoritesProvider.notifier);
    final listing = SavedProviderListing(favorite);
    final error = await notifier.remove(favorite.placeId);
    if (!context.mounted) return;
    if (error != null) {
      showSnack(context, "Couldn't remove. ${apiErrorMessage(error)}");
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Removed ${favorite.name}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => notifier.toggle(listing, save: true),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final listing = SavedProviderListing(favorite);
    final notes = favorite.notes.trim();

    return Semantics(
      hint: 'Opens details',
      child: AppCard(
        key: ValueKey('favorite-${favorite.placeId}'),
        padding: const EdgeInsets.all(AppSpacing.md + AppSpacing.xxs),
        onTap: () => showProviderDetails(context, provider: listing),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: ProviderTitle(provider: listing)),
                IconButton(
                  key: ValueKey('remove-${favorite.placeId}'),
                  tooltip: 'Remove from My Providers',
                  onPressed: () => _remove(context, ref),
                  icon: Icon(PhosphorIconsFill.bookmarkSimple, color: c.primary),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            ProviderFacts(provider: listing, compact: true),
            const SizedBox(height: AppSpacing.xs),
            if (favorite.myRating != null)
              Row(
                children: [
                  Text(
                    'Your rating',
                    style: text.bodySmall!.copyWith(color: c.textSecondary),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  StarRow(value: favorite.myRating!, size: 14),
                ],
              ),
            if (favorite.communityRating?.hasRatings ?? false)
              CommunityRatingLine(rating: favorite.communityRating)
            else
              Text('No community ratings yet', style: text.bodySmall),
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
                  Icon(
                    PhosphorIconsRegular.note,
                    size: 16,
                    color: c.primary,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      notes.isEmpty ? 'No notes' : notes,
                      style: text.bodyMedium!.copyWith(
                        color: notes.isEmpty ? c.textMuted : c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                OutlinedButton.icon(
                  key: ValueKey('notes-${favorite.placeId}'),
                  onPressed: () => _editNotes(context, ref),
                  icon: Icon(PhosphorIconsRegular.pencilSimple, size: 18, color: c.primary),
                  label: Text(notes.isEmpty ? 'Add note' : 'Edit note'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      showProviderDetails(context, provider: listing),
                  icon: Icon(
                    PhosphorIconsRegular.info,
                    size: 18,
                    color: c.primary,
                  ),
                  label: const Text('Details'),
                ),
              ],
            ),
            if (ProviderActions.hasAny(listing)) ...[
              const SizedBox(height: AppSpacing.xs),
              ProviderActions(provider: listing),
            ],
          ],
        ),
      ),
    );
  }
}

/// Notes editor (max 1000 characters, CONTRACT.md). Owns its controller so
/// it is disposed after the closing animation.
class _NotesDialog extends StatefulWidget {
  const _NotesDialog({required this.initial});

  final String initial;

  @override
  State<_NotesDialog> createState() => _NotesDialogState();
}

class _NotesDialogState extends State<_NotesDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return AlertDialog(
      title: const Text('Notes'),
      content: TextField(
        key: const ValueKey('notes-field'),
        controller: _controller,
        autofocus: true,
        maxLength: 1000,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(
          hintText: 'e.g. Ask for Ali, fair prices, came on time',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(foregroundColor: c.textPrimary),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
