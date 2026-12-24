import 'community.dart';
import 'matching_scores.dart';

/// Fields shared by [SelectedProvider] and [TopMatch] that the results
/// screen shows to the user. Every field is nullable (or empty) because
/// older backend responses do not send the newer keys.
abstract interface class ProviderListing {
  String? get name;
  String? get address;

  /// Only meaningful when [ratingVerified] is true. Older backends send a
  /// default rating here, so the UI must not show it on its own.
  double? get rating;
  double? get distanceKm;

  /// User-facing category, e.g. "Restaurant".
  String? get categoryLabel;

  /// Short user-facing reason this result fits the request.
  String? get matchReason;

  /// "road" or "straight_line". Null on older responses.
  String? get distanceType;
  int? get travelTimeMin;
  bool? get ratingVerified;
  String? get phone;

  // ─── Place details (Google Places responses) ───────────────

  /// Stable id used by `recommendations.order_*`.
  String? get placeId;

  /// Number of ratings behind [rating].
  int? get ratingCount;

  /// Phone in international format. Display value; also the `tel:`
  /// fallback when [phoneDial] is missing.
  String? get phoneInternational;

  /// E.164 number for the `tel:` link, validated by the backend (older
  /// backends sent national digits here). Null when it could not be
  /// validated. Never shown to the user.
  String? get phoneDial;

  /// National dialing digits, validated by the backend. Dialled instead of
  /// [phoneDial] only when the caller's country is known with confidence
  /// and equals [phoneRegion] (see `phoneUri`). Never shown.
  String? get phoneNationalDial;

  /// ISO alpha-2 country of the phone number, upper case.
  String? get phoneRegion;
  String? get website;
  String? get mapsUrl;
  String? get menuUrl;
  bool? get openNow;

  /// Today's line from [openingHours], e.g. "Monday: 12:00 PM - 12:00 AM".
  String? get hoursToday;

  /// One line per weekday, e.g. "Monday: 12:00 PM - 12:00 AM".
  List<String>? get openingHours;

  /// "Inexpensive", "Moderate", ...
  String? get priceLevel;

  /// Pre-formatted by the backend, e.g. "Rs 500-1,000". Shown as sent.
  String? get priceRange;

  /// e.g. "Dine-in", "Takeaway". Empty when unknown.
  List<String> get services;
  String? get summary;

  /// Servis AI community rating (separate from the Google [rating]).
  /// Null when the backend could not load it or on older responses.
  CommunityRating? get communityRating;

  /// Saved / rated-by-you info; only present for signed-in requests.
  PersonalInfo? get personal;
}

String? _string(dynamic v) => v is String && v.trim().isNotEmpty ? v : null;
int? _int(dynamic v) => v is num ? v.round() : null;
bool? _bool(dynamic v) => v is bool ? v : null;

List<String>? _strings(dynamic v) {
  if (v is! List) return null;
  final out = v
      .whereType<String>()
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
  return out.isEmpty ? null : out;
}

/// Place details added with the Google Places contract. All fields are
/// optional so older responses parse to an empty value.
class PlaceDetails {
  final String? placeId;
  final int? ratingCount;
  final String? phoneInternational;
  final String? phoneDial;
  final String? phoneNationalDial;
  final String? phoneRegion;
  final String? website;
  final String? mapsUrl;
  final String? menuUrl;
  final bool? openNow;
  final String? hoursToday;
  final List<String>? openingHours;
  final String? priceLevel;
  final String? priceRange;
  final List<String> services;
  final String? summary;
  final CommunityRating? communityRating;
  final PersonalInfo? personal;

  const PlaceDetails({
    this.placeId,
    this.ratingCount,
    this.phoneInternational,
    this.phoneDial,
    this.phoneNationalDial,
    this.phoneRegion,
    this.website,
    this.mapsUrl,
    this.menuUrl,
    this.openNow,
    this.hoursToday,
    this.openingHours,
    this.priceLevel,
    this.priceRange,
    this.services = const [],
    this.summary,
    this.communityRating,
    this.personal,
  });

  factory PlaceDetails.fromJson(Map<String, dynamic> json) {
    return PlaceDetails(
      placeId: _string(json['place_id']),
      ratingCount: _int(json['rating_count']),
      phoneInternational: _string(json['phone_international']),
      phoneDial: _string(json['phone_dial']),
      phoneNationalDial: _string(json['phone_national_dial']),
      phoneRegion: _string(json['phone_region'])?.trim().toUpperCase(),
      website: _string(json['website']),
      mapsUrl: _string(json['maps_url']),
      menuUrl: _string(json['menu_url']),
      openNow: _bool(json['open_now']),
      hoursToday: _string(json['hours_today']),
      openingHours: _strings(json['opening_hours']),
      priceLevel: _string(json['price_level']),
      priceRange: _string(json['price_range']),
      services: _strings(json['services']) ?? const [],
      summary: _string(json['summary']),
      communityRating: CommunityRating.fromJson(json['community_rating']),
      personal: PersonalInfo.fromJson(json['personal']),
    );
  }
}

