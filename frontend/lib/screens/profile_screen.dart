import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../design/design.dart';
import '../providers/theme_provider.dart';
import '../services/auth_session.dart';
import '../username_screen.dart';
import '../widgets/async_states.dart';
import '../widgets/current_location.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Up to two initials from [name] (or the e-mail), for the avatar.
String initialsFor(String? name, {String? email}) {
  final source = (name?.trim().isNotEmpty ?? false)
      ? name!.trim()
      : (email?.split('@').first ?? '');
  final parts = source
      .split(RegExp(r'[\s._-]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    return parts.first
        .substring(0, parts.first.length >= 2 ? 2 : 1)
        .toUpperCase();
  }
  return (parts[0][0] + parts[1][0]).toUpperCase();
}

/// Profile tab: avatar, username (editable), e-mail, theme, current
/// location and sign-out.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key, this.username, this.onUsernameChanged});

  final String? username;
  final ValueChanged<String>? onUsernameChanged;

  Future<void> _editUsername(BuildContext context) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (routeContext) => UsernameScreen(
          initialUsername: username ?? '',
          onSaved: (name) {
            Navigator.of(routeContext).pop();
            onUsernameChanged?.call(name);
            showSnack(context, 'Username updated');
          },
        ),
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context) async {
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
    if (confirm != true) return;
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (e) {
      if (context.mounted) showSnack(context, 'Could not sign out: $e');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final email = ref.watch(authSessionProvider).email;
    final isDark = ref.watch(themeProvider) == ThemeMode.dark;
    final name = username?.trim();

    return PageFrame(
      title: 'Profile',
      children: [
        AppCard(
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: c.primaryTint,
                child: Text(
                  initialsFor(name, email: email),
                  style: text.titleMedium!.copyWith(color: c.primary),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (name == null || name.isEmpty) ? 'No username' : name,
                      style: text.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (email != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        email,
                        style: text.bodyMedium!.copyWith(
                          color: c.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              IconTileButton(
                icon: PhosphorIconsRegular.pencilSimple,
                tooltip: 'Edit username',
                onPressed: () => _editUsername(context),
              ),
            ],
          ),
        ),
        const SectionLabel('Settings'),
        AppCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                key: const ValueKey('profile-dark-mode'),
                secondary: Icon(
                  isDark ? PhosphorIconsRegular.moon : PhosphorIconsRegular.sun,
                  color: c.primary,
                ),
                title: Text('Dark mode', style: text.bodyMedium),
                value: isDark,
                onChanged: (_) =>
                    ref.read(themeProvider.notifier).toggleTheme(),
                shape: const RoundedRectangleBorder(
                  borderRadius: AppRadii.smAll,
                ),
              ),
              const Divider(height: 1),
              const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xs,
                ),
                child: CurrentLocationToggle(),
              ),
            ],
          ),
        ),
        OutlinedButton.icon(
          key: const ValueKey('profile-sign-out'),
          onPressed: () => _confirmSignOut(context),
          icon: Icon(PhosphorIconsRegular.signOut, size: 18, color: c.error),
          label: Text('Sign out', style: TextStyle(color: c.error)),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
        ),
      ],
    );
  }
}
