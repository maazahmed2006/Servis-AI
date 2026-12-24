// Widget tests for the results screen. Each case pumps a canned
// /api/orchestrate response at phone width in light and dark mode, checks
// the consumer-facing content, and fails on layout exceptions or on any
// developer wording (data sources, pipeline, scores) reaching the screen.

import 'package:chatbotui/models/orchestration_response.dart';
import 'package:chatbotui/providers/orchestration_provider.dart';
import 'package:chatbotui/screens/results_screen.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/provider_actions.dart';
import 'package:chatbotui/widgets/provider_detail_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _phone = Size(360, 780);

/// The only data-source wording allowed on screen (Google's terms).
const _attribution = 'Ratings and business details from Google';

/// Words that must never be visible on the results screen.
final _forbidden = RegExp(
  r'geoapify|openstreetmap|pipeline|data source|matching score|'
  r'\bagents?\b|\bapis?\b|confidence|fallback|database|simulated|mock|'
  r'awaiting_booking_confirmation|results_ready|no_providers|'
  r'place_id|order_best|order_distance|order_rating',
  caseSensitive: false,
);

class _FakeNotifier extends OrchestrationNotifier {
  _FakeNotifier(this.initial, {this.afterBooking});

  final OrchestrationState initial;
  final Map<String, dynamic>? afterBooking;

  @override
  OrchestrationState build() => initial;

  @override
  Future<void> confirmBooking() async {
    state = OrchestrationState(
      response: OrchestrationResponse.fromJson(afterBooking!),
    );
  }
}

OrchestrationState _withResponse(Map<String, dynamic> json) =>
    OrchestrationState(response: OrchestrationResponse.fromJson(json));

/// Pumps a launcher page, then opens the results screen on top of it, the
/// same way RequestScreen does.
Future<ProviderContainer> _pumpResults(
  WidgetTester tester,
  OrchestrationState initial, {
  Brightness brightness = Brightness.light,
  Map<String, dynamic>? afterBooking,
  LinkOpener? opener,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      orchestrationProvider.overrideWith(
        () => _FakeNotifier(initial, afterBooking: afterBooking),
      ),
      // Never launch real links from tests.
      linkOpenerProvider.overrideWithValue(opener ?? (_) async => true),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
        darkTheme: AppTheme.build(Brightness.dark, useGoogleFonts: false),
        themeMode: brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ResultsScreen()),
                ),
                child: const Text('Open results'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open results'));
  await tester.pumpAndSettle();
  return container;
}

/// Every string currently rendered: text, selectable text and tooltips.
List<String> _renderedStrings(WidgetTester tester) {
  final out = <String>[];
  for (final w in tester.widgetList(
    find.byWidgetPredicate(
      (w) => w is RichText || w is EditableText || w is Tooltip,
    ),
  )) {
    if (w is RichText) out.add(w.text.toPlainText());
    if (w is EditableText) out.add(w.controller.text);
    if (w is Tooltip) out.add(w.message ?? '');
  }
  return out;
}

void _expectNoDeveloperWording(WidgetTester tester) {
  final strings = _renderedStrings(tester);
  expect(strings, isNotEmpty);
  final hits = strings.where((s) => _forbidden.hasMatch(s)).toList();
  expect(hits, isEmpty, reason: 'Developer wording on screen: $hits');
  // "Google" may only appear in the attribution line, the maps action and
  // the details page's "From Google" section (heading and source line).
  const allowed = {
    _attribution,
    'Open in Google Maps',
    'From Google',
    'Source: Google Places',
  };
  final google = strings
      .where((s) => s.toLowerCase().contains('google'))
      .where((s) => !allowed.contains(s))
      .toList();
  expect(google, isEmpty, reason: 'Unexpected data-source text: $google');
}

Finder _selectable(String data) =>
    find.byWidgetPredicate((w) => w is SelectableText && w.data == data);

Finder _inList(ResultsTab tab, Finder matching) => find.descendant(
  of: find.byKey(ValueKey('results-list-${tab.name}')),
  matching: matching,
);

Finder _inCard(String placeId, Finder matching) => find.descendant(
  of: find.byKey(ValueKey('provider-$placeId')),
  matching: matching,
);

/// Rating line such as "4.3 ★ (1,541)". The star is a Phosphor icon in a
/// WidgetSpan, which reads as U+FFFC in the plain text.
Finder _rating(String line) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.textSpan != null &&
      w.textSpan!.toPlainText().replaceAll('\uFFFC', '★') == line,
);

