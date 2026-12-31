import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'app_motion.dart';

/// Material is confined to controls which float over scrolling content.
class FrostedPanel extends StatelessWidget {
  const FrostedPanel({
    super.key,
    required this.child,
    this.radius = 22,
    this.dark = false,
    this.shadow = true,
  });
  final Widget child;
  final double radius;
  final bool dark;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final night = dark || scheme.brightness == Brightness.dark;
    final opaque = MediaQuery.highContrastOf(context);
    final surface = dark ? const Color(0xff16171b) : scheme.surface;
    final radiusValue = BorderRadius.circular(radius);
    final body = Material(
      color: surface.withValues(alpha: opaque ? 1 : (night ? .83 : .79)),
      child: child,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radiusValue,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: night ? .19 : .08),
                  blurRadius: 28,
                  offset: const Offset(0, 6),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: .045),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radiusValue,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radiusValue,
            border: Border.all(
              color: Colors.white.withValues(alpha: night ? .12 : .7),
              width: .8,
            ),
          ),
          child: opaque
              ? body
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: body,
                ),
        ),
      ),
    );
  }
}

/// TabBar animates the label with animateTo, while TabBarView reads the
/// controller's duration independently. Keep both in sync, including when
/// the user changes the motion preference on an already mounted tab.
class SectionTabController extends TabController {
  SectionTabController({required super.length, required super.vsync})
    : super(animationDuration: AppMotion.standard);

  bool reduceMotion = false;

  @override
  Duration get animationDuration =>
      reduceMotion ? Duration.zero : super.animationDuration;

  @override
  void animateTo(int value, {Duration? duration, Curve curve = Curves.ease}) {
    super.animateTo(
      value,
      duration: reduceMotion ? Duration.zero : duration ?? animationDuration,
      curve: curve,
    );
  }
}

/// Preserve swipe, accessibility and keyboard behavior of Flutter's TabBar.
class SectionTabs extends StatelessWidget {
  const SectionTabs({
    super.key,
    required this.controller,
    required this.labels,
  });
  final TabController controller;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final night = t.brightness == Brightness.dark;
    final scale = MediaQuery.textScalerOf(context);
    final height = math.max(48.0, scale.scale(14) * 1.35 + 22);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 496),
          child: LayoutBuilder(
            builder: (context, box) {
              final need =
                  labels
                          .map(
                            (l) => l.runes.fold<double>(
                              0,
                              (sum, rune) => sum + (rune < 128 ? 0.65 : 1.0),
                            ),
                          )
                          .reduce(math.max) *
                      scale.scale(14) +
                  12;
              final scroll = box.maxWidth < need * labels.length;
              return SizedBox(
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fill(
                      top: 5,
                      bottom: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.onSurface.withValues(
                            alpha: night ? .095 : .065,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                    ),
                    TabBar(
                      controller: controller,
                      isScrollable: scroll,
                      tabAlignment: scroll
                          ? TabAlignment.start
                          : TabAlignment.fill,
                      labelColor: c.onSurface,
                      unselectedLabelColor: c.onSurfaceVariant,
                      labelStyle: t.textTheme.titleSmall!.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                      unselectedLabelStyle: t.textTheme.titleSmall!.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      labelPadding: EdgeInsets.symmetric(
                        horizontal: scroll ? 14 : 2,
                      ),
                      padding: EdgeInsets.zero,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicatorPadding: const EdgeInsets.fromLTRB(3, 8, 3, 8),
                      indicatorAnimation:
                          MediaQuery.disableAnimationsOf(context)
                          ? TabIndicatorAnimation.linear
                          : TabIndicatorAnimation.elastic,
                      indicator: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: night
                            ? Color.alphaBlend(
                                Colors.white.withValues(alpha: .16),
                                c.surface,
                              )
                            : c.surface,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x16000000),
                            blurRadius: 5,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                      splashBorderRadius: BorderRadius.circular(12),
                      overlayColor: const WidgetStatePropertyAll(
                        Colors.transparent,
                      ),
                      tabs: [
                        for (final label in labels)
                          Tab(
                            height: height,
                            child: MotionPress(scale: .936, child: Text(label)),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class ContentGroup extends StatelessWidget {
  const ContentGroup({super.key, required this.children, this.inset = 56});
  final List<Widget> children;
  final double inset;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Material(
      color: c.surface.withValues(alpha: .94),
      clipBehavior: Clip.antiAlias,
      shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(20)),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: .6,
                indent: inset,
                endIndent: 14,
                color: c.onSurface.withValues(alpha: .105),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class QuietState extends StatelessWidget {
  const QuietState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: c.tertiary),
            const SizedBox(height: 18),
            Text(
              title,
              style: t.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: t.textTheme.bodyMedium?.copyWith(
                color: c.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            if (action != null)
              Padding(padding: const EdgeInsets.only(top: 16), child: action),
          ],
        ),
      ),
    );
  }
}
