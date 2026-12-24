// Call button phone handling: `tel:` links dial the national number only
// when the caller's country is known with confidence (Android SIM and
// network country equal) and equals the number's `phone_region`; otherwise
// the backend's E.164 `phone_dial`, then a cleaned stored number. Digits
// are never added or dropped.

import 'package:chatbotui/models/provider.dart';
import 'package:chatbotui/services/dialing_region.dart';
import 'package:chatbotui/themepage.dart';
import 'package:chatbotui/widgets/provider_actions.dart';
import 'package:chatbotui/widgets/provider_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

TopMatch _place({
  String? dial,
  String? intl,
  String? phone,
  String? national,
  String? region,
}) => TopMatch.fromJson({
  'name': 'Test Place',
  'phone_dial': dial,
  'phone_international': intl,
  'phone': phone,
  'phone_national_dial': national,
  'phone_region': region,
});

/// A Pakistani mobile number as the new backend sends it.
TopMatch _pk() => _place(
  dial: '+923001234567',
  national: '03001234567',
  region: 'PK',
  intl: '+92 300 1234567',
  phone: '0300 1234567',
);

String? _tel(TopMatch p, [String? callerRegion]) =>
    phoneUri(p, callerRegion: callerRegion)?.toString();

void main() {
  group('phoneUri', () {
    test('uses national phone_dial as sent', () {
      final p = _place(
        dial: '03001234567',
        intl: '+92 300 1234567',
        phone: '0300 1234567',
      );
      expect(_tel(p), 'tel:03001234567');
    });

    test('uses E.164 phone_dial as sent', () {
      final p = _place(
        dial: '+442079460958',
        intl: '+44 20 7946 0958',
        phone: '020 7946 0958',
      );
      expect(_tel(p), 'tel:+442079460958');
    });

    test('no phone_dial: prefers the cleaned international number', () {
      final p = _place(intl: '+92 300 1234567', phone: '0300 1234567');
      expect(_tel(p), 'tel:+923001234567');
    });

    test('no phone_dial or international: local digits unchanged', () {
      expect(_tel(_place(phone: '0300 1234567')), 'tel:03001234567');
      expect(_tel(_place(phone: '(051) 271-4670')), 'tel:0512714670');
      expect(_tel(_place(phone: '020.7946.0958')), 'tel:02079460958');
    });

    test('invalid numbers give no link', () {
      for (final bad in ['abc', '12', '', '   ', '0300 CALL NOW', '+0300123']) {
        expect(_tel(_place(phone: bad)), isNull, reason: bad);
        expect(_tel(_place(intl: bad)), isNull, reason: bad);
        expect(_tel(_place(dial: bad)), isNull, reason: bad);
      }
      expect(_tel(_place(phone: '12345678901234567')), isNull);
      expect(_tel(_place(phone: '0300 123 4567 ext 2')), isNull);
      expect(_tel(_place(phone: '0300+1234567')), isNull);
      expect(_tel(_place(phone: '0300 1234567, 0321 7654321')), isNull);
      expect(_tel(_place()), isNull);
    });

    test('invalid phone_dial falls back to the stored numbers', () {
      final p = _place(dial: 'n/a', intl: '+92 300 1234567');
      expect(_tel(p), 'tel:+923001234567');
    });

    test('Uri keeps the leading +', () {
      expect(
        Uri(scheme: 'tel', path: '+923001234567').toString(),
        'tel:+923001234567',
      );
    });

    test('hasAny is false when the only phone is invalid', () {
      expect(ProviderActions.hasAny(_place(phone: 'abc')), isFalse);
      expect(ProviderActions.hasAny(_place(phone: '0300 1234567')), isTrue);
    });
  });

  group('Call button', () {
    Future<List<Uri>> pump(
      WidgetTester tester,
      TopMatch p, {
      DialingRegion region = DialingRegion.unknown,
    }) async {
      final opened = <Uri>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            linkOpenerProvider.overrideWithValue((uri) async {
              opened.add(uri);
              return true;
            }),
            dialingRegionSourceProvider.overrideWithValue(
              _FixedRegion(region),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.build(Brightness.light, useGoogleFonts: false),
            home: Scaffold(
              body: Column(
                children: [
                  ProviderFacts(provider: p),
                  ProviderActions(provider: p),
                ],
              ),
            ),
          ),
        ),
      );
      return opened;
    }

    testWidgets('dials phone_dial but shows the stored number', (
      tester,
    ) async {
      final p = _place(
        dial: '03001234567',
        intl: '+92 300 1234567',
        phone: '0300 1234567',
      );
      final opened = await pump(tester, p);
      expect(
        find.byWidgetPredicate(
          (w) => w is SelectableText && w.data == '0300 1234567',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Call'));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'tel:03001234567');
    });

    testWidgets('hidden for invalid numbers', (tester) async {
      for (final bad in ['abc', '12', '']) {
        await pump(tester, _place(phone: bad, intl: bad));
        expect(find.text('Call'), findsNothing, reason: bad);
      }
    });

    Future<String> tapCall(
      WidgetTester tester,
      TopMatch p,
      DialingRegion region,
    ) async {
      final opened = await pump(tester, p, region: region);
      await tester.pumpAndSettle(); // region future resolves
      await tester.tap(find.text('Call'));
      await tester.pumpAndSettle();
      return opened.single.toString();
    }

    testWidgets('PK SIM + PK network and a PK number dial nationally', (
      tester,
    ) async {
      expect(
        await tapCall(
          tester,
          _pk(),
          const DialingRegion(simCountry: 'PK', networkCountry: 'PK'),
        ),
        'tel:03001234567',
      );
    });

    testWidgets('PK SIM roaming on an AE network dials E.164', (tester) async {
      expect(
        await tapCall(
          tester,
          _pk(),
          const DialingRegion(simCountry: 'PK', networkCountry: 'AE'),
        ),
        'tel:+923001234567',
      );
    });

    testWidgets('locale PK alone is not enough: E.164', (tester) async {
      expect(
        await tapCall(
          tester,
          _pk(),
          const DialingRegion(localeCountry: 'PK'),
        ),
        'tel:+923001234567',
      );
    });

    testWidgets('web / desktop / iOS (no SIM data) dial E.164', (
      tester,
    ) async {
      // The real source off Android: never calls the channel, locale only.
      final web = await PlatformDialingRegionSource(
        isAndroid: false,
        localeCountry: () => 'PK',
      ).read();
      expect(web.simCountry, isNull);
      expect(web.networkCountry, isNull);
      expect(web.localeCountry, 'PK');
      expect(await tapCall(tester, _pk(), web), 'tel:+923001234567');
    });

    testWidgets('GB SIM + GB network and a GB number dial nationally', (
      tester,
    ) async {
      expect(
        await tapCall(
          tester,
          _place(
            dial: '+442079460958',
            national: '02079460958',
            region: 'GB',
            intl: '+44 20 7946 0958',
          ),
          const DialingRegion(simCountry: 'GB', networkCountry: 'GB'),
        ),
        'tel:02079460958',
      );
    });

    testWidgets('US number with a PK SIM dials E.164', (tester) async {
      expect(
        await tapCall(
          tester,
          _place(
            dial: '+12125551234',
            national: '2125551234',
            region: 'US',
            intl: '+1 212-555-1234',
          ),
          const DialingRegion(simCountry: 'PK', networkCountry: 'PK'),
        ),
        'tel:+12125551234',
      );
    });

    testWidgets('null phone_dial keeps the cleaned international fallback', (
      tester,
    ) async {
      expect(
        await tapCall(
          tester,
          _place(intl: '+92 300 1234567', phone: '0300 1234567'),
          const DialingRegion(localeCountry: 'PK'),
        ),
        'tel:+923001234567',
      );
    });
  });

  group('on-device dialing choice', () {
    test('confident only when SIM and network agree', () {
      expect(
        const DialingRegion(
          simCountry: 'PK',
          networkCountry: 'PK',
        ).confidentRegion,
        'PK',
      );
      expect(
        const DialingRegion(
          simCountry: 'PK',
          networkCountry: 'AE',
        ).confidentRegion,
        isNull,
      );
      expect(const DialingRegion(simCountry: 'PK').confidentRegion, isNull);
      expect(
        const DialingRegion(
          networkCountry: 'PK',
          localeCountry: 'PK',
        ).confidentRegion,
        isNull,
      );
    });

    test('phoneUri dials national only for a matching confident region', () {
      final p = _pk();
      expect(_tel(p, 'PK'), 'tel:03001234567');
      expect(_tel(p, 'pk'), 'tel:03001234567');
      expect(_tel(p, 'AE'), 'tel:+923001234567');
      expect(_tel(p, null), 'tel:+923001234567');
      // Region mismatch on the number itself.
      expect(
        _tel(_place(dial: '+923001234567', national: '03001234567'), 'PK'),
        'tel:+923001234567',
      );
      // Invalid national digits fall back to E.164.
      expect(
        _tel(
          _place(dial: '+923001234567', national: 'n/a', region: 'PK'),
          'PK',
        ),
        'tel:+923001234567',
      );
    });

    test('null phone_dial: international, then local, else no link', () {
      expect(
        _tel(_place(intl: '+92 300 1234567', phone: '0300 1234567'), null),
        'tel:+923001234567',
      );
      expect(_tel(_place(phone: '0300 1234567'), null), 'tel:03001234567');
      expect(_tel(_place(), 'PK'), isNull);
    });

    test('region hint priority is SIM > network > locale', () {
      final all = const DialingRegion(
        simCountry: 'PK',
        networkCountry: 'AE',
        localeCountry: 'GB',
      ).hint;
      expect((all!.code, all.source), ('PK', 'sim'));
      final net = const DialingRegion(
        networkCountry: 'AE',
        localeCountry: 'GB',
      ).hint;
      expect((net!.code, net.source), ('AE', 'network'));
      final loc = const DialingRegion(localeCountry: 'GB').hint;
      expect((loc!.code, loc.source), ('GB', 'locale'));
      expect(DialingRegion.unknown.hint, isNull);
    });

    test('Android channel values are normalised; failures give null', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('servis_ai/telephony-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getCountryIso');
        return {'sim': 'pk', 'network': ''};
      });
      final ok = await PlatformDialingRegionSource(
        isAndroid: true,
        channel: channel,
        localeCountry: () => 'gb',
      ).read();
      expect(ok.simCountry, 'PK');
      expect(ok.networkCountry, isNull);
      expect(ok.localeCountry, 'GB');

      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'boom');
      });
      final failed = await PlatformDialingRegionSource(
        isAndroid: true,
        channel: channel,
        localeCountry: () => null,
      ).read();
      expect(failed.simCountry, isNull);
      expect(failed.networkCountry, isNull);
      expect(failed.hint, isNull);
    });
  });
}

class _FixedRegion implements DialingRegionSource {
  const _FixedRegion(this.region);

  final DialingRegion region;

  @override
  Future<DialingRegion> read() async => region;
}
