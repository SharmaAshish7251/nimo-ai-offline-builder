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
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: isComplete
                      ? scheme.primary.withValues(alpha: 0.55)
                      : scheme.outlineVariant.withValues(alpha: 0.6),
                  width: 2,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: steps
                  .map(
                    (step) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3.5),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 18,
                            child: Center(
                              child: step.isDone
                                  ? FaIcon(
                                      FontAwesomeIcons.circleCheck,
                                      size: 13,
                                      color: scheme.primary,
                                    )
                                  : step.isActive
                                  ? SizedBox(
                                      width: 11,
                                      height: 11,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: scheme.primary,
                                      ),
                                    )
                                  : FaIcon(
                                      FontAwesomeIcons.circle,
                                      size: 9,
                                      color: scheme.outline,
                                    ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              step.label,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    fontSize: 13.5,
                                    fontWeight: step.isActive
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          if (isComplete) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: onOpenPreview,
                    icon: const FaIcon(FontAwesomeIcons.play, size: 12),
                    label: const Text('Open Preview'),
                  ),
                ),
                if (onOpenCode != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: onOpenCode,
                    icon: const FaIcon(FontAwesomeIcons.code, size: 12),
                    label: const Text('Code'),
                  ),
                ],
                if (onDownloadZip != null) ...[
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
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
