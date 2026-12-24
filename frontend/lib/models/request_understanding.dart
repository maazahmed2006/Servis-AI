/// Where the backend placed the search. Null on older responses.
class ResolvedLocation {
  final String? label;

  /// "exact" or "area". "area" means the precise spot was not found and
  /// distances are measured from the wider area.
  final String? precision;
  final String? note;
  final double? lat;
  final double? lng;

  /// ISO alpha-2 country of the search location. Null when unknown.
  final String? countryCode;

  const ResolvedLocation({
    this.label,
    this.precision,
    this.note,
    this.lat,
    this.lng,
    this.countryCode,
  });

  bool get isAreaOnly => precision == 'area';

  factory ResolvedLocation.fromJson(Map<String, dynamic> json) {
    String? str(dynamic v) => v is String && v.trim().isNotEmpty ? v : null;
    return ResolvedLocation(
      label: str(json['label']),
      precision: str(json['precision']),
      note: str(json['note']),
      lat: (json['lat'] is num) ? (json['lat'] as num).toDouble() : null,
      lng: (json['lng'] is num) ? (json['lng'] as num).toDouble() : null,
      countryCode: str(json['country_code'])?.trim().toUpperCase(),
    );
  }
}

class RequestUnderstanding {
  final String? serviceType;
  final String? issueDescription;
  final String? location;
  final String? datetimePreference;
  final String? urgency;
  final String? languageDetected;
  final double? confidence;
  final List<dynamic>? missingFields;
  final String? clarificationQuestion;

  /// "food", "home_service", "retail" or "other". Null on older responses.
  final String? category;

  /// What the user is looking for, e.g. "biryani". Null on older responses.
  final String? searchItem;
  final ResolvedLocation? resolvedLocation;

  /// "prompt" or "current_location". Null on older responses.
  final String? locationSource;

  /// Location the user typed, when present. With [locationSource]
  /// "current_location" it is the place that was overridden.
  final String? promptLocation;

  /// "location_missing", "location_ambiguous" or
  /// "current_location_unavailable". Null on older responses.
  final String? clarificationReason;

  bool get usedCurrentLocation => locationSource == 'current_location';

  const RequestUnderstanding({
    this.serviceType,
    this.issueDescription,
    this.location,
    this.datetimePreference,
    this.urgency,
    this.languageDetected,
    this.confidence,
    this.missingFields,
    this.clarificationQuestion,
    this.category,
    this.searchItem,
    this.resolvedLocation,
    this.locationSource,
    this.promptLocation,
    this.clarificationReason,
  });

  factory RequestUnderstanding.fromJson(Map<String, dynamic> json) {
    final resolved = json['resolved_location'];
    String? str(dynamic v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    return RequestUnderstanding(
      serviceType: json['service_type'],
      issueDescription: json['issue_description'],
      location: json['location'],
      datetimePreference: json['datetime_preference'],
      urgency: json['urgency'],
      languageDetected: json['language_detected'],
      confidence: (json['confidence'] as num?)?.toDouble(),
      missingFields: json['missing_fields'],
      clarificationQuestion: json['clarification_question'],
      category: json['category'] is String ? json['category'] : null,
      searchItem: json['search_item'] is String ? json['search_item'] : null,
      resolvedLocation: resolved is Map
          ? ResolvedLocation.fromJson(Map<String, dynamic>.from(resolved))
          : null,
      locationSource: str(json['location_source']),
      promptLocation: str(json['prompt_location']),
      clarificationReason: str(json['clarification_reason']),
    );
  }
}
