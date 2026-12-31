/// 详情页：本子信息、章节列表、下载与追更（源无关）
library;

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;

import '../widgets/surfaces.dart';
import '../widgets/app_motion.dart';
import '../widgets/transfer_ring.dart';

import '../theme.dart';

import '../../data/app_database.dart';
import '../../jm/jm_storage.dart';
import '../../services/local_library.dart';
import '../../services/pdf_share_service.dart';
import '../../services/platform_service.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import '../widgets/album_cover.dart';
import '../widgets/category_picker.dart';
import '../widgets/source_badge.dart';
import '../reader_launcher.dart';
import '../../services/online_bookmark.dart';
import 'online_reader_page.dart';
import '../widgets/manga_download_sheet.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.sid,
    this.title = '',
    this.preview,
    this.heroTag,
  });

  final SourceId sid;
  final String title;
  final ComicItem? preview;
  final Object? heroTag;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  ComicDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _subscribed = false;
  bool? _favorite;
  bool _favoriteBusy = false;
  bool _offline = false;
  bool _sharing = false;
  bool _queuing = false;
  OnlineBookmark? _resume;
  bool _reverse = false;
  ComicChapter? get _lastOnline =>
      _detail?.readable.where((c) => c.id == _resume?.chapterId).firstOrNull;
  int _shareDone = 0;
  int _shareTotal = 0;

  /// 本地真有图的章节序号
  ///
  /// 只判断目录在不在是不够的：下载失败、中途取消都会留下空目录，
  /// 标着「可直接阅读」点进去却什么都没有。
  Set<int> _localChapters = const {};

  /// 本地封面（本子目录里第一张图）
  String _localCover = '';

  /// 这本书已经打包好的本地 PDF
  List<PdfPackageItem> _pdfPackages = const [];

  @override
  void initState() {
    super.initState();
    _load();
    AppServices.I.downloads.addListener(_onDownloadsChanged);
    AppServices.I.pdfPackagesRevision.addListener(_onPdfPackagesChanged);
  }

  @override
  void dispose() {
    AppServices.I.downloads.removeListener(_onDownloadsChanged);
    AppServices.I.pdfPackagesRevision.removeListener(_onPdfPackagesChanged);
    super.dispose();
  }

  void _onDownloadsChanged() {
    if (mounted) setState(() {});
  }

  void _onPdfPackagesChanged() {
    if (mounted) _refreshPackages();
  }

  Future<void> _refreshPackages() async {
    final packages = await PdfShareService.packagesForAlbum(widget.sid);
    if (!mounted) return;
    setState(() => _pdfPackages = packages);
  }

  /// 本地全部章节是不是已经有一份完整的 PDF
  bool get _allLocalPacked {
    if (_localChapters.isEmpty || _pdfPackages.isEmpty) return false;
    for (final item in _pdfPackages) {
      if (item.chapters.length != _localChapters.length) continue;
      if (item.chapters.every(_localChapters.contains)) return true;
    }
    return false;
  }

  ComicSource? get _source => AppServices.I.sources.byId(widget.sid);

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _offline = false;
    });
    try {
      final source = _source;
      if (source == null) {
        throw SourceException('找不到源「${widget.sid.source}」');
      }
      final detail = await source.detail(widget.sid.id);
      if (detail.canReadOnline) _resume = await OnlineBookmark.read(detail.sid);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _subscribed = AppServices.I.subscriptions.contains(widget.sid);
        _favorite = detail.isFavorite;
        _loading = false;
      });
      await _refreshLocal();
    } on Exception catch (e) {
      if (!mounted) return;

      // 没网的时候也要能打开本地已下载的书：用本地章节拼一个详情页，
      // 至少能阅读、加入书架和导出 PDF。
      final local = await LocalLibrary.chapters(widget.sid);
      if (!mounted) return;
      if (local.isNotEmpty) {
        final title = widget.title.trim().isEmpty
            ? '本地漫画 ${widget.sid.id}'
            : widget.title.trim();
        setState(() {
          _detail = ComicDetail(
            sid: widget.sid,
            title: title,
            chapters: [
              for (final index in local)
                ComicChapter(
                  id: 'local-$index',
                  title: '第 $index 话',
                  index: index,
                  order: index,
                ),
            ],
            isFavorite: null,
            meta: const [MapEntry('来源', '本地已下载')],
          );
          _offline = true;
          _localChapters = local.toSet();
          _error = null;
          _loading = false;
        });
        await _refreshLocal();
        return;
      }

      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  DownloadTask? _taskOf(String chapterId) {
    for (final t in AppServices.I.downloads.tasks) {
      if (t.sid == widget.sid && t.chapterId == chapterId) return t;
    }
    return null;
  }

  Future<void> _openWeb([ComicChapter? chapter]) async {
    final url = chapter != null && chapter.webUrl.isNotEmpty
        ? chapter.webUrl
        : (_detail?.webUrl ?? '');
    if (url.isNotEmpty && await PlatformService.openUrl(url)) return;
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法打开原站，请稍后重试')));
    }
  }

  Future<void> _online(ComicChapter chapter) async {
    final detail = _detail;
    final source = _source;
    if (detail == null || source == null || _offline) return;
    if (detail.webOnly || chapter.locked) {
      await _openWeb(chapter);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OnlineReaderPage(
          detail: detail,
          source: source,
          chapter: chapter,
          initialPage: chapter.id == _resume?.chapterId
              ? (_resume?.page ?? 0)
              : 0,
          onDownload: (c) async {
            final added = await AppServices.I.downloads.enqueueChapter(
              detail: detail,
              chapter: c,
            );
            if (!mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(content: Text(added > 0 ? '已加入下载队列' : '已下载或已在队列中')),
              );
          },
        ),
      ),
    );
    if (!mounted) return;
    final bookmark = await OnlineBookmark.read(detail.sid);
    if (!mounted) return;
    setState(() => _resume = bookmark);
    await _refreshLocal();
  }

  Future<void> _pickChapter() async {
    final detail = _detail!;
    final chosen = await showModalBottomSheet<ComicChapter>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 580),
      builder: (_) => ChapterPicker(
        chapters: detail.chapters,
        current: _lastOnline ?? detail.chapters.first,
      ),
    );
    if (mounted && chosen != null) _readChapter(chosen);
  }

  void _readChapter(ComicChapter c) {
    final task = _taskOf(c.id);
    final complete =
        task?.status == DownloadStatus.done && (task?.failed ?? 0) == 0;
    if (!widget.sid.isManga ||
        _offline ||
        complete ||
        (task == null && _localChapters.contains(c.index))) {
      _openReader(c.index);
    } else if (c.locked) {
      _openWeb(c);
    } else {
      _online(c);
    }
  }

  Future<void> _pickDownloads() async {
    if (_queuing) return;
    final d = _detail!;
    final ready = {..._localChapters};
    for (final t in AppServices.I.downloads.tasks.where(
      (t) => t.sid == d.sid,
    )) {
      if (t.status == DownloadStatus.failed) {
        ready.remove(t.chapterIndex);
      } else {
        ready.add(t.chapterIndex);
      }
    }
    final offered = d.readable.where((c) => !ready.contains(c.index)).toList();
    if (offered.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('公开章节已下载或已在队列中')));
      return;
    }
    final chosen = await showModalBottomSheet<List<ComicChapter>>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 560),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => MangaDownloadSheet(chapters: offered),
    );
    if (!mounted || chosen == null || chosen.isEmpty) return;
    setState(() => _queuing = true);
    try {
      final n = await AppServices.I.downloads.enqueueAlbum(d, chapters: chosen);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已将 $n 话加入下载队列')));
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('加入队列失败，请检查下载目录')));
      }
    } finally {
      if (mounted) setState(() => _queuing = false);
    }
  }

  Future<void> _downloadAll() async {
    final detail = _detail;
    if (detail == null) return;
    final added = await AppServices.I.downloads.enqueueAlbum(detail);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added > 0 ? '已加入下载队列（$added 个章节）' : '这些章节已在队列中')),
    );
  }

  Future<void> _toggleSubscribe() async {
    final detail = _detail;
    if (detail == null) return;

    final service = AppServices.I.subscriptions;
    if (_subscribed) {
      await service.remove(widget.sid);
      if (!mounted) return;
      setState(() => _subscribed = false);
      return;
    }

    await service.add(
      sid: widget.sid,
      title: detail.title,
      author: detail.authorText,
      knownChapters: detail.chapterCount,
    );
    if (!mounted) return;
    setState(() => _subscribed = true);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已追更，有新章节时会提醒你')));
  }

  /// 收藏 / 取消收藏
  Future<void> _toggleFavorite() async {
    final detail = _detail;
    final source = _source;
    if (detail == null || source == null || _favoriteBusy) return;

    if (widget.sid.source == 'jm' && AppServices.I.account.value.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先在「设置 → 账号」登录 JM 账号')));
      return;
    }

    final want = !(_favorite ?? false);
    setState(() => _favoriteBusy = true);
    try {
      final now = await source.setFavorite(widget.sid.id, want: want);
      if (!mounted) return;
      setState(() {
        _favorite = now ?? want;
        _favoriteBusy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((_favorite ?? false) ? '已加入收藏' : '已取消收藏')),
      );
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _favoriteBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(CupertinoIcons.chevron_back),
          onPressed: () => Navigator.maybePop(context),
        ),
        centerTitle: true,
        title: const Text('作品详情'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: SourceBadge(source: widget.sid.source),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: _buildBody(),
          ),
        ),
      ),
    );
  }

  Widget _summary(ComicDetail? detail) {
    final theme = Theme.of(context);
    final preview = widget.preview;
    final coverUrl = detail?.coverUrl.isNotEmpty == true
        ? detail!.coverUrl
        : preview?.coverUrl ?? '';
    final title = detail?.title ?? widget.title;
    final author = detail?.authorText ?? preview?.author ?? '';
    final narrow =
        MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final width = narrow ? 84.0 : 114.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (coverUrl.isNotEmpty || _localCover.isNotEmpty) ...[
            AlbumCover(
              albumId: widget.sid.id,
              heroTag: widget.heroTag,
              coverUrl: coverUrl,
              httpHeaders: detail?.coverUrl.isNotEmpty == true
                  ? detail!.coverHeaders
                  : preview?.coverHeaders,
              localPath: _localCover,
              width: width,
              height: width * 1.34,
              radius: 12,
            ),
            const SizedBox(width: 16),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    height: 1.33,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (author.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      author,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (detail != null && !detail.mediaKind.isVideo)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      detail.webOnly
                          ? '原站阅读'
                          : detail.sid.isManga && !_offline
                          ? '${detail.chapters.length} 话 · ${detail.readable.length} 话公开'
                          : detail.chapters.isEmpty
                          ? '单章'
                          : '共 ${detail.chapters.length} 话',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return ListView(
        children: [
          if (widget.preview != null) _summary(null),
          const Padding(
            padding: EdgeInsets.all(44),
            child: Center(child: CircularProgressIndicator.adaptive()),
          ),
        ],
      );
    }
    if (_error != null) {
      return QuietState(
        icon: CupertinoIcons.exclamationmark_circle,
        title: '未能读取作品',
        message: _error!,
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }

    final detail = _detail!;
    final chapters = detail.chapters;
    final manga = widget.sid.isManga && !_offline;
    final first = detail.readable.firstOrNull;
    final isSingle = chapters.isEmpty && !detail.webOnly;
    final isVideo = detail.mediaKind.isVideo;
    final rows = isSingle
        ? [
            ComicChapter(
              id: detail.sid.id,
              title: detail.title,
              index: 1,
              order: 1,
            ),
          ]
        : _reverse
        ? chapters.reversed.toList()
        : chapters;

    final theme = Theme.of(context);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _summary(detail),
        if (detail.tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Text(
              detail.tags.join('   ·   '),
              style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
            ),
          ),
        if (detail.webOnly) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: FilledButton.icon(
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('在原站阅读'),
              onPressed: () => _openWeb(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Text(
              '当前来源提供作品检索和原站阅读，暂不支持应用内下载。',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ] else if (isVideo) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.play_circle_outline,
                    size: 20,
                    color: Theme.of(context).colorScheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '这是视频内容，暂不支持下载和内置播放。'
                      '可以在原站打开观看。',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context)
                            .colorScheme
                            .onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: detail.webUrl.trim().isEmpty
                    ? null
                    : () => PlatformService.openUrl(detail.webUrl.trim()),
                icon: const Icon(Icons.open_in_new),
                label: Text(
                  detail.webUrl.trim().isEmpty ? '暂无可用观看链接' : '打开原站观看',
                ),
              ),
            ),
          ),
        ] else ...[
          if (manga)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: FilledButton.icon(
                icon: Icon(
                  first == null ? Icons.open_in_new : Icons.menu_book_rounded,
                  size: 19,
                ),
                onPressed: first == null
                    ? () => _openWeb()
                    : () => _online(_lastOnline ?? first),
                label: Text(
                  first == null
                      ? '在原站查看'
                      : _lastOnline == null
                      ? '在线阅读'
                      : '继续在线阅读 · 第 ${_lastOnline!.index} 话',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (_offline)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.cloud_off_outlined,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '当前没有连上网络，只显示本地已下载的章节',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context)
                              .colorScheme
                              .onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                if (_offline)
                  Expanded(
                    child: Text(
                      '本地共 ${_localChapters.length} 话',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                else if (manga)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _queuing || first == null
                          ? null
                          : _pickDownloads,
                      icon: const Icon(Icons.download_outlined, size: 19),
                      label: Text(_queuing ? '正在加入队列' : '选择下载'),
                    ),
                  )
                else
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _downloadAll,
                      icon: const Icon(
                        CupertinoIcons.arrow_down_to_line,
                        size: 18,
                      ),
                      label: Text(isSingle ? '下载作品' : '下载全部'),
                    ),
                  ),
                // EH 的画廊就是固定的一话，没有「追更」这回事
                if (!_offline && widget.sid.source != 'eh') ...[
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _toggleSubscribe,
                    icon: Icon(
                      _subscribed
                          ? CupertinoIcons.bell_fill
                          : CupertinoIcons.bell,
                    ),
                    tooltip: _subscribed ? '取消追更' : '追更',
                  ),
                ],
                // isFavorite 为 null 表示这个源没有收藏接口（EH），不显示按钮，
                // 免得点了之后弹「已加入收藏」但其实什么都没发生
                if (!_offline && detail.isFavorite != null) ...[
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    onPressed: _favoriteBusy ? null : _toggleFavorite,
                    icon: Icon(
                      (_favorite ?? false)
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      color: (_favorite ?? false)
                          ? Theme.of(context).colorScheme.tertiary
                          : null,
                    ),
                    tooltip: (_favorite ?? false) ? '取消收藏' : '收藏',
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _addToShelf,
                    icon: const Icon(CupertinoIcons.bookmark, size: 18),
                    label: const Text('加入书架'),
                  ),
                ),
                if (_localChapters.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _sharing ? null : _sharePdf,
                      icon: _sharing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.picture_as_pdf_outlined),
                      label: Text(
                        _sharing
                            ? '生成中'
                            : PlatformService.isDesktop
                            ? '导出 PDF'
                            : '分享 PDF',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_pdfPackages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle,
                    size: 14,
                    color: Color(0xFF2E7D32),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      PlatformService.isDesktop
                          ? '本地已打包 ${_pdfPackages.length} 份 PDF，可在书架查看'
                          : _allLocalPacked
                          ? '本地已打包！点击分享可直接发送，不会重新生成'
                          : '本地已打包 ${_pdfPackages.length} 份，点分享可选择直接发送',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF2E7D32),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (_sharing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(
                    value: _shareTotal > 0 ? _shareDone / _shareTotal : null,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _shareTotal > 0
                        ? '正在打包 $_shareDone / $_shareTotal 张图片'
                        : '正在准备 PDF…',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
        ],
        if (detail.description.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Text(
              detail.description.trim(),
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
            ),
          ),
        if (detail.meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Wrap(
              spacing: 24,
              runSpacing: 6,
              children: [
                for (final entry in detail.meta)
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${entry.key}  ',
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        TextSpan(text: entry.value),
                      ],
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 16),
      ],
    );

    // Long series stay lazy. Desktop keeps actions visible beside the scrollable list.
    Widget list(bool split) => ListMotion(
      child: ListView.builder(
        primary: !split,
        padding: const EdgeInsets.only(bottom: 32),
        itemCount: rows.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) return split ? const SizedBox(height: 12) : header;
          if (i == 1) {
            if (detail.webOnly) return const SizedBox.shrink();
            if (manga) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('章节', style: theme.textTheme.titleLarge),
                    ),
                    IconButton(
                      tooltip: '查找章节',
                      onPressed: _pickChapter,
                      icon: const Icon(Icons.search_rounded),
                    ),
                    IconButton(
                      tooltip: _reverse ? '恢复正序' : '倒序排列',
                      onPressed: () => setState(() => _reverse = !_reverse),
                      icon: Icon(
                        _reverse ? Icons.arrow_upward : Icons.arrow_downward,
                      ),
                    ),
                    IconButton(
                      tooltip: '在原站查看',
                      onPressed: () => _openWeb(),
                      icon: const Icon(Icons.open_in_new_rounded, size: 20),
                    ),
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
              child: Text(
                isVideo ? '视频' : '章节',
                style: theme.textTheme.titleLarge?.copyWith(fontSize: 21),
              ),
            );
          }
          return MotionItem(
            index: i - 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Material(
                color: theme.colorScheme.surface,
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.vertical(
                  top: i == 2 ? const Radius.circular(18) : Radius.zero,
                  bottom: i == rows.length + 1
                      ? const Radius.circular(18)
                      : Radius.zero,
                ),
                child: Column(
                  children: [
                    if (i != 2)
                      const Divider(
                        indent: 58,
                        endIndent: 16,
                        height: 1,
                        thickness: .55,
                      ),
                    MotionPress(scale: .98, child: _chapterTile(rows[i - 2])),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 840) return list(false);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: SingleChildScrollView(primary: false, child: header),
            ),
            Expanded(flex: 6, child: list(true)),
          ],
        );
      },
    );
  }

  /// 把本地章节打成一个 PDF，再调系统分享面板
  Future<void> _sharePdf() async {
    if (_sharing || _detail == null) return;

    final selected = await _pickShareChapters();
    if (selected == null || selected.isEmpty || !mounted) return;

    final settings = AppServices.I.settings.value;
    if (PlatformService.isDesktop && settings.sharePdfWithPassword) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('此平台暂不支持加密 PDF。导出普通 PDF 前请在设置中关闭密码。')),
      );
      return;
    }
    var password = settings.sharePdfPassword.trim();
    if (settings.sharePdfWithPassword && password.isEmpty) {
      final typed = await _askSharePassword();
      if (typed == null || typed.trim().isEmpty) return;
      password = typed.trim();
    }
    if (!settings.sharePdfWithPassword) password = '';

    final ordered = selected.toList()..sort();

    // 之前打包过一模一样的章节就直接发，不再重新拼一遍
    final cached = await PdfShareService.findPackage(
      sid: widget.sid,
      chapterIndexes: ordered,
      password: password,
    );
    if (!mounted) return;
    if (cached != null) {
      final shared = await PlatformService.shareFile(
        path: cached.path,
        title: cached.fileName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shared
                ? '已使用本地打包好的 PDF（${cached.pageCount} 页），没有重新生成'
                : '本地 PDF 在：${cached.path}',
          ),
        ),
      );
      return;
    }

    setState(() {
      _sharing = true;
      _shareDone = 0;
      _shareTotal = 0;
    });

    try {
      final result = await PdfShareService.buildAlbumPdf(
        sid: widget.sid,
        title: _detail!.title,
        chapterIndexes: ordered,
        fileNameBase: _shareFileName(ordered),
        password: password,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _shareDone = done;
            _shareTotal = total;
          });
        },
      );
      if (!mounted) return;

      final shared = await PlatformService.shareFile(
        path: result.path,
        title: result.fileName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            shared
                ? PlatformService.isDesktop
                      ? '已生成并打开 PDF（${result.pageCount} 页）'
                      : 'PDF 已生成（${result.pageCount} 页），请在分享面板里选择 QQ、微信等'
                : 'PDF 已生成（${result.pageCount} 页）：${result.path}',
          ),
        ),
      );
    } on Exception catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// 选择要打包的章节；只有一话时不用弹面板
  Future<Set<int>?> _pickShareChapters() async {
    final local = await LocalLibrary.chapters(widget.sid);
    if (!mounted) return null;
    if (local.isEmpty) return null;
    if (local.length == 1) return local.toSet();

    final selected = <int>{};
    return showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final allSelected = selected.length == local.length;
          final packedSelection = _matchesPackedSelection(selected);
          return SafeArea(
            top: false,
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.72,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                PlatformService.isDesktop
                                    ? '选择要导出的章节'
                                    : '选择要分享的章节',
                                style: Theme.of(ctx).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '本地共 ${local.length} 话，可多选',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setSheetState(() {
                              if (allSelected) {
                                selected.clear();
                              } else {
                                selected
                                  ..clear()
                                  ..addAll(local);
                              }
                            });
                          },
                          child: Text(allSelected ? '取消全选' : '全选'),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView.builder(
                      itemCount: local.length,
                      itemBuilder: (ctx, i) {
                        final index = local[i];
                        return CheckboxListTile(
                          value: selected.contains(index),
                          onChanged: (checked) {
                            setSheetState(() {
                              if (checked ?? false) {
                                selected.add(index);
                              } else {
                                selected.remove(index);
                              }
                            });
                          },
                          title: Text(
                            _chapterLabel(index),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          controlAffinity: ListTileControlAffinity.leading,
                          dense: true,
                        );
                      },
                    ),
                  ),
                  if (packedSelection)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 6, 20, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '这组章节已有 PDF，可直接使用',
                          style: TextStyle(
                            fontSize: 12,
                            color: Color(0xFF2E7D32),
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () => Navigator.pop(ctx, Set<int>.from(selected)),
                        child: Text(
                          selected.isEmpty
                              ? '请选择章节'
                              : packedSelection
                              ? '使用已打包 PDF（已选 ${selected.length} 话）'
                              : '生成 PDF（已选 ${selected.length} 话）',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  bool _matchesPackedSelection(Set<int> selected) {
    if (selected.isEmpty) return false;
    for (final item in _pdfPackages) {
      if (item.chapters.length != selected.length) continue;
      if (item.chapters.every(selected.contains)) return true;
    }
    return false;
  }

  String _chapterLabel(int index) {
    for (final chapter in _detail?.chapters ?? const <ComicChapter>[]) {
      if (chapter.index != index) continue;
      final title = chapter.title.trim();
      if (title.isNotEmpty) return title;
    }
    return '第 $index 话';
  }

  String _shareFileName(List<int> selected) {
    final title = _detail!.title;
    if (selected.length == 1) {
      return '$title - ${_chapterLabel(selected.first)}';
    }
    if (selected.length < _localChapters.length) {
      return '$title - 已选${selected.length}话';
    }
    return title;
  }

  Future<String?> _askSharePassword() async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('输入 PDF 打开密码'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(hintText: '收到的人打开 PDF 时需要输入'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('开始生成'),
          ),
        ],
      ),
    );
    controller.dispose();
    return value;
  }

  /// 把本子收进书架并挑选分类
  ///
  /// 没下载也能先收着——书架本来就不等于「已下载」，
  /// 很多人是先收藏再慢慢下。
  Future<void> _addToShelf() async {
    final detail = _detail;
    if (detail == null) return;

    final dao = AppServices.I.dao;
    final existing = await dao.getBookshelf(detail.sid);
    final done = AppServices.I.downloads.tasks
        .where((t) => t.sid == detail.sid && t.status == DownloadStatus.done)
        .map((t) => t.chapterIndex)
        .toSet()
        .length;

    await dao.upsertBookshelf(
      sid: detail.sid,
      title: detail.title,
      author: detail.authorText,
      coverUrl: detail.coverUrl,
      tags: detail.tags.join(' '),
      chapterCount: detail.chapterCount,
      downloaded: done > 0 ? done : (existing?.downloaded ?? 0),
      rootPath: AppServices.I.rootDir.value,
    );
    await AppServices.I.reloadLibrary();

    if (!mounted) return;
    final picked = await CategoryPicker.show(context, sid: detail.sid);
    if (picked == null) return;

    await dao.setCategoriesOf(detail.sid, picked);
    await AppServices.I.reloadLibrary();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          picked.isEmpty ? '已加入书架（还没选分类）' : '已加入书架，归到 ${picked.length} 个分类',
        ),
      ),
    );
  }

  /// 看看本地到底有哪些话、封面用哪张
  Future<void> _refreshLocal() async {
    final chapters = await LocalLibrary.chapters(widget.sid);
    final packages = await PdfShareService.packagesForAlbum(widget.sid);

    var cover = '';
    if (chapters.isNotEmpty) {
      final dir = await LocalLibrary.chapterDir(widget.sid, chapters.first);
      if (dir != null) {
        cover = (await JmStorage.firstImage(dir))?.path ?? '';
      }
    }

    if (!mounted) return;
    setState(() {
      _localChapters = chapters.toSet();
      _localCover = cover;
      _pdfPackages = packages;
    });
  }

  Widget _chapterTile(ComicChapter chapter) {
    final task = _taskOf(chapter.id);
    final detail = _detail!;
    final isVideo = detail.mediaKind.isVideo;

    return ListTile(
      title: Text(
        chapter.title.isEmpty ? '第 ${chapter.index} 话' : chapter.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: isVideo
          ? const Text('视频内容 · 暂不支持下载和内置播放')
          : _taskSubtitle(task) ??
                _localSubtitle(chapter.index) ??
                (chapter.locked
                    ? const Text('请在原站查看')
                    : !_offline && chapter.id == _resume?.chapterId
                    ? Text('上次读到第 ${_resume!.page + 1} 页')
                    : null),
      leading: detail.sid.isManga && !_offline
          ? null
          : SizedBox(
              width: 28,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${chapter.index}',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
      onTap: isVideo
          ? (detail.webUrl.trim().isEmpty
                ? null
                : () => PlatformService.openUrl(detail.webUrl.trim()))
          : () => _readChapter(chapter),
      trailing: isVideo
          ? IconButton(
              icon: const Icon(Icons.open_in_new),
              tooltip: '在原站观看',
              onPressed: detail.webUrl.trim().isEmpty
                  ? null
                  : () => PlatformService.openUrl(detail.webUrl.trim()),
            )
          : _offline
          ? Icon(Icons.check_circle, color: AppTheme.success(context))
          : chapter.locked &&
                task == null &&
                !_localChapters.contains(chapter.index)
          ? IconButton(
              tooltip: '原站章节',
              onPressed: () => _openWeb(chapter),
              icon: const Icon(Icons.lock_outline_rounded, size: 19),
            )
          : _taskTrailing(task, detail, chapter),
    );
  }

  /// 没有下载记录时，看看本地是不是真有这一话（重装应用后仍能识别）
  Widget? _localSubtitle(int chapterIndex) {
    if (!_localChapters.contains(chapterIndex)) return null;
    return const Text('本地已存在，可直接阅读');
  }

  Widget? _taskSubtitle(DownloadTask? task) {
    if (task == null) return null;
    switch (task.status) {
      case DownloadStatus.pending:
        return const Text('等待下载');
      case DownloadStatus.running:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('下载中 ${task.done}/${task.total}'),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: task.progress),
          ],
        );
      case DownloadStatus.paused:
        return const Text('已暂停');
      case DownloadStatus.done:
        return Text(task.error.isEmpty ? '已下载' : '已下载（${task.error}）');
      case DownloadStatus.failed:
        return Text(
          '失败：${task.error}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        );
    }
  }

  Widget _taskTrailing(
    DownloadTask? task,
    ComicDetail detail,
    ComicChapter chapter,
  ) {
    if (task == null) {
      return IconButton(
        icon: Icon(
          CupertinoIcons.arrow_down_circle,
          color: Theme.of(context).colorScheme.tertiary,
        ),
        tooltip: '下载本章',
        onPressed: () async {
          await AppServices.I.downloads.enqueueChapter(
            detail: detail,
            chapter: chapter,
          );
        },
      );
    }

    final retry =
        task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.failed;
    final done = task.status == DownloadStatus.done;
    return TransferRing(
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
          : retry
          ? '继续'
          : '暂停',
      onTap: done
          ? null
          : retry
          ? () => AppServices.I.downloads.retryTask(task.id)
          : () => AppServices.I.downloads.cancelTask(task.id),
    );
  }

  void _openReader(int chapterIndex) {
    openReader(
      context,
      sid: widget.sid,
      albumTitle: _detail!.title,
      chapterIndex: chapterIndex,
      chapterCount: _detail!.chapterCount,
    );
  }
}
