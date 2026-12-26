import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'surfaces.dart';
import 'app_motion.dart';

const _items = [
  ('发现', 'discover', CupertinoIcons.compass, CupertinoIcons.compass_fill),
  ('书架', 'library', CupertinoIcons.book, CupertinoIcons.book_fill),
  (
    '下载',
    'downloads',
    CupertinoIcons.arrow_down_circle,
    CupertinoIcons.arrow_down_circle_fill,
  ),
  ('设置', 'settings', CupertinoIcons.gear_alt, CupertinoIcons.gear_alt_fill),
  ('关于', 'about', CupertinoIcons.info_circle, CupertinoIcons.info_circle_fill),
];

class MascotNavigationBar extends StatelessWidget {
  const MascotNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    minimum: const EdgeInsets.fromLTRB(14, 0, 14, 10),
    child: Align(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 510),
        child: FrostedPanel(
          radius: 40,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: SizedBox(
              height: 42 + MediaQuery.textScalerOf(context).scale(14),
              child: _Navigation(
                current: selectedIndex,
                onChanged: onDestinationSelected,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class MascotNavigationRail extends StatelessWidget {
  const MascotNavigationRail({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  static const double width = 208;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return ColoredBox(
      color: c.surface.withValues(alpha: .58),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: MediaQuery.sizeOf(context).width < 1080 ? 174 : width,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 24, 14, 18),
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 28),
                child: Text(
                  'EAX',
                  maxLines: 1,
                  style: t.textTheme.titleLarge?.copyWith(
                    letterSpacing: .6,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _Navigation(
                current: selectedIndex,
                onChanged: onDestinationSelected,
                rail: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Navigation extends StatelessWidget {
  const _Navigation({
    required this.current,
    required this.onChanged,
    this.rail = false,
  });
  final int current;
  final ValueChanged<int> onChanged;
  final bool rail;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    const dividerHeight = 48.0;
    final label = t.textTheme.titleSmall!;
    final rowHeight = math.max(
      49.0,
      (MediaQuery.textScalerOf(context).scale(label.fontSize ?? 15) *
                  (label.height ?? 1.4) +
              17)
          .ceilToDouble(),
    );
    Widget destination(int i) {
      final (name, id, line, fill) = _items[i];
      final selected = current == i;
      final color = selected
          ? c.tertiary
          : rail
          ? c.onSurface
          : c.onSurfaceVariant;
      void select() {
        if (!rail && !selected && !reduce) HapticFeedback.selectionClick();
        onChanged(i);
      }

      final glyph = MotionSwap(
        scale: .66,
        distance: .08,
        child: Icon(
          selected ? fill : line,
          key: ValueKey(selected),
          color: color,
          size: rail ? 21 : 23,
        ),
      );
      final text = AnimatedDefaultTextStyle(
        duration: AppMotion.duration(context, AppMotion.quick),
        curve: AppMotion.ease,
        style: (rail ? t.textTheme.titleSmall : t.textTheme.labelSmall)!
            .copyWith(
              color: color,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      );
      return Semantics(
        key: ValueKey(rail ? 'rail-$id' : id),
        button: true,
        selected: selected,
        label: name,
        onTap: select,
        excludeSemantics: true,
        child: MotionPress(
          scale: rail ? .967 : .918,
          child: InkWell(
            onTap: select,
            borderRadius: BorderRadius.circular(rail ? 14 : 30),
            child: rail
                ? Container(
                    height: rowHeight,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        glyph,
                        const SizedBox(width: 13),
                        Expanded(child: text),
                      ],
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [glyph, const SizedBox(height: 4), text],
                  ),
          ),
        ),
      );
    }

    if (rail) {
      // The divider is part of the journey, not an extra destination.
      final top = current * rowHeight + (current >= 3 ? dividerHeight : 0);
      return Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: rowHeight,
              child: IgnorePointer(
                child: AnimatedSlide(
                  duration: AppMotion.duration(context, AppMotion.glide),
                  curve: AppMotion.ease,
                  offset: Offset(0, top / rowHeight),
                  child: DecoratedBox(
                    key: const ValueKey('rail-highlight'),
                    decoration: BoxDecoration(
                      color: c.tertiary.withValues(alpha: .105),
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ),
            Column(
              children: [
                for (int i = 0; i < _items.length; i++) ...[
                  if (i == 3)
                    const SizedBox(
                      height: dividerHeight,
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Divider(height: 1),
                      ),
                    ),
                  destination(i),
                ],
              ],
            ),
          ],
        ),
      );
    }
    return MotionSelector(
      index: current,
      count: _items.length,
      onSelected: (i) {
        if (!reduce) HapticFeedback.selectionClick();
        onChanged(i);
      },
      pill: DecoratedBox(
        key: const ValueKey('mascot-selection-indicator'),
        decoration: BoxDecoration(
          color: c.tertiary.withValues(
            alpha: t.brightness == Brightness.dark ? .16 : .095,
          ),
          borderRadius: BorderRadius.circular(32),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < _items.length; i++)
            Expanded(child: destination(i)),
        ],
      ),
    );
  }
}
