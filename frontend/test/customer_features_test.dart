// Customer features (CONTRACT.md v1) against a fake backend: main tabs,
// favorites with rollback, results personalization, details page,
// reviews, reports, compare, My Providers and Activity.

import 'dart:convert';

import 'package:chatbotui/models/orchestration_response.dart';
import 'package:chatbotui/providers/customer_providers.dart';
import 'package:chatbotui/providers/location_provider.dart';
import 'package:chatbotui/providers/orchestration_provider.dart';
import 'package:chatbotui/screens/activity_screen.dart';
import 'package:chatbotui/screens/compare_screen.dart';
import 'package:chatbotui/screens/main_shell.dart';
import 'package:chatbotui/screens/my_providers_screen.dart';
import 'package:chatbotui/screens/results_screen.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/auth_session.dart';
import 'package:chatbotui/services/dialing_region.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/provider_actions.dart';
import 'package:chatbotui/widgets/provider_detail_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _session = StaticAuthSession(
  accessToken: 'tok',
  userId: 'user-1',
  email: 'hamza@example.com',
);

class _ShownStore implements LocationPromptStore {
  @override
  Future<bool> wasShown() async => true;
  @override
  Future<void> markShown() async {}
}

class _FixedRegion implements DialingRegionSource {
  @override
  Future<DialingRegion> read() async => DialingRegion.unknown;
}

/// Routes "METHOD /path" to canned JSON and records every request.
class FakeBackend {
  final calls = <http.Request>[];
  final routes = <String, Object Function(http.Request req)>{};
  final failing = <String, int>{};

  void on(String key, Object Function(http.Request req) body) =>
      routes[key] = body;

  List<String> get keys => [
    for (final r in calls) '${r.method} ${r.url.path.replaceFirst('/api', '')}',
  ];

