library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

class ResponsiveAlbumList extends StatelessWidget {
  const ResponsiveAlbumList({
    super.key,
    this.storageKey,
    required this.itemCount,
    required this.itemBuilder,
    this.trailerBuilder,
    this.padding = const EdgeInsets.only(bottom: 24),
    this.physics,
  });

  /// 本子数量（不含底部那块「加载中」）
  final int itemCount;

  /// 给滚动位置用的键，切来切去时能记住看到哪了
  final Key? storageKey;

  final Widget Function(BuildContext context, int index) itemBuilder;

  /// 列表末尾的加载中 / 重试提示，没有就留空
  final WidgetBuilder? trailerBuilder;

  final EdgeInsetsGeometry padding;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (!Platform.isWindows && width < 900) return _list(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
          1.0,
          double.infinity,
        );
        final available =
            (constraints.hasBoundedWidth ? constraints.maxWidth : width) -
            padding.resolve(Directionality.of(context)).horizontal;
        final columns = (available / (360 * scale)).floor().clamp(1, 4);
        if (columns == 1) return _list(context);
        return _grid(
          context,
          SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: 140 * scale,
          ),
        );
      },
    );
  }

  Widget _list(BuildContext context) {
    final trailing = trailerBuilder;
    return ListView.builder(
      key: storageKey,
      padding: padding.add(
        EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      ),
      physics: physics,
      itemCount: itemCount + (trailing == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (index >= itemCount) return trailing!(context);
        return itemBuilder(context, index);
      },
    );
  }

  Widget _grid(BuildContext context, SliverGridDelegate delegate) {
    final trailing = trailerBuilder;
    return CustomScrollView(
      key: storageKey,
      physics: physics,
      slivers: [
        SliverPadding(
          padding: padding.add(
            EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          ),
          sliver: SliverGrid.builder(
            gridDelegate: delegate,
            itemCount: itemCount,
            itemBuilder: itemBuilder,
          ),
        ),
        if (trailing != null)
          SliverToBoxAdapter(child: trailing(context))
        else
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }
}
