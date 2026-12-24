/// Customer-feature objects from CONTRACT.md v1: favorites, community
/// reviews, search history, saved searches, recommendation feedback,
/// provider reports and the AI comparison. Parsers are lenient (missing
/// values become null) so a partial response never crashes the UI.
library;

import 'community.dart';
import 'provider.dart';

/// `ProviderRef`: the snapshot the client sends when saving, reviewing or
/// reporting a provider.
class ProviderRef {
  const ProviderRef({
    required this.placeId,
    required this.name,
    this.categoryLabel,
    this.address,
    this.phone,
    this.phoneDial,
    this.website,
    this.mapsUrl,
    this.rating,
    this.ratingCount,
    this.source = 'google_places',
  });

  final String placeId;
  final String name;
  final String? categoryLabel;
  final String? address;
  final String? phone;
  final String? phoneDial;
  final String? website;
  final String? mapsUrl;
  final double? rating;
  final int? ratingCount;
  final String source;

  /// Null when [p] has no `place_id` (mock results cannot be saved,
  /// reviewed or reported). The Google rating is only sent when the
  /// backend marked it as verified.
  static ProviderRef? fromListing(ProviderListing p) {
    final id = p.placeId?.trim();
    if (id == null || id.isEmpty) return null;
    final verified = p.ratingVerified == true;
    final name = p.name?.trim();
    return ProviderRef(
      placeId: id,
      name: (name == null || name.isEmpty) ? 'Unnamed place' : name,
      categoryLabel: p.categoryLabel,
      address: p.address,
      phone: p.phoneInternational ?? p.phone,
      phoneDial: p.phoneDial,
      website: p.website,
      mapsUrl: p.mapsUrl,
      rating: verified ? p.rating : null,
      ratingCount: verified ? p.ratingCount : null,
      source: p is SavedProviderListing
          ? (p.favorite.source ?? 'google_places')
          : 'google_places',
    );
  }

  Map<String, dynamic> toJson() => {
    'place_id': placeId,
    'name': name,
    'category_label': categoryLabel,
    'address': address,
    'phone': phone,
    'phone_dial': phoneDial,
    'website': website,
    'maps_url': mapsUrl,
    'rating': rating,
    'rating_count': ratingCount,
    'source': source,
  };
}

/// `Favorite` (a trusted provider).
class Favorite {
  const Favorite({
    required this.placeId,
    required this.name,
    this.id,
    this.categoryLabel,
    this.address,
    this.phone,
    this.phoneDial,
    this.website,
    this.mapsUrl,
    this.externalRating,
    this.externalRatingCount,
    this.source,
    this.notes = '',
    this.myRating,
    this.communityRating,
    this.createdAt,
    this.updatedAt,
  });

  final int? id;
  final String placeId;
  final String name;
  final String? categoryLabel;
  final String? address;
  final String? phone;
  final String? phoneDial;
  final String? website;
  final String? mapsUrl;
  final double? externalRating;
  final int? externalRatingCount;
  final String? source;
  final String notes;
  final int? myRating;
  final CommunityRating? communityRating;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// Null when the item has no place_id.
  static Favorite? fromJson(dynamic json) {
    final m = jsonMap(json);
    final placeId = jsonString(m?['place_id']);
    if (m == null || placeId == null) return null;
    return Favorite(
      id: jsonInt(m['id']),
      placeId: placeId,
      name: jsonString(m['name']) ?? 'Unnamed place',
      categoryLabel: jsonString(m['category_label']),
      address: jsonString(m['address']),
      phone: jsonString(m['phone']),
      phoneDial: jsonString(m['phone_dial']),
      website: jsonString(m['website']),
      mapsUrl: jsonString(m['maps_url']),
      externalRating: jsonDouble(m['external_rating']),
      externalRatingCount: jsonInt(m['external_rating_count']),
      source: jsonString(m['source']),
      notes: m['notes'] is String ? m['notes'] as String : '',
      myRating: jsonInt(m['my_rating']),
      communityRating: CommunityRating.fromJson(m['community_rating']),
      createdAt: jsonDate(m['created_at']),
      updatedAt: jsonDate(m['updated_at']),
    );
  }

