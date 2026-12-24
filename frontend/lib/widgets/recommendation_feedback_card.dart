import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../models/orchestration_response.dart';
import '../providers/customer_providers.dart';
import '../providers/orchestration_provider.dart';
import 'async_states.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Result sets that already received feedback, so the card accepts one
/// submission per response even if it is rebuilt.
final Expando<FeedbackVerdict> _sentFor = Expando('recommendation-feedback');

/// "Were these recommendations useful?" with three answers and an optional
/// comment. Stored only; it does not change ranking (CONTRACT.md).
class RecommendationFeedbackCard extends ConsumerStatefulWidget {
  const RecommendationFeedbackCard({
    super.key,
    required this.response,
    required this.queryText,
  });

  final OrchestrationResponse response;
  final String? queryText;

  @override
  ConsumerState<RecommendationFeedbackCard> createState() =>
      _RecommendationFeedbackCardState();
}

class _RecommendationFeedbackCardState
    extends ConsumerState<RecommendationFeedbackCard> {
  static const _maxComment = 1000;

  FeedbackVerdict? _verdict;
  final _comment = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  List<String> get _placeIds {
    final ids = <String>[];
    final r = widget.response;
    for (final id in [
      r.selectedProvider?.placeId,
      for (final m in r.topMatches ?? const []) m.placeId,
    ]) {
      if (id != null && !ids.contains(id)) ids.add(id);
    }
    return ids.take(20).toList();
  }

  Future<void> _submit() async {
    final verdict = _verdict;
    final query = widget.queryText?.trim();
    if (verdict == null || query == null || query.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final ru = widget.response.requestUnderstanding;
      final comment = _comment.text.trim();
      await ref
          .read(apiServiceProvider)
          .submitRecommendationFeedback(
            queryText: query,
            verdict: verdict,
            serviceType: ru?.serviceType,
            locationText: ru?.resolvedLocation?.label ?? ru?.location,
            comment: comment.isEmpty ? null : comment,
            placeIds: _placeIds,
          );
      _sentFor[widget.response] = verdict;
      ref.invalidate(feedbackHistoryProvider);
      if (mounted) setState(() => _sending = false);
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
    final query = widget.queryText?.trim();
    if (query == null || query.isEmpty) return const SizedBox.shrink();

    final sent = _sentFor[widget.response];
    if (sent != null) {
      return AppCard(
        key: const ValueKey('feedback-thanks'),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Icon(PhosphorIconsRegular.checkCircle, color: c.success, size: 20),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'Thanks for your feedback (${sent.label.toLowerCase()}).',
                style: text.bodyMedium,
              ),
            ),
          ],
        ),
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Were these recommendations useful?', style: text.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final v in FeedbackVerdict.values)
                ChoiceChip(
                  key: ValueKey('verdict-${v.code}'),
                  label: Text(v.label),
                  selected: _verdict == v,
                  onSelected: _sending
                      ? null
                      : (_) => setState(() => _verdict = v),
                ),
            ],
          ),
          if (_verdict != null) ...[
            const SizedBox(height: AppSpacing.sm),
            TextField(
              key: const ValueKey('feedback-comment'),
              controller: _comment,
              maxLength: _maxComment,
              minLines: 1,
              maxLines: 4,
              enabled: !_sending,
              decoration: const InputDecoration(
                labelText: 'Comment (optional)',
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(_error!, style: text.bodySmall!.copyWith(color: c.error)),
          ],
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              key: const ValueKey('feedback-submit'),
              onPressed: _verdict == null || _sending ? null : _submit,
              child: Text(_sending ? 'Sending…' : 'Send feedback'),
            ),
          ),
        ],
      ),
    );
  }
}
