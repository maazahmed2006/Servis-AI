import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../tokens.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Large multi-line prompt box with a circular send button.
///
/// The send button is disabled while the trimmed text is empty. Pressing the
/// keyboard "done" action also calls [onSubmit].
class PromptInput extends StatefulWidget {
  const PromptInput({
    super.key,
    required this.controller,
    required this.onSubmit,
    this.hintText,
    this.footer,
    this.sendTooltip = 'Send',
    this.minLines = 3,
    this.maxLines = 6,
    this.autofocus = false,
    this.focusNode,
  });

  final TextEditingController controller;
  final VoidCallback onSubmit;
  final String? hintText;

  /// Optional widget shown left of the send button (e.g. a short hint).
  final Widget? footer;
  final String sendTooltip;
  final int minLines;
  final int maxLines;
  final bool autofocus;

  /// Optional, so a screen can focus the prompt. Owned by the caller.
  final FocusNode? focusNode;

  @override
  State<PromptInput> createState() => _PromptInputState();
}

class _PromptInputState extends State<PromptInput> {
  FocusNode? _ownFocusNode;
  FocusNode get _focusNode =>
      widget.focusNode ?? (_ownFocusNode ??= FocusNode());
  bool _focused = false;

  void _onFocusChange() {
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(PromptInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownFocusNode)?.removeListener(_onFocusChange);
      _focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _ownFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: AppRadii.lgAll,
        border: Border.all(
          color: _focused ? c.primary.withValues(alpha: 0.6) : c.border,
          width: _focused ? 1.5 : 1,
        ),
        boxShadow: AppShadows.raised(c, theme.brightness),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.xs,
        AppSpacing.xs + AppSpacing.xxs,
        AppSpacing.xs + AppSpacing.xxs,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: widget.controller,
            focusNode: _focusNode,
            autofocus: widget.autofocus,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => widget.onSubmit(),
            style: theme.textTheme.bodyLarge!.copyWith(fontSize: 17),
            cursorColor: c.primary,
            decoration: InputDecoration(
              hintText: widget.hintText,
              hintMaxLines: 3,
              hintStyle: theme.textTheme.bodyLarge!.copyWith(
                fontSize: 17,
                color: c.textSecondary,
              ),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.all(AppSpacing.sm),
            ),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: widget.footer ?? const SizedBox.shrink()),
              const SizedBox(width: AppSpacing.xs),
              ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) {
                  final enabled = widget.controller.text.trim().isNotEmpty;
                  return _SendButton(
                    tooltip: widget.sendTooltip,
                    onPressed: enabled ? widget.onSubmit : null,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        excludeSemantics: true,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: enabled ? c.primary : c.surface,
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: c.primary.withValues(alpha: 0.3),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('prompt-send-button'),
              onTap: onPressed,
              child: Icon(
                PhosphorIconsRegular.arrowUp,
                size: 22,
                color: enabled ? c.onPrimary : c.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
