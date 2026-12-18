/// 下载管理页：队列、进度、暂停/继续/重试、清理
library;

import 'package:flutter/material.dart';

import '../widgets/press_row.dart';
import '../theme.dart';
import '../widgets/transfer_meter.dart';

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

    if (all.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.download_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              '还没有下载任务',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              for (final e in ['全部', '进行中', '已完成', '失败'].asMap().entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: _filter == e.key,
                    onSelected: (_) => setState(() => _filter = e.key),
                  ),
                ),
            ],
          ),
        ),
        _header(manager),
        const Divider(height: 1),
        Expanded(
          child: tasks.isEmpty
              ? const Center(child: Text("没有符合条件的任务"))
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: tasks.length,
                  itemBuilder: (context, index) => PressRow(
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    key: ValueKey(tasks[index].id),
                    child: _TaskTile(task: tasks[index], manager: manager),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _header(DownloadManager manager) {
    final scheme = Theme.of(context).colorScheme;
    final active = manager.activeCount;
    final pending = manager.pendingCount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '下载中 $active   ·   等待 $pending',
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

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        task.albumTitle.isEmpty
                            ? task.chapterTitle
                            : task.albumTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * 0.26,
                      ),
                      child: SourceBadge(source: task.source),
                    ),
                  ],
                ),
              ),
              _actions(context),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            task.chapterTitle.trim().isEmpty ||
                    task.chapterTitle.trim() == '第 ${task.chapterIndex} 话'
                ? '第 ${task.chapterIndex} 话'
                : '第 ${task.chapterIndex} 话 · ${task.chapterTitle}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: scheme.outline),
          ),
          if (task.status == DownloadStatus.running ||
              task.status == DownloadStatus.paused)
            TransferMeter(
              progress: task.progress,
              paused: task.status == DownloadStatus.paused,
            ),
          const SizedBox(height: 4),
          Text(
            _statusText(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: task.status == DownloadStatus.done
                  ? AppTheme.success(context)
                  : task.status == DownloadStatus.failed
                  ? scheme.error
                  : scheme.outline,
            ),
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

  Widget _actions(BuildContext context) {
    switch (task.status) {
      case DownloadStatus.pending:
      case DownloadStatus.running:
        return IconButton(
          icon: const Icon(Icons.pause_circle_outline),
          tooltip: '暂停',
          onPressed: () => manager.cancelTask(task.id),
        );
      case DownloadStatus.paused:
        return IconButton(
          icon: const Icon(Icons.play_circle_outline),
          tooltip: '继续',
          onPressed: () => manager.retryTask(task.id),
        );
      case DownloadStatus.failed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '重试',
              onPressed: () => manager.retryTask(task.id),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: '移除',
              onPressed: () => manager.deleteTask(task.id),
            ),
          ],
        );
      case DownloadStatus.done:
        return IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: '移除记录',
          onPressed: () => manager.deleteTask(task.id),
        );
    }
  }
}
