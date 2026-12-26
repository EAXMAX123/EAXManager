import 'package:flutter/material.dart';

import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import 'album_cover.dart';
import 'press_row.dart';
import 'source_badge.dart';

class AlbumTile extends StatelessWidget {
  const AlbumTile({
    super.key,
    required this.item,
    required this.onTap,
    this.heroTag,
    this.rank,
  });

  final ComicItem item;
  final Object? heroTag;
  final int? rank;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = item.subtitle.isNotEmpty ? item.subtitle : item.author;
    final showCover = AppServices.I.settings.value.showCoverInList;
    final theme = Theme.of(context);
    return PressRow(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            children: [
              if (rank != null)
                SizedBox(
                  width: 36,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FittedBox(
                      alignment: Alignment.centerLeft,
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$rank',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: rank! <= 3
                              ? theme.colorScheme.tertiary
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              if (showCover && item.coverUrl.isNotEmpty) ...[
                AlbumCover(
                  albumId: item.sid.id,
                  heroTag: heroTag,
                  coverUrl: item.coverUrl,
                  httpHeaders: item.coverHeaders,
                  width: 72,
                  height: 96,
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (rank == null || item.mediaKind.isVideo) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          if (rank == null)
                            SourceBadge(source: item.sid.source),
                          if (item.mediaKind.isVideo) const _VideoMark(),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 视频结果：明确标出来，用户不用点进去才发现下不了
class _VideoMark extends StatelessWidget {
  const _VideoMark();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.play_circle_outline,
            size: 13,
            color: scheme.onTertiaryContainer,
          ),
          const SizedBox(width: 3),
          Text(
            '视频',
            style: TextStyle(
              fontSize: 10,
              color: scheme.onTertiaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
