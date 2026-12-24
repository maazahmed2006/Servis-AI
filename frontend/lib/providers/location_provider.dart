import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/location_service.dart';

/// Device location access. Overridden in tests with a fake.
final locationServiceProvider = Provider<LocationService>(
  (ref) => const GeolocatorLocationService(),
);

// ─── First-launch explanation flag ───────────────────────────

/// Remembers whether the first-launch location explanation was shown.
abstract interface class LocationPromptStore {
  /// True when it was shown before. Also true when storage is unavailable,
  /// so a broken store never makes the app ask on every launch.
  Future<bool> wasShown();
  Future<void> markShown();
}

class SharedPrefsLocationPromptStore implements LocationPromptStore {
  const SharedPrefsLocationPromptStore();

  static const key = 'location_prompt_shown_v1';

  @override
  Future<bool> wasShown() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? false;
    } catch (e) {
      debugPrint('location prompt flag unreadable: $e');
      return true;
    }
  }

  @override
  Future<void> markShown() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, true);
    } catch (e) {
      debugPrint('location prompt flag not saved: $e');
    }
  }
}

final locationPromptStoreProvider = Provider<LocationPromptStore>(
  (ref) => const SharedPrefsLocationPromptStore(),
);

// ─── GPS permission + last position (in memory only) ─────────

class DeviceLocationState {
  const DeviceLocationState({
    this.access,
    this.position,
    this.fetching = false,
  });

  /// Null until checked.
  final LocationAccess? access;

  /// Last position obtained this session. Never persisted.
  final DevicePosition? position;
  final bool fetching;
}

/// GPS permission state and the last position. The per-search choice
/// ("Use my current location") lives in [useCurrentLocationProvider].
class DeviceLocationNotifier extends Notifier<DeviceLocationState> {
  /// A position this recent is reused instead of asking the GPS again.
  static const reuseFor = Duration(minutes: 1);

  @override
  DeviceLocationState build() => const DeviceLocationState();

  LocationService get _service => ref.read(locationServiceProvider);

  void _set({
    LocationAccess? access,
    DevicePosition? position,
    bool keepPosition = true,
    bool? fetching,
  }) {
    state = DeviceLocationState(
      access: access ?? state.access,
      position: position ?? (keepPosition ? state.position : null),
      fetching: fetching ?? state.fetching,
    );
  }

  Future<LocationAccess> refreshAccess() async {
    final access = await _service.checkAccess();
    _set(access: access, keepPosition: access == LocationAccess.granted);
    return access;
  }

  Future<LocationAccess> requestPermission() async {
    final access = await _service.requestPermission();
    _set(access: access, keepPosition: access == LocationAccess.granted);
    return access;
  }

  /// A recent position, or a new one from the device, or null.
  Future<DevicePosition?> fetchPosition() async {
    final cached = state.position;
    if (cached != null &&
        DateTime.now().difference(cached.timestamp).abs() < reuseFor) {
      return cached;
    }
    _set(fetching: true);
    DevicePosition? position;
    try {
      position = await _service.currentPosition();
    } catch (_) {
      position = null;
    }
    _set(position: position, keepPosition: false, fetching: false);
    return position;
  }

  Future<bool> openAppSettings() => _service.openAppSettings();
  Future<bool> openLocationSettings() => _service.openLocationSettings();
}

final deviceLocationProvider =
    NotifierProvider<DeviceLocationNotifier, DeviceLocationState>(
      DeviceLocationNotifier.new,
    );

// ─── Per-search choice ───────────────────────────────────────

/// The "Use my current location" checkbox. Unchecked on every app start.
class UseCurrentLocationNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

final useCurrentLocationProvider =
    NotifierProvider<UseCurrentLocationNotifier, bool>(
      UseCurrentLocationNotifier.new,
    );