/// Exposes [PlaceDetails] through the [ProviderListing] getters.
mixin PlaceDetailsAccess {
  PlaceDetails get details;

  String? get placeId => details.placeId;
  int? get ratingCount => details.ratingCount;
  String? get phoneInternational => details.phoneInternational;
  String? get phoneDial => details.phoneDial;
  String? get phoneNationalDial => details.phoneNationalDial;
  String? get phoneRegion => details.phoneRegion;
  String? get website => details.website;
  String? get mapsUrl => details.mapsUrl;
  String? get menuUrl => details.menuUrl;
  bool? get openNow => details.openNow;
  String? get hoursToday => details.hoursToday;
  List<String>? get openingHours => details.openingHours;
  String? get priceLevel => details.priceLevel;
  String? get priceRange => details.priceRange;
  List<String> get services => details.services;
  String? get summary => details.summary;
  CommunityRating? get communityRating => details.communityRating;
  PersonalInfo? get personal => details.personal;
}

class SelectedProvider with PlaceDetailsAccess implements ProviderListing {
  @override
  final String? name;
  @override
  final String? address;
  @override
  final double? rating;
  @override
  final double? distanceKm;
  final double? matchingScore;
  final String? source;
  final bool? ratingEstimated;
  final bool? metricsEstimated;
  @override
  final String? categoryLabel;
  @override
  final String? matchReason;
  @override
  final String? distanceType;
  @override
  final int? travelTimeMin;
  @override
  final bool? ratingVerified;
  @override
  final String? phone;
  @override
  final PlaceDetails details;

  const SelectedProvider({
    this.name,
    this.address,
    this.rating,
    this.distanceKm,
    this.matchingScore,
    this.source,
    this.ratingEstimated,
    this.metricsEstimated,
    this.categoryLabel,
    this.matchReason,
    this.distanceType,
    this.travelTimeMin,
    this.ratingVerified,
    this.phone,
    this.details = const PlaceDetails(),
  });

  factory SelectedProvider.fromJson(Map<String, dynamic> json) {
    return SelectedProvider(
      name: json['name'],
      address: json['address'],
      rating: (json['rating'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      matchingScore: (json['matching_score'] as num?)?.toDouble(),
      source: json['source'],
      ratingEstimated: json['rating_estimated'] is bool
          ? json['rating_estimated']
          : null,
      metricsEstimated: json['metrics_estimated'] is bool
          ? json['metrics_estimated']
          : null,
      categoryLabel: _string(json['category_label']),
      matchReason: _string(json['match_reason']),
      distanceType: _string(json['distance_type']),
      travelTimeMin: _int(json['travel_time_min']),
      ratingVerified: _bool(json['rating_verified']),
      phone: _string(json['phone']),
      details: PlaceDetails.fromJson(json),
    );
  }
}

class TopMatch with PlaceDetailsAccess implements ProviderListing {
  @override
  final String? name;
  @override
  final double? rating;
  @override
  final double? distanceKm;
  final double? matchingScore;
  @override
  final String? address;
  final MatchingScores? matchingScores;
  @override
  final String? categoryLabel;
  @override
  final String? matchReason;
  @override
  final String? distanceType;
  @override
  final int? travelTimeMin;
  @override
  final bool? ratingVerified;
  @override
  final String? phone;
  @override
  final PlaceDetails details;

  const TopMatch({
    this.name,
    this.rating,
    this.distanceKm,
    this.matchingScore,
    this.address,
    this.matchingScores,
    this.categoryLabel,
    this.matchReason,
    this.distanceType,
    this.travelTimeMin,
    this.ratingVerified,
    this.phone,
    this.details = const PlaceDetails(),
  });

  factory TopMatch.fromJson(Map<String, dynamic> json) {
    return TopMatch(
      name: json['name'],
      rating: (json['rating'] as num?)?.toDouble(),
      distanceKm: (json['distance_km'] as num?)?.toDouble(),
      matchingScore: (json['matching_score'] as num?)?.toDouble(),
      address: json['address'],
      matchingScores: json['matching_scores'] != null
          ? MatchingScores.fromJson(json['matching_scores'])
          : null,
      categoryLabel: _string(json['category_label']),
      matchReason: _string(json['match_reason']),
      distanceType: _string(json['distance_type']),
      travelTimeMin: _int(json['travel_time_min']),
      ratingVerified: _bool(json['rating_verified']),
      phone: _string(json['phone']),
      details: PlaceDetails.fromJson(json),
    );
  }
}
