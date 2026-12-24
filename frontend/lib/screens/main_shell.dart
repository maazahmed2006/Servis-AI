import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../providers/navigation_provider.dart';
import 'activity_screen.dart';
import 'explore_screen.dart';
import 'my_providers_screen.dart';
import 'profile_screen.dart';
import 'request_screen.dart';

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
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home_rounded),
      label: 'Home',
    ),
    NavigationDestination(
      icon: Icon(Icons.explore_outlined),
      selectedIcon: Icon(Icons.explore_rounded),
      label: 'Explore',
    ),
    NavigationDestination(
      icon: Icon(Icons.bookmark_border_rounded),
      selectedIcon: Icon(Icons.bookmark_rounded),
      label: 'My Providers',
    ),
    NavigationDestination(
      icon: Icon(Icons.history_rounded),
      selectedIcon: Icon(Icons.history_toggle_off_rounded),
      label: 'Activity',
    ),
    NavigationDestination(
      icon: Icon(Icons.person_outline_rounded),
      selectedIcon: Icon(Icons.person_rounded),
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
