import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/community.dart';
import '../models/customer.dart';
import '../models/provider.dart';
import '../services/api_service.dart';
import '../services/auth_session.dart';
import 'orchestration_provider.dart';

/// Per-user data from the CONTRACT.md v1 routes. Every provider follows
/// [authUserIdProvider], so it reloads on sign-in and empties on sign-out.
/// Failed loads are not retried automatically; screens offer "Try again".
Duration? _noRetry(int _, Object _) => null;

const signInRequired = ApiException(
  ApiErrorKind.authRequired,
  'Sign in to use this feature.',
);

bool _signedIn(Ref ref) => ref.watch(authUserIdProvider) != null;

// ─── Favorites ────────────────────────────────────────────────

class FavoritesState {
  const FavoritesState({
    this.byId = const {},
    this.loading = false,
    this.loaded = false,
    this.error,
    this.signedIn = true,
  });

  /// Saved providers keyed by place_id, newest first.
  final Map<String, Favorite> byId;
  final bool loading;

  /// True after the first successful GET /favorites.
  final bool loaded;
  final ApiException? error;
  final bool signedIn;

  List<Favorite> get items => byId.values.toList(growable: false);

  FavoritesState copyWith({
    Map<String, Favorite>? byId,
    bool? loading,
    bool? loaded,
    ApiException? error,
    bool clearError = false,
  }) => FavoritesState(
    byId: byId ?? this.byId,
    loading: loading ?? this.loading,
    loaded: loaded ?? this.loaded,
    error: clearError ? null : (error ?? this.error),
    signedIn: signedIn,
  );
}

class FavoritesNotifier extends Notifier<FavoritesState> {
  @override
  FavoritesState build() {
    if (!_signedIn(ref)) return const FavoritesState(signedIn: false);
    Future.microtask(load);
    return const FavoritesState(loading: true);
  }

  ApiService get _api => ref.read(apiServiceProvider);

  Future<void> load() async {
    if (!state.signedIn) return;
    state = state.copyWith(loading: true, clearError: true);
    try {
      final items = await _api.getFavorites();
      state = state.copyWith(
        byId: {for (final f in items) f.placeId: f},
        loading: false,
        loaded: true,
      );
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e);
    } catch (e) {
      debugPrint('favorites load failed: $e');
      state = state.copyWith(
        loading: false,
        error: const ApiException(
          ApiErrorKind.server,
          'Could not load your providers.',
        ),
      );
    }
  }

  /// Saved status for a result card. Before the list has loaded, falls
  /// back to the `personal.is_saved` sent with the search.
  bool isSaved(ProviderListing p) {
    final id = p.placeId;
    if (id == null) return false;
    if (state.loaded || state.byId.containsKey(id)) {
      return state.byId.containsKey(id);
    }
    return p.personal?.isSaved ?? false;
  }

  /// Saves or removes [p] optimistically and rolls back on error. Returns
  /// the error, or null on success.
  Future<ApiException?> toggle(ProviderListing p, {bool? save}) async {
    if (!state.signedIn) return signInRequired;
    final ref0 = ProviderRef.fromListing(p);
    if (ref0 == null) return null;
    final shouldSave = save ?? !isSaved(p);
    final before = state.byId;
    if (shouldSave) {
      state = state.copyWith(
        byId: {
          ref0.placeId: Favorite.fromRef(ref0, community: p.communityRating),
          for (final e in before.entries)
            if (e.key != ref0.placeId) e.key: e.value,
        },
      );
      try {
        final saved = await _api.putFavorite(ref0);
        state = state.copyWith(byId: {...state.byId, ref0.placeId: saved});
        return null;
      } on ApiException catch (e) {
        state = state.copyWith(byId: before);
        return e;
      }
    } else {
      return remove(ref0.placeId);
    }
  }

  Future<ApiException?> remove(String placeId) async {
    if (!state.signedIn) return signInRequired;
    final before = state.byId;
    state = state.copyWith(
      byId: {
        for (final e in before.entries)
          if (e.key != placeId) e.key: e.value,
      },
    );
    try {
      await _api.deleteFavorite(placeId);
      return null;
    } on ApiException catch (e) {
      state = state.copyWith(byId: before);
      return e;
    }
  }

  Future<ApiException?> updateNotes(String placeId, String notes) async {
    if (!state.signedIn) return signInRequired;
    final before = state.byId;
    final current = before[placeId];
    if (current == null) return null;
    state = state.copyWith(
      byId: {
        ...before,
        placeId: current.copyWith(notes: notes),
      },
    );
    try {
      final updated = await _api.patchFavoriteNotes(placeId, notes);
      if (updated != null) {
        state = state.copyWith(byId: {...state.byId, placeId: updated});
      }
      return null;
    } on ApiException catch (e) {
      state = state.copyWith(byId: before);
      return e;
    }
  }
}

final favoritesProvider = NotifierProvider<FavoritesNotifier, FavoritesState>(
  FavoritesNotifier.new,
);

// ─── Search history ───────────────────────────────────────────

class HistoryNotifier extends AsyncNotifier<List<HistoryItem>> {
  @override
  Future<List<HistoryItem>> build() async {
    if (!_signedIn(ref)) throw signInRequired;
    return ref.read(apiServiceProvider).getHistory();
  }

  Future<void> remove(int id) async {
    final before = state.value ?? const <HistoryItem>[];
    state = AsyncData(before.where((h) => h.id != id).toList());
    try {
      await ref.read(apiServiceProvider).deleteHistoryItem(id);
    } catch (_) {
      state = AsyncData(before);
      rethrow;
    }
  }

