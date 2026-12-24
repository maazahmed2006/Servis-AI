import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/orchestration_response.dart';
import '../services/api_service.dart';
import '../services/auth_session.dart';
import '../services/dialing_region.dart';
import '../services/location_service.dart';

/// Sends the Supabase access token (when signed in) with every call.
final apiServiceProvider = Provider<ApiService>(
  (ref) => ApiService(auth: ref.watch(authSessionProvider)),
);

class OrchestrationState {
  final OrchestrationResponse? response;
  final bool isLoading;
  final bool isBooking;
  final String? error;

  const OrchestrationState({
    this.response,
    this.isLoading = false,
    this.isBooking = false,
    this.error,
  });

  OrchestrationState copyWith({
    OrchestrationResponse? response,
    bool? isLoading,
    bool? isBooking,
    String? error,
  }) {
    return OrchestrationState(
      response: response ?? this.response,
      isLoading: isLoading ?? this.isLoading,
      isBooking: isBooking ?? this.isBooking,
      error: error,
    );
  }
}

class OrchestrationNotifier extends Notifier<OrchestrationState> {
  // Store simulation flags so they survive across Phase 1 → Phase 2
  Map<String, dynamic> _simulationFlags = {};

  /// The last request text, so a clarification can resend it unchanged.
  String? _lastMessage;
  String? get lastMessage => _lastMessage;

  @override
  OrchestrationState build() => const OrchestrationState();

  /// Coarse country hint from SIM / network / locale. Null when unknown or
  /// slow; never delays the search by more than 2 s.
  Future<({String code, String source})?> _regionHint() async {
    try {
      final region = await ref
          .read(dialingRegionProvider.future)
          .timeout(const Duration(seconds: 2));
      return region.hint;
    } catch (_) {
      return null;
    }
  }

  /// [currentLocation] is set only when the user ticked "Use my current
  /// location" and a position was obtained; it is sent with
  /// `use_current_location: true`. Otherwise no coordinates are sent.
  Future<void> sendRequest(
    String message, {
    bool simulateMapsFailure = false,
    bool simulateNoProviders = false,
    bool simulateBookingFailure = false,
    bool simulatePaymentFailure = false,
    bool simulateProviderCancellation = false,
    DevicePosition? currentLocation,
  }) async {
    _lastMessage = message;
    // Persist flags for Phase 2 forwarding
    _simulationFlags = {
      'simulate_maps_failure': simulateMapsFailure,
      'simulate_no_providers': simulateNoProviders,
      'simulate_booking_failure': simulateBookingFailure,
      'simulate_payment_failure': simulatePaymentFailure,
      'simulate_provider_cancellation': simulateProviderCancellation,
    };

    state = state.copyWith(isLoading: true, error: null);

    try {
      final api = ref.read(apiServiceProvider);
      final hint = await _regionHint();
      final response = await api.orchestrate(
        message,
        simulateMapsFailure: simulateMapsFailure,
        simulateNoProviders: simulateNoProviders,
        simulateBookingFailure: simulateBookingFailure,
        simulatePaymentFailure: simulatePaymentFailure,
        simulateProviderCancellation: simulateProviderCancellation,
        currentLocation: currentLocation,
        regionHint: hint?.code,
        regionHintSource: hint?.source,
      );
      state = OrchestrationState(response: response, isLoading: false);
    } catch (e, st) {
      // Detail stays in debug logs; the UI shows a friendly message.
      debugPrint('orchestrate failed: $e\n$st');
      state = OrchestrationState(isLoading: false, error: e.toString());
    }
  }

  Future<void> confirmBooking() async {
    final currentResponse = state.response;
    if (currentResponse == null) return;

    state = state.copyWith(isBooking: true, error: null);

    try {
      final api = ref.read(apiServiceProvider);

      // Build intent map from RequestUnderstanding
      final ru = currentResponse.requestUnderstanding;
      final intentMap = <String, dynamic>{
        'service_type': ru?.serviceType,
        'issue_description': ru?.issueDescription,
        'location': ru?.location,
        'datetime_preference': ru?.datetimePreference,
        'urgency': ru?.urgency,
        'language_detected': ru?.languageDetected,
        'confidence': ru?.confidence,
      };

      // Build provider map from SelectedProvider
      final sp = currentResponse.selectedProvider;
      final providerMap = <String, dynamic>{
        'name': sp?.name,
        'address': sp?.address,
        'rating': sp?.rating,
        'distance_km': sp?.distanceKm,
        'final_matching_score': sp?.matchingScore,
        'source': sp?.source,
      };

      // Build pricing map
      final pr = currentResponse.pricing;
      final pricingMap = <String, dynamic>{
        'status': 'calculated',
        'price': pr?.price,
        'price_range': pr?.range,
        'pricing_summary': pr?.summary,
        'breakdown': pr?.breakdown,
      };

      // Serialize existing trace
      final traceList = (currentResponse.agentTrace ?? [])
          .map((t) => t.toJson())
          .toList();

      // Serialize top matches for cancellation recovery
      final topMatchesList = (currentResponse.topMatches ?? [])
          .map(
            (m) => <String, dynamic>{
              'name': m.name,
              'rating': m.rating,
              'distance_km': m.distanceKm,
              'final_matching_score': m.matchingScore,
              'address': m.address,
            },
          )
          .toList();

      final bookingResponse = await api.confirmBooking(
        intent: intentMap,
        selectedProvider: providerMap,
        pricing: pricingMap,
        agentTrace: traceList,
        simulationFlags: _simulationFlags,
        topMatches: topMatchesList,
      );

      // Merge booking response into current state
      final merged = OrchestrationResponse(
        status: bookingResponse.status,
        fallbackResponse: currentResponse.fallbackResponse,
        completionEvidence: bookingResponse.completionEvidence,
        cancellationFallback: bookingResponse.cancellationFallback,
        paymentFallback: currentResponse.paymentFallback,
        requestUnderstanding: currentResponse.requestUnderstanding,
        selectedProvider: currentResponse.selectedProvider,
        topMatches: currentResponse.topMatches,
        matchingReason: currentResponse.matchingReason,
        personalization: currentResponse.personalization,
        pricing: currentResponse.pricing,
        booking: bookingResponse.booking,
        lifecycle: bookingResponse.lifecycle,
        agentTrace: bookingResponse.agentTrace,
      );

      state = OrchestrationState(response: merged, isBooking: false);
    } catch (e, st) {
      debugPrint('confirmBooking failed: $e\n$st');
      state = state.copyWith(isBooking: false, error: e.toString());
    }
  }

  void reset() {
    _simulationFlags = {};
    state = const OrchestrationState();
  }

  /// Sends [lastMessage] again with the same simulation flags, e.g. after a
  /// "location_missing" clarification, now with [currentLocation].
  Future<void> resend({DevicePosition? currentLocation}) async {
    final message = _lastMessage;
    if (message == null) return;
    bool flag(String key) => _simulationFlags[key] == true;
    await sendRequest(
      message,
      simulateMapsFailure: flag('simulate_maps_failure'),
      simulateNoProviders: flag('simulate_no_providers'),
      simulateBookingFailure: flag('simulate_booking_failure'),
      simulatePaymentFailure: flag('simulate_payment_failure'),
      simulateProviderCancellation: flag('simulate_provider_cancellation'),
      currentLocation: currentLocation,
    );
  }
}

final orchestrationProvider =
    NotifierProvider<OrchestrationNotifier, OrchestrationState>(
      OrchestrationNotifier.new,
    );
