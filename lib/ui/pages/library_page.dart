/// 书架：已下载/在下载的漫画
library;

import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/category_picker.dart';
import '../widgets/surfaces.dart';
import '../widgets/app_motion.dart';

import '../widgets/press_row.dart';

import '../../data/app_database.dart';
import '../../jm/jm_storage.dart';
import '../../services/local_library.dart';
import '../../services/shelf_sizes.dart';
import '../../services/shelf_filter.dart';
import '../../state/app_services.dart';
import '../widgets/album_cover.dart';
import '../widgets/source_badge.dart';
import '../widgets/retained_tabs.dart';
import '../reader_launcher.dart';
import 'detail_page.dart';
import 'packed_pdfs_view.dart';
import 'subscriptions_view.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  late final _tabs = SectionTabController(length: 3, vsync: this);
  final _search = TextEditingController();
  bool _active = true;
  String _downloadSignature = '';
  Timer? _downloadRefresh;

  /// 当前选中的分类；null 表示「全部」
  int? _categoryId;

  List<ShelfCategory> _categories = const [];

  /// 分类 id -> 本子 key 集合，用于本地筛选
  Map<int, Set<String>> _categoryAlbums = const {};

  /// 各本子占用的磁盘空间，键是 SourceId.key
  ///
  /// 只有按大小排序时才算——走一遍磁盘是有成本的，不该每次进书架都做。
  Map<String, int> _sizes = const {};
  bool _sizesLoading = false;
  String _sizesRoot = '';

  /// 排序方式：数据库里的默认顺序就是「最近阅读优先」，其余在这里排
  static const Map<String, String> _sortLabels = {
    'read': '最近阅读',
    'addedDesc': '加入时间 ↓',
    'addedAsc': '加入时间 ↑',
    'sizeDesc': '占用空间 ↓',
    'sizeAsc': '占用空间 ↑',
    'title': '名称',
  };

  /// 封面路径缓存
  ///
  /// 之前每次界面重建都对每个本子做一次磁盘探测，而下载中每 200 毫秒就会
  /// 重建一次——书架上有 100 本时等于每秒几百次系统调用，界面自然卡。
  final Map<String, String> _coverCache = {};
  String _coverCacheRoot = '';
  DateTime _coverCacheAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 正在打开一本，防止连点两次推两个页面
  bool _opening = false;
  bool _listMode = false;
  bool _viewChosen = false;

  Future<void> _restoreMode() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted && !_viewChosen && prefs.getBool('shelf_list') == true) {
      setState(() => _listMode = true);
    }
  }

  Future<void> _changeMode() async {
    _viewChosen = true;
    setState(() => _listMode = !_listMode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('shelf_list', _listMode);
  }

  DateTime _categoriesAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    unawaited(_restoreMode());
    AppServices.I.library.addListener(_refresh);
    AppServices.I.downloads.addListener(_onDownloadsChanged);
    _loadCategories();
    AppServices.I.reloadLibrary();
    if (_needsSizes) _ensureSizes();
  }

  @override
  void dispose() {
    _search.dispose();
    _downloadRefresh?.cancel();
    _tabs.dispose();
    AppServices.I.library.removeListener(_refresh);
    AppServices.I.downloads.removeListener(_onDownloadsChanged);
    super.dispose();
  }

  void _refresh() {
    if (!mounted || !_active) return;
    setState(() {});
    // 下载目录换了，之前数出来的占用空间就不作数了
    if (_needsSizes && _sizesRoot != _sizeRoots().join('|')) {
      _ensureSizes();
    }
    // 归属关系可能刚在详情页改过，最多每秒重读一次分类
    final now = DateTime.now();
    if (now.difference(_categoriesAt) > const Duration(seconds: 1)) {
      _categoriesAt = now;
      _loadCategories();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs.reduceMotion = MediaQuery.disableAnimationsOf(context);
    final active = PageActivity.of(context);
    final becameActive = active && !_active;
    _active = active;
    if (becameActive) {
      AppServices.I.reloadLibrary();
      _loadCategories();
      if (_needsSizes) _ensureSizes(force: true);
    }
  }

  void _onDownloadsChanged() {
    if (!_active || !mounted) return;
    final signature = AppServices.I.downloads.tasks
        .map((task) => '${task.id}:${task.status.name}')
        .join('|');
    if (signature == _downloadSignature) return;
    _downloadSignature = signature;
    _sizesRoot = '';
    _downloadRefresh ??= Timer(const Duration(milliseconds: 600), () async {
      _downloadRefresh = null;
      if (!_active || !mounted) return;
      await AppServices.I.reloadLibrary();
    });
  }

  /// 重新读取分类与归属关系
  Future<void> _loadCategories() async {
    final dao = AppServices.I.dao;
    final categories = await dao.listCategories();
    final albums = await dao.albumKeysByCategory();
    if (!mounted) return;
    setState(() {
      _categories = categories;
      _categoryAlbums = albums;
      if (_categoryId != null && !categories.any((c) => c.id == _categoryId)) {
        _categoryId = null;
      }
    });
  }

  List<BookshelfItem> _filterByCategory(List<BookshelfItem> items) {
    final id = _categoryId;
    if (id == null) return items;
    final members = _categoryAlbums[id] ?? const <String>{};
    return items.where((e) => members.contains(e.sid.key)).toList();
  }

  String get _sortMode => AppServices.I.settings.value.shelfSort;

  /// 是不是按占用空间排序（只有这几种才需要去数磁盘）
  bool get _needsSizes => _sortMode.startsWith('size');

  int _sizeOf(BookshelfItem item) => _sizes[item.sid.key] ?? 0;

  /// 按当前设置排一遍；默认顺序由数据库给出，不用重排
  List<BookshelfItem> _sortItems(List<BookshelfItem> items) {
    final sorted = [...items];
    switch (_sortMode) {
      case 'addedAsc':
        sorted.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case 'addedDesc':
        sorted.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case 'sizeAsc':
        sorted.sort((a, b) => _sizeOf(a).compareTo(_sizeOf(b)));
      case 'sizeDesc':
        sorted.sort((a, b) => _sizeOf(b).compareTo(_sizeOf(a)));
      case 'title':
        sorted.sort((a, b) => a.title.compareTo(b.title));
      default:
        break;
    }
    return sorted;
  }

  /// 数一遍每个本子占了多少空间（后台 isolate 里做，不卡界面）
  Future<void> _ensureSizes({bool force = false}) async {
    final roots = _sizeRoots();
    if (roots.isEmpty || _sizesLoading) return;

    final signature = roots.join('|');
    if (!force && _sizesRoot == signature && _sizes.isNotEmpty) return;

    setState(() => _sizesLoading = true);
    try {
      final sizes = await ShelfSizes.scan(roots);
      if (!mounted) return;
      setState(() {
        _sizes = sizes;
        _sizesRoot = signature;
      });
    } on Exception catch (error) {
      if (mounted && _active) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('暂时无法统计存储大小：$error')));
      }
    } finally {
      if (mounted) setState(() => _sizesLoading = false);
    }
  }

  /// 要统计的根目录：当前下载目录 + 每本书当初落盘的目录
  ///
  /// 换过下载目录的话，老书不在当前目录里，少算一个根就会显示成 0。
  List<String> _sizeRoots() {
    final roots = <String>[AppServices.I.rootDir.value];
    for (final item in AppServices.I.library.value) {
      if (item.rootPath.isNotEmpty) roots.add(item.rootPath);
    }
    return roots
        .where((root) => root.isNotEmpty && !root.startsWith('('))
        .toSet()
        .toList()
      ..sort();
  }

  Future<void> _pickSort() async {
    final current = _sortMode;
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '书架排序',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            for (final entry in _sortLabels.entries)
              ListTile(
                leading: Icon(
                  entry.key == current
                      ? Icons.check_circle
                      : Icons.circle_outlined,
                  color: entry.key == current
                      ? Theme.of(ctx).colorScheme.primary
                      : Theme.of(ctx).colorScheme.outlineVariant,
                ),
                title: Text(entry.value),
                onTap: () => Navigator.pop(ctx, entry.key),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null) return;

    await AppServices.I.updateSettings(
      AppServices.I.settings.value.copyWith(shelfSort: picked),
    );
    if (!mounted) return;
    setState(() {});
    if (_needsSizes) await _ensureSizes();
  }

  /// 打开书架里的一本
  ///
  /// 不能直接按「上次读到第几话」打开：那一话很可能根本没下载
  /// （比如只下了第 2 话，上次读的还是第 1 话），点进去就报
  /// 「本章还没有下载」，看着就像软件坏了。这里先确认本地真有图，
  /// 没有就退到详情页让用户自己挑一话。
  Future<void> _openItem(BookshelfItem item) async {
    if (_opening) return;
    _opening = true;
    try {
      final chapter = item.downloaded > 0 ? await _openableChapter(item) : null;
      if (!mounted) return;

      if (chapter != null) {
        await openReader(
          context,
          sid: item.sid,
          albumTitle: item.title,
          chapterIndex: chapter,
          chapterCount: item.chapterCount,
        );
        return;
      }

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DetailPage(sid: item.sid, title: item.title),
        ),
      );
    } finally {
      _opening = false;
      if (mounted) {
        await AppServices.I.reloadLibrary();
        await _loadCategories();
      }
    }
  }

  /// 本地真有图的章节里，挑一话给阅读器
  ///
  /// 优先「上次读到的那一话」；它没下载就用本地最靠前的一话。
  Future<int?> _openableChapter(BookshelfItem item) async {
    final local = await LocalLibrary.chapters(item.sid);
    if (local.isEmpty) return null;
    return local.contains(item.lastChapter) ? item.lastChapter : local.first;
  }

  String _localCover(BookshelfItem item) {
    final root = AppServices.I.rootDir.value;
    if (root.isEmpty) return '';

    // 缓存 5 秒：新下载的封面最多晚 5 秒出现，但省下大量磁盘探测
    final now = DateTime.now();
    if (_coverCacheRoot != root ||
        now.difference(_coverCacheAt) > const Duration(seconds: 5)) {
      _coverCache.clear();
      _coverCacheRoot = root;
      _coverCacheAt = now;
    }
    final cached = _coverCache[item.sid.key];
    if (cached != null) return cached;

    // 先看当前下载目录，再看这本书当初落盘的目录——换过目录也还找得到封面
    final bases = <String>[root, if (item.rootPath.isNotEmpty) item.rootPath];
    for (final base in bases) {
      if (base.startsWith('(')) continue;
      final dir = JmStorage.photoDir(
        JmStorage.sourceRoot(base, item.source),
        item.albumId,
        1,
      );
      for (final name in ['00001.jpg', '00001.png', '00001.webp']) {
        final f = File('$dir/$name');
        if (f.existsSync()) {
          _coverCache[item.sid.key] = f.path;
          return f.path;
        }
      }
    }
    _coverCache[item.sid.key] = '';
    return '';
  }

  Future<void> _remove(BookshelfItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除本地文件'),
        content: Text('将删除《${item.title}》的全部已下载图片，且不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final root = AppServices.I.rootDir.value;
    if (root.isNotEmpty && !root.startsWith('(')) {
      await JmStorage.deleteAlbum(
        JmStorage.sourceRoot(root, item.source),
        item.albumId,
      );
    }
    await AppServices.I.dao.removeBookshelf(item.sid);
    await AppServices.I.dao.deleteTasksByAlbum(item.sid);
    _coverCache.remove(item.sid.key);
    await AppServices.I.downloads.reload();
    await AppServices.I.reloadLibrary();
    await _loadCategories();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SectionTabs(controller: _tabs, labels: const ['已下载', '已打包', '追更']),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _buildShelf(),
              const PackedPdfsView(),
              const SubscriptionsView(),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showActions(BookshelfItem book) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (ctx) {
        final t = Theme.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Text(
                    book.title,
                    style: t.textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(CupertinoIcons.book),
                  title: const Text('打开作品'),
                  onTap: () => Navigator.pop(ctx, 'open'),
                ),
                ListTile(
                  leading: const Icon(CupertinoIcons.info_circle),
                  title: const Text('作品详情'),
                  onTap: () => Navigator.pop(ctx, 'detail'),
                ),
                ListTile(
                  leading: const Icon(CupertinoIcons.folder),
                  title: const Text('编辑分类'),
                  onTap: () => Navigator.pop(ctx, 'category'),
                ),
                ListTile(
                  leading: Icon(
                    CupertinoIcons.trash,
                    color: t.colorScheme.error,
                  ),
                  title: Text(
                    '删除本地文件',
                    style: TextStyle(color: t.colorScheme.error),
                  ),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    switch (action) {
      case 'open':
        await _openItem(book);
      case 'detail':
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DetailPage(sid: book.sid, title: book.title),
          ),
        );
        if (mounted) {
          await AppServices.I.reloadLibrary();
          await _loadCategories();
        }
      case 'category':
        final ids = await CategoryPicker.show(context, sid: book.sid);
        if (ids != null) await AppServices.I.dao.setCategoriesOf(book.sid, ids);
        if (mounted) await _loadCategories();
      case 'delete':
        await _remove(book);
    }
  }

  Widget _categoryBar() {
    final c = Theme.of(context).colorScheme;
    final label =
        _categories.where((e) => e.id == _categoryId).firstOrNull?.name ?? '全部';
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
      child: LayoutBuilder(
        builder: (context, box) {
          final canGrid =
              AppServices.I.settings.value.showCoverInList &&
              box.maxWidth + 28 >= 310 &&
              scale < 1.55;
          return Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<int>(
                    tooltip: '筛选分类',
                    initialValue: _categoryId ?? -1,
                    onSelected: (id) =>
                        setState(() => _categoryId = id == -1 ? null : id),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: -1, child: Text('全部')),
                      for (final cat in _categories)
                        PopupMenuItem(
                          value: cat.id,
                          child: Text(
                            '${cat.name}（${_categoryAlbums[cat.id]?.length ?? 0}）',
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              CupertinoIcons.chevron_down,
                              size: 15,
                              color: c.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(CupertinoIcons.folder_badge_plus, size: 21),
                tooltip: '新建分类',
                onPressed: _createCategory,
              ),
              IconButton(
                tooltip: '排序 · ${_sortLabels[_sortMode]}',
                icon: const Icon(CupertinoIcons.arrow_up_arrow_down, size: 20),
                onPressed: _pickSort,
              ),
              if (canGrid)
                IconButton(
                  tooltip: _listMode ? '封面视图' : '列表视图',
                  icon: MotionSwap(
                    scale: .6,
                    distance: .1,
                    child: Icon(
                      _listMode
                          ? CupertinoIcons.rectangle_grid_2x2
                          : CupertinoIcons.list_bullet,
                      key: ValueKey(_listMode),
                      size: 21,
                    ),
                  ),
                  onPressed: _changeMode,
                ),
            ],
          );
        },
      ),
    );
  }

  /// 在书架页直接建一个空分类，方便先把分类铺好再往里放书
  Future<void> _createCategory() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建分类'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '比如「已看完」'),
          onSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty) return;

    final id = await AppServices.I.dao.createCategory(name);
    await _loadCategories();
    if (!mounted || id == 0) return;
    setState(() => _categoryId = id);
  }

  Widget _emptyState(bool shelfEmpty) {
    final searching = _search.text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: QuietState(
        icon: CupertinoIcons.book,
        title: searching
            ? '没有匹配的作品'
            : shelfEmpty
            ? '书架还是空的'
            : '这个分类还没有作品',
        message: searching
            ? '试试名称、作者或作品 ID'
            : shelfEmpty
            ? '从发现页下载作品，或在详情页加入书架。'
            : '长按书架上的作品，选择「编辑分类」。',
      ),
    );
  }

  Widget _buildShelf() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索书架',
              hintStyle: const TextStyle(fontSize: 14),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              prefixIcon: const Icon(CupertinoIcons.search, size: 21),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 48,
              ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 48,
              ),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(_search.clear),
                    ),
            ),
          ),
        ),
        _categoryBar(),
        if (_sizesLoading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: Builder(
            builder: (context) {
              final items = AppServices.I.library.value;
              final filtered = _filterByCategory(items)
                  .where((item) => ShelfFilter.matches(item, _search.text))
                  .toList();
              if (filtered.isEmpty) return _emptyState(items.isEmpty);
              final sorted = _sortItems(filtered);
              final resume = _search.text.trim().isEmpty && _categoryId == null
                  ? ShelfFilter.latestRead(items)
                  : null;

              return LayoutBuilder(
                builder: (context, box) {
                  final scale =
                      (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                        1.0,
                        4.0,
                      );
                  final grid =
                      !_listMode &&
                      AppServices.I.settings.value.showCoverInList &&
                      box.maxWidth >= 310 &&
                      scale < 1.55;
                  final columns = ((box.maxWidth - 24) / (148 * scale))
                      .floor()
                      .clamp(2, 6);
                  final width =
                      (box.maxWidth - 40 - 16 * (columns - 1)) / columns;
                  Widget tile(BuildContext context, int index) {
                    final item = sorted[index];
                    final entry = _LibraryTile(
                      grid: grid,
                      item: item,
                      coverUrl: item.coverUrl,
                      headers:
                          AppServices.I.sources.of(item.source)?.imageHeaders ??
                          const {},
                      localCover: _localCover(item),
                      sizeText: _needsSizes
                          ? ShelfSizes.formatBytes(_sizeOf(item))
                          : '',
                      onTap: () {
                        _openItem(item);
                      },
                      onLongPress: () => _showActions(item),
                      onOpenDetail: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                DetailPage(sid: item.sid, title: item.title),
                          ),
                        );
                        if (!mounted) return;
                        await AppServices.I.reloadLibrary();
                        await _loadCategories();
                      },
                    );
                    return MotionItem(
                      key: ValueKey(item.sid.key),
                      index: index,
                      scale: grid ? .947 : .997,
                      offset: grid
                          ? Offset(
                              (index % columns - (columns - 1) / 2) * 6,
                              17,
                            )
                          : const Offset(-12, 6),
                      child: grid
                          ? MotionPress(scale: .963, child: entry)
                          : PressRow(child: entry),
                    );
                  }

                  return ClipRect(
                    child: MotionSwap(
                      duration: AppMotion.standard,
                      scale: grid ? .976 : 1.018,
                      child: ListMotion(
                        key: ValueKey(grid),
                        trigger: (_categoryId, _sortMode),
                        child: RefreshIndicator(
                          key: ValueKey(grid),
                          onRefresh: () async {
                            if (_needsSizes) await _ensureSizes(force: true);
                            await AppServices.I.reloadLibrary();
                            await _loadCategories();
                          },

                          child: CustomScrollView(
                            key: PageStorageKey(
                              grid ? 'shelf-covers' : 'shelf-lines',
                            ),
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              if (resume != null)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      8,
                                      20,
                                      8,
                                    ),
                                    child: Material(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(14),
                                      child: ListTile(
                                        leading: const Icon(
                                          Icons.play_circle_outline,
                                        ),
                                        title: Text(
                                          resume.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: Text(
                                          '继续阅读 · 第 ${resume.lastChapter} 话 · 第 ${resume.lastPage} 页',
                                        ),
                                        trailing: const Icon(
                                          Icons.chevron_right,
                                        ),
                                        onTap: () => _openItem(resume),
                                      ),
                                    ),
                                  ),
                                ),
                              if (grid)
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    8,
                                    20,
                                    12,
                                  ),
                                  sliver: SliverGrid.builder(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: columns,
                                          crossAxisSpacing: 16,
                                          mainAxisSpacing: 16,
                                          mainAxisExtent:
                                              width * 1.32 + 102 * scale,
                                        ),
                                    itemCount: sorted.length,
                                    itemBuilder: tile,
                                  ),
                                )
                              else
                                SliverList.builder(
                                  itemCount: sorted.length,
                                  itemBuilder: tile,
                                ),
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height:
                                      MediaQuery.paddingOf(context).bottom + 16,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _LibraryTile extends StatelessWidget {
  final bool grid;
  const _LibraryTile({
    required this.grid,
    required this.item,
    required this.coverUrl,
    required this.headers,
    required this.localCover,
    required this.sizeText,
    required this.onTap,
    required this.onLongPress,
    required this.onOpenDetail,
  });

  final BookshelfItem item;
  final String coverUrl;
  final Map<String, String> headers;
  final String localCover;

  /// 这个本子占了多少空间；按大小排序时才显示
  final String sizeText;

  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (grid) {
      return LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            onSecondaryTap: onLongPress,
            borderRadius: BorderRadius.circular(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      if (coverUrl.isNotEmpty || localCover.isNotEmpty)
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .09),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                    ],
                  ),
                  child: AlbumCover(
                    albumId: item.albumId,
                    coverUrl: coverUrl,
                    httpHeaders: headers,
                    localPath: localCover,
                    width: w,
                    height: w * 1.32,
                    radius: 10,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  [
                    item.author,
                    sourceName(item.source),
                  ].where((v) => v.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.downloaded}/${item.chapterCount} 话${sizeText.isEmpty ? '' : ' · $sizeText'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 4),
                          LinearProgressIndicator(
                            value: item.progress,
                            minHeight: 2.5,
                            backgroundColor: scheme.outlineVariant,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '更多操作',
                      onPressed: onLongPress,
                      icon: const Icon(Icons.more_horiz, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
    }
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          children: [
            if (AppServices.I.settings.value.showCoverInList &&
                (coverUrl.isNotEmpty || localCover.isNotEmpty)) ...[
              AlbumCover(
                albumId: item.albumId,
                coverUrl: coverUrl,
                httpHeaders: headers,
                localPath: localCover,
                width: 72,
                height: 96,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SourceBadge(source: item.source),
                  const SizedBox(height: 6),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.outline),
                        ),
                      ),
                      if (sizeText.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          sizeText,
                          style: TextStyle(fontSize: 12, color: scheme.outline),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.zero,
                          child: LinearProgressIndicator(
                            value: item.progress,
                            minHeight: 4,
                            backgroundColor: scheme.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${item.downloaded}/${item.chapterCount}',
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.info_outline),
              tooltip: '详情',
              onPressed: onOpenDetail,
            ),
          ],
        ),
      ),
    );
  }
}
