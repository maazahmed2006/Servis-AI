/// Result orderings sent with Google Places responses
/// (`recommendations` in POST /api/orchestrate). Null on older responses.
class Recommendations {
  final String? bestMatchId;
  final String? bestMatchReason;

  /// place_ids, best first. Same order as `top_matches`.
  final List<String> orderBest;

  /// place_ids, nearest first.
  final List<String> orderDistance;

  /// place_ids, highest rated first.
  final List<String> orderRating;

  /// Personal order (signed-in requests only): place_ids from order_best,
  /// saved / well-rated first. Null without a token or on older responses.
  final List<String>? orderForYou;

  /// Data provider to credit, e.g. "Google".
  final String? attribution;

  const Recommendations({
    this.bestMatchId,
    this.bestMatchReason,
    this.orderBest = const [],
    this.orderDistance = const [],
    this.orderRating = const [],
    this.attribution,
    this.orderForYou,
  });

  static String? _string(dynamic v) =>
      v is String && v.trim().isNotEmpty ? v : null;

  static List<String> _ids(dynamic v) => v is List
      ? v
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .toList(growable: false)
      : const [];

  factory Recommendations.fromJson(Map<String, dynamic> json) {
    return Recommendations(
      bestMatchId: _string(json['best_match_id']),
      bestMatchReason: _string(json['best_match_reason']),
      orderBest: _ids(json['order_best']),
      orderDistance: _ids(json['order_distance']),
      orderRating: _ids(json['order_rating']),
      attribution: _string(json['attribution']),
      orderForYou: json['order_for_you'] is List
          ? _ids(json['order_for_you'])
          : null,
    );
  }
}
