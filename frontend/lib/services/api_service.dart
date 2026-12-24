import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/orchestration_response.dart';
import 'location_service.dart';

class ApiService {
  ApiService({http.Client? client}) : _client = client;

  /// Injected in tests (`package:http/testing.dart` MockClient). Null uses
  /// the default `http.post`.
  final http.Client? _client;

  // Override per device, e.g. on a phone:
  //   flutter run --dart-define=API_BASE_URL=http://<LAN-IP>:8000/api
  final String baseUrl = const String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000/api',
  );
  // final String baseUrl = 'https://service-ai-backend.onrender.com/api';

  // Converts timeouts and connection failures into a short readable error.
  // On mobile/desktop, http wraps SocketException in http.ClientException;
  // on web, network/CORS failures are also reported as http.ClientException.
  Future<http.Response> _post(
    String path,
    Map<String, dynamic> body,
    Duration timeout,
  ) async {
    try {
      final post = _client?.post ?? http.post;
      return await post(
        Uri.parse('$baseUrl$path'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ).timeout(timeout);
    } on TimeoutException {
      throw Exception(
        'Request timed out after ${timeout.inSeconds}s. Please try again.',
      );
    } on http.ClientException {
      throw Exception(
        'Could not reach the server at $baseUrl. Check that the backend is running.',
      );
    }
  }

  Future<OrchestrationResponse> orchestrate(
    String message, {
    String userId = 'demo_user',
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
    final response = await _post(
      '/orchestrate',
      {
        'message': message,
        'user_id': userId,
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
      const Duration(seconds: 45),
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
    required String userId,
    required Map<String, dynamic> intent,
    required Map<String, dynamic> selectedProvider,
    required Map<String, dynamic> pricing,
    required List<Map<String, dynamic>> agentTrace,
    Map<String, dynamic> simulationFlags = const {},
    List<Map<String, dynamic>> topMatches = const [],
  }) async {
    final response = await _post(
      '/book',
      {
        'user_id': userId,
        'intent': intent,
        'selected_provider': selectedProvider,
        'pricing': pricing,
        'agent_trace': agentTrace,
        'simulation_flags': simulationFlags,
        'top_matches': topMatches,
      },
      const Duration(seconds: 60),
    );

    if (response.statusCode == 200) {
      return OrchestrationResponse.fromJson(jsonDecode(response.body));
    } else {
      throw Exception(
        'Booking failed: ${response.statusCode} - ${response.body}',
      );
    }
  }
}
