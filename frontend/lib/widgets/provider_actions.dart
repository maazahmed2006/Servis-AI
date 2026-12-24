import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/design.dart';
import '../models/provider.dart';
import '../services/dialing_region.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Opens a link outside the app. Returns false when nothing could open it.
typedef LinkOpener = Future<bool> Function(Uri uri);

Future<bool> _launch(Uri uri) => launchUrl(
  uri,
  mode: uri.scheme == 'tel'
      ? LaunchMode.platformDefault
      : LaunchMode.externalApplication,
);

/// Overridden in tests to record links instead of launching them.
final linkOpenerProvider = Provider<LinkOpener>((ref) => _launch);

/// Display formatting that may appear in a stored number: whitespace,
/// dashes, dots and parentheses.
final _phoneFormatting = RegExp(r'[\s\-.()]');

/// An optional leading '+' followed only by digits.
final _dialable = RegExp(r'^\+?[0-9]+$');

/// [raw] with formatting characters removed, or null when it is not a
/// plausible phone number (letters or other symbols, a '+' that is not
/// leading, '+0...', fewer than 7 or more than 15 digits).
///
/// Digits are never added, removed or rewritten: converting between
/// national and international form is the backend's job (`phone_dial`).
String? dialString(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.trim().replaceAll(_phoneFormatting, '');
  if (!_dialable.hasMatch(cleaned)) return null;
  final international = cleaned.startsWith('+');
  final digits = international ? cleaned.substring(1) : cleaned;
  if (digits.length < 7 || digits.length > 15) return null;
  // E.164 country codes never start with 0.
  if (international && digits.startsWith('0')) return null;
  return cleaned;
}

/// `tel:` link for [p], or null (no Call button).
///
/// [callerRegion] is the caller's country when known with confidence
/// ([DialingRegion.confidentRegion]: Android SIM and network country equal),
/// else null. The national number is dialled only when it equals the
/// number's [ProviderListing.phoneRegion]; otherwise the E.164 `phone_dial`.
/// Without `phone_dial`, falls back to the international number (reaches
/// the right line from any country), then the local one. The displayed
/// number is not affected.
Uri? phoneUri(ProviderListing p, {String? callerRegion}) {
  final caller = normalizeRegion(callerRegion);
  final national = caller != null && caller == normalizeRegion(p.phoneRegion)
      ? dialString(p.phoneNationalDial)
      : null;
  final number =
      national ??
      dialString(p.phoneDial) ??
      dialString(p.phoneInternational) ??
      dialString(p.phone);
  if (number == null) return null;
  return Uri(scheme: 'tel', path: number);
}

/// Parses an http(s) link from the response. Anything else is ignored so a
/// bad value can't open an unexpected scheme.
Uri? webUri(String? raw) {
  if (raw == null) return null;
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return uri;
}

class _Action {
  const _Action(this.icon, this.label, this.uri, this.failure);

  final IconData icon;
  final String label;
  final Uri uri;
  final String failure;
}

/// Call / Menu / Website / Directions buttons. Each one only appears when
/// the result has the matching link. Call is first and filled.
class ProviderActions extends ConsumerWidget {
  const ProviderActions({
    super.key,
    required this.provider,
    this.mapsLabel = 'Directions',
  });

  final ProviderListing provider;

  /// "Directions" on cards, "Open in Google Maps" in the details sheet.
  final String mapsLabel;

  static bool hasAny(ProviderListing p) =>
      phoneUri(p) != null ||
      webUri(p.menuUrl) != null ||
      webUri(p.website) != null ||
      webUri(p.mapsUrl) != null;

  Future<void> _open(BuildContext context, WidgetRef ref, _Action a) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final opener = ref.read(linkOpenerProvider);
    var ok = false;
    try {
      ok = await opener(a.uri);
    } catch (e) {
      debugPrint('open link failed: $e');
      ok = false;
    }
    if (!ok) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(a.failure)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Local vs international is decided here, on the device, from the
    // session's cached SIM / network country. Still loading or unknown
    // means uncertain, so the E.164 number is used.
    final callerRegion = ref
        .watch(dialingRegionProvider)
        .value
        ?.confidentRegion;
    final tel = phoneUri(provider, callerRegion: callerRegion);
    final menu = webUri(provider.menuUrl);
    final site = webUri(provider.website);
    final maps = webUri(provider.mapsUrl);
    final actions = <_Action>[
      if (tel != null)
        _Action(
          PhosphorIconsRegular.phone,
          'Call',
          tel,
          "Couldn't start a call on this device.",
        ),
      if (menu != null)
        _Action(
          PhosphorIconsRegular.forkKnife,
          'Menu',
          menu,
          "Couldn't open the menu.",
        ),
      if (site != null)
        _Action(
          PhosphorIconsRegular.globe,
          'Website',
          site,
          "Couldn't open the website.",
        ),
      if (maps != null)
        _Action(
          PhosphorIconsRegular.navigationArrow,
          mapsLabel,
          maps,
          "Couldn't open the map.",
        ),
    ];
    if (actions.isEmpty) return const SizedBox.shrink();

    final c = context.appColors;
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    const padding = EdgeInsets.symmetric(
      horizontal: AppSpacing.md,
      vertical: AppSpacing.xs + 2,
    );
    const minSize = Size(0, 44);

    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final a in actions)
          if (a.uri.scheme == 'tel')
            FilledButton.icon(
              key: const ValueKey('action-call'),
              onPressed: () => _open(context, ref, a),
              icon: Icon(a.icon, size: 18),
              label: Text(a.label),
              style: FilledButton.styleFrom(
                minimumSize: minSize,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.xs + 2,
                ),
                textStyle: labelStyle,
              ),
            )
          else
            OutlinedButton.icon(
              key: ValueKey('action-${a.label}'),
              onPressed: () => _open(context, ref, a),
              icon: Icon(a.icon, size: 18, color: c.primary),
              label: Text(a.label),
              style: OutlinedButton.styleFrom(
                minimumSize: minSize,
                padding: padding,
                textStyle: labelStyle,
              ),
            ),
      ],
    );
  }
}
