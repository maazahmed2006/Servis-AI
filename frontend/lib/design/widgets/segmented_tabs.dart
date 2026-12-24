import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';

/// Pill-shaped segmented control with equal-width segments.
///
/// Labels shrink to fit instead of overflowing on narrow phones.
class SegmentedTabs<T> extends StatelessWidget {
  const SegmentedTabs({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  /// Value and label for each segment, in display order.
  final List<(T, String)> segments;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final brightness = Theme.of(context).brightness;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.xxs),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: AppRadii.pillAll,
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          for (final (value, label) in segments)
            Expanded(
              child: _Segment(
                key: ValueKey('segment-$label'),
                label: label,
                selected: value == selected,
                onTap: () => onChanged(value),
                style: text.labelLarge!,
                colors: c,
                brightness: brightness,
              ),
            ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.style,
    required this.colors,
    required this.brightness,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final TextStyle style;
  final AppColors colors;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: selected ? c.card : Colors.transparent,
          borderRadius: AppRadii.pillAll,
          border: Border.all(
            color: selected ? c.border : Colors.transparent,
          ),
          boxShadow: selected ? AppShadows.soft(c, brightness) : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xs,
                ),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: style.copyWith(
                        color: selected ? c.textPrimary : c.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
