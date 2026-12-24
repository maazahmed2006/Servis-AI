import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bottom-navigation tabs of [MainShell], in display order.
enum MainTab { home, explore, myProviders, activity, profile }

class MainTabNotifier extends Notifier<MainTab> {
  @override
  MainTab build() => MainTab.home;

  void select(MainTab tab) => state = tab;
}

final mainTabProvider = NotifierProvider<MainTabNotifier, MainTab>(
  MainTabNotifier.new,
);

/// A search another tab asked the Home tab to run (Explore categories,
/// saved searches, history "Repeat"). [seq] makes repeated requests for the
/// same text distinct.
class SearchRequest {
  const SearchRequest(this.text, this.seq);

  final String text;
  final int seq;
}

class PendingSearchNotifier extends Notifier<SearchRequest?> {
  var _seq = 0;

  @override
  SearchRequest? build() => null;

  void run(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    state = SearchRequest(t, ++_seq);
  }

  void clear() => state = null;
}

final pendingSearchProvider =
    NotifierProvider<PendingSearchNotifier, SearchRequest?>(
      PendingSearchNotifier.new,
    );

/// Runs [text] through the Home tab's normal search flow (location check,
/// developer flags, results screen) and switches to Home.
void runSearch(WidgetRef ref, String text) {
  ref.read(mainTabProvider.notifier).select(MainTab.home);
  ref.read(pendingSearchProvider.notifier).run(text);
}
