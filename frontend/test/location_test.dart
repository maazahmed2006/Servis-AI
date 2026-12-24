// "Use my current location": first-launch explanation, the checkbox, the
// request payload in cases A-E, and the location clarification / results
// texts. Uses a fake location service, a fake first-launch flag store, a
// fixed SIM / network / locale source and a MockClient for the HTTP body.

import 'dart:convert';

import 'package:chatbotui/providers/location_provider.dart';
import 'package:chatbotui/providers/orchestration_provider.dart';
import 'package:chatbotui/screens/request_screen.dart';
import 'package:chatbotui/screens/results_screen.dart';
import 'package:chatbotui/services/api_service.dart';
import 'package:chatbotui/services/dialing_region.dart';
import 'package:chatbotui/services/location_service.dart';
import 'package:chatbotui/themepage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeLocationService implements LocationService {
  FakeLocationService({
    this.access = LocationAccess.granted,
    this.afterRequest,
    this.position,
  });

  LocationAccess access;

  /// Access after the OS prompt; null keeps [access].
  LocationAccess? afterRequest;
  DevicePosition? position;

  int requests = 0;
  int positionCalls = 0;
  int appSettings = 0;
  int locationSettings = 0;

  @override
  Future<LocationAccess> checkAccess() async => access;

  @override
  Future<LocationAccess> requestPermission() async {
    requests++;
    if (afterRequest != null) access = afterRequest!;
    return access;
  }

  @override
  Future<DevicePosition?> currentPosition() async {
    positionCalls++;
    return access == LocationAccess.granted ? position : null;
  }

  @override
  Future<bool> openAppSettings() async {
    appSettings++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    locationSettings++;
    return true;
  }
}

class FakePromptStore implements LocationPromptStore {
  FakePromptStore({this.shown = true});

  bool shown;
  int marks = 0;

  @override
  Future<bool> wasShown() async => shown;

  @override
  Future<void> markShown() async {
    marks++;
    shown = true;
  }
}

class FixedRegion implements DialingRegionSource {
  const FixedRegion(this.region);

  final DialingRegion region;

  @override
  Future<DialingRegion> read() async => region;
}

DevicePosition _islamabad() => DevicePosition(
  lat: 33.6844,
  lng: 73.0479,
  accuracyM: 12.4,
  timestamp: DateTime.now(),
);

const _clarification = {
  'status': 'clarification_needed',
  'request_understanding': {
    'service_type': 'plumber',
    'clarification_question': 'Which area are you in?',
    'clarification_reason': 'location_missing',
  },
};

const _results = {
  'status': 'results_ready',
  'request_understanding': {
    'search_item': 'plumber',
    'location_source': 'current_location',
    'prompt_location': 'F-8',
    'resolved_location': {
      'label': 'Your current location',
      'country_code': 'PK',
    },
  },
  'selected_provider': {
    'name': 'Test Plumbing',
    'address': 'Street 1, Islamabad',
  },
};

class _Harness {
  _Harness({
    FakeLocationService? location,
    FakePromptStore? store,
    this.region = const DialingRegion(
      simCountry: 'PK',
      networkCountry: 'PK',
      localeCountry: 'GB',
    ),
    List<Map<String, dynamic>>? responses,
  }) : location = location ?? FakeLocationService(),
       store = store ?? FakePromptStore(),
       responses = responses ?? [_clarification];

  final FakeLocationService location;
  final FakePromptStore store;
  final DialingRegion region;

  /// Answers in order; the last one repeats.
  final List<Map<String, dynamic>> responses;

  /// Every POST /orchestrate body sent.
  final bodies = <Map<String, dynamic>>[];

  late final ProviderContainer container;

