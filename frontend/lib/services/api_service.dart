import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/community.dart';
import '../models/customer.dart';
import '../models/orchestration_response.dart';
import 'auth_session.dart';
import 'location_service.dart';

/// Why a backend call failed, from the contract's `{"detail": "<code>"}`
/// codes plus the client-side network cases.
enum ApiErrorKind {
  authRequired,
  notFound,
  invalidInput,
  storageUnavailable,
  emailExists,
  invalidEmail,
  weakPassword,
  tooManyRequests,
  network,
  timeout,
  server,
}

/// Error from a backend call. [message] is safe to show to the user.
class ApiException implements Exception {
  const ApiException(this.kind, this.message, {this.statusCode, this.detail});

  final ApiErrorKind kind;
  final String message;
  final int? statusCode;

  /// The `detail` code the server sent, if any.
  final String? detail;

  bool get isAuth => kind == ApiErrorKind.authRequired;
  bool get isOffline =>
      kind == ApiErrorKind.network || kind == ApiErrorKind.timeout;

  /// Keeps the "Exception: ..." form older callers match on.
  @override
  String toString() => 'Exception: $message';
}

class ApiService {
  ApiService({http.Client? client, AuthSession? auth})
    : _client = client,
      _auth = auth ?? const SupabaseAuthSession();

  /// Injected in tests (`package:http/testing.dart` MockClient). Null uses
  /// a short-lived default client per call.
  final http.Client? _client;

  /// Source of the Supabase access token and user id.
  final AuthSession _auth;