Finder _inBestCard(Finder matching) => find.descendant(
  of: find.byKey(const ValueKey('best-match-card')),
  matching: matching,
);

/// Names in [tab]'s list, top to bottom.
List<String> _listOrder(WidgetTester tester, ResultsTab tab) {
  final names = _googlePlaces.map((p) => p['name'] as String);
  final found = <MapEntry<String, double>>[];
  for (final n in names) {
    final f = _inList(tab, find.text(n));
    if (f.evaluate().isNotEmpty) {
      found.add(MapEntry(n, tester.getTopLeft(f.first).dy));
    }
  }
  found.sort((a, b) => a.value.compareTo(b.value));
  return found.map((e) => e.key).toList();
}

Future<void> _selectTab(WidgetTester tester, String label) async {
  final segment = find.byKey(ValueKey('segment-$label'));
  await tester.ensureVisible(segment);
  await tester.pumpAndSettle();
  await tester.tap(segment);
  await tester.pumpAndSettle();
}

// ─── Canned responses ──────────────────────────────────────────

Map<String, dynamic> _foodResponse() {
  final savour = {
    'name': 'Savour Foods',
    'address': 'Civic Center, Bahria Town Phase 8',
    'rating': 4.5,
    'distance_km': 2.1,
    'matching_score': 0.91,
    'source': 'geoapify',
    'category_label': 'Restaurant',
    'match_reason': 'Serves biryani and is the closest by road.',
    'distance_type': 'road',
    'travel_time_min': 6,
    'rating_verified': true,
    'phone': '+92 51 1234567',
  };
  return {
    'status': 'results_ready',
    'fallback_response': null,
    'request_understanding': {
      'service_type': 'food',
      'location': 'Bahria Town Phase 8 Block X',
      'urgency': 'unknown',
      'language_detected': 'roman_urdu',
      'confidence': 0.92,
      'missing_fields': [],
      'clarification_question': null,
      'category': 'food',
      'search_item': 'biryani',
      'resolved_location': {
        'label': 'Bahria Town Phase 8',
        'precision': 'area',
        'note':
            "We couldn't find Block X, so distances are measured from "
            'Bahria Town Phase 8.',
        'lat': 33.49,
        'lng': 73.1,
      },
    },
    'selected_provider': savour,
    'top_matches': [
      {
        ...savour,
        'matching_scores': {'distance_score': 0.9, 'rating_score': 0.8},
      },
      {
        'name': 'Student Biryani',
        'address': 'Spring North, Bahria Town Phase 7',
        'rating': 3.9,
        'distance_km': 1.7,
        'matching_score': 0.8,
        'source': 'geoapify',
        'matching_scores': {'distance_score': 0.95, 'rating_score': 0.5},
        'category_label': 'Fast food',
        'match_reason': 'Known for biryani.',
        'distance_type': 'straight_line',
        'travel_time_min': null,
        'rating_verified': false,
        'phone': null,
      },
    ],
    'matching_reason':
        'Savour Foods serves biryani and is the closest option by road.',
    'pricing': null,
    'booking': null,
    'lifecycle': null,
    'agent_trace': [
      {
        'step': 'discovery',
        'tool_called': 'geoapify_geocoding_api + geoapify_places_api',
        'output': {'source': 'geoapify'},
      },
    ],
  };
}

Map<String, dynamic> _noProvidersResponse() => {
  'status': 'no_providers',
  'fallback_response': {
    'status': 'no_providers',
    'message': "We couldn't find any biryani places near Bahria Town Phase 8.",
    'alternatives': ['Try a nearby area', 'Search for a different dish'],
  },
  'request_understanding': {
    'service_type': 'food',
    'location': 'Bahria Town Phase 8',
    'category': 'food',
    'search_item': 'biryani',
    'resolved_location': {
      'label': 'Bahria Town Phase 8',
      'precision': 'exact',
      'note': null,
      'lat': 33.49,
      'lng': 73.1,
    },
  },
  'selected_provider': null,
  'top_matches': [],
  'matching_reason': null,
  'pricing': null,
  'agent_trace': [],
};

