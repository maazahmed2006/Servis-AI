// Minimal test that does not require Supabase or network access.

import 'package:flutter_test/flutter_test.dart';

import 'package:chatbotui/models/pricing.dart';

void main() {
  test('Pricing.fromJson parses fields', () {
    final pricing = Pricing.fromJson({
      'price': 1500,
      'currency': 'PKR',
      'range': {'min': 1000, 'max': 2000},
      'summary': 'Estimated price',
      'breakdown': {'labor': 1500},
    });

    expect(pricing.price, 1500);
    expect(pricing.currency, 'PKR');
    expect(pricing.range, {'min': 1000, 'max': 2000});
    expect(pricing.summary, 'Estimated price');
    expect(pricing.breakdown, {'labor': 1500});
  });
}
