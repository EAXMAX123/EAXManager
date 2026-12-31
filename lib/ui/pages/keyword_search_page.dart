/// 关键词搜索结果页
///
/// 从「识图」页点进来：识图认出来的作品名多半不在 JM 上，所以照旧让用户
/// 自己勾源，四个源一起搜，和搜索页的行为完全一致。
library;

import 'package:flutter/material.dart';

import '../widgets/source_filter.dart';

import '../../jm/jm_exception.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import '../../state/search_batch.dart';
import '../widgets/album_tile.dart';
import '../widgets/responsive_album_list.dart';
import 'detail_page.dart';

class KeywordSearchPage extends StatefulWidget {
  const KeywordSearchPage({
    super.key,
    required this.query,
    this.autoRun = true,
  });

  final String query;

  /// 进来就自动搜一次
  final bool autoRun;

  @override
  State<KeywordSearchPage> createState() => _KeywordSearchPageState();
}

class _KeywordSearchPageState extends State<KeywordSearchPage> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );

  bool _loading = false;
  int _requestId = 0;
  final _finished = <String>{};
  bool _hasMore = true;
  bool _newSelection = false;
  String? _error;
  List<ComicItem> _items = const [];
  int _page = 1;
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    if (widget.autoRun && widget.query.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _message(Object e) {
    if (e is JmException) return e.friendlyMessage;
    if (e is SourceException) return e.message;
    return e.toString();
  }

  Future<void> _run({int page = 1}) async {
    final query = page == 1 ? _controller.text.trim() : _lastQuery;
    if (query.isEmpty) {
      setState(() => _error = '请输入关键词');
      return;
    }
    final request = ++_requestId;
    _lastQuery = query;
    _newSelection = false;

    if (page == 1) _finished.clear();
    final picked = AppServices.I.sources
        .ofKeys(AppServices.I.settings.value.enabledSources)
        .where((source) => !_finished.contains(source.key))
        .toList();
    if (picked.isEmpty) {
      setState(() => _error = '请至少选择一个搜索源');
      return;
    }

    setState(() {
      _loading = true;
      if (page == 1) _items = const [];
      _error = null;
    });

    // 没登录的源直接跳过，不然每次搜索都要弹一次「哔咔需要登录」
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
      } on Exception catch (e) {
        failed.add('${source.name} ${_message(e)}');
      }
      if (!mounted || request != _requestId) return;
    }

    if (!mounted || request != _requestId) return;
    if (usable.isEmpty) {
      setState(() {
        _loading = false;
        _error = failed.isNotEmpty
            ? failed.join('\n')
            : '勾选的源都还没登录（${skipped.join('、')}）\n'
                  '到「设置 → 账号」登录后就能搜了';
      });
      return;
    }

    final batch = await searchBatch(
      usable,
      (source) => _safeSearch(source, query, page),
      onPreview: page == 1
          ? (items) {
              if (mounted && request == _requestId) {
                setState(() => _items = items);
              }
            }
          : null,
    );
    final pages = batch.pages;

    if (!mounted || request != _requestId) return;

    if (skipped.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已跳过未登录的源：${skipped.join('、')}')));
    }

    for (var i = 0; i < pages.length; i++) {
      final result = pages[i];
      if (result.error != null) {
        failed.add('${usable[i].name}：${result.error}');
      } else if (result.more == false &&
          mangaSourceNames.containsKey(usable[i].key)) {
        _finished.add(usable[i].key);
      }
    }

    final merged = batch.items;
    setState(() {
      _items = page == 1 ? merged : [..._items, ...merged];
      _loading = false;
      _hasMore =
          merged.isNotEmpty &&
          pages.any((p) => p.error == null && p.more != false);
      _page = page;
      _error = merged.isEmpty && failed.isNotEmpty ? failed.join('\n') : null;
    });

    if (failed.isNotEmpty && merged.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('部分源搜索失败：${failed.join('；')}')));
    }
  }

  Future<ComicSearchPage> _safeSearch(
    ComicSource source,
    String query,
    int page,
  ) async {
    try {
      return await source.search(query, mode: SearchMode.site, page: page);
    } on Exception catch (e) {
      return ComicSearchPage(items: const [], page: page, error: _message(e));
    }
  }

  void _openDetail(ComicItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailPage(sid: item.sid, title: item.title),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _run(),
              decoration: InputDecoration(
                hintText: '搜索作品、作者或标签',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_circle_right_rounded, size: 30),
                  onPressed: () => _run(),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: SourceFilter(onChanged: _chooseSources),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Future<void> _chooseSources(List<String> next) async {
    final old = AppServices.I.settings.value.enabledSources;
    final sameGroup =
        old.any(mangaSourceNames.containsKey) ==
            next.any(mangaSourceNames.containsKey) &&
        old.every(mangaSourceNames.containsKey) ==
            next.every(mangaSourceNames.containsKey);
    _requestId++;
    await AppServices.I.setEnabledSources(next);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = null;
      _items = const [];
      _newSelection = true;
      _hasMore = false;
    });
    if (sameGroup && _lastQuery.isNotEmpty) await _run();
  }

  Widget _buildBody() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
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
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => _run(), child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          _newSelection ? '来源已切换，点搜索查看结果' : '没有搜到结果',
          style: TextStyle(color: Theme.of(context).colorScheme.outline),
        ),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (note) {
        if (note.metrics.pixels > note.metrics.maxScrollExtent - 400) {
          if (!_loading && _hasMore && _lastQuery.isNotEmpty) {
            _run(page: _page + 1);
          }
        }
        return false;
      },
      child: ResponsiveAlbumList(
        itemCount: _items.length,
        trailerBuilder: _loading
            ? (_) => const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            : null,
        itemBuilder: (context, index) {
          final item = _items[index];
          return AlbumTile(item: item, onTap: () => _openDetail(item));
        },
      ),
    );
  }
}