  ApiService _api() => ApiService(
    client: MockClient((req) async {
      expect(req.url.path, endsWith('/orchestrate'));
      bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      final i = (bodies.length - 1).clamp(0, responses.length - 1);
      return http.Response(jsonEncode(responses[i]), 200);
    }),
  );

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    container = ProviderContainer(
      overrides: [
        apiServiceProvider.overrideWithValue(_api()),
        locationServiceProvider.overrideWithValue(location),
        locationPromptStoreProvider.overrideWithValue(store),
        dialingRegionSourceProvider.overrideWithValue(FixedRegion(region)),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpRequest(WidgetTester tester) =>
      pump(tester, const RequestScreen(username: 'Ayesha'));
}

final _checkbox = find.byKey(const ValueKey('use-current-location'));

bool _checked(WidgetTester tester) => tester.widget<Checkbox>(_checkbox).value!;

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
}

Future<void> _send(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('prompt-send-button')));
  await tester.tap(find.byKey(const ValueKey('prompt-send-button')));
  await tester.pumpAndSettle();
}

Future<void> _tick(WidgetTester tester) async {
  // The greeting is part of the headline now, so the checkbox can sit below
  // the 800x600 test viewport.
  await tester.ensureVisible(_checkbox);
  await tester.tap(_checkbox);
  await tester.pumpAndSettle();
}

