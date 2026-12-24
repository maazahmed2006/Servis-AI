import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/design.dart';
import '../models/customer.dart';
import '../providers/orchestration_provider.dart';
import '../widgets/async_states.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Write or edit the user's review of one provider. Overall rating is
/// required; the four sub-ratings, "problem resolved" and the text are
/// optional. No images in v1. Pops with true after saving.
class ReviewFormScreen extends ConsumerStatefulWidget {
  const ReviewFormScreen({super.key, required this.provider, this.existing});

  final ProviderRef provider;
  final Review? existing;

  @override
  ConsumerState<ReviewFormScreen> createState() => _ReviewFormScreenState();
}

class _ReviewFormScreenState extends ConsumerState<ReviewFormScreen> {
  late int? _overall = widget.existing?.overall;
  late int? _quality = widget.existing?.quality;
  late int? _professionalism = widget.existing?.professionalism;
  late int? _punctuality = widget.existing?.punctuality;
  late int? _pricing = widget.existing?.pricingFairness;
  late bool? _resolved = widget.existing?.problemResolved;
  late final _body = TextEditingController(text: widget.existing?.body);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final overall = _overall;
    if (overall == null || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(apiServiceProvider)
          .putMyReview(
            widget.provider,
            ReviewDraft(
              overall: overall,
              quality: _quality,
              professionalism: _professionalism,
              punctuality: _punctuality,
              pricingFairness: _pricing,
              problemResolved: _resolved,
              body: _body.text.trim(),
            ),
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = apiErrorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    final editing = widget.existing != null;

    return PageFrame(
      title: editing ? 'Edit review' : 'Write a review',
      leading: const BackTileButton(),
      children: [
        Text(widget.provider.name, style: text.headlineSmall),
        Text(
          'Your review is shown to other Servis AI users as self-reported. '
          'It does not change the Google rating.',
          style: text.bodySmall,
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Overall rating (required)', style: text.titleSmall),
              const SizedBox(height: AppSpacing.xs),
              StarPicker(
                key: const ValueKey('review-overall'),
                value: _overall,
                size: 36,
                onChanged: (v) => setState(() => _overall = v),
              ),
            ],
          ),
        ),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Details (optional)', style: text.titleSmall),
              const SizedBox(height: AppSpacing.xs),
              _SubRating(
                label: 'Quality',
                value: _quality,
                onChanged: (v) => setState(() => _quality = v),
              ),
              _SubRating(
                label: 'Professionalism',
                value: _professionalism,
                onChanged: (v) => setState(() => _professionalism = v),
              ),
              _SubRating(
                label: 'Punctuality',
                value: _punctuality,
                onChanged: (v) => setState(() => _punctuality = v),
              ),
              _SubRating(
                label: 'Pricing fairness',
                value: _pricing,
                onChanged: (v) => setState(() => _pricing = v),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('Was your problem resolved?', style: text.bodyMedium),
              const SizedBox(height: AppSpacing.xs),
              SegmentedTabs<int>(
                segments: const [(1, 'Yes'), (0, 'No'), (-1, 'Skip')],
                selected: switch (_resolved) {
                  true => 1,
                  false => 0,
                  null => -1,
                },
                onChanged: (v) => setState(
                  () => _resolved = switch (v) {
                    1 => true,
                    0 => false,
                    _ => null,
                  },
                ),
              ),
            ],
          ),
        ),
        TextField(
          key: const ValueKey('review-body'),
          controller: _body,
          maxLength: ReviewDraft.maxBody,
          minLines: 4,
          maxLines: 8,
          enabled: !_saving,
          decoration: const InputDecoration(
            labelText: 'Your experience (optional)',
            hintText: 'What went well? What could be better?',
            alignLabelWithHint: true,
          ),
        ),
        if (_error != null)
          Text(_error!, style: text.bodyMedium!.copyWith(color: c.error)),
        PillButton(
          key: const ValueKey('review-submit'),
          label: _saving
              ? 'Saving…'
              : (editing ? 'Save changes' : 'Post review'),
          trailingIcon: _saving ? null : PhosphorIconsRegular.check,
          expand: true,
          onPressed: _overall == null || _saving ? null : _submit,
        ),
      ],
    );
  }
}

class _SubRating extends StatelessWidget {
  const _SubRating({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: text.bodyMedium!.copyWith(color: c.textSecondary),
            ),
          ),
          StarPicker(value: value, size: 26, onChanged: onChanged),
          SizedBox(
            width: 40,
            child: value == null
                ? null
                : IconButton(
                    tooltip: 'Clear $label',
                    iconSize: 18,
                    onPressed: () => onChanged(null),
                    icon: Icon(PhosphorIconsRegular.x, color: c.textSecondary),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Tappable 1-5 stars.
class StarPicker extends StatelessWidget {
  const StarPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 28,
  });

  final int? value;
  final ValueChanged<int> onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Semantics(
            button: true,
            selected: value == i,
            label: '$i star${i == 1 ? '' : 's'}',
            excludeSemantics: true,
            child: InkResponse(
              key: ValueKey('star-$i'),
              radius: size * 0.7,
              onTap: () => onChanged(i),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(
                  (value ?? 0) >= i
                      ? PhosphorIconsFill.star
                      : PhosphorIconsRegular.star,
                  size: size,
                  color: (value ?? 0) >= i ? c.primary : c.textSecondary,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
