import 'package:flutter/cupertino.dart' show CupertinoIcons;

import 'app_motion.dart';

import 'package:flutter/material.dart';

import '../../data/app_database.dart';
import '../../services/shelf_filter.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import 'surfaces.dart';

/// All destinations derive from source capabilities. Loading a search tab never
/// silently loads ranking data or exposes a user's previous search terms.
class DiscoveryLanding extends StatelessWidget {
  const DiscoveryLanding({
    super.key,
    required this.source,
    required this.sources,
    required this.changeSource,
    required this.onRank,
    required this.onRead,
  });
  final ComicSource source;
  final List<ComicSource> sources;
  final ValueChanged<String> changeSource;
  final void Function(String time, String category) onRank;
  final ValueChanged<BookshelfItem> onRead;

  static const _icons = <String, IconData>{
    'doujin': CupertinoIcons.person_2,
    'single': CupertinoIcons.book,
    'short': CupertinoIcons.doc_text,
    'hanman': CupertinoIcons.text_bubble,
    'meiman': CupertinoIcons.square_grid_2x2,
    '3d': CupertinoIcons.cube,
    'cosplay': CupertinoIcons.camera,
    'another': CupertinoIcons.ellipsis_circle,
    'new': Icons.fiber_new_outlined,
    'rising': Icons.trending_up_rounded,
    'japan': Icons.auto_stories_outlined,
    'korea': Icons.view_day_outlined,
    'romance': Icons.favorite_border_rounded,
    'drama': Icons.theater_comedy_outlined,
    'complete': Icons.task_alt_rounded,
    'male': Icons.menu_book_rounded,
    'female': Icons.menu_book_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    final week = source.rankTimes.firstWhere(
      (t) => t.key == 'week',
      orElse: () => source.rankTimes.first,
    );
    final categories = source
        .rankCategories(week.key)
        .where((e) => e.key != 'all')
        .toList();
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 805 && scale < 1.3;
        final width = box.maxWidth - 40;
        final columns = width < 280 || scale > 1.45 ? 1 : 2;
        final times = source.rankTimes;
        final rankColumns = wide ? 1 : columns;
        final rankings = MotionArrival(
          trigger: source.key,
          duration: AppMotion.glide,
          initial: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('热门排行', style: t.textTheme.titleLarge)),
                  if (sources.length > 1)
                    PopupMenuButton<String>(
                      tooltip: '切换排行来源',
                      initialValue: source.key,
                      onSelected: changeSource,
                      itemBuilder: (_) => [
                        for (final s in sources)
                          PopupMenuItem(value: s.key, child: Text(s.name)),
                      ],
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: 48,
                          maxWidth: wide ? 140 : width * .44,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                source.name,
                                overflow: TextOverflow.ellipsis,
                                style: t.textTheme.bodyMedium?.copyWith(
                                  color: c.tertiary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              CupertinoIcons.chevron_down,
                              size: 14,
                              color: c.tertiary,
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(source.name, style: t.textTheme.bodySmall),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              ContentGroup(
                inset: 16,
                children: [
                  for (int i = 0; i < times.length; i += rankColumns)
                    Row(
                      children: [
                        for (int k = 0; k < rankColumns; k++)
                          Expanded(
                            child: i + k >= times.length
                                ? const SizedBox.shrink()
                                : Builder(
                                    builder: (context) {
                                      final time = times[i + k];
                                      final name = source.key != 'jm'
                                          ? time.label
                                          : switch (time.key) {
                                              'day' => '今日榜',
                                              'week' => '本周榜',
                                              'month' => '本月榜',
                                              'all' => '总榜',
                                              _ => time.label,
                                            };
                                      return MotionPress(
                                        scale: .951,
                                        child: InkWell(
                                          onTap: () => onRank(time.key, 'all'),
                                          child: Container(
                                            constraints: BoxConstraints(
                                              minHeight: wide ? 65 : 54,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    name,
                                                    style:
                                                        t.textTheme.titleSmall,
                                                  ),
                                                ),
                                                Icon(
                                                  CupertinoIcons.arrow_up_right,
                                                  size: 17,
                                                  color: c.tertiary,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        );
        final browse = MotionArrival(
          trigger: source.key,
          initial: false,
          duration: AppMotion.glide,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 16),
                child: Text('分类浏览', style: t.textTheme.titleLarge),
              ),
              ContentGroup(
                inset: 16,
                children: [
                  for (int i = 0; i < categories.length; i += columns)
                    Row(
                      children: [
                        for (int col = 0; col < columns; col++)
                          Expanded(
                            child: i + col >= categories.length
                                ? const SizedBox.shrink()
                                : Builder(
                                    builder: (context) {
                                      final item = categories[i + col];
                                      return MotionPress(
                                        scale: .951,
                                        child: InkWell(
                                          onTap: () =>
                                              onRank(week.key, item.key),
                                          child: Container(
                                            constraints: BoxConstraints(
                                              minHeight: wide ? 65 : 54,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 8,
                                            ),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  _icons[item.key] ??
                                                      CupertinoIcons.bookmark,
                                                  color: c.tertiary,
                                                  size: 21,
                                                ),
                                                const SizedBox(width: 11),
                                                Expanded(
                                                  child: Text(
                                                    item.label,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: t
                                                        .textTheme
                                                        .bodyMedium
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w500,
                                                          fontSize: 15,
                                                        ),
                                                  ),
                                                ),
                                                Icon(
                                                  CupertinoIcons
                                                      .chevron_forward,
                                                  color: c.onSurfaceVariant
                                                      .withValues(alpha: .65),
                                                  size: 14,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ),
        );
        return ListView(
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            ValueListenableBuilder<List<BookshelfItem>>(
              valueListenable: AppServices.I.library,
              builder: (context, items, _) {
                final latest = ShelfFilter.latestRead(
                  items.where(
                    (item) => AppServices.I.settings.value.enabledSources
                        .contains(item.source),
                  ),
                );
                if (latest == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: ContentGroup(
                    children: [
                      ListTile(
                        leading: Icon(
                          CupertinoIcons.book_fill,
                          color: c.tertiary,
                        ),
                        title: Text(
                          latest.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('继续阅读 · 第 ${latest.lastChapter} 话'),
                        trailing: Icon(
                          CupertinoIcons.chevron_forward,
                          size: 17,
                          color: c.onSurfaceVariant,
                        ),
                        onTap: () => onRead(latest),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (wide && categories.isNotEmpty)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 4, child: rankings),
                  const SizedBox(width: 28),
                  Expanded(flex: 6, child: browse),
                ],
              )
            else ...[
              rankings,
              if (categories.isNotEmpty) ...[
                const SizedBox(height: 14),
                browse,
              ],
            ],
          ],
        );
      },
    );
  }
}
