import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

enum NimoToastKind { info, success, warning, error, remotePush }

class NimoToastData {
  const NimoToastData({
    required this.id,
    required this.message,
    this.kind = NimoToastKind.info,
    this.actionLabel,
    this.onAction,
    this.topPosition = false,
    this.duration = const Duration(seconds: 3),
  });

  final String id;
  final String message;
  final NimoToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool topPosition;
  final Duration duration;
}

class NimoToastOverlay extends StatelessWidget {
  const NimoToastOverlay({
    super.key,
    required this.toast,
    required this.onDismiss,
    required this.child,
  });

  final NimoToastData? toast;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final current = toast;
    return Stack(
      children: [
        child,
        if (current != null)
          Positioned(
            left: 16,
            right: 16,
            top: current.topPosition
                ? MediaQuery.paddingOf(context).top + 60
                : null,
            bottom: current.topPosition
                ? null
                : MediaQuery.viewInsetsOf(context).bottom + 84,
            child: _ToastPill(
              key: ValueKey(current.id),
              data: current,
              onDismiss: onDismiss,
            ),
          ),
      ],
    );
  }
}

class _ToastPill extends StatefulWidget {
  const _ToastPill({super.key, required this.data, required this.onDismiss});

  final NimoToastData data;
  final VoidCallback onDismiss;

  @override
  State<_ToastPill> createState() => _ToastPillState();
}

class _ToastPillState extends State<_ToastPill>
    with SingleTickerProviderStateMixin {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    HapticFeedback.selectionClick();
    _timer = Timer(widget.data.duration, () {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (FaIconData icon, Color accent) = switch (widget.data.kind) {
      NimoToastKind.success => (FontAwesomeIcons.circleCheck, Colors.green),
      NimoToastKind.warning => (
        FontAwesomeIcons.triangleExclamation,
        Colors.orange,
      ),
      NimoToastKind.error => (FontAwesomeIcons.circleExclamation, scheme.error),
      NimoToastKind.remotePush => (FontAwesomeIcons.bell, scheme.primary),
      NimoToastKind.info => (FontAwesomeIcons.circleInfo, scheme.primary),
    };

    return Dismissible(
      key: ValueKey('dismiss_${widget.data.id}'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => widget.onDismiss(),
      child: Material(
        elevation: 6,
        shadowColor: Colors.black.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(18),
        color: scheme.surfaceContainerHigh,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(child: FaIcon(icon, size: 15, color: accent)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.data.message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
              if (widget.data.actionLabel != null &&
                  widget.data.onAction != null) ...[
                const SizedBox(width: 8),
                FilledButton.tonal(
                onPressed: () {
                  widget.data.onAction?.call();
                  widget.onDismiss();
                },
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: Text(widget.data.actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
