// Renders real /api/orchestrate responses captured from the backend
// (test/fixtures/live_*.json) on the results screen, at phone width in
// light and dark mode. Catches contract drift between backend and app.

import 'dart:convert';
import 'dart:io';

import 'package:chatbotui/models/orchestration_response.dart';
import 'package:chatbotui/providers/orchestration_provider.dart';
import 'package:chatbotui/screens/results_screen.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/provider_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _forbidden = RegExp(
  r'geoapify|openstreetmap|osrm|pipeline|data source|matching score|'
  r'\bagents?\b|\bapis?\b|confidence|fallback|database|mock|'
  r'results_ready|awaiting_booking_confirmation|place_id|order_best',
  caseSensitive: false,
);

class _FixedNotifier extends OrchestrationNotifier {
  _FixedNotifier(this.initial);
  final OrchestrationState initial;
  @override
  OrchestrationState build() => initial;
}

List<String> _visibleText(WidgetTester tester) {
  final out = <String>[];
  for (final w in tester.widgetList(find.byWidgetPredicate((_) => true))) {
    if (w is Text) {
      out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
    } else if (w is RichText) {
      out.add(w.text.toPlainText());
    } else if (w is SelectableText) {
      out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
    }
  }
  return out;
}

void main() {
  final fixtures = Directory('test/fixtures')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('live_') && f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  test('live fixtures exist', () => expect(fixtures, isNotEmpty));

  for (final file in fixtures) {
    final name = file.uri.pathSegments.last;
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

    for (final brightness in Brightness.values) {
      testWidgets('$name renders (${brightness.name})', (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final response = OrchestrationResponse.fromJson(json);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              orchestrationProvider.overrideWith(
                () => _FixedNotifier(OrchestrationState(response: response)),
              ),
              linkOpenerProvider.overrideWithValue((_) async => true),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: brightness == Brightness.dark
                  ? ThemeMode.dark
                  : ThemeMode.light,
              home: const ResultsScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);

        final best = (json['selected_provider'] as Map?)?['name'] as String?;
        if (best != null) {
          expect(find.textContaining(best), findsWidgets);
          expect(find.text('Nearest'), findsOneWidget);
          expect(find.text('Top rated'), findsOneWidget);
          expect(find.text('Call'), findsWidgets);

          for (final tab in ['Nearest', 'Top rated']) {
            await tester.ensureVisible(find.text(tab));
            await tester.pump(const Duration(milliseconds: 300));
            await tester.tap(find.text(tab), warnIfMissed: true);
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
          }
        }

        final leaked = _visibleText(tester)
            .where((t) => _forbidden.hasMatch(t))
            .toList();
        expect(leaked, isEmpty, reason: 'developer wording on screen');
      });
    }
  }
}
