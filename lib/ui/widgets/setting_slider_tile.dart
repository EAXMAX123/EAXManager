import 'package:flutter/material.dart';

import 'app_motion.dart';

/// Preview in the tile while dragging. Settings are shared by the whole app,
/// so committing on every detent would rebuild even the hidden tabs.
class SettingSliderTile extends StatefulWidget {
  const SettingSliderTile({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onCommit,
    this.format,
  });

  final IconData icon;
  final String title;
  final int value, min, max, divisions;
  final String Function(int)? format;
  final ValueChanged<int> onCommit;

  @override
  State<SettingSliderTile> createState() => _SettingSliderTileState();
}

class _SettingSliderTileState extends State<SettingSliderTile> {
  int? _preview;

  void _change(double next) {
    final value = next.round();
    if (value != _preview) setState(() => _preview = value);
  }

  void _finish(double next) {
    if (_preview != null) setState(() => _preview = null);
    final value = next.round();
    if (value != widget.value) widget.onCommit(value);
  }

  String _format(int value) => widget.format?.call(value) ?? value.toString();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = AppMotion.duration(context, AppMotion.quick);
    final active = _preview != null;
    final value = (_preview ?? widget.value).clamp(widget.min, widget.max);
    final label = _format(value);
    return RepaintBoundary(
      child: ListTile(
        leading: Icon(widget.icon),
        title: Row(
          children: [
            Expanded(child: Text(widget.title)),
            const SizedBox(width: 8),
            AnimatedScale(
              duration: d,
              curve: AppMotion.ease,
              scale: active ? 1.045 : 1,
              alignment: AlignmentDirectional.centerEnd.resolve(
                Directionality.of(context),
              ),
              child: AnimatedDefaultTextStyle(
                duration: d,
                curve: AppMotion.ease,
                style: theme.textTheme.titleMedium!.copyWith(
                  color: active
                      ? theme.colorScheme.tertiary
                      : theme.colorScheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
                child: Text(label),
              ),
            ),
          ],
        ),
        subtitle: Slider(
          value: value.toDouble(),
          min: widget.min.toDouble(),
          max: widget.max.toDouble(),
          divisions: widget.divisions,
          label: label,
          semanticFormatterCallback: (v) => _format(v.round()),
          onChangeStart: _change,
          onChanged: _change,
          onChangeEnd: _finish,
        ),
      ),
    );
  }
}
