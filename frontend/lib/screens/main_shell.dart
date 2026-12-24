import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../providers/navigation_provider.dart';
import 'activity_screen.dart';
import 'explore_screen.dart';
import 'my_providers_screen.dart';
import 'profile_screen.dart';
import 'request_screen.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Signed-in root: bottom navigation over the five tabs. Tabs keep their
/// state (scroll position, typed prompt) through an [IndexedStack].
class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key, this.username, this.onUsernameChanged});

  final String? username;

  /// Called after the username was changed from the Profile tab.
  final ValueChanged<String>? onUsernameChanged;

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  static const _destinations = [
    NavigationDestination(
      icon: Icon(PhosphorIconsRegular.house),
      selectedIcon: Icon(PhosphorIconsFill.house),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(PhosphorIconsRegular.compass),
      selectedIcon: Icon(PhosphorIconsFill.compass),
      label: 'Explore',
    ),
    NavigationDestination(
      icon: Icon(PhosphorIconsRegular.bookmarkSimple),
      selectedIcon: Icon(PhosphorIconsFill.bookmarkSimple),
      label: 'My Providers',
    ),
    NavigationDestination(
      icon: Icon(PhosphorIconsRegular.clockCounterClockwise),
      selectedIcon: Icon(PhosphorIconsFill.clockCounterClockwise),
      label: 'Activity',
    ),
    NavigationDestination(
      icon: Icon(PhosphorIconsRegular.user),
      selectedIcon: Icon(PhosphorIconsFill.user),
      label: 'Profile',
    ),
  ];

  @override
  void initState() {
    super.initState();
    // A new user (or a new sign-in) starts on Home.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(mainTabProvider.notifier).select(MainTab.home);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(mainTabProvider);
    final c = context.appColors;
    return Scaffold(
      body: IndexedStack(
        index: tab.index,
        children: [
          RequestScreen(username: widget.username),
          const ExploreScreen(),
          const MyProvidersScreen(),
          const ActivityScreen(),
          ProfileScreen(
            username: widget.username,
            onUsernameChanged: widget.onUsernameChanged,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab.index,
        onDestinationSelected: (i) =>
            ref.read(mainTabProvider.notifier).select(MainTab.values[i]),
        backgroundColor: c.card,
        indicatorColor: c.primaryTint,
        surfaceTintColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: _destinations,
      ),
    );
  }
}
