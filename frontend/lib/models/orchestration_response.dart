import 'request_understanding.dart';
import 'provider.dart';
import 'pricing.dart';
import 'booking.dart';
import 'lifecycle_event.dart';
import 'agent_trace.dart';
import 'community.dart';
import 'recommendations.dart';

class OrchestrationResponse {
  final String? status;
  final Map<String, dynamic>? fallbackResponse;
  final Map<String, dynamic>? completionEvidence;
  final Map<String, dynamic>? cancellationFallback;
  final Map<String, dynamic>? paymentFallback;

  final RequestUnderstanding? requestUnderstanding;
  final SelectedProvider? selectedProvider;
  final List<TopMatch>? topMatches;
  final String? matchingReason;

  /// Google Places orderings. Null on older responses.
  final Recommendations? recommendations;

  /// Signed-in requests only; null without a token or on older responses.
  final Personalization? personalization;

  final Pricing? pricing;
  final Booking? booking;
  final Lifecycle? lifecycle;
  final List<AgentTrace>? agentTrace;

  /// Top-level `clarification_reason`, when the backend sends it there.
  final String? clarificationReason;

  /// `clarification_reason` from the top level or from
  /// `request_understanding`, whichever is present.
  String? get effectiveClarificationReason =>
      clarificationReason ?? requestUnderstanding?.clarificationReason;

  const OrchestrationResponse({
    this.status,
    this.fallbackResponse,
    this.completionEvidence,
    this.cancellationFallback,
    this.paymentFallback,
    this.requestUnderstanding,
    this.selectedProvider,
    this.topMatches,
    this.matchingReason,
    this.recommendations,
    this.personalization,
    this.pricing,
    this.booking,
    this.lifecycle,
    this.agentTrace,
    this.clarificationReason,
  });

  factory OrchestrationResponse.fromJson(Map<String, dynamic> json) {
    return OrchestrationResponse(
      status: json['status'],
      fallbackResponse: json['fallback_response'],
      completionEvidence: json['completion_evidence'],
      cancellationFallback: json['cancellation_fallback'],
      paymentFallback: json['payment_fallback'],
      requestUnderstanding: json['request_understanding'] != null
          ? RequestUnderstanding.fromJson(json['request_understanding'])
          : null,
      selectedProvider: json['selected_provider'] != null
          ? SelectedProvider.fromJson(json['selected_provider'])
          : null,
      topMatches: json['top_matches'] != null
          ? (json['top_matches'] as List)
                .map((i) => TopMatch.fromJson(i))
                .toList()
          : null,
      matchingReason: json['matching_reason'],
      recommendations: json['recommendations'] is Map
          ? Recommendations.fromJson(
              Map<String, dynamic>.from(json['recommendations'] as Map),
            )
          : null,
      personalization: Personalization.fromJson(json['personalization']),
      pricing: json['pricing'] != null
          ? Pricing.fromJson(json['pricing'])
          : null,
      booking: json['booking'] != null
          ? Booking.fromJson(json['booking'])
          : null,
      lifecycle: json['lifecycle'] != null
          ? Lifecycle.fromJson(json['lifecycle'])
          : null,
      agentTrace: json['agent_trace'] != null
          ? (json['agent_trace'] as List)
                .map((i) => AgentTrace.fromJson(i))
                .toList()
          : null,
      clarificationReason:
          json['clarification_reason'] is String &&
              (json['clarification_reason'] as String).trim().isNotEmpty
          ? (json['clarification_reason'] as String).trim()
          : null,
    );
  }
}