  Future<void> clear() async {
    final before = state.value ?? const <HistoryItem>[];
    state = const AsyncData([]);
    try {
      await ref.read(apiServiceProvider).clearHistory();
    } catch (_) {
      state = AsyncData(before);
      rethrow;
    }
  }
}

final historyProvider =
    AsyncNotifierProvider<HistoryNotifier, List<HistoryItem>>(
      HistoryNotifier.new,
      retry: _noRetry,
    );

// ─── Saved searches ───────────────────────────────────────────

class SavedSearchesNotifier extends AsyncNotifier<List<SavedSearch>> {
  @override
  Future<List<SavedSearch>> build() async {
    if (!_signedIn(ref)) throw signInRequired;
    return ref.read(apiServiceProvider).getSavedSearches();
  }

  bool contains(String queryText) =>
      (state.value ?? const []).any((s) => s.queryText == queryText.trim());

  Future<void> add(String queryText, {String? label}) async {
    if (!_signedInNow) throw signInRequired;
    final item = await ref
        .read(apiServiceProvider)
        .createSavedSearch(queryText.trim(), label: label);
    if (item == null) return;
    final current = state.value ?? const <SavedSearch>[];
    state = AsyncData([item, ...current.where((s) => s.id != item.id)]);
  }

  Future<void> remove(int id) async {
    final before = state.value ?? const <SavedSearch>[];
    state = AsyncData(before.where((s) => s.id != id).toList());
    try {
      await ref.read(apiServiceProvider).deleteSavedSearch(id);
    } catch (_) {
      state = AsyncData(before);
      rethrow;
    }
  }

  bool get _signedInNow => ref.read(authUserIdProvider) != null;
}

final savedSearchesProvider =
    AsyncNotifierProvider<SavedSearchesNotifier, List<SavedSearch>>(
      SavedSearchesNotifier.new,
      retry: _noRetry,
    );

// ─── Reviews and feedback ─────────────────────────────────────

final myReviewsProvider = FutureProvider<List<Review>>((ref) async {
  if (!_signedIn(ref)) throw signInRequired;
  return ref.read(apiServiceProvider).getMyReviews();
}, retry: _noRetry);

final feedbackHistoryProvider = FutureProvider<List<FeedbackItem>>((ref) async {
  if (!_signedIn(ref)) throw signInRequired;
  return ref.read(apiServiceProvider).getRecommendationFeedback();
}, retry: _noRetry);

/// Community reviews of one place (token optional: `my_review` only when
/// signed in).
final providerReviewsProvider = FutureProvider.autoDispose
    .family<ProviderReviews, String>((ref, placeId) async {
      ref.watch(authUserIdProvider);
      return ref.read(apiServiceProvider).getProviderReviews(placeId);
    }, retry: _noRetry);

// ─── Recently viewed (local only, CONTRACT.md v1) ─────────────

class RecentlyViewed {
  const RecentlyViewed({required this.provider, required this.viewedAt});

  final ProviderRef provider;
  final DateTime viewedAt;

  Map<String, dynamic> toJson() => {
    ...provider.toJson(),
    'viewed_at': viewedAt.toUtc().toIso8601String(),
  };

  static RecentlyViewed? fromJson(dynamic json) {
    final m = jsonMap(json);
    final id = jsonString(m?['place_id']);
    if (m == null || id == null) return null;
    return RecentlyViewed(
      provider: ProviderRef(
        placeId: id,
        name: jsonString(m['name']) ?? 'Unnamed place',
        categoryLabel: jsonString(m['category_label']),
        address: jsonString(m['address']),
        phone: jsonString(m['phone']),
        phoneDial: jsonString(m['phone_dial']),
        website: jsonString(m['website']),
        mapsUrl: jsonString(m['maps_url']),
        rating: jsonDouble(m['rating']),
        ratingCount: jsonInt(m['rating_count']),
        source: jsonString(m['source']) ?? 'google_places',
      ),
      viewedAt: jsonDate(m['viewed_at']) ?? DateTime.now(),
    );
  }

  /// Shown through the same detail page as a saved provider.
  ProviderListing get listing =>
      SavedProviderListing(Favorite.fromRef(provider), isFavorite: false);
}

class RecentlyViewedNotifier extends Notifier<List<RecentlyViewed>> {
  static const max = 20;

  String get _key => 'recently_viewed_v1_${ref.read(authUserIdProvider)}';

  @override
  List<RecentlyViewed> build() {
    ref.watch(authUserIdProvider);
    Future.microtask(_load);
    return const [];
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final list = jsonDecode(raw);
      state = jsonMaps(
        list,
      ).map(RecentlyViewed.fromJson).whereType<RecentlyViewed>().toList();
    } catch (e) {
      debugPrint('recently viewed unreadable: $e');
    }
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final r in state) r.toJson()]),
      );
    } catch (e) {
      debugPrint('recently viewed not saved: $e');
    }
  }

  /// Moves [p] to the front. Places without a place_id are skipped.
  void record(ProviderListing p) {
    final ref0 = ProviderRef.fromListing(p);
    if (ref0 == null) return;
    state = [
      RecentlyViewed(provider: ref0, viewedAt: DateTime.now()),
      ...state.where((r) => r.provider.placeId != ref0.placeId),
    ].take(max).toList();
    _save();
  }

  void clear() {
    state = const [];
    _save();
  }
}

final recentlyViewedProvider =
    NotifierProvider<RecentlyViewedNotifier, List<RecentlyViewed>>(
      RecentlyViewedNotifier.new,
    );