bool _promptFocused(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

void main() {
  group('checkbox and payload', () {
    testWidgets('checkbox is unchecked by default, no pill', (tester) async {
      final h = _Harness();
      await h.pumpRequest(tester);
      expect(find.text('Use my current location'), findsOneWidget);
      expect(_checked(tester), isFalse);
      expect(find.byKey(const ValueKey('current-location-pill')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Case A: unticked sends use_current_location false and no '
        'coordinates', (tester) async {
      final h = _Harness();
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber chahiye F-8 Islamabad');
      await _send(tester);

      final body = h.bodies.single;
      expect(body['message'], 'Plumber chahiye F-8 Islamabad');
      expect(body['use_current_location'], isFalse);
      expect(body.containsKey('current_location'), isFalse);
      expect(body['region_hint'], 'PK');
      expect(body['region_hint_source'], 'sim');
      expect(h.location.positionCalls, 0);
      expect(h.location.requests, 0);
    });

    testWidgets('Case B/C: ticked + granted sends coordinates even when the '
        'prompt has a location', (tester) async {
      final h = _Harness(location: FakeLocationService(position: _islamabad()));
      await h.pumpRequest(tester);
      await _tick(tester);
      expect(_checked(tester), isTrue);
      expect(find.text('Using your current location (±12 m)'), findsOneWidget);

      await _type(tester, 'Plumber chahiye F-8 Islamabad');
      await _send(tester);

      final body = h.bodies.single;
      expect(body['use_current_location'], isTrue);
      expect(body['current_location'], {
        'lat': 33.6844,
        'lng': 73.0479,
        'accuracy_m': 12.4,
      });
      expect(body['message'], 'Plumber chahiye F-8 Islamabad');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Case E: ticked + denied shows the dialog and sends nothing; '
        '"Enter location manually" unticks and focuses the prompt', (
      tester,
    ) async {
      final h = _Harness(
        location: FakeLocationService(access: LocationAccess.denied),
      );
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber chahiye');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await _send(tester);

      expect(find.text('Location needed for this option'), findsOneWidget);
      expect(find.text('Enable location'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(h.bodies, isEmpty);

      await tester.tap(find.text('Enter location manually'));
      await tester.pumpAndSettle();
      expect(find.text('Location needed for this option'), findsNothing);
      expect(_checked(tester), isFalse);
      expect(_promptFocused(tester), isTrue);
      expect(h.bodies, isEmpty);
      expect(find.byType(ResultsScreen), findsNothing);
    });

    testWidgets('Case E: "Enable location" asks again and continues the '
        'search once granted', (tester) async {
      final h = _Harness(
        location: FakeLocationService(
          access: LocationAccess.denied,
          afterRequest: LocationAccess.granted,
          position: _islamabad(),
        ),
      );
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);
      expect(h.bodies, isEmpty);

      await tester.tap(find.text('Enable location'));
      await tester.pumpAndSettle();
      expect(h.location.requests, 1);
      expect(h.bodies.single['use_current_location'], isTrue);
      expect(h.bodies.single['current_location'], isA<Map>());
    });

    testWidgets('Case E: permanently denied opens app settings, services off '
        'opens location settings; nothing is sent', (tester) async {
      final h = _Harness(
        location: FakeLocationService(access: LocationAccess.deniedForever),
      );
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);
      await tester.tap(find.text('Enable location'));
      await tester.pumpAndSettle();
      expect(h.location.appSettings, 1);
      expect(h.location.requests, 0);

      h.location.access = LocationAccess.servicesOff;
      await _send(tester);
      expect(find.textContaining('switched off'), findsOneWidget);
      await tester.tap(find.text('Enable location'));
      await tester.pumpAndSettle();
      expect(h.location.locationSettings, 1);
      expect(h.bodies, isEmpty);
    });

    testWidgets('Case E: granted but no position; Cancel sends nothing', (
      tester,
    ) async {
      final h = _Harness(location: FakeLocationService());
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);
      expect(find.textContaining("couldn't get your current"), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(h.bodies, isEmpty);
      expect(_checked(tester), isTrue);
    });

    testWidgets('region_hint falls back to network, then locale', (
      tester,
    ) async {
      final h = _Harness(
        region: const DialingRegion(networkCountry: 'AE', localeCountry: 'GB'),
      );
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber');
      await _send(tester);
      expect(h.bodies.single['region_hint'], 'AE');
      expect(h.bodies.single['region_hint_source'], 'network');
    });

    testWidgets('unknown region sends null region_hint', (tester) async {
      final h = _Harness(region: DialingRegion.unknown);
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber');
      await _send(tester);
      expect(h.bodies.single['region_hint'], isNull);
      expect(h.bodies.single['region_hint_source'], isNull);
    });
  });

  group('first-launch explanation', () {
    testWidgets('shown once; "Not now" keeps the app usable', (tester) async {
      final h = _Harness(
        store: FakePromptStore(shown: false),
        location: FakeLocationService(access: LocationAccess.denied),
      );
      await h.pumpRequest(tester);
      expect(find.text('Find providers near you'), findsOneWidget);
      expect(h.store.marks, 1);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Find providers near you'), findsNothing);
      expect(h.location.requests, 0);

      await _type(tester, 'Plumber chahiye F-8');
      await _send(tester);
      expect(h.bodies.single['use_current_location'], isFalse);
    });

    testWidgets('not shown again once the flag is set', (tester) async {
      final h = _Harness(
        store: FakePromptStore(shown: true),
        location: FakeLocationService(access: LocationAccess.denied),
      );
      await h.pumpRequest(tester);
      expect(find.text('Find providers near you'), findsNothing);
      expect(h.store.marks, 0);
    });

    testWidgets('"Allow" triggers the OS permission request', (tester) async {
      final h = _Harness(
        store: FakePromptStore(shown: false),
        location: FakeLocationService(
          access: LocationAccess.denied,
          afterRequest: LocationAccess.granted,
        ),
      );
      await h.pumpRequest(tester);
      await tester.tap(find.text('Allow'));
      await tester.pumpAndSettle();
      expect(h.location.requests, 1);
      expect(
        h.container.read(deviceLocationProvider).access,
        LocationAccess.granted,
      );
      // The per-search choice is separate and stays unticked.
      expect(h.container.read(useCurrentLocationProvider), isFalse);
    });

    testWidgets('skipped when permission is already granted', (tester) async {
      final h = _Harness(store: FakePromptStore(shown: false));
      await h.pumpRequest(tester);
      expect(find.text('Find providers near you'), findsNothing);
      expect(h.store.marks, 1);
    });
  });

  group('results and clarification', () {
    testWidgets('location_missing offers "Use my current location", which '
        'resends the same prompt with coordinates', (tester) async {
      final h = _Harness(
        location: FakeLocationService(position: _islamabad()),
        responses: [_clarification, _results],
      );
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);

      expect(find.text('Which area are you in?'), findsOneWidget);
      final action = find.byKey(
        const ValueKey('clarification-use-current-location'),
      );
      expect(action, findsOneWidget);
      expect(find.text('Type a location'), findsOneWidget);

      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(h.bodies, hasLength(2));
      expect(h.bodies[1]['message'], 'Plumber chahiye');
      expect(h.bodies[1]['use_current_location'], isTrue);
      expect(h.bodies[1]['current_location']['lat'], 33.6844);
      expect(h.container.read(useCurrentLocationProvider), isTrue);
      expect(find.text('Searching near your current location'), findsOneWidget);
    });

    testWidgets('location_missing + denied: dialog, no resend; "Enter '
        'location manually" returns to a focused prompt', (tester) async {
      final h = _Harness(
        location: FakeLocationService(access: LocationAccess.denied),
      );
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);
      await tester.tap(
        find.byKey(const ValueKey('clarification-use-current-location')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Location needed for this option'), findsOneWidget);
      await tester.tap(find.text('Enter location manually'));
      await tester.pumpAndSettle();

      expect(h.bodies, hasLength(1));
      expect(find.byType(ResultsScreen), findsNothing);
      expect(_checked(tester), isFalse);
      expect(_promptFocused(tester), isTrue);
    });

    testWidgets('reason at the top level is read too', (tester) async {
      final h = _Harness(
        responses: [
          {
            'status': 'clarification_needed',
            'clarification_reason': 'location_missing',
            'request_understanding': {'clarification_question': 'Where?'},
          },
        ],
      );
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber chahiye');
      await _send(tester);
      expect(
        find.byKey(const ValueKey('clarification-use-current-location')),
        findsOneWidget,
      );
    });

    testWidgets('location_ambiguous shows the question and lets the user '
        'retype', (tester) async {
      final h = _Harness(
        responses: [
          {
            'status': 'clarification_needed',
            'request_understanding': {
              'clarification_question': 'Which Bahria Town do you mean?',
              'clarification_reason': 'location_ambiguous',
            },
          },
        ],
      );
      await h.pumpRequest(tester);
      await _type(tester, 'Plumber Bahria Town');
      await _send(tester);
      expect(find.text('Which Bahria Town do you mean?'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('clarification-use-current-location')),
        findsNothing,
      );
      await tester.tap(find.text('Edit request'));
      await tester.pumpAndSettle();
      expect(find.byType(ResultsScreen), findsNothing);
      expect(_promptFocused(tester), isTrue);
    });

    testWidgets('current_location_unavailable opens the Case E dialog', (
      tester,
    ) async {
      final h = _Harness(
        location: FakeLocationService(position: _islamabad()),
        responses: [
          {
            'status': 'clarification_needed',
            'request_understanding': {
              'clarification_reason': 'current_location_unavailable',
            },
          },
        ],
      );
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber');
      await _send(tester);
      expect(find.text('Location needed for this option'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(h.bodies, hasLength(1));
      expect(find.text('Location needed for this option'), findsNothing);
    });

    testWidgets('results show the override text for current_location with '
        'prompt_location', (tester) async {
      final h = _Harness(
        location: FakeLocationService(position: _islamabad()),
        responses: [_results],
      );
      await h.pumpRequest(tester);
      await _tick(tester);
      await _type(tester, 'Plumber chahiye F-8');
      await _send(tester);

      expect(find.text('Plumber near you'), findsOneWidget);
      expect(find.text('Searching near your current location'), findsOneWidget);
      expect(
        find.text('Used your current location instead of "F-8"'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
