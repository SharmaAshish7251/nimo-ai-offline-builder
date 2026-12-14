import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

class MilestoneStep {
  const MilestoneStep({
    required this.label,
    required this.isDone,
    this.isActive = false,
  });

  final String label;
  final bool isDone;
  final bool isActive;
}

class LiveMilestoneCard extends StatelessWidget {
  const LiveMilestoneCard({
    super.key,
    required this.steps,
    required this.isComplete,
    required this.onOpenPreview,
    this.onOpenCode,
    this.onDownloadZip,
  });

  final List<MilestoneStep> steps;
  final bool isComplete;
  final VoidCallback onOpenPreview;
  final VoidCallback? onOpenCode;
  final VoidCallback? onDownloadZip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isComplete
              ? scheme.primary.withValues(alpha: 0.4)
              : scheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...steps.map(
            (step) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 20,
                    child: Center(
                      child: step.isDone
                          ? FaIcon(
                              FontAwesomeIcons.circleCheck,
                              size: 14,
                              color: scheme.primary,
                            )
                          : step.isActive
                          ? SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.primary,
                              ),
                            )
                          : FaIcon(
                              FontAwesomeIcons.circle,
                              size: 10,
                              color: scheme.outline,
                            ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      step.label,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: step.isActive
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isComplete) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onOpenPreview,
                    icon: const FaIcon(FontAwesomeIcons.play, size: 13),
                    label: const Text('Open Preview'),
                  ),
                ),
                if (onOpenCode != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: onOpenCode,
                    icon: const FaIcon(FontAwesomeIcons.code, size: 13),
                    label: const Text('Code'),
                  ),
                ],
                if (onDownloadZip != null) ...[
                  const SizedBox(width: 6),
                  IconButton.outlined(
                    tooltip: 'Compress & Download ZIP',
                    onPressed: onDownloadZip,
                    icon: const FaIcon(FontAwesomeIcons.fileZipper, size: 14),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
