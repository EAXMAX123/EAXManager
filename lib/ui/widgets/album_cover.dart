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
    this.fallbackTitle = '',
    this.show = true,
  });

  final String albumId;
  final String fallbackTitle;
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

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(width: width, height: height, child: child),
    );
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
    if (fallbackTitle.isNotEmpty) {
      final tone = Color.alphaBlend(
        scheme.onSurface.withValues(
          alpha:
              0.025 * (1 + albumId.codeUnits.fold<int>(0, (a, b) => a + b) % 5),
        ),
        scheme.surfaceContainerLow,
      );
      return DecoratedBox(
        decoration: BoxDecoration(color: tone),
        child: Stack(
          children: [
            Positioned(
              left: 7,
              top: 0,
              bottom: 0,
              child: VerticalDivider(
                width: 1,
                color: scheme.onSurface.withValues(alpha: .12),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  fallbackTitle,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(height: 1.6, letterSpacing: 1),
                ),
              ),
            ),
            Align(
              alignment: const Alignment(0, .73),
              child: Icon(
                Icons.menu_book_outlined,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      color: scheme.primaryContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.menu_book_outlined,
        size: width * 0.4,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
