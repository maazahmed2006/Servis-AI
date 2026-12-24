// Pricing card shows the currency from the response and never invents one.

import 'package:chatbotui/models/pricing.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/pricing_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _json({Object? currency, Object? rangeCurrency}) => {
  'price': 1500,
  'currency': currency,
  'range': {'min': 1350, 'max': 1725, 'currency': rangeCurrency},
  'summary': 'Estimated price.',
  'breakdown': {'base_rate': 500, 'travel_fee': 1000, 'distance_km': 4.2},
};

Future<void> _pump(WidgetTester tester, Map<String, dynamic> json) =>
    tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
        home: Scaffold(body: PricingCard(pricing: Pricing.fromJson(json))),
      ),
    );

void main() {
  testWidgets('uses the response currency', (tester) async {
    await _pump(tester, _json(currency: 'USD', rangeCurrency: 'USD'));
    expect(find.text('USD 1,500'), findsOneWidget);
    expect(find.text('Usually USD 1,350 to 1,725'), findsOneWidget);
    expect(find.text('USD 500'), findsOneWidget);
    expect(find.textContaining('PKR'), findsNothing);
  });

  testWidgets('falls back to the range currency', (tester) async {
    await _pump(tester, _json(rangeCurrency: 'PKR'));
    expect(find.text('PKR 1,500'), findsOneWidget);
  });

  testWidgets('no currency: plain amounts, no invented code', (tester) async {
    await _pump(tester, _json(currency: '', rangeCurrency: 42));
    expect(find.text('Estimated price'), findsOneWidget);
    expect(find.text('1,500'), findsOneWidget);
    expect(find.text('Usually 1,350 to 1,725'), findsOneWidget);
    expect(find.text('500'), findsOneWidget);
    expect(find.textContaining('PKR'), findsNothing);
    expect(find.textContaining('Rs'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('Pricing.fromJson ignores a non-string currency', () {
    expect(Pricing.fromJson({'price': 1, 'currency': 5}).currency, isNull);
    expect(Pricing.fromJson({'price': 1}).currency, isNull);
    expect(Pricing.fromJson({'currency': ' EUR '}).currency, 'EUR');
  });
}
