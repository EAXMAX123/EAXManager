import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_motion.dart';

class GlassSegments extends StatefulWidget {
  const GlassSegments({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  State<GlassSegments> createState() => _GlassSegmentsState();
}

class _GlassSegmentsState extends State<GlassSegments> {
  final _focus = FocusNode();
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _select(int i) {
    _focus.requestFocus();
    if (i != widget.index) widget.onChanged(i);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final n = widget.labels.length;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final rtl = Directionality.maybeOf(context) == TextDirection.rtl;
      var delta = key == LogicalKeyboardKey.arrowLeft ? -1 : 1;
      if (rtl) delta = -delta;
      final next = (widget.index + delta).clamp(0, n - 1);
      if (next != widget.index) widget.onChanged(next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      if (widget.index != 0) widget.onChanged(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      if (widget.index != n - 1) widget.onChanged(n - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      widget.onChanged(widget.index);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final scale = MediaQuery.textScalerOf(context).scale(14);
    final height = math.max(48.0, scale * 1.4 + 22);
    final n = widget.labels.length;
    final minWidth =
        widget.labels.map((e) => e.length).reduce(math.max) * scale + 9;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: LayoutBuilder(
        builder: (context, box) {
          final width = math.max(
            n * minWidth,
            box.hasBoundedWidth ? box.maxWidth : 300.0,
          );
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              height: height,
              width: width,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    top: 5,
                    bottom: 5,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        color: scheme.onSurface.withValues(
                          alpha: dark ? .095 : .065,
                        ),
                      ),
                    ),
                  ),
                  MotionSelector(
                    count: n,
                    index: widget.index,
                    onSelected: _select,
                    draggable: width <= box.maxWidth,
                    pill: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 8,
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: dark
                              ? Color.alphaBlend(
                                  Colors.white.withValues(alpha: .16),
                                  scheme.surface,
                                )
                              : scheme.surface,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x16000000),
                              blurRadius: 5,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (int i = 0; i < n; i++)
                            Expanded(
                              child: Semantics(
                                button: true,
                                selected: i == widget.index,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  canRequestFocus: false,
                                  onTap: () => _select(i),
                                  child: Center(
                                    child: MotionPress(
                                      scale: .936,
                                      child: AnimatedDefaultTextStyle(
                                        duration: AppMotion.duration(
                                          context,
                                          AppMotion.quick,
                                        ),
                                        curve: AppMotion.ease,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleSmall!
                                            .copyWith(
                                              fontSize: 14,
                                              color: widget.index == i
                                                  ? scheme.onSurface
                                                  : scheme.onSurfaceVariant,
                                              fontWeight: widget.index == i
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                        child: Text(
                                          widget.labels[i],
                                          maxLines: 1,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
