// ApiService against CONTRACT.md v1: auth header, user id, typed parsing
// and error mapping. Uses MockClient; no network.

import 'dart:convert';

import 'package:chatbotui/models/customer.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/auth_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _signedIn = StaticAuthSession(accessToken: 'tok-123', userId: 'user-1');

ApiService _api(
  Future<http.Response> Function(http.Request req) handler, {
  AuthSession auth = _signedIn,
}) => ApiService(client: MockClient(handler), auth: auth);

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('orchestrate sends the bearer token and the real user id', () async {
    late http.Request sent;
    final api = _api((req) async {
      sent = req;
      return _json({
        'status': 'ok',
        'personalization': {
          'applied': true,
          'notes': ['Based on your previous searches for electrician'],
        },
        'recommendations': {
          'order_best': ['a', 'b'],
          'order_for_you': ['b', 'a'],
        },
        'top_matches': [
          {
            'name': 'A',
            'place_id': 'a',
            'community_rating': {'average': 4.5, 'count': 2},
            'personal': {
              'is_saved': true,
              'my_rating': 5,
              'reasons': [
                {'code': 'saved_by_you', 'text': 'Previously saved by you'},
              ],
            },
          },
          {'name': 'B', 'place_id': 'b'},
        ],
      });
    });

    final r = await api.orchestrate('electrician G-13');
    expect(sent.headers['Authorization'], 'Bearer tok-123');
    final body = jsonDecode(sent.body) as Map;
    expect(body['user_id'], 'user-1');
    expect(body['message'], 'electrician G-13');

    expect(r.personalization!.notes.single, contains('previous searches'));
    expect(r.recommendations!.orderForYou, ['b', 'a']);
    final a = r.topMatches!.first;
    expect(a.communityRating!.average, 4.5);
    expect(a.personal!.isSaved, isTrue);
    expect(a.personal!.reasons.single.text, 'Previously saved by you');
    final b = r.topMatches!.last;
    expect(b.communityRating, isNull);
    expect(b.personal, isNull);
  });

  test('signed out: no token and no user id are sent', () async {
    late http.Request sent;
    final api = _api((req) async {
      sent = req;
      return _json({'status': 'ok'});
    }, auth: const StaticAuthSession());
    final r = await api.orchestrate('gym');
    expect(sent.headers.containsKey('Authorization'), isFalse);
    expect((jsonDecode(sent.body) as Map).containsKey('user_id'), isFalse);
    expect(r.personalization, isNull);
    expect(r.recommendations, isNull);
  });

  test('favorites: list, put with ProviderRef, patch, delete', () async {
    final calls = <String>[];
    final fav = {
      'id': 1,
      'place_id': 'ChIJ/x',
      'name': 'Ali Electric',
      'external_rating': 4.6,
      'external_rating_count': 120,
      'notes': 'good',
      'my_rating': 4,
      'community_rating': {'average': null, 'count': 0},
    };
    final api = _api((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.method == 'PUT') {
        final b = jsonDecode(req.body) as Map;
        expect((b['provider'] as Map)['place_id'], 'ChIJ/x');
        expect(b.containsKey('notes'), isFalse);
      }
      if (req.method == 'DELETE') return _json({'deleted': true});
      if (req.method == 'GET') {
        return _json({
          'items': [fav],
        });
      }
      return _json(fav);
    });

    final list = await api.getFavorites();
    expect(list.single.myRating, 4);
    expect(list.single.communityRating!.hasRatings, isFalse);
    await api.putFavorite(
      const ProviderRef(placeId: 'ChIJ/x', name: 'Ali Electric'),
    );
    await api.patchFavoriteNotes('ChIJ/x', 'n');
    await api.deleteFavorite('ChIJ/x');
    expect(calls, [
      'GET /api/favorites',
      'PUT /api/favorites/ChIJ%2Fx',
      'PATCH /api/favorites/ChIJ%2Fx',
      'DELETE /api/favorites/ChIJ%2Fx',
    ]);
  });

  test('reviews parse summary, items and my_review', () async {
    final api = _api(
      (req) async => _json({
        'summary': {
          'average': 4.3,
          'count': 3,
          'resolved_yes': 2,
          'resolved_no': 1,
          'quality': 4.0,
          'professionalism': null,
          'punctuality': null,
          'pricing_fairness': null,
        },
        'items': [
          {
            'id': 9,
            'place_id': 'p',
            'author_name': 'hamza',
            'is_mine': true,
            'overall': 5,
            'problem_resolved': true,
            'body': 'Fixed it',
            'verification': 'self_reported',
          },
        ],
        'my_review': {'id': 9, 'place_id': 'p', 'overall': 5, 'is_mine': true},
      }),
    );
    final r = await api.getProviderReviews('p');
    expect(r.summary.count, 3);
    expect(r.summary.professionalism, isNull);
    expect(r.items.single.verification, 'self_reported');
    expect(r.myReview!.overall, 5);
  });

  test('401 auth_required maps to ApiErrorKind.authRequired', () async {
    final api = _api((req) async => _json({'detail': 'auth_required'}, 401));
    await expectLater(
      api.getHistory(),
      throwsA(isA<ApiException>().having((e) => e.isAuth, 'isAuth', isTrue)),
    );
  });

  test('connection failure maps to a network error', () async {
    final api = _api((req) async => throw http.ClientException('refused'));
    await expectLater(
      api.getSavedSearches(),
      throwsA(
        isA<ApiException>().having((e) => e.isOffline, 'isOffline', isTrue),
      ),
    );
  });

  test('history, feedback and report request bodies', () async {
    final bodies = <String, dynamic>{};
    final api = _api((req) async {
      bodies['${req.method} ${req.url.path}'] = req.body.isEmpty
          ? null
          : jsonDecode(req.body);
      if (req.url.path.endsWith('/history') && req.method == 'DELETE') {
        return _json({'deleted': 3});
      }
      return _json({'id': 1, 'status': 'open', 'verdict': 'relevant'});
    });
    expect(await api.clearHistory(), 3);
    await api.submitRecommendationFeedback(
      queryText: 'q',
      verdict: FeedbackVerdict.partlyRelevant,
      placeIds: const ['a'],
    );
    await api.reportProvider(
      const ProviderRef(placeId: 'p', name: 'P'),
      ReportReason.permanentlyClosed,
    );
    expect(
      (bodies['POST /api/recommendation-feedback'] as Map)['verdict'],
      'partly_relevant',
    );
    expect(
      (bodies['POST /api/providers/p/reports'] as Map)['reason'],
      'permanently_closed',
    );
  });
}
