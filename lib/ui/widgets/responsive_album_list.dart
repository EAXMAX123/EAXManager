/// 本子列表：手机上竖着排一列，电脑上按窗口宽度铺成两三列
///
/// 卡片本身的高度是固定的（封面 80 加内边距），所以能直接塞进网格，
/// 不需要改动每张卡片的显示逻辑。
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

  /// 卡片高度：封面 80 + 上下内边距 12*2，再加 Card 自带的上下外边距 5*2
  static const double _tileHeight = 114;
  static const double _maxTileWidth = 460;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (!Platform.isWindows && width < 900) return _list();

    if (Platform.isWindows) {
      return LayoutBuilder(
        builder: (context, constraints) {
          const spacing = 8.0;
          final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
            1.0,
            double.infinity,
          );
          final inset = padding.resolve(Directionality.of(context)).horizontal;
          final available =
              (constraints.hasBoundedWidth ? constraints.maxWidth : width) -
              inset;
          final columns = ((available + spacing) / (360 * scale + spacing))
              .floor()
              .clamp(1, 4);
          if (columns == 1) return _list();
          return _grid(
            context,
            SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: (_tileHeight + 18) * scale,
              crossAxisSpacing: spacing,
              mainAxisSpacing: spacing,
            ),
          );
        },
      );
    }
    return _grid(
      context,
      const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: _maxTileWidth,
        mainAxisExtent: _tileHeight,
      ),
    );
  }

  Widget _list() {
    final trailing = trailerBuilder;
    return ListView.builder(
      key: storageKey,
      padding: padding,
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
          padding: padding,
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