/// Shape produced by the backend before the consumer-facing fields existed.
Map<String, dynamic> _oldFormatResponse() => {
  'status': 'awaiting_booking_confirmation',
  'fallback_response': null,
  'completion_evidence': null,
  'cancellation_fallback': null,
  'payment_fallback': null,
  'request_understanding': {
    'service_type': 'electrician',
    'issue_description': 'Faulty circuit',
    'location': 'G-13 Islamabad',
    'datetime_preference': 'today',
    'urgency': 'same_day',
    'language_detected': 'english',
    'confidence': 0.9,
    'missing_fields': [],
    'clarification_question': null,
  },
  'selected_provider': {
    'name': 'Brothers Electric',
    'address': 'Street 5, G-13/2, Islamabad',
    'rating': 4.2,
    'distance_km': 3.4,
    'matching_score': 0.87,
    'source': 'geoapify',
    'rating_estimated': true,
    'metrics_estimated': true,
  },
  'top_matches': [
    {
      'name': 'Brothers Electric',
      'rating': 4.2,
      'distance_km': 3.4,
      'matching_score': 0.87,
      'address': 'Street 5, G-13/2, Islamabad',
      'matching_scores': {'distance_score': 0.7, 'rating_score': 0.84},
      'source': 'geoapify',
    },
    {
      'name': 'Spark Fix',
      'rating': 4.0,
      'distance_km': 5.2,
      'matching_score': 0.74,
      'address': 'G-11 Markaz, Islamabad',
      'matching_scores': {'distance_score': 0.5, 'rating_score': 0.8},
      'source': 'mock',
    },
  ],
  'matching_reason':
      'Brothers Electric selected with a matching score of 0.87. The '
      'provider ranked highest due to strong distance proximity.',
  'pricing': {
    'price': 1500,
    'currency': 'PKR',
    'range': {'min': 1350, 'max': 1725, 'currency': 'PKR'},
    'summary':
        'Estimated price is Rs 1500. This includes 1.25x urgency multiplier',
    'breakdown': {
      'base_rate': 500,
      'distance_km': 3.4,
      'per_km_rate': 30,
      'travel_fee': 102,
      'urgency_multiplier': 1.25,
      'subtotal_before_multiplier': 602,
      'negotiation_allowed': false,
      'currency': 'PKR',
    },
  },
  'booking': null,
  'lifecycle': null,
  'agent_trace': [
    {
      'step': 'discovery',
      'tool_called': 'geoapify_geocoding_api + geoapify_places_api',
      'output': {'source': 'geoapify'},
    },
  ],
};

Map<String, dynamic> _bookedResponse() => {
  ..._oldFormatResponse(),
  'status': 'lifecycle_completed',
  'booking': {
    'booking_id': 'BK-1042',
    'status': 'confirmed',
    'eta_minutes': 35,
    'scheduling': {'assigned_slot': '2025-01-10T15:00:00'},
    'notifications': {
      'status': 'notifications_simulated',
      'booking_id': 'BK-1042',
      'notifications': [
        {
          'recipient_type': 'user',
          'channel': 'in_app',
          'title': 'Booking confirmed',
          'message':
              'Your booking BK-1042 with Brothers Electric is confirmed.',
          'status': 'simulated',
          'database_inserted': true,
        },
        {
          'recipient_type': 'provider',
          'channel': 'whatsapp_simulated',
          'title': 'New job assigned',
          'message': 'New electrician job assigned. Location: G-13 Islamabad.',
          'status': 'simulated',
          'database_inserted': true,
        },
      ],
      'note': 'Notifications are persisted as simulated events.',
    },
    'summary': 'Booking confirmed with Brothers Electric.',
    'database_inserted': true,
    'created_at': '2025-01-10T14:00:00',
  },
  'lifecycle': {
    'status': 'lifecycle_simulated',
    'final_status': 'feedback_requested',
    'events': [
      {
        'event_type': 'technician_assigned',
        'message': 'Brothers Electric has accepted the job.',
      },
      {
        'event_type': 'feedback_requested',
        'message': 'Please rate your service experience.',
      },
    ],
    'summary': 'Booking lifecycle simulated from assignment to feedback.',
  },
  'completion_evidence': {
    'booking_id': 'BK-1042',
    'completion_checklist': {'provider_arrived': false},
    'photo_evidence_required': true,
    'evidence_status': 'pending_upload',
    'database_inserted': true,
  },
  'cancellation_fallback': {
    'status': 'replacement_provider_selected',
    'cancelled_provider': 'Brothers Electric',
    'replacement_provider': {'name': 'Spark Fix'},
    'database_inserted': true,
    'message': 'Replacement provider selected automatically.',
  },
};

// ─── Google Places response ────────────────────────────────────

const _week = [
  'Monday: 12:00 PM - 12:00 AM',
  'Tuesday: 12:00 PM - 12:00 AM',
  'Wednesday: 12:00 PM - 12:00 AM',
  'Thursday: 12:00 PM - 12:00 AM',
  'Friday: 2:00 PM - 1:00 AM',
  'Saturday: 12:00 PM - 1:00 AM',
  'Sunday: 12:00 PM - 12:00 AM',
];