  // Override per device, e.g. on a phone:
  //   flutter run --dart-define=API_BASE_URL=http://<LAN-IP>:8000/api
  final String baseUrl = const String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000/api',
  );
  // final String baseUrl = 'https://service-ai-backend.onrender.com/api';

  static const _defaultTimeout = Duration(seconds: 20);

  /// True when a Supabase session is available (token is sent).
  bool get isSignedIn => _auth.accessToken != null;

  Map<String, String> _headers({bool json = true, bool withAuth = true}) {
    final token = withAuth ? _auth.accessToken : null;
    return {
      if (json) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$baseUrl$path');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  static String _seg(String value) => Uri.encodeComponent(value);

  // Converts timeouts and connection failures into a short readable error.
  // On mobile/desktop, http wraps SocketException in http.ClientException;
  // on web, network/CORS failures are also reported as http.ClientException.
  Future<http.Response> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration timeout = _defaultTimeout,
    bool withAuth = true,
  }) async {
    final client = _client ?? http.Client();
    try {
      final request = http.Request(method, _uri(path, query))
        ..headers.addAll(_headers(json: body != null, withAuth: withAuth));
      if (body != null) request.body = jsonEncode(body);
      final streamed = await client.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw ApiException(
        ApiErrorKind.timeout,
        'Request timed out after ${timeout.inSeconds}s. Please try again.',
      );
    } on http.ClientException {
      throw ApiException(
        ApiErrorKind.network,
        'Could not reach the server at $baseUrl. Check that the backend is running.',
      );
    } finally {
      if (_client == null) client.close();
    }
  }

  /// Decodes a 2xx JSON body, or throws an [ApiException] built from the
  /// contract's `{"detail": "<code>"}`.
  dynamic _decode(http.Response r) {
    if (r.statusCode >= 200 && r.statusCode < 300) {
      if (r.body.isEmpty) return null;
      try {
        return jsonDecode(utf8.decode(r.bodyBytes));
      } catch (_) {
        throw ApiException(
          ApiErrorKind.server,
          'The server sent an unexpected response.',
          statusCode: r.statusCode,
        );
      }
    }
    String? detail;
    try {
      final m = jsonDecode(r.body);
      if (m is Map && m['detail'] is String) detail = m['detail'] as String;
    } catch (_) {}
    final (kind, message) = switch ((r.statusCode, detail)) {
      (_, 'email_exists') => (
        ApiErrorKind.emailExists,
        'An account with this email already exists. Sign in instead.',
      ),
      (_, 'invalid_email') => (
        ApiErrorKind.invalidEmail,
        'Enter an email address with an @, e.g. name@example.com.',
      ),
      (_, 'weak_password') => (
        ApiErrorKind.weakPassword,
        'Use at least 8 characters with an uppercase letter, a lowercase '
            'letter, a digit and a symbol.',
      ),
      (429, _) || (_, 'too_many_requests') => (
        ApiErrorKind.tooManyRequests,
        'Too many attempts. Wait a minute and try again.',
      ),
      (401, _) || (_, 'auth_required') => (
        ApiErrorKind.authRequired,
        'Please sign in again to continue.',
      ),
      (404, _) || (_, 'not_found') => (
        ApiErrorKind.notFound,
        'That item no longer exists.',
      ),
      (422, _) || (_, 'invalid_input') => (
        ApiErrorKind.invalidInput,
        'Some of the details were not accepted. Please check and try again.',
      ),
      (503, _) || (_, 'storage_unavailable') => (
        ApiErrorKind.storageUnavailable,
        'Saved data is unavailable right now. Please try again later.',
      ),
      _ => (
        ApiErrorKind.server,
        'Something went wrong on the server. Please try again.',
      ),
    };
    throw ApiException(kind, message, statusCode: r.statusCode, detail: detail);
  }

  Future<dynamic> _json(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async => _decode(await _send(method, path, body: body, query: query));

  Future<Map<String, dynamic>> _map(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async =>
      jsonMap(await _json(method, path, body: body, query: query)) ??
      const <String, dynamic>{};

  Future<dynamic> _get(String path, {Map<String, String>? query}) =>
      _json('GET', path, query: query);
  Future<dynamic> _put(String path, Object body) =>
      _json('PUT', path, body: body);
  Future<dynamic> _patch(String path, Object body) =>
      _json('PATCH', path, body: body);
  Future<dynamic> _delete(String path) => _json('DELETE', path);

  List<Map<String, dynamic>> _items(dynamic json) =>
      jsonMaps(jsonMap(json)?['items']);

  // ─── Sign-up ────────────────────────────────────────────────

  /// `POST /auth/signup`: creates a confirmed account (no confirmation
  /// email). Sent without a token. The caller signs in with Supabase
  /// afterwards. Throws [ApiException] with kind emailExists, invalidEmail,
  /// weakPassword, tooManyRequests, network or timeout.
  Future<void> signUp({
    required String email,
    required String password,
    String? username,
  }) async {
    final name = username?.trim();
    final response = await _send(
      'POST',
      '/auth/signup',
      body: {
        'email': email,
        'password': password,
        if (name != null && name.isNotEmpty) 'username': name,
      },
      withAuth: false,
    );
    if (response.statusCode == 404 || response.statusCode == 405) {
      throw ApiException(
        ApiErrorKind.server,
        'Sign-up is not available on the server right now. Please try '
        'again later.',
        statusCode: response.statusCode,
      );
    }
    _decode(response);
  }

  // ─── Search and booking ─────────────────────────────────────

  Future<OrchestrationResponse> orchestrate(
    String message, {
    bool simulateMapsFailure = false,
    bool simulateNoProviders = false,
    bool simulateBookingFailure = false,
    bool simulatePaymentFailure = false,
    bool simulateProviderCancellation = false,
    DevicePosition? currentLocation,
    String? regionHint,
    String? regionHintSource,
  }) async {
    // Coordinates are sent only with use_current_location true, and that
    // flag is only true when there are coordinates.
    final useCurrentLocation = currentLocation != null;
    // The backend uses the token's user; user_id is only a fallback.
    final userId = _auth.userId;
    final response = await _send(
      'POST',
      '/orchestrate',
      body: {
        'message': message,
        'user_id': ?userId,
        'simulate_maps_failure': simulateMapsFailure,
        'simulate_no_providers': simulateNoProviders,
        'simulate_booking_failure': simulateBookingFailure,
        'simulate_payment_failure': simulatePaymentFailure,
        'simulate_provider_cancellation': simulateProviderCancellation,
        'use_current_location': useCurrentLocation,
        if (useCurrentLocation) 'current_location': currentLocation.toJson(),
        'region_hint': regionHint,
        'region_hint_source': regionHint == null ? null : regionHintSource,
      },
      timeout: const Duration(seconds: 45),
    );

    if (response.statusCode == 200) {
      return OrchestrationResponse.fromJson(jsonDecode(response.body));
    } else {
      throw Exception(
        'Failed to orchestrate: ${response.statusCode} - ${response.body}',
      );
    }
  }

  Future<OrchestrationResponse> confirmBooking({
    required Map<String, dynamic> intent,
    required Map<String, dynamic> selectedProvider,
    required Map<String, dynamic> pricing,
    required List<Map<String, dynamic>> agentTrace,
    Map<String, dynamic> simulationFlags = const {},
    List<Map<String, dynamic>> topMatches = const [],
  }) async {
    final userId = _auth.userId;
    final response = await _send(
      'POST',
      '/book',
      body: {
        'user_id': ?userId,
        'intent': intent,
        'selected_provider': selectedProvider,
        'pricing': pricing,
        'agent_trace': agentTrace,
        'simulation_flags': simulationFlags,
        'top_matches': topMatches,
      },
      timeout: const Duration(seconds: 60),
    );

    if (response.statusCode == 200) {
      return OrchestrationResponse.fromJson(jsonDecode(response.body));
    } else {
      throw Exception(
        'Booking failed: ${response.statusCode} - ${response.body}',
      );
    }
  }

  // ─── Favorites ──────────────────────────────────────────────

  Future<List<Favorite>> getFavorites() async => _items(
    await _get('/favorites'),
  ).map(Favorite.fromJson).whereType<Favorite>().toList();

  Future<Favorite> putFavorite(ProviderRef provider, {String? notes}) async {
    final json = await _put('/favorites/${_seg(provider.placeId)}', {
      'provider': provider.toJson(),
      'notes': ?notes,
    });
    return Favorite.fromJson(json) ?? Favorite.fromRef(provider);
  }

  Future<Favorite?> patchFavoriteNotes(String placeId, String notes) async =>
      Favorite.fromJson(
        await _patch('/favorites/${_seg(placeId)}', {'notes': notes}),
      );

  Future<void> deleteFavorite(String placeId) async {
    await _delete('/favorites/${_seg(placeId)}');
  }

  // ─── Community reviews ──────────────────────────────────────

  Future<ProviderReviews> getProviderReviews(String placeId) async =>
      ProviderReviews.fromJson(
        await _get('/providers/${_seg(placeId)}/reviews'),
      );

  Future<Review?> putMyReview(ProviderRef provider, ReviewDraft draft) async =>
      Review.fromJson(
        await _put(
          '/providers/${_seg(provider.placeId)}/reviews/me',
          draft.toJson(provider),
        ),
      );

  Future<void> deleteMyReview(String placeId) async {
    await _delete('/providers/${_seg(placeId)}/reviews/me');
  }

  Future<List<Review>> getMyReviews() async => _items(
    await _get('/me/reviews'),
  ).map(Review.fromJson).whereType<Review>().toList();

  // ─── Search history ─────────────────────────────────────────

  Future<List<HistoryItem>> getHistory({int limit = 50}) async => _items(
    await _get('/history', query: {'limit': '$limit'}),
  ).map(HistoryItem.fromJson).whereType<HistoryItem>().toList();

  Future<void> deleteHistoryItem(int id) async {
    await _delete('/history/$id');
  }

  /// Returns the number of deleted rows.
  Future<int> clearHistory() async =>
      jsonInt(jsonMap(await _delete('/history'))?['deleted']) ?? 0;

  // ─── Saved searches ─────────────────────────────────────────

  Future<List<SavedSearch>> getSavedSearches() async => _items(
    await _get('/saved-searches'),
  ).map(SavedSearch.fromJson).whereType<SavedSearch>().toList();

  Future<SavedSearch?> createSavedSearch(
    String queryText, {
    String? label,
  }) async => SavedSearch.fromJson(
    await _json(
      'POST',
      '/saved-searches',
      body: {'query_text': queryText, 'label': ?label},
    ),
  );

  Future<void> deleteSavedSearch(int id) async {
    await _delete('/saved-searches/$id');
  }

  // ─── Recommendation feedback ────────────────────────────────

  Future<Map<String, dynamic>> submitRecommendationFeedback({
    required String queryText,
    required FeedbackVerdict verdict,
    String? serviceType,
    String? locationText,
    String? comment,
    List<String> placeIds = const [],
  }) => _map(
    'POST',
    '/recommendation-feedback',
    body: {
      'query_text': queryText,
      'service_type': ?serviceType,
      'location_text': ?locationText,
      'verdict': verdict.code,
      'comment': ?comment,
      'place_ids': placeIds,
    },
  );

  Future<List<FeedbackItem>> getRecommendationFeedback() async => _items(
    await _get('/recommendation-feedback'),
  ).map(FeedbackItem.fromJson).whereType<FeedbackItem>().toList();

  // ─── Provider reports ───────────────────────────────────────

  Future<Map<String, dynamic>> reportProvider(
    ProviderRef provider,
    ReportReason reason, {
    String? details,
  }) => _map(
    'POST',
    '/providers/${_seg(provider.placeId)}/reports',
    body: {
      'provider': provider.toJson(),
      'reason': reason.code,
      'details': ?details,
    },
  );

  // ─── AI comparison ──────────────────────────────────────────

  /// [providers] are [compareProviderJson] maps (2 to 4).
  Future<CompareResult> compare(
    List<Map<String, dynamic>> providers, {
    String? queryText,
  }) async => CompareResult.fromJson(
    await _json(
      'POST',
      '/compare',
      body: {'query_text': ?queryText, 'providers': providers},
    ),
  );
}
