import 'package:flutter/material.dart';

import '../../data/settings_store.dart';
import '../../state/app_services.dart';
import '../theme.dart';
import 'mascot_actor.dart';

class MascotEmptyState extends StatefulWidget {
  const MascotEmptyState({super.key, required this.message});

  final String message;

  @override
  State<MascotEmptyState> createState() => _MascotEmptyStateState();
}

class _MascotEmptyStateState extends State<MascotEmptyState> {
  bool _looking = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppSettings>(
      valueListenable: AppServices.I.settings,
      builder: (context, settings, _) => _buildState(context, settings),
    );
  }

  Widget _buildState(BuildContext context, AppSettings settings) {
    final assetDir = AppTheme.navigationAssetDir;
    return LayoutBuilder(
      builder: (context, constraints) {
        final pictureSize = (constraints.maxHeight * 0.48).clamp(48.0, 112.0);
        return Align(
          alignment: widget.message.isEmpty
              ? Alignment.bottomCenter
              : Alignment.center,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  toggled: _looking,
                  label: _looking ? '点击小助手，放下放大镜' : '点击小助手，举起放大镜',
                  // 这里也不挂 Tooltip，电脑上悬停弹黑框太出戏
                  child: InkResponse(
                    onTap: () => setState(() {
                      _looking = !_looking;
                    }),
                    radius: pictureSize / 2,
                    child: MascotActor(
                      role: MascotRole.discover,
                      selected: _looking,
                      size: pictureSize,
                      assetDir: assetDir,
                    ),
                  ),
                ),
                if (widget.message.isNotEmpty) const SizedBox(height: 12),
                if (widget.message.isNotEmpty)
                  Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
