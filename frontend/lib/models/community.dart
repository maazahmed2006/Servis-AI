/// Servis AI community and personal fields (CONTRACT.md v1). Every parser
/// is lenient: missing or malformed values become null so older responses
/// still parse.
library;

String? jsonString(dynamic v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;
int? jsonInt(dynamic v) => v is num ? v.round() : null;
double? jsonDouble(dynamic v) => v is num ? v.toDouble() : null;
bool? jsonBool(dynamic v) => v is bool ? v : null;
DateTime? jsonDate(dynamic v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

Map<String, dynamic>? jsonMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : null;

List<Map<String, dynamic>> jsonMaps(dynamic v) => v is List
    ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
    : const [];

/// `CommunityRating`: average is null when count is 0.
class CommunityRating {
  const CommunityRating({this.average, this.count = 0});

  final double? average;
  final int count;

  bool get hasRatings => count > 0 && average != null;

  static CommunityRating? fromJson(dynamic json) {
    final m = jsonMap(json);
    if (m == null) return null;
    return CommunityRating(
      average: jsonDouble(m['average']),
      count: jsonInt(m['count']) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {'average': average, 'count': count};
}

class PersonalReason {
  const PersonalReason({required this.code, required this.text});

  final String code;
  final String text;
}

/// `personal` on a provider: only present with a valid token.
class PersonalInfo {
  const PersonalInfo({
    this.isSaved = false,
    this.myRating,
    this.reasons = const [],
  });

  final bool isSaved;
  final int? myRating;
  final List<PersonalReason> reasons;

  static PersonalInfo? fromJson(dynamic json) {
    final m = jsonMap(json);
    if (m == null) return null;
    final reasons = <PersonalReason>[];
    for (final r in jsonMaps(m['reasons'])) {
      final text = jsonString(r['text']);
      if (text != null) {
        reasons.add(
          PersonalReason(code: jsonString(r['code']) ?? '', text: text),
        );
      }
    }
    return PersonalInfo(
      isSaved: m['is_saved'] == true,
      myRating: jsonInt(m['my_rating']),
      reasons: reasons,
    );
  }

  Map<String, dynamic> toJson() => {
    'is_saved': isSaved,
    'my_rating': myRating,
    'reasons': [
      for (final r in reasons) {'code': r.code, 'text': r.text},
    ],
  };
}

/// Top-level `personalization` in /orchestrate.
class Personalization {
  const Personalization({this.applied = false, this.notes = const []});

  final bool applied;
  final List<String> notes;

  static Personalization? fromJson(dynamic json) {
    final m = jsonMap(json);
    if (m == null) return null;
    final notes = m['notes'] is List
        ? (m['notes'] as List)
              .map(jsonString)
              .whereType<String>()
              .toList(growable: false)
        : const <String>[];
    return Personalization(applied: m['applied'] == true, notes: notes);
  }
}
