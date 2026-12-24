import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../providers/orchestration_provider.dart';
import 'async_states.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// "Report incorrect info": one of the five contract reasons plus optional
/// details. Reports never change provider data.
Future<void> showReportSheet(
  BuildContext context, {
  required ProviderRef provider,
}) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (_) => _ReportSheet(provider: provider),
  );
  if (sent == true && context.mounted) {
    showSnack(context, 'Thanks. We received your report.');
  }
}

class _ReportSheet extends ConsumerStatefulWidget {
  const _ReportSheet({required this.provider});

  final ProviderRef provider;

  @override
  ConsumerState<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends ConsumerState<_ReportSheet> {
  static const _maxDetails = 1000;

  ReportReason? _reason;
  final _details = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _reason;
    if (reason == null || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final details = _details.text.trim();
      await ref
          .read(apiServiceProvider)
          .reportProvider(
            widget.provider,
            reason,
            details: details.isEmpty ? null : details,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = apiErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Report incorrect info', style: text.headlineSmall),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              'What is wrong with ${widget.provider.name}?',
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final r in ReportReason.values)
              ListTile(
                key: ValueKey('report-${r.code}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  _reason == r
                      ? PhosphorIconsFill.radioButton
                      : PhosphorIconsRegular.circle,
                  color: _reason == r ? c.primary : c.textSecondary,
                ),
                title: Text(r.label, style: text.bodyMedium),
                selected: _reason == r,
                onTap: _sending ? null : () => setState(() => _reason = r),
              ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _details,
              maxLength: _maxDetails,
              minLines: 2,
              maxLines: 5,
              enabled: !_sending,
              decoration: const InputDecoration(
                labelText: 'Details (optional)',
                hintText: 'e.g. the correct phone number',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(_error!, style: text.bodySmall!.copyWith(color: c.error)),
            ],
            const SizedBox(height: AppSpacing.md),
            PillButton(
              key: const ValueKey('report-submit'),
              label: _sending ? 'Sending…' : 'Send report',
              trailingIcon: _sending ? null : PhosphorIconsRegular.paperPlaneRight,
              expand: true,
              onPressed: _reason == null || _sending ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}
