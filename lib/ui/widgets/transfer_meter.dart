import 'package:flutter/material.dart';

class TransferMeter extends StatelessWidget {
  const TransferMeter({
    super.key,
    required this.progress,
    required this.paused,
  });

  final double progress;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final clampedProgress = progress.isNaN
        ? 0.0
        : progress.clamp(0.0, 1.0).toDouble();
    final activeColor = paused
        ? colorScheme.onSurfaceVariant
        : colorScheme.tertiary;
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final percent = (clampedProgress * 100).round();
    final percentText = '$percent%';

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '下载进度',
      value: paused ? '$percentText，已暂停' : percentText,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: SizedBox(
              height: 3,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(1.5),
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    begin: clampedProgress,
                    end: clampedProgress,
                  ),
                  duration: disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, child) {
                    return LinearProgressIndicator(
                      value: value,
                      minHeight: 3,
                      color: activeColor,
                      backgroundColor: colorScheme.outlineVariant,
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          ExcludeSemantics(
            child: Text(
              percentText,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
