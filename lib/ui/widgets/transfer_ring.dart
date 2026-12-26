import 'dart:math' as math;

import 'app_motion.dart';

import 'package:flutter/material.dart';

enum TransferState { waiting, running, paused, failed, done }

class TransferRing extends StatelessWidget {
  const TransferRing({
    super.key,
    required this.state,
    this.fraction = 0,
    this.onTap,
    required this.label,
  });
  final TransferState state;
  final double fraction;
  final VoidCallback? onTap;
  final String label;

  static double _clampFraction(double v) {
    if (v.isNaN) return 0;
    if (v == double.infinity) return 1;
    if (v == double.negativeInfinity) return 0;
    return v.clamp(0.0, 1.0).toDouble();
  }

  String _status(double f) {
    final p = '${(f * 100).round()}%';
    switch (state) {
      case TransferState.waiting:
        return '等待下载';
      case TransferState.running:
        return '下载中， $p';
      case TransferState.paused:
        return '已暂停， $p';
      case TransferState.failed:
        return '失败， $p';
      case TransferState.done:
        return '已完成';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final high = MediaQuery.highContrastOf(context);
    final f = _clampFraction(fraction);
    final status = _status(f);
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 220);
    return Semantics(
      container: true,
      label: label,
      value: status,
      button: onTap != null,
      enabled: onTap != null,
      onTap: onTap,
      child: ExcludeSemantics(
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: SizedBox(
            width: 48,
            height: 48,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Center(
                child: MotionPress(
                  scale: .9,
                  enabled: onTap != null,
                  child: RepaintBoundary(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: f, end: f),
                      duration: reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 180),
                      curve: Curves.easeOutQuad,
                      builder: (context, progress, _) =>
                          TweenAnimationBuilder<double>(
                            key: ValueKey(state),
                            tween: Tween<double>(begin: 0, end: 1),
                            duration: dur,
                            curve: Curves.easeOutCubic,
                            builder: (context, t, _) => CustomPaint(
                              size: const Size.square(34),
                              painter: _TransferRingPainter(
                                state: state,
                                fraction: progress,
                                accent: cs.tertiary,
                                error: cs.error,
                                muted: cs.onSurfaceVariant,
                                highContrast: high,
                                checkProgress: t,
                              ),
                            ),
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

class _TransferRingPainter extends CustomPainter {
  _TransferRingPainter({
    required this.state,
    required this.fraction,
    required this.accent,
    required this.error,
    required this.muted,
    required this.highContrast,
    required this.checkProgress,
  });
  final TransferState state;
  final double fraction;
  final Color accent, error, muted;
  final bool highContrast;
  final double checkProgress;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final stroke = highContrast ? 3.5 : 2.4;
    final r = (size.shortestSide - stroke) / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    final track = muted.withValues(alpha: highContrast ? 0.55 : 0.22);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, base..color = track);
    if (fraction > 0) {
      final arcColor = state == TransferState.failed
          ? error
          : (state == TransferState.waiting ? muted : accent);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        base..color = arcColor,
      );
    }
    if (state != TransferState.done && checkProgress < 1) {
      canvas.translate(c.dx, c.dy);
      canvas.scale(.65 + .35 * checkProgress);
      canvas.translate(-c.dx, -c.dy);
    }
    final icon = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = highContrast ? 2.6 : 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (state) {
      case TransferState.waiting:
        icon.color = muted;
        canvas.drawCircle(c, 5, icon);
        canvas.drawLine(c + const Offset(0, -3), c, icon);
        canvas.drawLine(c, c + const Offset(2.5, 1.5), icon);
        break;
      case TransferState.running:
        icon.color = accent;
        canvas.drawLine(
          c + const Offset(-2.2, -3.5),
          c + const Offset(-2.2, 3.5),
          icon,
        );
        canvas.drawLine(
          c + const Offset(2.2, -3.5),
          c + const Offset(2.2, 3.5),
          icon,
        );
        break;
      case TransferState.paused:
        final p = Paint()
          ..color = accent
          ..style = PaintingStyle.fill;
        final path = Path()
          ..moveTo(c.dx - 2.5, c.dy - 4)
          ..lineTo(c.dx + 4, c.dy)
          ..lineTo(c.dx - 2.5, c.dy + 4)
          ..close();
        canvas.drawPath(path, p);
        break;
      case TransferState.failed:
        // A counter-clockwise refresh glyph, with a clear arrowhead.
        icon.color = error;
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: 6),
          math.pi * .12,
          -math.pi * .99,
          false,
          icon,
        );
        canvas.drawArc(
          Rect.fromCircle(center: c, radius: 6),
          math.pi * .12,
          math.pi * .64,
          false,
          icon,
        );
        canvas.drawPath(
          Path()
            ..moveTo(c.dx - 6, c.dy - 6)
            ..lineTo(c.dx - 6, c.dy - 1)
            ..lineTo(c.dx - 1, c.dy - 1),
          icon,
        );
        break;
      case TransferState.done:
        if (checkProgress > 0) {
          final path = Path()
            ..moveTo(c.dx - 5, c.dy)
            ..lineTo(c.dx - 1, c.dy + 4)
            ..lineTo(c.dx + 6, c.dy - 4);
          final metric = path.computeMetrics().first;
          final partial = metric.extractPath(0, metric.length * checkProgress);
          canvas.drawPath(partial, icon..color = accent);
        }
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _TransferRingPainter old) =>
      old.state != state ||
      old.fraction != fraction ||
      old.accent != accent ||
      old.error != error ||
      old.muted != muted ||
      old.highContrast != highContrast ||
      old.checkProgress != checkProgress;
}