  /// Optimistic placeholder shown until the PUT returns.
  factory Favorite.fromRef(ProviderRef ref, {CommunityRating? community}) =>
      Favorite(
        placeId: ref.placeId,
        name: ref.name,
        categoryLabel: ref.categoryLabel,
        address: ref.address,
        phone: ref.phone,
        phoneDial: ref.phoneDial,
        website: ref.website,
        mapsUrl: ref.mapsUrl,
        externalRating: ref.rating,
        externalRatingCount: ref.ratingCount,
        source: ref.source,
        communityRating: community,
        createdAt: DateTime.now(),
      );

  Favorite copyWith({String? notes}) => Favorite(
    id: id,
    placeId: placeId,
    name: name,
    categoryLabel: categoryLabel,
    address: address,
    phone: phone,
    phoneDial: phoneDial,
    website: website,
    mapsUrl: mapsUrl,
    externalRating: externalRating,
    externalRatingCount: externalRatingCount,
    source: source,
    notes: notes ?? this.notes,
    myRating: myRating,
    communityRating: communityRating,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

/// A saved provider shown through the same widgets as a search result.
/// Fields a favorite does not store (hours, services, distance) are null.
class SavedProviderListing implements ProviderListing {
  const SavedProviderListing(this.favorite, {this.isFavorite = true});

  final Favorite favorite;

  /// False for a recently viewed snapshot that is not a saved provider.
  final bool isFavorite;

  @override
  String? get name => favorite.name;
  @override
  String? get address => favorite.address;
  @override
  double? get rating => favorite.externalRating;
  @override
  bool? get ratingVerified => favorite.externalRating != null ? true : null;
  @override
  int? get ratingCount => favorite.externalRatingCount;
  @override
  String? get categoryLabel => favorite.categoryLabel;
  @override
  String? get placeId => favorite.placeId;
  @override
  String? get phone => favorite.phone;
  @override
  String? get phoneInternational => favorite.phone;
  @override
  String? get phoneDial => favorite.phoneDial;
  @override
  String? get website => favorite.website;
  @override
  String? get mapsUrl => favorite.mapsUrl;
  @override
  CommunityRating? get communityRating => favorite.communityRating;
  @override
  PersonalInfo? get personal => isFavorite
      ? PersonalInfo(isSaved: true, myRating: favorite.myRating)
      : null;

  @override
  double? get distanceKm => null;
  @override
  String? get matchReason => null;
  @override
  String? get distanceType => null;
  @override
  int? get travelTimeMin => null;
  @override
  String? get phoneNationalDial => null;
  @override
  String? get phoneRegion => null;
  @override
  String? get menuUrl => null;
  @override
  bool? get openNow => null;
  @override
  String? get hoursToday => null;
  @override
  List<String>? get openingHours => null;
  @override
  String? get priceLevel => null;
  @override
  String? get priceRange => null;
  @override
  List<String> get services => const [];
  @override
  String? get summary => null;
}

/// `Review` (community review, always self-reported).
class Review {
  const Review({
    required this.placeId,
    required this.overall,
    this.id,
    this.providerName,
    this.categoryLabel,
    this.authorName,
    this.isMine = false,
    this.quality,
    this.professionalism,
    this.punctuality,
    this.pricingFairness,
    this.problemResolved,
    this.body = '',
    this.verification = 'self_reported',
    this.createdAt,
    this.updatedAt,
  });

  final int? id;
  final String placeId;
  final String? providerName;
  final String? categoryLabel;
  final String? authorName;
  final bool isMine;
  final int overall;
  final int? quality;
  final int? professionalism;
  final int? punctuality;
  final int? pricingFairness;
  final bool? problemResolved;
  final String body;
  final String verification;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  static Review? fromJson(dynamic json) {
    final m = jsonMap(json);
    final overall = jsonInt(m?['overall']);
    if (m == null || overall == null) return null;
    return Review(
      id: jsonInt(m['id']),
      placeId: jsonString(m['place_id']) ?? '',
      providerName: jsonString(m['provider_name']),
      categoryLabel: jsonString(m['category_label']),
      authorName: jsonString(m['author_name']),
      isMine: m['is_mine'] == true,
      overall: overall,
      quality: jsonInt(m['quality']),
      professionalism: jsonInt(m['professionalism']),
      punctuality: jsonInt(m['punctuality']),
      pricingFairness: jsonInt(m['pricing_fairness']),
      problemResolved: jsonBool(m['problem_resolved']),
      body: m['body'] is String ? m['body'] as String : '',
      verification: jsonString(m['verification']) ?? 'self_reported',
      createdAt: jsonDate(m['created_at']),
      updatedAt: jsonDate(m['updated_at']),
    );
  }
}

/// Body of `PUT /providers/{place_id}/reviews/me` (without the provider).
class ReviewDraft {
  const ReviewDraft({
    required this.overall,
    this.quality,
    this.professionalism,
    this.punctuality,
    this.pricingFairness,
    this.problemResolved,
    this.body = '',
  });

  static const maxBody = 2000;

  final int overall;
  final int? quality;
  final int? professionalism;
  final int? punctuality;
  final int? pricingFairness;
  final bool? problemResolved;
  final String body;

  Map<String, dynamic> toJson(ProviderRef provider) => {
    'provider': provider.toJson(),
    'overall': overall,
    'quality': quality,
    'professionalism': professionalism,
    'punctuality': punctuality,
    'pricing_fairness': pricingFairness,
    'problem_resolved': problemResolved,
    'body': body,
  };
}

/// `summary` of `GET /providers/{place_id}/reviews`.
class ReviewSummary {
  const ReviewSummary({
    this.average,
    this.count = 0,
    this.resolvedYes = 0,
    this.resolvedNo = 0,
    this.quality,
    this.professionalism,
    this.punctuality,
    this.pricingFairness,
  });

  final double? average;
  final int count;
  final int resolvedYes;
  final int resolvedNo;
  final double? quality;
  final double? professionalism;
  final double? punctuality;
  final double? pricingFairness;

  factory ReviewSummary.fromJson(dynamic json) {
    final m = jsonMap(json) ?? const <String, dynamic>{};
    return ReviewSummary(
      average: jsonDouble(m['average']),
      count: jsonInt(m['count']) ?? 0,
      resolvedYes: jsonInt(m['resolved_yes']) ?? 0,
      resolvedNo: jsonInt(m['resolved_no']) ?? 0,
      quality: jsonDouble(m['quality']),
      professionalism: jsonDouble(m['professionalism']),
      punctuality: jsonDouble(m['punctuality']),
      pricingFairness: jsonDouble(m['pricing_fairness']),
    );
  }
}

class ProviderReviews {
  const ProviderReviews({
    this.summary = const ReviewSummary(),
    this.items = const [],
    this.myReview,
  });

  final ReviewSummary summary;
  final List<Review> items;
  final Review? myReview;

  factory ProviderReviews.fromJson(dynamic json) {
    final m = jsonMap(json) ?? const <String, dynamic>{};
    return ProviderReviews(
      summary: ReviewSummary.fromJson(m['summary']),
      items: jsonMaps(
        m['items'],
      ).map(Review.fromJson).whereType<Review>().toList(),
      myReview: Review.fromJson(m['my_review']),
    );
  }
}

/// One row of `GET /history`.
class HistoryItem {
  const HistoryItem({
    required this.id,
    required this.queryText,
    this.serviceType,
    this.locationText,
    this.status,
    this.createdAt,
  });

  final int id;
  final String queryText;
  final String? serviceType;
  final String? locationText;
  final String? status;
  final DateTime? createdAt;

  static HistoryItem? fromJson(dynamic json) {
    final m = jsonMap(json);
    final id = jsonInt(m?['id']);
    final query = jsonString(m?['query_text']);
    if (m == null || id == null || query == null) return null;
    return HistoryItem(
      id: id,
      queryText: query,
      serviceType: jsonString(m['service_type']),
      locationText: jsonString(m['location_text']),
      status: jsonString(m['status']),
      createdAt: jsonDate(m['created_at']),
    );
  }
}

class SavedSearch {
  const SavedSearch({
    required this.id,
    required this.queryText,
    this.label,
    this.createdAt,
  });

  final int id;
  final String queryText;
  final String? label;
  final DateTime? createdAt;

  String get title => label ?? queryText;

  static SavedSearch? fromJson(dynamic json) {
    final m = jsonMap(json);
    final id = jsonInt(m?['id']);
    final query = jsonString(m?['query_text']);
    if (m == null || id == null || query == null) return null;
    return SavedSearch(
      id: id,
      queryText: query,
      label: jsonString(m['label']),
      createdAt: jsonDate(m['created_at']),
    );
  }
}

/// `verdict` values of `POST /recommendation-feedback`.
enum FeedbackVerdict {
  relevant('relevant', 'Relevant'),
  partlyRelevant('partly_relevant', 'Partly relevant'),
  notSuitable('not_suitable', 'Not suitable');

  const FeedbackVerdict(this.code, this.label);

  final String code;
  final String label;

  static FeedbackVerdict? fromCode(String? code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return null;
  }
}

class FeedbackItem {
  const FeedbackItem({
    required this.id,
    required this.queryText,
    this.verdict,
    this.comment,
    this.createdAt,
  });

  final int id;
  final String queryText;
  final FeedbackVerdict? verdict;
  final String? comment;
  final DateTime? createdAt;

  static FeedbackItem? fromJson(dynamic json) {
    final m = jsonMap(json);
    final id = jsonInt(m?['id']);
    if (m == null || id == null) return null;
    return FeedbackItem(
      id: id,
      queryText: jsonString(m['query_text']) ?? '',
      verdict: FeedbackVerdict.fromCode(jsonString(m['verdict'])),
      comment: jsonString(m['comment']),
      createdAt: jsonDate(m['created_at']),
    );
  }
}

/// `reason` values of `POST /providers/{place_id}/reports`.
enum ReportReason {
  incorrectPhone('incorrect_phone', 'Incorrect phone number'),
  incorrectAddress('incorrect_address', 'Incorrect address'),
  permanentlyClosed('permanently_closed', 'Permanently closed'),
  incorrectCategory('incorrect_category', 'Incorrect category'),
  duplicateListing('duplicate_listing', 'Duplicate listing');

  const ReportReason(this.code, this.label);

  final String code;
  final String label;
}

/// One provider in the `POST /compare` response.
class CompareEntry {
  const CompareEntry({
    required this.placeId,
    this.pros = const [],
    this.cons = const [],
    this.unavailable = const [],
  });

  final String placeId;
  final List<String> pros;
  final List<String> cons;
  final List<String> unavailable;

  static List<String> _strings(dynamic v) => v is List
      ? v.map(jsonString).whereType<String>().toList(growable: false)
      : const [];

  static CompareEntry? fromJson(dynamic json) {
    final m = jsonMap(json);
    final id = jsonString(m?['place_id']);
    if (m == null || id == null) return null;
    return CompareEntry(
      placeId: id,
      pros: _strings(m['pros']),
      cons: _strings(m['cons']),
      unavailable: _strings(m['unavailable']),
    );
  }
}

class CompareResult {
  const CompareResult({
    this.summary,
    this.providers = const [],
    this.generatedBy,
  });

  final String? summary;
  final List<CompareEntry> providers;

  /// "llm" or "rules".
  final String? generatedBy;

  CompareEntry? entryFor(String placeId) {
    for (final e in providers) {
      if (e.placeId == placeId) return e;
    }
    return null;
  }

  factory CompareResult.fromJson(dynamic json) {
    final m = jsonMap(json) ?? const <String, dynamic>{};
    return CompareResult(
      summary: jsonString(m['summary']),
      providers: jsonMaps(
        m['providers'],
      ).map(CompareEntry.fromJson).whereType<CompareEntry>().toList(),
      generatedBy: jsonString(m['generated_by']),
    );
  }
}

/// `providers[]` item of `POST /compare`: ProviderRef fields plus the
/// facts the results showed. Null when [p] has no place_id.
Map<String, dynamic>? compareProviderJson(ProviderListing p) {
  final ref = ProviderRef.fromListing(p);
  if (ref == null) return null;
  return {
    ...ref.toJson(),
    'distance_km': p.distanceKm,
    'price_range': p.priceRange,
    'services': p.services.isEmpty ? null : p.services,
    'open_now': p.openNow,
    'community_rating': p.communityRating?.toJson(),
    'personal': p.personal?.toJson(),
  };
}
