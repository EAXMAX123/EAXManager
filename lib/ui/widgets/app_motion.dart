import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Durations are shared so gestures, labels and the surface underneath them
/// settle together. Avoid ambient or repeating animations in the main shell.
abstract final class AppMotion {
  static const quick = Duration(milliseconds: 165);
  static const standard = Duration(milliseconds: 265);
  static const glide = Duration(milliseconds: 335);
  static const ease = Cubic(.2, .78, .2, 1);
  static const settle = Cubic(.24, .91, .22, 1.045);
  static Duration duration(
    BuildContext context, [
    Duration normal = standard,
  ]) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;
}

/// Press feedback is passive. The descendant's InkWell or Button owns taps,
/// double taps, long presses, keyboard activation and semantics.
class MotionPress extends StatefulWidget {
  const MotionPress({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = .97,
  });
  final Widget child;
  final bool enabled;
  final double scale;

  @override
  State<MotionPress> createState() => _MotionPressState();
}

class _MotionPressState extends State<MotionPress>
    with SingleTickerProviderStateMixin {
  int? _pointer;
  Offset _start = Offset.zero;
  AnimationController? _press;
  bool _animate = true;

  AnimationController get _controller => _press ??= AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 80),
    reverseDuration: const Duration(milliseconds: 195),
  )..addStatusListener(_onStatus);

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _pointer == null) {
      _press!.animateBack(0, curve: Curves.easeOutCubic);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_animate) _reset();
  }

  @override
  void didUpdateWidget(MotionPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _reset();
  }

  void _reset() {
    _pointer = null;
    _press?.reset();
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _start = event.position;
    _controller.forward();
  }

  void _end(PointerEvent e, {bool cancel = false}) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    if (cancel || _controller.isCompleted) {
      _controller.animateBack(0, curve: Curves.easeOutCubic);
    } else if (_controller.value < .65) {
      // Even a very quick tap gets a short impulse without delaying the action.
      _controller.animateTo(1, duration: const Duration(milliseconds: 36));
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _animate && widget.enabled;
    return Listener(
      onPointerDown: enabled ? _down : null,
      onPointerUp: _end,
      onPointerCancel: (event) => _end(event, cancel: true),
      onPointerMove: (event) {
        if (_pointer == event.pointer &&
            (event.position - _start).distanceSquared > 100) {
          _end(event, cancel: true);
        }
      },
      child: ScaleTransition(
        scale: enabled
            ? _controller.drive(Tween(begin: 1.0, end: widget.scale))
            : const AlwaysStoppedAnimation(1),
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _press?.dispose();
    super.dispose();
  }
}

/// Enter once or when the intended content changes, not on every progress
/// update. The child stays mounted and no old copy is left receiving taps.
class MotionArrival extends StatefulWidget {
  const MotionArrival({
    super.key,
    required this.child,
    this.trigger,
    this.offset = const Offset(0, 12),
    this.duration = AppMotion.standard,
    this.delay = Duration.zero,
    this.startOpacity = .25,
    this.startScale = 1,
    this.initial = true,
  });
  final Widget child;
  final Object? trigger;
  final Offset offset;
  final Duration duration, delay;
  final double startOpacity, startScale;
  final bool initial;
  @override
  State<MotionArrival> createState() => _MotionArrivalState();
}

class _MotionArrivalState extends State<MotionArrival>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  bool _first = true;
  bool _enabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (!_enabled) {
      _controller.value = 1;
    } else if (_first && widget.initial) {
      _play();
    }
    _first = false;
  }

  void _play() {
    if (!_enabled) return;
    _controller.duration = widget.duration + widget.delay;
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(MotionArrival oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger) _play();
  }

  @override
  Widget build(BuildContext context) {
    final interval = Interval(
      widget.delay.inMicroseconds /
          math.max(1, (widget.duration + widget.delay).inMicroseconds),
      1,
      curve: AppMotion.ease,
    );
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final remaining = 1 - interval.transform(_controller.value);
        return Transform.translate(
          offset: widget.offset * remaining,
          child: Transform.scale(
            scale: 1 - (1 - widget.startScale) * remaining,
            child: Opacity(
              opacity: 1 - (1 - widget.startOpacity) * remaining,
              child: child,
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// The selected surface follows a finger directly. On release a single
/// animation interpolates from its current, possibly interrupted position.
class MotionPill extends ImplicitlyAnimatedWidget {
  const MotionPill({
    super.key,
    required this.position,
    required this.count,
    required super.duration,
    required this.child,
  }) : super(curve: AppMotion.settle);
  final double position;
  final int count;
  final Widget child;
  @override
  AnimatedWidgetBaseState<MotionPill> createState() => _MotionPillState();
}

class _MotionPillState extends AnimatedWidgetBaseState<MotionPill> {
  Tween<double>? _position;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _position = visitor(
      _position,
      widget.position,
      (v) => Tween<double>(begin: v as double),
    ) as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) {
    final pos = widget.duration == Duration.zero
        ? widget.position
        : _position!.evaluate(animation);
    final stretch = widget.duration == Duration.zero
        ? 0.0
        : .12 * math.sin(math.pi * controller.value);
    final alignment = widget.count < 2 ? 0.0 : 2 * pos / (widget.count - 1) - 1;
    return IgnorePointer(
      child: Align(
        alignment: AlignmentDirectional(alignment, 0),
        child: FractionallySizedBox(
          widthFactor: 1 / widget.count,
          heightFactor: 1,
          child: Transform.scale(
            scaleX: 1 + stretch,
            scaleY: 1 - stretch * .25,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Compact changes such as status icons and toolbar labels. An outgoing
/// control must never intercept input or add an extra spoken label.
class MotionSwap extends StatelessWidget {
  const MotionSwap({
    super.key,
    required this.child,
    this.distance = 0,
    this.scale = .84,
    this.duration = AppMotion.quick,
    this.alignment = Alignment.center,
  });
  final Widget child;
  final double distance, scale;
  final Duration duration;
  final AlignmentGeometry alignment;
  @override
  Widget build(BuildContext context) {
    final d = AppMotion.duration(context, duration);
    return AnimatedSwitcher(
      duration: d,
      reverseDuration: Duration(microseconds: (d.inMicroseconds * .7).round()),
      switchInCurve: AppMotion.ease,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: alignment,
        children: [
          for (final old in previous)
            IgnorePointer(
              child: ExcludeSemantics(child: ExcludeFocus(child: old)),
            ),
          ?current,
        ],
      ),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: Offset(0, distance),
            end: Offset.zero,
          ).animate(animation),
          child: ScaleTransition(
            scale: Tween(begin: scale, end: 1.0).animate(animation),
            child: child,
          ),
        ),
      ),
      child: child,
    );
  }
}

/// A forward and backward pair for a directory and its detail panel. The
/// directory travels less, keeping a sense of depth. Only one panel receives
/// input, even while the outgoing list is still visible.
class MotionPanel extends StatelessWidget {
  const MotionPanel({super.key, required this.showDetail, required this.child});

  final bool showDetail;
  final Widget child;

  static Widget _layer(Widget child, Animation<double> animation) {
    final detail = child.key == const ValueKey(true);
    return Builder(
      builder: (context) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          textDirection: Directionality.of(context),
          position: Tween<Offset>(
            begin: Offset(detail ? .16 : -.065, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
    );
  }

  static Widget _layout(Widget? current, List<Widget> previous) => Stack(
    fit: StackFit.expand,
    children: [
      for (final old in previous)
        IgnorePointer(
          child: ExcludeSemantics(child: ExcludeFocus(child: old)),
        ),
      ?current,
    ],
  );

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedSwitcher(
      duration: AppMotion.duration(context, AppMotion.glide),
      reverseDuration: AppMotion.duration(context, AppMotion.standard),
      switchInCurve: AppMotion.ease,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: _layout,
      transitionBuilder: _layer,
      child: KeyedSubtree(key: ValueKey(showDetail), child: child),
    ),
  );
}

/// The control still contains real buttons. A drag only commits once, when
/// released, so exploring the bar never issues intermediate network calls.
class MotionSelector extends StatefulWidget {
  const MotionSelector({
    super.key,
    required this.count,
    required this.index,
    required this.onSelected,
    required this.pill,
    required this.child,
    this.draggable = true,
  });
  final int count, index;
  final bool draggable;
  final ValueChanged<int> onSelected;
  final Widget pill, child;

  @override
  State<MotionSelector> createState() => _MotionSelectorState();
}

class _MotionSelectorState extends State<MotionSelector> {
  double? _drag;
  void _track(double x, double width) {
    final fraction = Directionality.of(context) == TextDirection.rtl
        ? 1 - x / width
        : x / width;
    final next = (fraction * widget.count - .5).clamp(0.0, widget.count - 1.0);
    if (next != _drag) setState(() => _drag = next);
  }

  void _end({required bool commit}) {
    if (_drag == null) return;
    final destination = _drag!.round();
    setState(() => _drag = null);
    if (commit && destination != widget.index && destination < widget.count) {
      widget.onSelected(destination);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final drag = widget.draggable && widget.count > 1;
    return LayoutBuilder(
      // An accepted horizontal drag can deliver onEnd even on a system
      // pointer cancellation. Discard its preview before gesture dispatch.
      builder: (context, box) => Listener(
        onPointerCancel: (_) => _end(commit: false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragStart: drag
              ? (d) => _track(d.localPosition.dx, box.maxWidth)
              : null,
          onHorizontalDragUpdate: drag
              ? (d) => _track(d.localPosition.dx, box.maxWidth)
              : null,
          onHorizontalDragCancel: drag ? () => _end(commit: false) : null,
          onHorizontalDragEnd: drag ? (_) => _end(commit: true) : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              MotionPill(
                count: widget.count,
                position: _drag ?? widget.index.toDouble(),
                duration: reduced || _drag != null
                    ? Duration.zero
                    : AppMotion.glide,
                child: widget.pill,
              ),
              widget.child,
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop pages lift into the foreground without modifying system back
/// gestures on mobile.
class WindowPageMotion extends PageTransitionsBuilder {
  const WindowPageMotion();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final t = animation.drive(CurveTween(curve: AppMotion.ease));
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOutQuad)),
      child: SlideTransition(
        position: Tween(
          begin: const Offset(.032, .008),
          end: Offset.zero,
        ).animate(t),
        child: ScaleTransition(
          scale: Tween(begin: .986, end: 1.0).animate(t),
          child: child,
        ),
      ),
    );
  }
}

/// One timeline per list, rather than starting a new ticker for every recycled
/// row. Items created after the entrance has settled paint immediately.
class ListMotion extends StatefulWidget {
  const ListMotion({super.key, required this.child, this.trigger});
  final Object? trigger;
  final Widget child;
  @override
  State<ListMotion> createState() => _ListMotionState();
}

class _ListMotionState extends State<ListMotion>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 375),
  );
  bool _initial = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _clock.value = 1;
    } else if (_initial) {
      _clock.forward();
    }
    _initial = false;
  }

  @override
  void didUpdateWidget(ListMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled) {
      _clock.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) =>
      _ListTimeline(clock: _clock.view, child: widget.child);
  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }
}

class _ListTimeline extends InheritedWidget {
  const _ListTimeline({required this.clock, required super.child});
  final Animation<double> clock;
  @override
  bool updateShouldNotify(_ListTimeline oldWidget) => oldWidget.clock != clock;
}

class MotionItem extends StatelessWidget {
  const MotionItem({
    super.key,
    required this.index,
    required this.child,
    this.offset = const Offset(0, 13),
    this.scale = 1,
  });
  final int index;
  final Widget child;
  final Offset offset;
  final double scale;
  @override
  Widget build(BuildContext context) {
    final timeline = context
        .dependOnInheritedWidgetOfExactType<_ListTimeline>();
    if (timeline == null) return child;
    final delay = index.clamp(0, 6) * .047;
    final phase = Interval(delay, delay + .71, curve: AppMotion.ease);
    return AnimatedBuilder(
      animation: timeline.clock,
      child: child,
      builder: (context, child) {
        final remaining = 1 - phase.transform(timeline.clock.value);
        return Transform.translate(
          offset: offset * remaining,
          child: Transform.scale(
            scale: 1 - remaining * (1 - scale),
            child: Opacity(opacity: 1 - .82 * remaining, child: child),
          ),
        );
      },
    );
  }
}
