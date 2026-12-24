import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../design/design.dart';
import '../models/booking.dart';
import '../screens/reschedule_screen.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

class BookingCard extends StatelessWidget {
  final Booking booking;
  const BookingCard({super.key, required this.booking});

  String _formatTimeSlot(String? iso) {
    if (iso == null || iso.isEmpty) return '-';
    try {
      final dt = DateTime.parse(iso).toLocal();
      return DateFormat('hh:mm a').format(dt);
    } catch (_) {
      return iso;
    }
  }

  String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) {
      return DateFormat('dd MMM yyyy').format(DateTime.now());
    }
    try {
      final dt = DateTime.parse(iso).toLocal();
      return DateFormat('dd MMM yyyy').format(dt);
    } catch (_) {
      return iso;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final status = booking.status?.toLowerCase();
    final scheduling = booking.scheduling;
    final alternates = scheduling?['alternate_slots'];
    final hasConflict =
        scheduling?['scheduling_status'] == 'conflict_detected' &&
        alternates is List;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(icon: _headerIcon(status), size: 36),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_headerTitle(status), style: text.titleMedium),
                    if (booking.bookingId != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Booking ID: ${booking.bookingId}',
                        style: text.bodySmall!.copyWith(color: c.textSecondary),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (status != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: StatusPill(
                label: _statusLabel(status),
                tone: _tone(status),
              ),
            ),
          ],
          if (booking.etaMinutes != null) ...[
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Icon(PhosphorIconsRegular.clock, size: 16, color: c.textSecondary),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Arrives in about ${booking.etaMinutes} min',
                    style: text.bodyMedium!.copyWith(color: c.textPrimary),
                  ),
                ),
              ],
            ),
          ],
          if (booking.summary != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              booking.summary!,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ],
          if (scheduling != null) ...[
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: AppRadii.smAll,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _infoRow(
                    context,
                    PhosphorIconsRegular.clock,
                    'Time',
                    _formatTimeSlot(scheduling['assigned_slot']?.toString()),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _infoRow(
                    context,
                    PhosphorIconsRegular.calendarBlank,
                    'Date',
                    _formatDate(booking.createdAt),
                  ),
                ],
              ),
            ),
          ],
          if (hasConflict) ...[
            const SizedBox(height: AppSpacing.md),
            Text('Other available times', style: text.titleSmall),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final slot in alternates)
                  Chip(
                    label: Text(
                      '${_formatDate(slot.toString())} at '
                      '${_formatTimeSlot(slot.toString())}',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            PillButton(
              label: 'Reschedule',
              expand: true,
              trailingIcon: PhosphorIconsRegular.arrowsClockwise,
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const RescheduleScreen(),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  StatusTone _tone(String status) {
    switch (status) {
      case 'confirmed':
        return StatusTone.success;
      case 'pending':
      case 'pending_reschedule':
      case 'pending_sync':
        return StatusTone.warning;
      case 'cancelled':
        return StatusTone.error;
      default:
        return StatusTone.neutral;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'confirmed':
        return 'Confirmed';
      case 'pending':
      case 'pending_sync':
        return 'Pending';
      case 'pending_reschedule':
        return 'Needs a new time';
      case 'cancelled':
        return 'Cancelled';
      default:
        final words = status.replaceAll('_', ' ').trim();
        return words.isEmpty
            ? 'Booked'
            : words[0].toUpperCase() + words.substring(1);
    }
  }

  IconData _headerIcon(String? status) {
    switch (status) {
      case 'pending_reschedule':
        return PhosphorIconsRegular.calendarX;
      case 'pending_sync':
        return PhosphorIconsRegular.hourglass;
      default:
        return PhosphorIconsRegular.calendarCheck;
    }
  }

  String _headerTitle(String? status) {
    switch (status) {
      case 'confirmed':
        return 'Booking confirmed';
      case 'pending_reschedule':
        return 'That time is not available';
      case 'pending_sync':
        return 'Booking received';
      default:
        return 'Booking';
    }
  }

  Widget _infoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: c.textMuted),
        const SizedBox(width: AppSpacing.xs),
        SizedBox(
          width: 56,
          child: Text(
            label,
            style: text.bodyMedium!.copyWith(color: c.textMuted),
          ),
        ),
        Expanded(child: Text(value, style: text.labelLarge)),
      ],
    );
  }
}
