// Community reviews on the provider details page: every item from
// GET /providers/{place_id}/reviews is shown, the viewer's own review is
// marked "You" and editable, and the list reloads after posting.

import 'dart:convert';

import 'package:chatbotui/models/customer.dart';
import 'package:chatbotui/models/provider.dart';
import 'package:chatbotui/providers/orchestration_provider.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/auth_session.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/provider_detail_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _viewer = StaticAuthSession(accessToken: 'tok', userId: 'user-1');

Map<String, dynamic> _review(
  int id,
  String author, {
  bool mine = false,
  int overall = 4,
  String body = '',
  Map<String, dynamic> extra = const {},
}) => {
  'id': id,
  'place_id': 'p1',
  'provider_name': 'Ali Electric',
  'author_name': author,
  'is_mine': mine,
  'overall': overall,
  'quality': null,
  'professionalism': null,
  'punctuality': null,
  'pricing_fairness': null,
  'problem_resolved': null,
  'body': body,
  'verification': 'self_reported',
  'created_at': '2026-05-01T10:00:00Z',
  'updated_at': '2026-05-01T10:00:00Z',
  ...extra,
};

Map<String, dynamic> _payload({
  required List<Map<String, dynamic>> items,
  Map<String, dynamic>? mine,
}) => {
  'summary': {
    'average': 4.0,
    'count': items.length,
    'resolved_yes': 1,
    'resolved_no': 0,
    'quality': 5.0,
    'professionalism': null,
    'punctuality': 4.0,
    'pricing_fairness': null,
  },
  'items': items,
  'my_review': mine,
};

ProviderListing _provider() => TopMatch.fromJson({
  'place_id': 'p1',
  'name': 'Ali Electric',
  'category_label': 'Electrician',
});

Future<List<http.Request>> _pump(
  WidgetTester tester,
  Object Function(int call) reviews, {
  AuthSession session = _viewer,
}) async {
  tester.view.physicalSize = const Size(420, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final calls = <http.Request>[];
  var reviewCalls = 0;
  final client = MockClient((req) async {
    calls.add(req);
    final path = req.url.path.replaceFirst('/api', '');
    Object body;
    if (path == '/providers/p1/reviews') {
      body = reviews(reviewCalls++);
    } else if (path == '/favorites') {
      body = {'items': []};
    } else {
      return http.Response(jsonEncode({'detail': 'not_found'}), 404);
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authSessionProvider.overrideWithValue(session),
        apiServiceProvider.overrideWithValue(
          ApiService(client: client, auth: session),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
        home: ProviderDetailsView(provider: _provider()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  testWidgets('shows reviews from two other authors plus my own, mine '
      'marked You and editable', (tester) async {
    final mine = _review(3, 'hamza', mine: true, overall: 5, body: 'Mine');
    await _pump(
      tester,
      (_) => _payload(
        items: [
          _review(
            1,
            'sara',
            body: 'Quick and tidy',
            extra: {'quality': 5, 'punctuality': 4, 'problem_resolved': true},
          ),
          mine,
          _review(2, 'bilal', overall: 3, body: 'Came late'),
        ],
        mine: mine,
      ),
    );
    expect(tester.takeException(), isNull);

    expect(find.text('sara'), findsOneWidget);
    expect(find.text('bilal'), findsOneWidget);
    expect(find.text('hamza'), findsOneWidget);
    expect(find.text('Quick and tidy'), findsOneWidget);
    expect(find.text('Came late'), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget);
    // Sub-scores are separate items in a Wrap, without separator dots.
    for (final s in ['Problem resolved', 'Quality 5/5', 'Punctuality 4/5']) {
      expect(find.text(s), findsOneWidget);
    }
    // One tile per review (my_review is not shown twice).
    expect(find.text('Self-reported'), findsNWidgets(3));
    expect(find.byKey(const ValueKey('review-you')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-review-edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-review-delete')), findsOneWidget);
    expect(find.text('Edit review'), findsOneWidget);

    // "You" sits on my own tile, not on anyone else's.
    final myTile = find.ancestor(
      of: find.text('hamza'),
      matching: find.byType(ReviewTile),
    );
    expect(
      find.descendant(of: myTile, matching: find.text('You')),
      findsOneWidget,
    );
  });

  testWidgets('other people\'s reviews show when I have not reviewed', (
    tester,
  ) async {
    await _pump(
      tester,
      (_) => _payload(
        items: [
          _review(1, 'sara', body: 'Good work'),
          _review(2, 'bilal', body: 'Fair price'),
        ],
      ),
    );
    expect(find.text('sara'), findsOneWidget);
    expect(find.text('bilal'), findsOneWidget);
    expect(find.text('Self-reported'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('review-you')), findsNothing);
    expect(find.byKey(const ValueKey('my-review-edit')), findsNothing);
    expect(find.text('Write a review'), findsOneWidget);
  });

  testWidgets('my_review missing from items is still shown once', (
    tester,
  ) async {
    await _pump(
      tester,
      (_) => _payload(
        items: [_review(1, 'sara')],
        mine: _review(9, 'hamza', mine: true),
      ),
    );
    expect(find.text('sara'), findsOneWidget);
    expect(find.text('hamza'), findsOneWidget);
    expect(find.text('Self-reported'), findsNWidgets(2));
  });

  testWidgets('pull to refresh reloads the reviews', (tester) async {
    final calls = await _pump(
      tester,
      (n) => _payload(
        items: [
          _review(1, 'sara'),
          if (n > 0) _review(2, 'bilal', body: 'New one'),
        ],
      ),
    );
    expect(find.text('bilal'), findsNothing);
    // The pull must pass a share of the (tall) test viewport to arm.
    // The name is also the app bar title now; fling the one in the list.
    await tester.fling(
      find.text('Ali Electric').last,
      const Offset(0, 1500),
      1000,
    );
    await tester.pump();
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(
      calls.where((r) => r.url.path.endsWith('/providers/p1/reviews')),
      hasLength(2),
    );
    expect(find.text('bilal'), findsOneWidget);
    expect(find.text('New one'), findsOneWidget);
  });

  test('reviewsForDisplay keeps every item and puts mine first', () {
    final data = ProviderReviews.fromJson(
      _payload(
        items: [
          _review(1, 'sara'),
          _review(2, 'hamza', mine: true),
          _review(3, 'bilal'),
        ],
        mine: _review(2, 'hamza', mine: true),
      ),
    );
    expect(reviewsForDisplay(data).map((r) => r.authorName), [
      'hamza',
      'sara',
      'bilal',
    ]);
  });
}
