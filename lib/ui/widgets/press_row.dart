import 'app_motion.dart';

import 'package:flutter/material.dart';

class PressRow extends StatelessWidget {
  const PressRow({
    super.key,
    required this.child,
    this.margin = const EdgeInsets.symmetric(horizontal: 24),
  });

  final Widget child;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Material(
        color: Colors.transparent,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: .075),
              ),
            ),
          ),
          child: child is InkWell || child is ListTile
              ? MotionPress(scale: .984, child: child)
              : child,
        ),
      ),
    );
  }
}
