/// 下载管理页：队列、进度、暂停/继续/重试、清理
library;

import '../widgets/app_motion.dart';

import 'package:flutter/material.dart';

import '../widgets/press_row.dart';
import '../theme.dart';
import '../widgets/transfer_ring.dart';
import '../widgets/glass_segments.dart';
import '../widgets/surfaces.dart';

import '../../data/app_database.dart';
import '../../state/app_services.dart';
import '../../state/download_manager.dart';
import '../widgets/source_badge.dart';
import '../widgets/retained_tabs.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  bool _active = true;
  int _filter = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = PageActivity.of(context);
  }

  @override
  void initState() {
    super.initState();
    AppServices.I.downloads.addListener(_refresh);
  }

  @override
  void dispose() {
    AppServices.I.downloads.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted && _active) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final manager = AppServices.I.downloads;
    final all = manager.visibleTasks;
    final tasks = all
        .where(
          (t) => switch (_filter) {
            1 =>
              t.status != DownloadStatus.done &&
                  t.status != DownloadStatus.failed,
            2 => t.status == DownloadStatus.done,
            3 => t.status == DownloadStatus.failed,
            _ => true,
          },
        )
        .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 496),
              child: GlassSegments(
                labels: const ['全部', '进行中', '已完成', '失败'],
                index: _filter,
                onChanged: (i) => setState(() => _filter = i),
              ),
            ),
          ),
        ),
        if (all.isEmpty)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              child: QuietState(
                icon: Icons.downloading_rounded,
                title: '还没有下载任务',
                message: '在作品详情中选择章节，下载进度会显示在这里。',
              ),
            ),
          )
        else ...[
          _header(manager),
          const Divider(height: 1),
          Expanded(
            child: ListMotion(
              trigger: _filter,
              child: tasks.isEmpty
                  ? const Center(child: Text("没有符合条件的任务"))
                  : ListView.builder(
                      padding: EdgeInsets.only(
                        bottom: 24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      itemCount: tasks.length,
                      itemBuilder: (context, index) => MotionItem(
                        key: ValueKey(tasks[index].id),
                        index: index,
                        child: PressRow(
                          margin: const EdgeInsets.symmetric(horizontal: 20),
                          child: _TaskTile(
                            task: tasks[index],
                            manager: manager,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _header(DownloadManager manager) {
    final scheme = Theme.of(context).colorScheme;
    final active = manager.activeCount;
    final pending = manager.pendingCount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '下载中 $active    等待 $pending',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
          TextButton(
            onPressed: () => _clearFinished(manager),
            child: const Text('清理记录'),
          ),
        ],
      ),
    );
  }

  /// 清理下载列表里的已完成任务
  ///
  /// 只清记录、不动文件：图片还在书架上，重新下全篇时
  /// 已下好的章节会被跳过，不会重下一遍。
  Future<void> _clearFinished(DownloadManager manager) async {
    final count = await manager.clearFinished();
    await AppServices.I.reloadLibrary();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(count == 0 ? '还没有已完成的任务' : '已清理 $count 条记录，图片仍留在书架里'),
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.manager});

  final DownloadTask task;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final running = task.status == DownloadStatus.running;
    final paused = task.status == DownloadStatus.paused;
    final done = task.status == DownloadStatus.done;
    final failed = task.status == DownloadStatus.failed;
    final name = task.chapterTitle.trim();
    final percent = (task.progress.clamp(0.0, 1.0) * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.albumTitle.isEmpty ? task.chapterTitle : task.albumTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    SourceBadge(source: task.source),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '第 ${task.chapterIndex} 话${name.isEmpty || name == '第 ${task.chapterIndex} 话' ? '' : ' · $name'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${_statusText()}${(running || paused) && task.total > 0 ? '   $percent%' : ''}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: done
                        ? AppTheme.success(context)
                        : failed
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TransferRing(
            state: switch (task.status) {
              DownloadStatus.running => TransferState.running,
              DownloadStatus.paused => TransferState.paused,
              DownloadStatus.failed => TransferState.failed,
              DownloadStatus.done => TransferState.done,
              DownloadStatus.pending => TransferState.waiting,
            },
            fraction: done ? 1 : task.progress,
            label: done
                ? '已完成'
                : failed
                ? '重试'
                : paused
                ? '继续'
                : '暂停',
            onTap: done
                ? null
                : paused || failed
                ? () => manager.retryTask(task.id)
                : () => manager.cancelTask(task.id),
          ),
          if (done || failed)
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 19),
              tooltip: done ? '移除记录' : '移除',
              onPressed: () => manager.deleteTask(task.id),
            ),
        ],
      ),
    );
  }

  String _statusText() {
    switch (task.status) {
      case DownloadStatus.pending:
        return '等待下载';
      case DownloadStatus.running:
        return '下载中 ${task.done}/${task.total}'
            '${task.failed > 0 ? '，失败 ${task.failed}' : ''}';
      case DownloadStatus.paused:
        return '已暂停 ${task.done}/${task.total}';
      case DownloadStatus.done:
        return '已完成 ${task.done} 张${task.error.isEmpty ? '' : '（${task.error}）'}';
      case DownloadStatus.failed:
        return '失败：${task.error}';
    }
  }
}