/// Five places. p1 is the best match; p2 has no phone; p3 has a menu;
/// p4 is closed; p5 has no links at all.
final List<Map<String, dynamic>> _googlePlaces = [
  {
    'place_id': 'p1',
    'name': 'Kolachi Grill',
    'address': 'Civic Center, Bahria Town Phase 4',
    'rating': 4.3,
    'rating_count': 1541,
    'rating_verified': true,
    'distance_km': 3.9,
    'distance_type': 'road',
    'travel_time_min': 8,
    'category_label': 'Restaurant',
    'match_reason': 'Serves biryani and is open now.',
    'phone': '051 2345678',
    'phone_international': '+92 51 2345678',
    'website': 'https://kolachi.example.com',
    'maps_url': 'https://maps.google.com/?cid=1',
    'menu_url': null,
    'open_now': true,
    'hours_today': 'Monday: 12:00 PM - 12:00 AM',
    'opening_hours': _week,
    'price_level': 'Moderate',
    'price_range': 'Rs 1,000-2,000',
    'services': ['Dine-in', 'Takeaway', 'Reservations'],
    'summary': 'Barbecue and biryani with rooftop seating.',
  },
  {
    'place_id': 'p2',
    'name': 'Savour Foods',
    'address': 'Spring North, Bahria Town Phase 7',
    'rating': 4.5,
    'rating_count': 2310,
    'rating_verified': true,
    'distance_km': 2.1,
    'distance_type': 'road',
    'travel_time_min': 6,
    'category_label': 'Fast food',
    'match_reason': 'Popular for pulao and quick service.',
    'phone': null,
    'phone_international': null,
    'website': null,
    'maps_url': 'https://maps.google.com/?cid=2',
    'open_now': true,
    'hours_today': 'Monday: 11:00 AM - 11:00 PM',
    'price_level': 'Inexpensive',
    'price_range': null,
    'services': ['Dine-in', 'Delivery'],
    'summary': null,
  },
  {
    'place_id': 'p3',
    'name': 'Student Biryani',
    'address': 'Bahria Town Phase 7 Food Street',
    'rating': 4.0,
    'rating_count': 870,
    'rating_verified': true,
    'distance_km': 1.2,
    'distance_type': 'straight_line',
    'travel_time_min': null,
    'category_label': 'Biryani restaurant',
    'match_reason': 'Known for biryani.',
    'phone': '0300 1112223',
    'phone_international': '+92 300 1112223',
    'menu_url': 'https://studentbiryani.example.com/menu',
    'maps_url': 'https://maps.google.com/?cid=3',
    'open_now': true,
    'services': ['Takeaway', 'Delivery'],
  },
  {
    'place_id': 'p4',
    'name': 'Bundu Khan',
    'address': 'Bahria Town Phase 8',
    'rating': 4.6,
    'rating_count': 5002,
    'rating_verified': true,
    'distance_km': 5.5,
    'distance_type': 'road',
    'travel_time_min': 14,
    'category_label': 'Restaurant',
    'phone': '051 5556667',
    'phone_international': '+92 51 5556667',
    'website': 'https://bundukhan.example.com',
    'maps_url': 'https://maps.google.com/?cid=4',
    'open_now': false,
    'hours_today': 'Monday: Closed',
    'opening_hours': _week,
    'services': ['Dine-in'],
  },
  {
    'place_id': 'p5',
    'name': 'Ranchers',
    'address': 'Bahria Town Phase 6',
    'rating': 3.8,
    'rating_count': 120,
    'rating_verified': true,
    'distance_km': 4.4,
    'distance_type': 'road',
    'travel_time_min': 11,
    'category_label': 'Burger restaurant',
    'services': [],
  },
];

