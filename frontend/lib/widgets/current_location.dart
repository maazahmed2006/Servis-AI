import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../providers/location_provider.dart';
import '../services/location_service.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// "±25 m" / "±1.2 km", or null when the accuracy is unknown.
String? formatAccuracy(double? metres) {
  if (metres == null || metres <= 0) return null;
  if (metres < 1000) return '±${metres.round()} m';
  return '±${(metres / 1000).toStringAsFixed(1)} km';
}

// ─── First-launch explanation ────────────────────────────────

/// Shows the one-time location explanation, then the OS prompt on "Allow".
/// Runs once per install (flag in shared_preferences). Skipped when access
/// is already granted, permanently denied or not supported. Never blocks:
/// "Not now" just closes it.
Future<void> maybeShowLocationIntro(BuildContext context, WidgetRef ref) async {
  final store = ref.read(locationPromptStoreProvider);
  if (await store.wasShown()) return;
  final location = ref.read(deviceLocationProvider.notifier);
  final access = await location.refreshAccess();
  await store.markShown();
  if (access == LocationAccess.granted ||
      access == LocationAccess.deniedForever ||
      access == LocationAccess.unsupported) {
    return;
  }
  if (!context.mounted) return;

  final c = context.appColors;
  final allow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('location-intro-dialog'),
      icon: Icon(PhosphorIconsRegular.navigationArrow, color: c.primary),
      title: const Text('Find providers near you'),
      content: const Text(
        'Your location helps us find service providers near you. It is '
        'optional, and you can change it later in your device settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          style: TextButton.styleFrom(foregroundColor: c.textPrimary),
          child: const Text('Not now'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Allow'),
        ),
      ],
    ),
  );
  if (allow == true) await location.requestPermission();
}

// ─── "Location needed" dialog (Case E) ───────────────────────

enum _Problem { denied, deniedForever, servicesOff, unavailable, unsupported }

enum _Choice { enable, manual, cancel }

_Problem _problemFor(LocationAccess access) => switch (access) {
  LocationAccess.denied => _Problem.denied,
  LocationAccess.deniedForever => _Problem.deniedForever,
  LocationAccess.servicesOff => _Problem.servicesOff,
  LocationAccess.unsupported => _Problem.unsupported,
  // Granted, but no position.
  LocationAccess.granted => _Problem.unavailable,
};

Future<_Choice> _showLocationNeeded(
  BuildContext context,
  _Problem problem,
) async {
  final c = context.appColors;
  final message = switch (problem) {
    _Problem.denied =>
      'Searching near your current location needs location permission. '
          'Allow it, or type your area and city instead.',
    _Problem.deniedForever =>
      kIsWeb
          ? 'Location is blocked for this site. Allow it in your browser '
                'settings and try again, or type your area and city instead.'
          : 'Location permission is turned off for Servis AI. Turn it on in '
                'the app settings and try again, or type your area and city '
                'instead.',
    _Problem.servicesOff =>
      'Location is switched off on this device. Turn it on and try again, '
          'or type your area and city instead.',
    _Problem.unavailable =>
      "We couldn't get your current location. Try again, or type your "
          'area and city instead.',
    _Problem.unsupported =>
      "Location isn't available on this device. Please type your area and "
          'city instead.',
  };
  // Web cannot open browser settings for the user.
  final String? enableLabel = switch (problem) {
    _Problem.unsupported => null,
    _Problem.deniedForever when kIsWeb => null,
    _Problem.unavailable => 'Try again',
    _ => 'Enable location',
  };

  final choice = await showDialog<_Choice>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('location-needed-dialog'),
      icon: Icon(PhosphorIconsRegular.gpsSlash, color: c.primary),
      title: const Text('Location needed for this option'),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _Choice.cancel),
          style: TextButton.styleFrom(foregroundColor: c.textPrimary),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _Choice.manual),
          style: TextButton.styleFrom(foregroundColor: c.textPrimary),
          child: const Text('Enter location manually'),
        ),
        if (enableLabel != null)
          TextButton(
            onPressed: () => Navigator.pop(context, _Choice.enable),
            child: Text(enableLabel),
          ),
      ],
    ),
  );
  return choice ?? _Choice.cancel;
}

