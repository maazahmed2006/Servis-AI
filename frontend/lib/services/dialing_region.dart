import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_info.dart';

/// Upper-case ISO 3166-1 alpha-2 code, or null for anything else.
String? normalizeRegion(Object? raw) {
  if (raw is! String) return null;
  final code = raw.trim().toUpperCase();
  return RegExp(r'^[A-Z]{2}$').hasMatch(code) ? code : null;
}

/// Where the caller's country comes from. Read once per session.
class DialingRegion {
  const DialingRegion({
    this.simCountry,
    this.networkCountry,
    this.localeCountry,
  });

  /// Android SIM country (`TelephonyManager.getSimCountryIso`).
  final String? simCountry;

  /// Android network country (`TelephonyManager.getNetworkCountryIso`).
  final String? networkCountry;

  /// Device locale country, e.g. "PK" from en_PK. Weakest signal.
  final String? localeCountry;

  static const unknown = DialingRegion();

  /// The caller's country when it is known with confidence: SIM and
  /// network country both present and equal. The locale alone never
  /// counts, and SIM != network (roaming) is uncertain.
  String? get confidentRegion {
    final sim = simCountry;
    if (sim == null || networkCountry == null) return null;
    return sim == networkCountry ? sim : null;
  }

  /// Coarse country hint for the backend, priority SIM > network > locale.
  /// Null when nothing is known.
  ({String code, String source})? get hint {
    if (simCountry != null) return (code: simCountry!, source: 'sim');
    if (networkCountry != null) {
      return (code: networkCountry!, source: 'network');
    }
    if (localeCountry != null) return (code: localeCountry!, source: 'locale');
    return null;
  }
}

/// Reads [DialingRegion]. Overridden in tests.
abstract interface class DialingRegionSource {
  /// Never throws; missing values are null.
  Future<DialingRegion> read();
}

/// SIM / network country through the `servis_ai/telephony` channel in
/// `MainActivity.kt` (Android only), plus the device locale everywhere.
/// Web, iOS and desktop never call the channel.
class PlatformDialingRegionSource implements DialingRegionSource {
  PlatformDialingRegionSource({
    bool? isAndroid,
    String? Function()? localeCountry,
    MethodChannel channel = const MethodChannel('servis_ai/telephony'),
  }) : _isAndroid = isAndroid ?? isAndroidApp,
       _localeCountry = localeCountry ?? _deviceLocaleCountry,
       _channel = channel;

  final bool _isAndroid;
  final String? Function() _localeCountry;
  final MethodChannel _channel;

  static String? _deviceLocaleCountry() =>
      WidgetsBinding.instance.platformDispatcher.locale.countryCode;

  @override
  Future<DialingRegion> read() async {
    String? sim;
    String? network;
    if (_isAndroid) {
      try {
        final map = await _channel.invokeMapMethod<String, Object?>(
          'getCountryIso',
        );
        sim = normalizeRegion(map?['sim']);
        network = normalizeRegion(map?['network']);
      } catch (e) {
        debugPrint('telephony country lookup failed: $e');
      }
    }
    String? locale;
    try {
      locale = normalizeRegion(_localeCountry());
    } catch (_) {
      locale = null;
    }
    return DialingRegion(
      simCountry: sim,
      networkCountry: network,
      localeCountry: locale,
    );
  }
}

final dialingRegionSourceProvider = Provider<DialingRegionSource>(
  (ref) => PlatformDialingRegionSource(),
);

/// Read once and cached for the session (not auto-disposed).
final dialingRegionProvider = FutureProvider<DialingRegion>(
  (ref) => ref.watch(dialingRegionSourceProvider).read(),
);