Map<String, dynamic> _googleFoodResponse() => {
  'status': 'results_ready',
  'fallback_response': null,
  'request_understanding': {
    'service_type': 'food',
    'location': 'Bahria Town',
    'category': 'food',
    'search_item': 'biryani',
    'resolved_location': {
      'label': 'Bahria Town',
      'precision': 'exact',
      'lat': 33.5,
      'lng': 73.1,
    },
  },
  'selected_provider': _googlePlaces.first,
  'top_matches': _googlePlaces,
  'matching_reason':
      'Kolachi Grill is open now, serves biryani and is '
      'highly rated nearby.',
  'recommendations': {
    'best_match_id': 'p1',
    'best_match_reason':
        'Kolachi Grill is open now, serves biryani and is highly rated '
        'nearby.',
    'order_best': ['p1', 'p3', 'p2', 'p4', 'p5'],
    // "unknown" must be ignored.
    'order_distance': ['p3', 'unknown', 'p2', 'p1', 'p5', 'p4'],
    'order_rating': ['p4', 'p2', 'p1', 'p3', 'p5'],
    'attribution': 'Google',
  },
  'pricing': null,
  'booking': null,
  'lifecycle': null,
  'agent_trace': [],
};

/// Home-service response in the new format, with pricing and the booking
/// gate.
Map<String, dynamic> _googleHomeServiceResponse() {
  final old = _oldFormatResponse();
  final selected = {
    ...(old['selected_provider'] as Map<String, dynamic>),
    'place_id': 'e1',
    'rating_verified': true,
    'rating_count': 42,
    'phone_international': '+92 300 0000001',
    'maps_url': 'https://maps.google.com/?cid=11',
  };
  final second = {
    ...((old['top_matches'] as List)[1] as Map<String, dynamic>),
    'place_id': 'e2',
  };
  return {
    ...old,
    'selected_provider': selected,
    'top_matches': [selected, second],
    'recommendations': {
      'best_match_id': 'e1',
      'best_match_reason': 'Closest electrician with good reviews.',
      'order_best': ['e1', 'e2'],
      'order_distance': ['e1', 'e2'],
      'order_rating': ['e1', 'e2'],
      'attribution': 'Google',
    },
  };
}