/// Gets the position for a search with "Use my current location" ticked.
///
/// Returns null when the search must not be sent: permission denied or
/// permanently denied, location services off, or no position. In those
/// cases it shows the "Location needed" dialog:
/// - "Enable location" asks for permission again (and continues when it is
///   granted), or opens the app / location settings,
/// - "Enter location manually" unticks the box and calls
///   [onEnterManually] (focus the prompt),
/// - "Cancel" does nothing.
///
/// [showUnavailableFirst] opens the dialog straight away as "couldn't get
/// your location", e.g. for a `current_location_unavailable` answer from
/// the backend.
Future<DevicePosition?> ensureCurrentLocation(
  BuildContext context,
  WidgetRef ref, {
  required VoidCallback onEnterManually,
  bool showUnavailableFirst = false,
}) async {
  final location = ref.read(deviceLocationProvider.notifier);
  var skipCheck = showUnavailableFirst;
  for (var attempt = 0; attempt < 3; attempt++) {
    _Problem problem;
    if (skipCheck) {
      skipCheck = false;
      problem = _Problem.unavailable;
    } else {
      final access = await location.refreshAccess();
      if (access == LocationAccess.granted) {
        final position = await location.fetchPosition();
        if (position != null) return position;
      }
      problem = _problemFor(access);
    }
    if (!context.mounted) return null;

    final choice = await _showLocationNeeded(context, problem);
    switch (choice) {
      case _Choice.cancel:
        return null;
      case _Choice.manual:
        ref.read(useCurrentLocationProvider.notifier).set(false);
        onEnterManually();
        return null;
      case _Choice.enable:
        switch (problem) {
          case _Problem.denied:
            // Shows the OS prompt; the next loop pass re-checks and, when
            // granted, fetches the position and continues the search.
            await location.requestPermission();
            continue;
          case _Problem.deniedForever:
            await location.openAppSettings();
            return null;
          case _Problem.servicesOff:
            await location.openLocationSettings();
            return null;
          case _Problem.unavailable:
            continue;
          case _Problem.unsupported:
            return null;
        }
    }
  }
  return null;
}

// ─── Checkbox below the prompt ───────────────────────────────

/// "Use my current location" checkbox with a pill that confirms the choice.
/// The checkbox is the per-search choice ([useCurrentLocationProvider]);
/// ticking it never prompts, it only warms up a position when permission
/// is already granted.
class CurrentLocationToggle extends ConsumerWidget {
  const CurrentLocationToggle({super.key, this.enabled = true});

  final bool enabled;

  Future<void> _onChanged(WidgetRef ref, bool value) async {
    ref.read(useCurrentLocationProvider.notifier).set(value);
    if (!value) return;
    final location = ref.read(deviceLocationProvider.notifier);
    if (await location.refreshAccess() == LocationAccess.granted) {
      await location.fetchPosition();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(useCurrentLocationProvider);
    final device = ref.watch(deviceLocationProvider);
    final text = Theme.of(context).textTheme;
    final c = context.appColors;

    final accuracy = formatAccuracy(device.position?.accuracyM);
    final pill = device.fetching
        ? 'Getting your location…'
        : accuracy == null
        ? 'Using your current location'
        : 'Using your current location ($accuracy)';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: InkWell(
            borderRadius: AppRadii.smAll,
            onTap: enabled ? () => _onChanged(ref, !on) : null,
            child: Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    key: const ValueKey('use-current-location'),
                    value: on,
                    onChanged: enabled
                        ? (v) => _onChanged(ref, v ?? false)
                        : null,
                  ),
                  Flexible(
                    child: Text(
                      'Use my current location',
                      style: text.bodyMedium!.copyWith(color: c.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (on) ...[
          const SizedBox(height: AppSpacing.xxs),
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.xs),
            child: StatusPill(
              key: const ValueKey('current-location-pill'),
              label: pill,
              tone: StatusTone.accent,
            ),
          ),
        ],
      ],
    );
  }
}
