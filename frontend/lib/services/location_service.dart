import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Location permission as the app needs it. Location services being off is
/// its own case, separate from a denied permission.
enum LocationAccess {
  /// Permission granted and location services on.
  granted,

  /// Not granted yet; asking again shows the OS prompt.
  denied,

  /// Denied for good; only the app settings can change it.
  deniedForever,

  /// Device location services are switched off.
  servicesOff,

  /// No location support on this platform or browser.
  unsupported,
}

/// A device position. Kept in memory only, never written to disk.
class DevicePosition {
  const DevicePosition({
    required this.lat,
    required this.lng,
    this.accuracyM,
    required this.timestamp,
  });

  final double lat;
  final double lng;

  /// Radius in metres, when the platform reports it.
  final double? accuracyM;
  final DateTime timestamp;

  /// The `current_location` object of POST /api/orchestrate.
  Map<String, dynamic> toJson() => {
    'lat': lat,
    'lng': lng,
    'accuracy_m': accuracyM,
  };
}

/// Device location access. Overridden in tests with a fake.
abstract interface class LocationService {
  /// Current access without showing any prompt.
  Future<LocationAccess> checkAccess();

  /// Shows the OS permission prompt when allowed, then returns the access.
  Future<LocationAccess> requestPermission();

  /// A fresh position, or a last known one younger than 10 minutes, or
  /// null. Never throws.
  Future<DevicePosition?> currentPosition();

  Future<bool> openAppSettings();
  Future<bool> openLocationSettings();
}

/// [LocationService] backed by `geolocator` (Android, iOS, web, Windows).
/// Any plugin error is treated as "location unavailable".
class GeolocatorLocationService implements LocationService {
  const GeolocatorLocationService({
    this.timeout = const Duration(seconds: 10),
    this.maxLastKnownAge = const Duration(minutes: 10),
  });

  final Duration timeout;
  final Duration maxLastKnownAge;

  static LocationAccess _map(LocationPermission p) => switch (p) {
    LocationPermission.always ||
    LocationPermission.whileInUse => LocationAccess.granted,
    LocationPermission.deniedForever => LocationAccess.deniedForever,
    LocationPermission.denied ||
    LocationPermission.unableToDetermine => LocationAccess.denied,
  };

  @override
  Future<LocationAccess> checkAccess() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return LocationAccess.servicesOff;
      }
      return _map(await Geolocator.checkPermission());
    } catch (e) {
      debugPrint('location check failed: $e');
      return LocationAccess.unsupported;
    }
  }

  @override
  Future<LocationAccess> requestPermission() async {
    try {
      final permission = _map(await Geolocator.requestPermission());
      if (permission != LocationAccess.granted) return permission;
      return await Geolocator.isLocationServiceEnabled()
          ? LocationAccess.granted
          : LocationAccess.servicesOff;
    } catch (e) {
      debugPrint('location request failed: $e');
      return LocationAccess.unsupported;
    }
  }

  static DevicePosition _from(Position p) => DevicePosition(
    lat: p.latitude,
    lng: p.longitude,
    accuracyM: p.accuracy > 0 ? p.accuracy : null,
    timestamp: p.timestamp,
  );

  @override
  Future<DevicePosition?> currentPosition() async {
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
        // Backstop in case a platform ignores timeLimit.
      ).timeout(timeout + const Duration(seconds: 2));
      return _from(p);
    } catch (e) {
      debugPrint('current position failed: $e');
    }
    try {
      // Not available on web; the catch covers that.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null &&
          DateTime.now().difference(last.timestamp) < maxLastKnownAge) {
        return _from(last);
      }
    } catch (e) {
      debugPrint('last known position failed: $e');
    }
    return null;
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openLocationSettings() async {
    try {
      return await Geolocator.openLocationSettings();
    } catch (_) {
      return false;
    }
  }
}