void main() {
  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('food results with road and straight-line distances ($mode)', (
      tester,
    ) async {
      await _pumpResults(
        tester,
        _withResponse(_foodResponse()),
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);

      expect(find.text('Biryani near Bahria Town Phase 8'), findsOneWidget);
      expect(find.textContaining("couldn't find Block X"), findsOneWidget);
      expect(find.text('2 results'), findsOneWidget);
      expect(find.text('Best match'), findsOneWidget);

      // Selected provider appears once, not again in the list below.
      expect(find.text('Savour Foods'), findsOneWidget);
      expect(find.text('Student Biryani'), findsOneWidget);
      expect(find.text('Restaurant'), findsOneWidget);
      expect(find.text('Fast food'), findsOneWidget);

      expect(find.text('2.1 km by road · 6 min'), findsOneWidget);
      expect(find.text('About 1.7 km away'), findsOneWidget);

      // Verified rating shown; unverified rating hidden.
      expect(_rating('4.5 ★'), findsOneWidget);
      expect(find.textContaining('3.9'), findsNothing);

      // No recommendations: no tabs and no attribution line.
      expect(find.text('Nearest'), findsNothing);
      expect(find.text(_attribution), findsNothing);

      expect(_selectable('+92 51 1234567'), findsOneWidget);
      expect(
        find.text('Serves biryani and is the closest by road.'),
        findsOneWidget,
      );
      expect(find.text('Known for biryani.'), findsOneWidget);

      // Food has no pricing or booking.
      expect(find.text('Estimated price'), findsNothing);
      expect(find.text('Ready to book?'), findsNothing);
      expect(find.textContaining('%'), findsNothing);

      _expectNoDeveloperWording(tester);
    });

    testWidgets('no providers shows a friendly empty state ($mode)', (
      tester,
    ) async {
      final container = await _pumpResults(
        tester,
        _withResponse(_noProvidersResponse()),
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);

      expect(find.text('No matches found'), findsOneWidget);
      expect(
        find.text(
          "We couldn't find any biryani places near Bahria Town Phase 8.",
        ),
        findsOneWidget,
      );
      expect(find.text('Try a nearby area'), findsOneWidget);
      expect(find.text('Search for a different dish'), findsOneWidget);
      expect(find.text('Best match'), findsNothing);
      _expectNoDeveloperWording(tester);

      await tester.tap(find.text('Try another search'));
      await tester.pumpAndSettle();
      expect(find.text('Open results'), findsOneWidget);
      expect(container.read(orchestrationProvider).response, isNull);
    });

    testWidgets('old-format response still renders ($mode)', (tester) async {
      await _pumpResults(
        tester,
        _withResponse(_oldFormatResponse()),
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);

      expect(find.text('Electrician near G-13 Islamabad'), findsOneWidget);
      expect(find.text('Brothers Electric'), findsOneWidget);
      expect(find.text('Spark Fix'), findsOneWidget);
      expect(find.text('3.4 km away'), findsOneWidget);
      expect(find.text('5.2 km away'), findsOneWidget);

      // Ratings are not marked verified, so none are shown.
      expect(find.textContaining('4.2'), findsNothing);
      expect(find.textContaining('4.0'), findsNothing);
      expect(find.textContaining('★'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('Best match'), findsOneWidget);
      expect(find.text(_attribution), findsNothing);
      // Old providers have no links, so no action buttons.
      expect(find.text('Call'), findsNothing);
      expect(find.text('Directions'), findsNothing);

      // Home-service flow keeps pricing and the booking gate.
      expect(find.text('Estimated price'), findsOneWidget);
      expect(find.text('PKR 1,500'), findsOneWidget);
      expect(find.text('Visit fee'), findsOneWidget);
      expect(find.text('Ready to book?'), findsOneWidget);
      expect(find.text('Confirm booking'), findsOneWidget);

      _expectNoDeveloperWording(tester);
    });
  }

  for (final brightness in Brightness.values) {
    final mode = brightness.name;

    testWidgets('Google results: best match card, details and attribution '
        '($mode)', (tester) async {
      await _pumpResults(
        tester,
        _withResponse(_googleFoodResponse()),
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);

      expect(find.text('5 results'), findsOneWidget);

      // Best match card with the recommendation reason and all details.
      expect(_inBestCard(find.text('Best match')), findsOneWidget);
      expect(_inBestCard(find.text('Kolachi Grill')), findsOneWidget);
      expect(
        _inBestCard(
          find.text(
            'Kolachi Grill is open now, serves biryani and is highly rated '
            'nearby.',
          ),
        ),
        findsOneWidget,
      );
      expect(_inBestCard(_rating('4.3 ★ (1,541)')), findsOneWidget);
      expect(_inBestCard(find.text('3.9 km by road · 8 min')), findsOneWidget);
      expect(
        _inBestCard(find.text('Open now · Today: 12:00 PM - 12:00 AM')),
        findsOneWidget,
      );
      expect(
        _inBestCard(find.text('Moderate · Rs 1,000-2,000')),
        findsOneWidget,
      );
      for (final s in ['Dine-in', 'Takeaway', 'Reservations']) {
        expect(_inBestCard(find.text(s)), findsOneWidget);
      }
      expect(
        _inBestCard(find.text('Barbecue and biryani with rooftop seating.')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('best-match-card')),
          matching: _selectable('051 2345678'),
        ),
        findsOneWidget,
      );

      // Best match tab: order_best without the card above.
      expect(_listOrder(tester, ResultsTab.best), [
        'Student Biryani',
        'Savour Foods',
        'Bundu Khan',
        'Ranchers',
      ]);
      expect(find.text('Kolachi Grill'), findsOneWidget);
      expect(_inList(ResultsTab.best, find.text('Best match')), findsNothing);

      // Straight-line distance, closed place, rating without decimals lost.
      expect(_inCard('p3', find.text('About 1.2 km away')), findsOneWidget);
      expect(_inCard('p3', _rating('4.0 ★ (870)')), findsOneWidget);
      expect(
        _inCard('p4', find.text('Closed now · Today: Closed')),
        findsOneWidget,
      );
      expect(_inCard('p4', _rating('4.6 ★ (5,002)')), findsOneWidget);

      // One attribution line, at the bottom.
      expect(find.text(_attribution), findsOneWidget);
      final attributionY = tester.getTopLeft(find.text(_attribution)).dy;
      expect(
        attributionY,
        greaterThan(tester.getTopLeft(find.text('Ranchers')).dy),
      );

      _expectNoDeveloperWording(tester);
    });

    testWidgets('Google results: tabs switch the order ($mode)', (
      tester,
    ) async {
      await _pumpResults(
        tester,
        _withResponse(_googleFoodResponse()),
        brightness: brightness,
      );

      await _selectTab(tester, 'Nearest');
      expect(tester.takeException(), isNull);
      expect(_listOrder(tester, ResultsTab.nearest), [
        'Student Biryani',
        'Savour Foods',
        'Kolachi Grill',
        'Ranchers',
        'Bundu Khan',
      ]);
      // The full list includes the best match, marked with a pill.
      expect(_inCard('p1', find.text('Best match')), findsOneWidget);
      expect(_inCard('p3', find.text('Best match')), findsNothing);
      expect(find.text('Kolachi Grill'), findsNWidgets(2));

      await _selectTab(tester, 'Top rated');
      expect(tester.takeException(), isNull);
      expect(_listOrder(tester, ResultsTab.topRated), [
        'Bundu Khan',
        'Savour Foods',
        'Kolachi Grill',
        'Student Biryani',
        'Ranchers',
      ]);
      expect(_inCard('p1', find.text('Best match')), findsOneWidget);

      await _selectTab(tester, 'Best match');
      expect(_listOrder(tester, ResultsTab.best).first, 'Student Biryani');
      _expectNoDeveloperWording(tester);
    });

    testWidgets('Google results: actions only when the data exists ($mode)', (
      tester,
    ) async {
      await _pumpResults(
        tester,
        _withResponse(_googleFoodResponse()),
        brightness: brightness,
      );

      // Best match: phone, website and maps, but no menu.
      expect(_inBestCard(find.text('Call')), findsOneWidget);
      expect(_inBestCard(find.text('Website')), findsOneWidget);
      expect(_inBestCard(find.text('Directions')), findsOneWidget);
      expect(_inBestCard(find.text('Menu')), findsNothing);

      // No phone: no Call button.
      expect(_inCard('p2', find.text('Call')), findsNothing);
      expect(_inCard('p2', find.text('Website')), findsNothing);
      expect(_inCard('p2', find.text('Directions')), findsOneWidget);

      // Menu only where menu_url exists.
      expect(_inCard('p3', find.text('Menu')), findsOneWidget);
      expect(_inCard('p3', find.text('Call')), findsOneWidget);
      expect(find.text('Menu'), findsOneWidget);

      // No links at all: no buttons.
      for (final label in ['Call', 'Menu', 'Website', 'Directions']) {
        expect(_inCard('p5', find.text(label)), findsNothing);
      }

      // Call comes first.
      final call = tester.getTopLeft(
        _inBestCard(find.byKey(const ValueKey('action-call'))),
      );
      final site = tester.getTopLeft(
        _inBestCard(find.byKey(const ValueKey('action-Website'))),
      );
      expect(
        call.dy < site.dy || (call.dy == site.dy && call.dx < site.dx),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Google results: details sheet with weekly hours ($mode)', (
      tester,
    ) async {
      final opened = <Uri>[];
      await _pumpResults(
        tester,
        _withResponse(_googleFoodResponse()),
        brightness: brightness,
        opener: (uri) async {
          opened.add(uri);
          return true;
        },
      );

      final name = _inCard('p4', find.text('Bundu Khan'));
      await tester.ensureVisible(name);
      await tester.pumpAndSettle();
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final sheet = find.byType(ProviderDetailsView);
      expect(sheet, findsOneWidget);
      Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
      // Name as the app bar title and as the heading.
      expect(inSheet(find.text('Bundu Khan')), findsNWidgets(2));
      expect(inSheet(find.text('Opening hours')), findsOneWidget);
      for (final day in [
        'Monday',
        'Tuesday',
        'Wednesday',
        'Thursday',
        'Friday',
        'Saturday',
        'Sunday',
      ]) {
        expect(inSheet(find.text(day)), findsOneWidget);
      }
      expect(inSheet(find.text('2:00 PM - 1:00 AM')), findsOneWidget);
      expect(inSheet(find.text('Closed now · Today: Closed')), findsOneWidget);
      expect(inSheet(_selectable('051 5556667')), findsOneWidget);
      expect(inSheet(find.text('Open in Google Maps')), findsOneWidget);
      expect(inSheet(find.text('Directions')), findsNothing);
      _expectNoDeveloperWording(tester);

      await tester.tap(inSheet(find.text('Call')));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'tel:+92515556667');

      await tester.ensureVisible(inSheet(find.text('Open in Google Maps')));
      await tester.pumpAndSettle();
      await tester.tap(inSheet(find.text('Open in Google Maps')));
      await tester.pumpAndSettle();
      expect(opened.last.toString(), 'https://maps.google.com/?cid=4');

      // Full-screen details page (was a bottom sheet): Back closes it.
      await tester.tap(find.byTooltip('Back').first);
      await tester.pumpAndSettle();
      expect(find.byType(ProviderDetailsView), findsNothing);
    });
  }

  testWidgets('links that fail to open show a snackbar', (tester) async {
    await _pumpResults(
      tester,
      _withResponse(_googleFoodResponse()),
      opener: (_) async => false,
    );
    await tester.ensureVisible(_inBestCard(find.text('Call')));
    await tester.pumpAndSettle();
    await tester.tap(_inBestCard(find.text('Call')));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't start a call on this device."), findsOneWidget);

    await tester.ensureVisible(_inBestCard(find.text('Website')));
    await tester.pumpAndSettle();
    await tester.tap(_inBestCard(find.text('Website')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text("Couldn't open the website."), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a launcher error also shows a snackbar', (tester) async {
    await _pumpResults(
      tester,
      _withResponse(_googleFoodResponse()),
      opener: (_) async => throw Exception('no handler'),
    );
    await tester.ensureVisible(_inBestCard(find.text('Directions')));
    await tester.pumpAndSettle();
    await tester.tap(_inBestCard(find.text('Directions')));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't open the map."), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recommendations with only unknown ids fall back to the '
      'top matches', (tester) async {
    final json = _googleFoodResponse();
    json['recommendations'] = {
      'best_match_id': 'nope',
      'order_best': ['x'],
      'order_distance': ['y'],
      'order_rating': [],
      'attribution': 'Google',
    };
    await _pumpResults(tester, _withResponse(json));
    expect(tester.takeException(), isNull);
    expect(_inBestCard(find.text('Kolachi Grill')), findsOneWidget);
    // Unresolvable orders hide their tabs.
    expect(find.text('Nearest'), findsNothing);
    expect(find.text('Top rated'), findsNothing);
    expect(find.text('Student Biryani'), findsOneWidget);
    expect(find.text('Ranchers'), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('Google home service keeps pricing and booking '
        '(${brightness.name})', (tester) async {
      await _pumpResults(
        tester,
        _withResponse(_googleHomeServiceResponse()),
        afterBooking: {..._bookedResponse(), ..._googleHomeServiceResponse()},
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(_inBestCard(find.text('Brothers Electric')), findsOneWidget);
      expect(
        _inBestCard(find.text('Closest electrician with good reviews.')),
        findsOneWidget,
      );
      expect(_inBestCard(_rating('4.2 ★ (42)')), findsOneWidget);
      expect(find.text('Estimated price'), findsOneWidget);
      expect(find.text('Ready to book?'), findsOneWidget);
      expect(find.text(_attribution), findsOneWidget);
      _expectNoDeveloperWording(tester);

      await tester.ensureVisible(find.text('Confirm booking'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm booking'));
      await tester.pumpAndSettle();
      expect(find.text('Book now'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Ready to book?'), findsOneWidget);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('confirming a booking shows booking cards without jargon '
        '(${brightness.name})', (tester) async {
      await _pumpResults(
        tester,
        _withResponse(_oldFormatResponse()),
        afterBooking: _bookedResponse(),
        brightness: brightness,
      );

      await tester.ensureVisible(find.text('Confirm booking'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm booking'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm booking'), findsWidgets); // dialog title
      await tester.tap(find.text('Book now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('The provider has been notified.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('Ready to book?'), findsNothing);
      expect(find.text('Booking ID: BK-1042'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('Service progress'), findsOneWidget);
      expect(find.text('Sent to the provider'), findsOneWidget);
      expect(find.text('Completion checklist'), findsOneWidget);
      expect(
        find.text('Your provider cancelled. We found a replacement.'),
        findsOneWidget,
      );
      expect(find.text('Leave feedback'), findsOneWidget);
      _expectNoDeveloperWording(tester);
    });
  }

  testWidgets('clarification question offers a way back to edit', (
    tester,
  ) async {
    await _pumpResults(
      tester,
      _withResponse({
        'status': 'clarification_needed',
        'request_understanding': {
          'service_type': null,
          'location': null,
          'confidence': 0.4,
          'clarification_question': 'Which area are you in?',
        },
        'selected_provider': null,
        'top_matches': [],
      }),
      brightness: Brightness.dark,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Which area are you in?'), findsOneWidget);
    expect(find.text('No matches found'), findsNothing);
    _expectNoDeveloperWording(tester);

    await tester.tap(find.text('Edit request'));
    await tester.pumpAndSettle();
    expect(find.text('Open results'), findsOneWidget);
  });

  testWidgets('network errors show a friendly message only', (tester) async {
    await _pumpResults(
      tester,
      const OrchestrationState(
        error:
            'Exception: Could not reach the server at '
            'http://localhost:8000/api. Check that the backend is running.',
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text("We couldn't load results"), findsOneWidget);
    final all = _renderedStrings(tester).join('\n');
    expect(all, isNot(contains('localhost')));
    expect(all, isNot(contains('Exception')));
    expect(all, isNot(contains('backend')));
    _expectNoDeveloperWording(tester);
  });
}