  http.Client get client => MockClient((req) async {
    calls.add(req);
    final key = '${req.method} ${req.url.path.replaceFirst('/api', '')}';
    final fail = failing[key];
    if (fail != null) {
      return http.Response(jsonEncode({'detail': 'storage_unavailable'}), fail);
    }
    final handler = routes[key];
    if (handler == null) {
      return http.Response(jsonEncode({'detail': 'not_found'}), 404);
    }
    return http.Response(
      jsonEncode(handler(req)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
}

Map<String, dynamic> _provider(
  String id,
  String name, {
  Map<String, dynamic>? personal,
  Map<String, dynamic>? community,
  double? distance,
}) => {
  'place_id': id,
  'name': name,
  'address': '$name Street, Islamabad',
  'rating': 4.5,
  'rating_verified': true,
  'rating_count': 100,
  'category_label': 'Electrician',
  'distance_km': distance,
  'distance_type': distance == null ? null : 'road',
  'phone_international': '+92 51 1234567',
  'phone_dial': '+92511234567',
  'maps_url': 'https://maps.google.com/?cid=$id',
  'community_rating': community,
  'personal': personal,
};

Map<String, dynamic> _response({List<String>? forYou}) {
  final a = _provider(
    'a',
    'Ali Electric',
    distance: 2.0,
    personal: {
      'is_saved': true,
      'my_rating': 5,
      'reasons': [
        {'code': 'saved_by_you', 'text': 'Previously saved by you'},
      ],
    },
    community: {'average': 4.5, 'count': 2},
  );
  final b = _provider('b', 'Bilal Electric');
  final c = _provider('c', 'Chaudhry Power');
  return {
    'status': 'results_ready',
    'request_understanding': {
      'service_type': 'electrician',
      'category': 'home_service',
      'location': 'G-13',
    },
    'selected_provider': a,
    'top_matches': [a, b, c],
    'recommendations': {
      'best_match_id': 'a',
      'order_best': ['a', 'b', 'c'],
      'order_distance': ['a', 'b', 'c'],
      'order_rating': ['a', 'b', 'c'],
      'order_for_you': forYou,
      'attribution': 'Google',
    },
    'personalization': {
      'applied': true,
      'notes': ['Based on your previous searches for electrician'],
    },
  };
}

class _FakeOrch extends OrchestrationNotifier {
  _FakeOrch(this.initial);

  final OrchestrationState initial;

  @override
  OrchestrationState build() => initial;

  @override
  String? get lastMessage => 'electrician in G-13';
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeBackend backend,
  Widget Function(BuildContext context) home, {
  OrchestrationState? orchestration,
  AuthSession session = _session,
  TextSharer? sharer,
}) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      authSessionProvider.overrideWithValue(session),
      apiServiceProvider.overrideWithValue(
        ApiService(client: backend.client, auth: session),
      ),
      locationPromptStoreProvider.overrideWithValue(_ShownStore()),
      dialingRegionSourceProvider.overrideWithValue(_FixedRegion()),
      linkOpenerProvider.overrideWithValue((_) async => true),
      textSharerProvider.overrideWithValue(sharer ?? (_, {subject}) async {}),
      if (orchestration != null)
        orchestrationProvider.overrideWith(() => _FakeOrch(orchestration)),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
        home: Builder(builder: home),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Widget _launcher(BuildContext context, Widget page) => Scaffold(
  body: Center(
    child: TextButton(
      onPressed: () =>
          Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
      child: const Text('Open'),
    ),
  ),
);

FakeBackend _backend() {
  final b = FakeBackend();
  b.on('GET /favorites', (_) => {'items': []});
  b.on('GET /history', (_) => {'items': []});
  b.on('GET /saved-searches', (_) => {'items': []});
  b.on(
    'GET /providers/a/reviews',
    (_) => {
      'summary': {
        'average': 4.5,
        'count': 2,
        'resolved_yes': 1,
        'resolved_no': 1,
        'quality': 4.0,
        'professionalism': null,
        'punctuality': null,
        'pricing_fairness': null,
      },
      'items': [
        {
          'id': 1,
          'place_id': 'a',
          'author_name': 'sara',
          'is_mine': false,
          'overall': 4,
          'body': 'Quick and tidy',
          'verification': 'self_reported',
        },
        {
          'id': 2,
          'place_id': 'a',
          'author_name': 'hamza',
          'is_mine': true,
          'overall': 5,
          'body': 'Great',
          'verification': 'self_reported',
        },
      ],
      'my_review': {
        'id': 2,
        'place_id': 'a',
        'author_name': 'hamza',
        'is_mine': true,
        'overall': 5,
        'body': 'Great',
        'verification': 'self_reported',
      },
    },
  );
  return b;
}

void main() {
  testWidgets('MainShell shows five tabs; Explore runs the AI search', (
    tester,
  ) async {
    final backend = _backend();
    backend.on('POST /orchestrate', (_) => _response());
    await _pump(tester, backend, (_) => const MainShell(username: 'Hamza'));
    expect(tester.takeException(), isNull);
    for (final label in [
      'Home',
      'Explore',
      'My Providers',
      'Activity',
      'Profile',
    ]) {
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    // Theme and sign-out moved to Profile.
    expect(find.byTooltip('Sign out'), findsNothing);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('HA'), findsOneWidget);
    expect(find.text('hamza@example.com'), findsOneWidget);
    expect(find.text('Dark mode'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);

    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Search Electrician'));
    await tester.pumpAndSettle();
    expect(backend.keys, contains('POST /orchestrate'));
    final sent = backend.calls.lastWhere(
      (r) => r.url.path.endsWith('/orchestrate'),
    );
    expect(sent.headers['Authorization'], 'Bearer tok');
    expect(jsonDecode(sent.body)['message'], 'I need an electrician near me');
    expect(find.byType(ResultsScreen), findsOneWidget);
  });

  test('favorites toggle is optimistic and rolls back on error', () async {
    final backend = _backend();
    backend.failing['PUT /favorites/b'] = 503;
    final container = ProviderContainer(
      overrides: [
        authSessionProvider.overrideWithValue(_session),
        apiServiceProvider.overrideWithValue(
          ApiService(client: backend.client, auth: _session),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(favoritesProvider);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final notifier = container.read(favoritesProvider.notifier);
    final b = OrchestrationResponse.fromJson(_response()).topMatches![1];

    final pending = notifier.toggle(b);
    expect(notifier.isSaved(b), isTrue, reason: 'optimistic');
    final error = await pending;
    expect(error?.kind, ApiErrorKind.storageUnavailable);
    expect(notifier.isSaved(b), isFalse, reason: 'rolled back');

    backend.failing.clear();
    backend.on(
      'PUT /favorites/b',
      (_) => {'id': 5, 'place_id': 'b', 'name': 'Bilal Electric'},
    );
    expect(await notifier.toggle(b), isNull);
    expect(container.read(favoritesProvider).byId.keys, ['b']);
  });

  testWidgets('results: notes, reason chips, For you tab, feedback once', (
    tester,
  ) async {
    final backend = _backend();
    backend.on(
      'POST /recommendation-feedback',
      (_) => {'id': 1, 'verdict': 'relevant', 'created_at': ''},
    );
    backend.on('GET /recommendation-feedback', (_) => {'items': []});
    await _pump(
      tester,
      backend,
      (context) => _launcher(context, const ResultsScreen()),
      orchestration: OrchestrationState(
        response: OrchestrationResponse.fromJson(
          _response(forYou: ['b', 'a', 'c']),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(
      find.text('Based on your previous searches for electrician'),
      findsOneWidget,
    );
    expect(find.text('Previously saved by you'), findsOneWidget);
    expect(find.byKey(const ValueKey('segment-For you')), findsOneWidget);
    expect(find.byTooltip('Save this search'), findsOneWidget);
    expect(find.byKey(const ValueKey('save-a')), findsOneWidget);

    final relevant = find.byKey(const ValueKey('verdict-relevant'));
    await tester.ensureVisible(relevant);
    await tester.pumpAndSettle();
    await tester.tap(relevant);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('feedback-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feedback-thanks')), findsOneWidget);
    expect(find.byKey(const ValueKey('feedback-submit')), findsNothing);
    final posted = backend.calls.where(
      (r) =>
          r.url.path.endsWith('/recommendation-feedback') && r.method == 'POST',
    );
    expect(posted, hasLength(1));
    final body = jsonDecode(posted.single.body) as Map;
    expect(body['verdict'], 'relevant');
    expect(body['place_ids'], ['a', 'b', 'c']);
  });

  testWidgets('results: no For you tab when it equals order_best', (
    tester,
  ) async {
    await _pump(
      tester,
      _backend(),
      (context) => _launcher(context, const ResultsScreen()),
      orchestration: OrchestrationState(
        response: OrchestrationResponse.fromJson(
          _response(forYou: ['a', 'b', 'c']),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('segment-For you')), findsNothing);
  });

  testWidgets('details page: Google and community sections, report', (
    tester,
  ) async {
    final backend = _backend();
    backend.on('POST /providers/a/reports', (_) => {'id': 1, 'status': 'open'});
    String? shared;
    final a = OrchestrationResponse.fromJson(_response()).selectedProvider!;
    await _pump(
      tester,
      backend,
      (context) => _launcher(context, ProviderDetailsView(provider: a)),
      sharer: (text, {subject}) async => shared = text,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('From Google'), findsOneWidget);
    expect(find.text('Servis AI community'), findsOneWidget);
    expect(find.text('Self-reported'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('review-you')), findsOneWidget);
    expect(find.text('Problem resolved: 1 yes, 1 no'), findsOneWidget);
    expect(find.text('Edit review'), findsOneWidget);
    expect(find.byKey(const ValueKey('my-review-delete')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('detail-share')));
    await tester.pumpAndSettle();
    expect(shared, contains('Ali Electric'));
    expect(shared, contains('Phone: +92 51 1234567'));
    expect(shared, isNot(contains('null')));

    final report = find.byKey(const ValueKey('detail-report'));
    await tester.ensureVisible(report);
    await tester.pumpAndSettle();
    await tester.tap(report);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Permanently closed'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('report-submit')));
    await tester.pumpAndSettle();
    final sent = backend.calls.singleWhere(
      (r) => r.url.path.endsWith('/reports'),
    );
    expect(jsonDecode(sent.body)['reason'], 'permanently_closed');
    expect(find.text('Thanks. We received your report.'), findsOneWidget);
  });

  testWidgets('compare: table shows Not available and survives API failure', (
    tester,
  ) async {
    final backend = _backend();
    backend.failing['POST /compare'] = 503;
    final r = OrchestrationResponse.fromJson(_response());
    await _pump(
      tester,
      backend,
      (context) => _launcher(
        context,
        CompareScreen(providers: [r.topMatches![0], r.topMatches![1]]),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Ali Electric'), findsOneWidget);
    expect(find.text('Not available'), findsWidgets);
    expect(find.text('Summary unavailable'), findsOneWidget);
  });

  testWidgets('My Providers: notes PATCH and category filter', (tester) async {
    final backend = _backend();
    backend.on(
      'GET /favorites',
      (_) => {
        'items': [
          {
            'id': 1,
            'place_id': 'a',
            'name': 'Ali Electric',
            'category_label': 'Electrician',
            'external_rating': 4.6,
            'external_rating_count': 120,
            'notes': '',
            'my_rating': 4,
            'community_rating': {'average': 4.3, 'count': 3},
          },
          {
            'id': 2,
            'place_id': 'p',
            'name': 'Pipe Pros',
            'category_label': 'Plumber',
            'notes': 'Call after 5',
            'community_rating': {'average': null, 'count': 0},
          },
        ],
      },
    );
    backend.on(
      'PATCH /favorites/a',
      (req) => {
        'id': 1,
        'place_id': 'a',
        'name': 'Ali Electric',
        'category_label': 'Electrician',
        'notes': jsonDecode(req.body)['notes'],
      },
    );
    await _pump(tester, backend, (_) => const MyProvidersScreen());
    expect(tester.takeException(), isNull);
    expect(find.text('Ali Electric'), findsOneWidget);
    expect(find.text('Pipe Pros'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filter-Plumber')));
    await tester.pumpAndSettle();
    expect(find.text('Ali Electric'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filter-all')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('notes-a')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('notes-field')),
      'Ask Ali',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final patch = backend.calls.singleWhere((r) => r.method == 'PATCH');
    expect(jsonDecode(patch.body), {'notes': 'Ask Ali'});
    expect(find.text('Ask Ali'), findsOneWidget);
  });

  testWidgets('Activity: clear history asks first', (tester) async {
    final backend = _backend();
    backend.on(
      'GET /history',
      (_) => {
        'items': [
          {
            'id': 7,
            'query_text': 'plumber F-8',
            'location_text': 'F-8, Islamabad',
            'status': 'results_ready',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        ],
      },
    );
    backend.on('DELETE /history', (_) => {'deleted': 1});
    await _pump(tester, backend, (_) => const ActivityScreen());
    expect(find.text('plumber F-8'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('history-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear all').last);
    await tester.pumpAndSettle();
    expect(backend.keys, contains('DELETE /history'));
    expect(find.text('No searches yet'), findsOneWidget);
  });

  testWidgets('signed out: tabs show Sign in required', (tester) async {
    await _pump(
      tester,
      _backend(),
      (_) => const MyProvidersScreen(),
      session: const StaticAuthSession(),
    );
    expect(find.text('Sign in required'), findsOneWidget);
  });

  testWidgets('server unreachable shows Could not reach server', (
    tester,
  ) async {
    final backend = FakeBackend();
    final offline = ApiService(
      client: MockClient((_) async => throw http.ClientException('down')),
      auth: _session,
    );
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authSessionProvider.overrideWithValue(_session),
          apiServiceProvider.overrideWithValue(offline),
        ],
        child: MaterialApp(
          theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
          home: const ActivityScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(backend.calls, isEmpty);
    expect(find.text('Could not reach server'), findsOneWidget);
  });
}
