/// 发现页：多源搜索、排行榜、分类推荐
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets/surfaces.dart';
import '../widgets/app_motion.dart';

import '../widgets/source_filter.dart';
import '../widgets/discovery_landing.dart';
import '../../data/app_database.dart';
import '../../services/local_library.dart';
import '../reader_launcher.dart';

import 'package:flutter/cupertino.dart' show CupertinoIcons;

import '../../data/search_history_store.dart';
import '../../jm/jm_constants.dart';
import '../../jm/jm_exception.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import '../../state/result_feed.dart';
import '../../state/search_batch.dart';
import '../widgets/album_tile.dart';
import '../widgets/mascot_empty_state.dart';
import '../widgets/responsive_album_list.dart';
import 'detail_page.dart';
import 'favorites_page.dart';
import 'image_search_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late final _tabs = SectionTabController(length: 4, vsync: this);
  final TextEditingController _searchController = TextEditingController();

  String _mode = 'site';
  final _searchFeed = ResultFeed<ComicItem>();
  final _rankFeed = ResultFeed<ComicItem>();
  String _lastQuery = '';
  SearchMode _lastMode = SearchMode.parse('site');
  List<ComicSource> _lastSources = [];

  List<String> get _selected => AppServices.I.settings.value.enabledSources;
  bool get _mangaOnly =>
      _selected.isNotEmpty && _selected.every(mangaSourceNames.containsKey);
  String get _selectionKey => _selected.join('|');
  late String _previousSelection;
  SearchHistoryStore get _historyStore => _mangaOnly
      ? const SearchHistoryStore(key: 'manga_search_history')
      : _selected.any(mangaSourceNames.containsKey)
      ? const SearchHistoryStore(key: 'mixed_search_history')
      : const SearchHistoryStore();
  Map<String, String> get _modes => _mangaOnly
      ? const {'site': '综合', 'work': '作品', 'author': '作者'}
      : jmSearchModeNames;
  final _searchFocus = FocusNode();
  List<String> _history = const [];
  int _historyRevision = 0;

  bool get _showHistory => _history.isNotEmpty && _searchFocus.hasFocus;

  // 排行参数：源 / 时间 / 分类三行，后两行的内容跟着选中的源变
  String _rankSource = 'jm';
  String _browseSource = 'jm';
  String _rankTime = '';
  String _rankCategory = '';

  @override
  void initState() {
    super.initState();
    _previousSelection = _selectionKey;
    AppServices.I.settings.addListener(_selectionChanged);
    _normalizeRankSelection();
    _tabs.addListener(_onTabChanged);
    _searchFocus.addListener(_onSearchFocusChanged);
    unawaited(_updateHistory(_historyStore.read));
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _updateHistory(Future<List<String>> Function() load) async {
    final revision = ++_historyRevision;
    try {
      final history = await load();
      if (!mounted || revision != _historyRevision) return;
      setState(() => _history = history);
    } on Exception {
      // 历史记录保存失败时，搜索仍可以正常进行。
    }
  }

  void _submitSearch() {
    final query = _searchController.text.trim();
    if (query.isNotEmpty) {
      unawaited(_updateHistory(() => _historyStore.add(query)));
    }
    _searchFocus.unfocus();
    unawaited(_doSearch());
  }

  void _repeatSearch(String query) {
    _searchController.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _submitSearch();
  }

  void _onTabChanged() {
    if (_tabs.index != 0) _searchFocus.unfocus();
    if (_tabs.index == 1 && !_rankFeed.initialized) _loadRank();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tabs.reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    AppServices.I.settings.removeListener(_selectionChanged);
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchFocus.dispose();
    _tabs.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _message(Object e) {
    if (e is JmException) return e.friendlyMessage;
    if (e is SourceException) return e.message;
    return e.toString();
  }

  void _openDetail(ComicItem item, Object? heroTag) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailPage(
          sid: item.sid,
          title: item.title,
          preview: item,
          heroTag: heroTag,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SectionTabs(controller: _tabs, labels: const ['搜索', '排行', '收藏', '识图']),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _buildSearchTab(),
              _buildRankTab(),
              const FavoritesPage(),
              const ImageSearchPage(),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== 搜索 ====================

  bool _reading = false;

  Future<void> _resume(BookshelfItem book) async {
    if (_reading) return;
    _reading = true;
    try {
      final downloaded = await LocalLibrary.chapters(book.sid);
      if (!mounted) return;
      if (downloaded.isEmpty) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => DetailPage(sid: book.sid, title: book.title),
          ),
        );
      } else {
        await openReader(
          context,
          sid: book.sid,
          albumTitle: book.title,
          chapterIndex: downloaded.contains(book.lastChapter)
              ? book.lastChapter
              : downloaded.first,
          chapterCount: book.chapterCount,
        );
      }
      if (mounted) await AppServices.I.reloadLibrary();
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(e))));
      }
    } finally {
      _reading = false;
    }
  }

  void _showRank(ComicSource source, String time, String category) {
    _rankSource = source.key;
    _rankTime = time;
    _rankCategory = category;
    _loadRank();
    _tabs.animateTo(1);
  }

  void _resetSearch() {
    _searchController.clear();
    _searchFocus.unfocus();
    setState(() {
      _searchFeed.clear();
      _lastQuery = '';
      _lastSources = [];
    });
  }

  Widget _buildSearchTab() {
    final available = _rankSources;
    final source = available.isEmpty
        ? null
        : available.firstWhere(
            (s) => s.key == _browseSource,
            orElse: () => available.first,
          );
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxHeight < 196;
        final landing =
            !_searchFeed.initialized &&
            !_searchFocus.hasFocus &&
            _searchController.text.isEmpty;
        return Column(
          children: [
            AnimatedPadding(
              duration: AppMotion.duration(context, AppMotion.standard),
              curve: AppMotion.ease,
              padding: EdgeInsets.fromLTRB(
                _searchFocus.hasFocus ? 15 : 20,
                6,
                _searchFocus.hasFocus ? 15 : 20,
                0,
              ),
              child: TextField(
                controller: _searchController,
                focusNode: _searchFocus,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _submitSearch(),
                onTapOutside: (_) => _searchFocus.unfocus(),
                decoration: InputDecoration(
                  hintText: _mangaOnly ? '搜索漫画名或作者' : '搜索作品、作者或标签',
                  hintMaxLines: 1,
                  prefixIcon: AnimatedScale(
                    scale: _searchFocus.hasFocus ? 1.1 : 1,
                    duration: AppMotion.duration(context),
                    curve: AppMotion.settle,
                    child: Icon(
                      CupertinoIcons.search,
                      size: 21,
                      color: _searchFocus.hasFocus
                          ? Theme.of(context).colorScheme.tertiary
                          : null,
                    ),
                  ),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _searchController,
                    builder: (context, value, _) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (value.text.isNotEmpty || _searchFeed.initialized)
                          IconButton(
                            tooltip: '清空搜索',
                            onPressed: _resetSearch,
                            icon: const MotionArrival(
                              offset: Offset(4, 0),
                              duration: AppMotion.quick,
                              startScale: .58,
                              child: Icon(
                                CupertinoIcons.clear_circled_solid,
                                size: 18,
                              ),
                            ),
                          ),
                        IconButton(
                          tooltip: '搜索',
                          onPressed: _submitSearch,
                          icon: Icon(
                            CupertinoIcons.arrow_right_circle_fill,
                            size: 26,
                            color: value.text.trim().isEmpty
                                ? Theme.of(context).colorScheme.onSurfaceVariant
                                : Theme.of(context).colorScheme.tertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => Stack(
                  fit: StackFit.expand,
                  children: [
                    Column(
                      children: [
                        if (!compact)
                          Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: Row(
                              children: [
                                Expanded(child: _modeChips()),
                                SourceFilter(
                                  onChanged: AppServices.I.setEnabledSources,
                                ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: landing && source != null
                              ? MotionArrival(
                                  offset: const Offset(0, 10),
                                  child: DiscoveryLanding(
                                    source: source,
                                    sources: available,
                                    changeSource: (key) =>
                                        setState(() => _browseSource = key),
                                    onRank: (time, category) =>
                                        _showRank(source, time, category),
                                    onRead: _resume,
                                  ),
                                )
                              : _buildList(
                                  feed: _searchFeed,
                                  tab: 0,
                                  onRefresh: () => _doSearch(),
                                  onLoadMore: () =>
                                      _doSearch(page: _searchFeed.page + 1),
                                ),
                        ),
                      ],
                    ),
                    if (_showHistory)
                      Positioned(
                        left: 16,
                        right: 16,
                        top: 0,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: constraints.maxHeight,
                          ),
                          child: MotionArrival(
                            offset: const Offset(0, -10),
                            startScale: .995,
                            child: _buildHistoryList(),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHistoryList() {
    return TextFieldTapRegion(
      child: Material(
        elevation: 2,
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          key: const ValueKey('search-history'),
          primary: false,
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          children: [
            for (final query in _history)
              ListTile(
                dense: true,
                leading: const Icon(Icons.history),
                title: Text(
                  query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  tooltip: '删除搜索记录',
                  onPressed: () => unawaited(
                    _updateHistory(() => _historyStore.remove(query)),
                  ),
                ),
                onTap: () => _repeatSearch(query),
              ),
          ],
        ),
      ),
    );
  }

  /// 搜索模式：综合 / 作品 / 作者 / 标签 / 登场角色
  Widget _modeChips() {
    if (MediaQuery.sizeOf(context).width < 373 ||
        MediaQuery.textScalerOf(context).scale(13) > 14) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: PopupMenuButton<String>(
            tooltip: '搜索范围',
            initialValue: _mode,
            onOpened: _searchFocus.unfocus,
            onSelected: (key) => setState(() => _mode = key),
            itemBuilder: (context) => [
              for (final entry in _modes.entries)
                CheckedPopupMenuItem(
                  value: entry.key,
                  checked: _mode == entry.key,
                  child: Text(entry.value),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: SizedBox(
                height: 48,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        _modes[_mode]!,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.tertiary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Icon(
                      CupertinoIcons.chevron_down,
                      size: 13,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: _modes.entries
            .map(
              (e) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Semantics(
                  selected: _mode == e.key,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      _searchFocus.unfocus();
                      setState(() => _mode = e.key);
                    },
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Text(
                          e.value,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                fontSize: 13,
                                fontWeight: _mode == e.key
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: _mode == e.key
                                    ? Theme.of(context).colorScheme.tertiary
                                    : Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  void _selectionChanged() {
    if (!mounted || _previousSelection == _selectionKey) return;
    final old = _previousSelection.split('|');
    final changedGroup =
        old.any(mangaSourceNames.containsKey) !=
            _selected.any(mangaSourceNames.containsKey) ||
        old.every(mangaSourceNames.containsKey) != _mangaOnly;
    _previousSelection = _selectionKey;
    final submitted =
        _lastQuery.isNotEmpty && _searchController.text.trim() == _lastQuery;
    if (changedGroup && submitted) _searchController.clear();
    setState(() {
      if (!_modes.containsKey(_mode)) _mode = 'site';
      _lastQuery = '';
      _lastSources = [];
      _searchFeed.clear();
      _rankFeed.clear();
      _normalizeRankSelection();
      _history = const [];
    });
    unawaited(_updateHistory(_historyStore.read));
    if (!changedGroup && submitted) unawaited(_doSearch());
    if (_tabs.index == 1) unawaited(_loadRank());
  }

  Future<void> _doSearch({int page = 1}) async {
    if (page > 1 && _searchFeed.loading) return;
    final query = page == 1 ? _searchController.text.trim() : _lastQuery;
    if (query.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请输入搜索关键词')));
      return;
    }
    if (page == 1) {
      _lastQuery = query;
      _lastMode = SearchMode.parse(_mode);
      _lastSources = AppServices.I.sources.ofKeys(
        AppServices.I.settings.value.enabledSources,
      );
    }
    final picked = List<ComicSource>.of(_lastSources);
    final mode = _lastMode;
    final revision = _searchFeed.begin(reset: page == 1);
    setState(() {});
    if (picked.isEmpty) {
      setState(() => _searchFeed.fail(revision, '请至少选择一个搜索源'));
      return;
    }

    // 没登录的源直接跳过：不然每次搜索都要弹一次「哔咔需要登录」，
    // 反而盖住了真正的结果
    final usable = <ComicSource>[];
    final skipped = <String>[];
    final failed = <String>[];
    for (final source in picked) {
      try {
        if (await source.ready()) {
          usable.add(source);
        } else {
          skipped.add(source.name);
        }
      } on Exception catch (error) {
        failed.add('${source.name}：${_message(error)}');
      }
      if (!mounted || !_searchFeed.accepts(revision)) return;
    }

    if (!mounted || !_searchFeed.accepts(revision)) return;
    if (usable.isEmpty) {
      setState(
        () => _searchFeed.fail(
          revision,
          [
            if (skipped.isNotEmpty)
              '这些源还没登录（${skipped.join('、')}）\n到「设置 → 账号」登录后就能搜了',
            ...failed,
          ].join('\n'),
        ),
      );
      return;
    }

    final batch = await searchBatch(
      usable,
      (source) => _safeSearch(source, query, mode, page),
      onPreview: page == 1
          ? (items) {
              if (mounted && _searchFeed.accepts(revision)) {
                setState(() => _searchFeed.items = items);
              }
            }
          : null,
    );
    final pages = batch.pages;

    if (!mounted || !_searchFeed.accepts(revision)) return;

    if (skipped.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已跳过未登录的源：${skipped.join('、')}')));
    }

    var total = 0;
    for (var i = 0; i < pages.length; i++) {
      final result = pages[i];
      if (result.error != null) {
        failed.add('${usable[i].name}：${result.error}');
      } else {
        total += result.total;
      }
    }

    final merged = batch.items;
    _lastSources = [
      for (final (i, source) in usable.indexed)
        if (!mangaSourceNames.containsKey(source.key) || pages[i].more != false)
          source,
    ];
    final newLength =
        (page == 1 ? 0 : _searchFeed.items.length) + merged.length;
    if (pages.every((e) => e.more == false || e.error != null)) {
      total = newLength;
    } else if (pages.any((e) => e.more == true) && total <= newLength) {
      total = newLength + 1;
    }
    setState(() {
      if (merged.isEmpty && failed.isNotEmpty) {
        _searchFeed.fail(revision, failed.join('\n'));
      } else {
        _searchFeed.complete(revision, merged, page: page, total: total);
      }
    });

    if (failed.isNotEmpty && merged.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('部分源搜索失败：${failed.join('；')}')));
    }
  }

  /// 单个源失败不影响其它源
  Future<ComicSearchPage> _safeSearch(
    ComicSource source,
    String query,
    SearchMode mode,
    int page,
  ) async {
    try {
      return await source.search(query, mode: mode, page: page);
    } on Exception catch (e) {
      return ComicSearchPage(items: const [], page: page, error: _message(e));
    }
  }

  // ==================== 排行榜 ====================

  /// 有排行榜的源（按注册顺序）
  List<ComicSource> get _rankSources => [
    for (final source in AppServices.I.sources.all)
      if (_selected.contains(source.key) && source.rankTimes.isNotEmpty) source,
  ];

  ComicSource? get _rankSourceOf =>
      _rankSources.where((s) => s.key == _rankSource).firstOrNull;

  List<RankOption> get _rankTimeOptions => _rankSourceOf?.rankTimes ?? const [];

  List<RankOption> get _rankCategoryOptions =>
      _rankSourceOf?.rankCategories(_rankTime) ?? const [];

  /// 把选中的源 / 时间 / 分类拉回到「当前源真的支持」的值上
  ///
  /// 换源、换时间之后原来的选择可能已经不存在了（比如 Pixiv 的「新人」
  /// 只有周榜有），这里统一纠一次，界面就不用到处判空。
  void _normalizeRankSelection() {
    final sources = _rankSources;
    if (sources.isEmpty) return;

    if (_rankSourceOf == null) {
      _rankSource = sources.first.key;
    }
    final source = _rankSourceOf;
    if (source == null) return;

    final times = source.rankTimes;
    if (!times.any((e) => e.key == _rankTime)) {
      _rankTime = times.first.key;
    }

    final categories = source.rankCategories(_rankTime);
    if (categories.isEmpty) {
      _rankCategory = '';
    } else if (!categories.any((e) => e.key == _rankCategory)) {
      _rankCategory = categories.first.key;
    }
  }

  Future<void> _loadRank({int page = 1}) async {
    if (page > 1 && _rankFeed.loading) return;
    _normalizeRankSelection();
    final source = _rankSourceOf;
    final time = _rankTime;
    final category = _rankCategory;
    final revision = _rankFeed.begin(reset: page == 1);
    setState(() {});
    if (source == null) {
      setState(() => _rankFeed.fail(revision, '这个版本还没有可用的排行榜'));
      return;
    }
    try {
      final result = await source.rank(
        time: time,
        category: category,
        page: page,
      );
      if (!mounted || !_rankFeed.accepts(revision)) return;
      setState(() {
        if (result.error != null) {
          _rankFeed.fail(revision, result.error!);
        } else {
          _rankFeed.complete(
            revision,
            result.items,
            page: page,
            total: result.total,
          );
        }
      });
    } on Exception catch (e) {
      if (!mounted || !_rankFeed.accepts(revision)) return;
      setState(() => _rankFeed.fail(revision, _message(e)));
    }
  }

  /// 换源：时间和分类都要重新落到新源支持的档位上
  void _selectRankSource(String key) {
    if (AppServices.I.sources.of(key) == null) return;
    setState(() {
      _rankSource = key;
      _rankTime = '';
      _rankCategory = '';
    });
    _loadRank();
  }

  void _selectRankTime(String key) {
    setState(() {
      _rankTime = key;
      _rankCategory = '';
    });
    _loadRank();
  }

  void _selectRankCategory(String key) {
    setState(() {
      _rankCategory = key;
    });
    _loadRank();
  }

  Widget _buildRankTab() {
    final times = _rankTimeOptions;
    final categories = _rankCategoryOptions;

    return Column(
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final sources = [
              for (final source in _rankSources)
                RankOption(source.key, source.name),
            ];
            final inline =
                box.maxWidth >= 640 &&
                times.length <= 4 &&
                MediaQuery.textScalerOf(context).scale(14) <= 16;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  if (sources.isNotEmpty)
                    Flexible(
                      child: _filterMenu(
                        '排行来源',
                        sources,
                        _rankSource,
                        _selectRankSource,
                      ),
                    ),
                  if (times.isNotEmpty && inline)
                    for (final time in times)
                      Flexible(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: _rankTime == time.key
                                ? Theme.of(context).colorScheme.tertiary
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                          ),
                          onPressed: () => _selectRankTime(time.key),
                          child: Semantics(
                            selected: _rankTime == time.key,
                            child: Text(
                              time.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: _rankTime == time.key
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      )
                  else if (times.isNotEmpty)
                    Flexible(
                      child: _filterMenu(
                        '排行时间',
                        times,
                        _rankTime,
                        _selectRankTime,
                      ),
                    ),
                  if (categories.isNotEmpty)
                    Flexible(
                      child: _filterMenu(
                        '排行分类',
                        categories,
                        _rankCategory,
                        _selectRankCategory,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        Expanded(
          child: _buildList(
            feed: _rankFeed,
            tab: 1,
            onRefresh: () => _loadRank(),
            onLoadMore: () => _loadRank(page: _rankFeed.page + 1),
          ),
        ),
      ],
    );
  }

  Widget _filterMenu(
    String label,
    List<RankOption> values,
    String selected,
    ValueChanged<String> onSelected,
  ) {
    final display = values.firstWhere(
      (v) => v.key == selected,
      orElse: () => values.first,
    );
    final theme = Theme.of(context);
    return PopupMenuButton<String>(
      tooltip: label,
      initialValue: display.key,
      position: PopupMenuPosition.under,
      onSelected: (next) {
        if (next != selected) onSelected(next);
      },
      itemBuilder: (context) => [
        for (final option in values)
          CheckedPopupMenuItem(
            value: option.key,
            checked: option.key == display.key,
            child: Text(option.label),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9),
        child: SizedBox(
          height: 48,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  display.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                CupertinoIcons.chevron_down,
                size: 13,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 列表 ====================

  Widget _buildList({
    required ResultFeed<ComicItem> feed,
    required int tab,
    required Future<void> Function() onRefresh,
    required Future<void> Function() onLoadMore,
  }) {
    if (feed.error != null && feed.items.isEmpty) {
      return _errorView(feed.error!, onRefresh);
    }
    if (feed.loading && feed.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (feed.items.isEmpty) {
      return _emptyView(
        feed.initialized
            ? '没有找到结果，试试更换关键词或筛选条件'
            : tab == 0
            ? '输入关键词开始搜索'
            : '选择上方条件开始浏览',
      );
    }

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels >= n.metrics.maxScrollExtent - 400 &&
              _tabs.index == tab &&
              n.depth == 0 &&
              !feed.loading &&
              feed.error == null &&
              feed.items.length < feed.total) {
            onLoadMore();
          }
          return false;
        },
        child: ListMotion(
          child: ResponsiveAlbumList(
            storageKey: PageStorageKey('discovery-$tab'),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: feed.items.length,
            trailerBuilder: (feed.loading || feed.error != null)
                ? (context) {
                    if (feed.error != null) {
                      return Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          children: [
                            Text(feed.error!, textAlign: TextAlign.center),
                            TextButton(
                              onPressed: onLoadMore,
                              child: const Text('重试加载'),
                            ),
                          ],
                        ),
                      );
                    }
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                : null,
            itemBuilder: (context, index) {
              final item = feed.items[index];
              final tag =
                  AppServices.I.settings.value.showCoverInList &&
                      item.coverUrl.isNotEmpty
                  ? (feed, index, item.sid.key)
                  : null;
              final row = AlbumTile(
                item: item,
                rank: tab == 1 ? index + 1 : null,
                heroTag: tag,
                onTap: () => _openDetail(item, tag),
              );
              return MotionItem(
                key: ValueKey((tab, item.sid.key, index)),
                index: index,
                child: row,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _emptyView(String message) {
    return MascotEmptyState(message: message);
  }

  Widget _errorView(String message, Future<void> Function() onRefresh) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRefresh, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
