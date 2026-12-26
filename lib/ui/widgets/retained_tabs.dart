import 'package:flutter/material.dart';

import 'app_motion.dart';

class PageActivity extends InheritedWidget {
  const PageActivity({super.key, required this.active, required super.child});

  final bool active;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageActivity>()?.active ??
      true;

  @override
  bool updateShouldNotify(PageActivity oldWidget) => active != oldWidget.active;
}

class RetainedTabs extends StatefulWidget {
  const RetainedTabs({super.key, required this.index, required this.builders});

  final int index;
  final List<WidgetBuilder> builders;

  @override
  State<RetainedTabs> createState() => _RetainedTabsState();
}

class _RetainedTabsState extends State<RetainedTabs>
    with SingleTickerProviderStateMixin {
  final Set<int> _visited = {};
  // Retarget from the live values, including when a tab is tapped again
  // before the previous transition has finished. Preserve paint order.
  final _flights =
      <int, ({Animation<double> opacity, Animation<Offset> offset})>{};
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.standard,
    value: 1,
  )..addStatusListener(_complete);

  late final CurvedAnimation _progress = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.ease,
  );
  late final _blend = _controller.drive(
    // Limit simultaneous translucent text layers. Motion continues after
    // the outgoing text has gone, without fading the whole viewport to blank.
    CurveTween(curve: const Interval(0, .56, curve: Curves.easeOutQuad)),
  );
  static const _visible = AlwaysStoppedAnimation(1.0);

  void _complete(AnimationStatus status) {
    if (status == AnimationStatus.completed && _flights.isNotEmpty && mounted) {
      setState(_flights.clear);
    }
  }

  void _finish() {
    _flights.clear();
    _controller.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _finish();
  }

  @override
  void didUpdateWidget(RetainedTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _finish();
      return;
    }

    final direction = widget.index > oldWidget.index ? 1.0 : -1.0;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final delta = wide
        ? Offset(0, 16 * direction)
        : Offset((rtl ? -22 : 22) * direction, 6);
    final from = <int, ({double alpha, Offset position})>{
      if (_flights.isEmpty) oldWidget.index: (alpha: 1, position: Offset.zero),
      for (final e in _flights.entries)
        if (e.key == widget.index || e.value.opacity.value > .01)
          e.key: (alpha: e.value.opacity.value, position: e.value.offset.value),
    };
    from.putIfAbsent(widget.index, () => (alpha: 0, position: delta));
    _flights.clear();
    for (final entry in from.entries) {
      final current = entry.key == widget.index;
      _flights[entry.key] = (
        opacity: _blend.drive(
          Tween(begin: entry.value.alpha, end: current ? 1.0 : 0.0),
        ),
        offset: _progress.drive(
          Tween(
            begin: entry.value.position,
            end: current ? Offset.zero : delta * -.64,
          ),
        ),
      );
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _progress.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _visited.add(widget.index);
    Widget page(int index) {
      final current = index == widget.index;
      final flight = _flights[index];
      return Offstage(
        key: ValueKey(index),
        offstage: !current && flight == null,
        child: TickerMode(
          enabled: current,
          child: ExcludeFocus(
            excluding: !current,
            child: ExcludeSemantics(
              excluding: !current,
              child: IgnorePointer(
                ignoring: !current,
                child: HeroMode(
                  enabled: current,
                  child: PageActivity(
                    active: current,
                    child: AnimatedBuilder(
                      animation: flight?.offset ?? _visible,
                      builder: (context, child) => Transform.translate(
                        offset: flight?.offset.value ?? Offset.zero,
                        child: child,
                      ),
                      child: FadeTransition(
                        opacity: flight?.opacity ?? _visible,
                        child: RepaintBoundary(
                          child: Builder(builder: widget.builders[index]),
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

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final index in _visited)
            if (index != widget.index &&
                !_flights.containsKey(index) &&
                index < widget.builders.length)
              page(index),
          for (final index in _flights.keys)
            if (index < widget.builders.length) page(index),
          if (_flights.isEmpty) page(widget.index),
        ],
      ),
    );
  }
}
