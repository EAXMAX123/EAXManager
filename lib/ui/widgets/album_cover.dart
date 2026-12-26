/// 封面组件：优先本地已下载的首图，其次网络封面
library;

import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../jm/jm_client.dart';

class AlbumCover extends StatelessWidget {
  const AlbumCover({
    super.key,
    required this.albumId,
    this.coverUrl = '',
    this.localPath = '',
    this.httpHeaders,
    this.width = 72,
    this.height = 96,
    this.radius = 8,
    this.heroTag,
    this.show = true,
  });

  final String albumId;
  final Object? heroTag;
  final String coverUrl;
  final String localPath;

  /// 封面需要鉴权时传（哔咔的封面要带 authorization）
  final Map<String, String>? httpHeaders;
  final double width;
  final double height;
  final double radius;

  /// 关闭后不渲染任何内容（设置里的「列表显示封面」）
  final bool show;

  @override
  Widget build(BuildContext context) {
    if (!show) return const SizedBox.shrink();

    Widget child;

    if (localPath.isNotEmpty) {
      child = Image.file(
        File(localPath),
        width: width,
        height: height,
        fit: BoxFit.cover,
        cacheWidth: _decodeWidth(context),
        errorBuilder: (_, _, _) => _network(context),
      );
    } else {
      child = _network(context);
    }

    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: width, height: height, child: child),
    );
    return heroTag != null && !MediaQuery.disableAnimationsOf(context)
        ? Hero(tag: heroTag!, child: cover)
        : cover;
  }

  Widget _network(BuildContext context) {
    if (coverUrl.isEmpty) return _placeholder(context);

    return CachedNetworkImage(
      imageUrl: coverUrl,
      width: width,
      height: height,
      fit: BoxFit.cover,
      memCacheWidth: _decodeWidth(context),
      fadeInDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      fadeOutDuration: Duration.zero,
      httpHeaders: httpHeaders ?? JmClient.imageHeadersStatic,
      placeholder: (_, _) => _placeholder(context),
      errorWidget: (_, _, _) => _placeholder(context),
    );
  }

  int _decodeWidth(BuildContext context) =>
      (width * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 1200);

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.onSurface.withValues(alpha: .055),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '暂无封面',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }
}
