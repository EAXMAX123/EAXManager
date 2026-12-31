import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/online_bookmark.dart';
import '../../services/platform_service.dart';
import '../../source/comic_source.dart';
import '../widgets/reading_strip.dart';
import 'reader_page.dart' show ReadingMode, kReadingModePrefKey;

class OnlineReaderPage extends StatefulWidget {
  const OnlineReaderPage({
    super.key,
    required this.source,
    required this.detail,
    required this.chapter,
    required this.onDownload,
    this.initialPage = 0,
  });

  final ComicSource source;
  final ComicDetail detail;
  final ComicChapter chapter;
  final int initialPage;
  final Future<void> Function(ComicChapter chapter) onDownload;
  @override
  State<OnlineReaderPage> createState() => _OnlineReaderPageState();
}

class _OnlineReaderPageState extends State<OnlineReaderPage> {
  late ComicChapter _chapter = widget.chapter;
  late final chapters = widget.detail.chapters;
  List<ChapterImage> _pages = const [];
  String? _error;
  int _revision = 0;
  int _page = 0;
  bool _visible = true, _saving = false;
  ReadingMode _mode = ReadingMode.vertical;
  GlobalKey<_PagesState> _key = GlobalKey();
  Timer? _debounce;
  int get index => chapters.indexWhere((c) => c.id == _chapter.id);

  @override
  void initState() {
    super.initState();
    _initialLoad();
  }

  Future<void> _initialLoad() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kReadingModePrefKey);
      if (!mounted || _revision != 0) return;
      _mode =
          ReadingMode.values.where((e) => e.name == raw).firstOrNull ?? _mode;
    } on Exception {
      /* The vertical layout also works without preferences. */
    }
    if (mounted && _revision == 0) await _load(_chapter, widget.initialPage);
  }

  void _persist() {
    _debounce?.cancel();
    if (_pages.isNotEmpty) {
      unawaited(OnlineBookmark(_chapter.id, _page).save(widget.detail.sid));
    }
  }

  void _changed(int page) {
    if (!mounted || page == _page) return;
    setState(() => _page = page);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _persist);
  }

  @override
  void dispose() {
    _persist();
    super.dispose();
  }

  Future<void> _load(ComicChapter c, [int initial = 0]) async {
    if (c.locked) return;
    _persist();
    final revision = ++_revision;
    setState(() {
      _key = GlobalKey<_PagesState>();
      _chapter = c;
      _pages = const [];
      _error = null;
      _page = initial;
      _visible = true;
    });
    try {
      final plan = await widget.source.chapterPlan(widget.detail, c);
      if (!mounted || revision != _revision) return;
      if (plan.images.isEmpty || plan.mediaKind.isVideo) {
        throw const SourceException('本话没有可阅读的图片');
      }
      setState(() {
        _pages = plan.images;
        _page = initial.clamp(0, _pages.length - 1);
      });
      _persist();
    } catch (e) {
      if (!mounted || revision != _revision) return;
      setState(
        () => _error = e is SourceException ? e.message : '暂时无法加载本话，请检查网络',
      );
    }
  }

  Future<void> _download() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onDownload(_chapter);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('加入下载队列失败，请稍后重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseMode(ReadingMode mode) async {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _key = GlobalKey<_PagesState>();
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kReadingModePrefKey, mode.name);
    } on Exception {
      /* Only the current session will use this setting. */
    }
  }

  Future<void> _chooseChapter() async {
    final chosen = await showModalBottomSheet<ComicChapter>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 580),
      builder: (ctx) => ChapterPicker(chapters: chapters, current: _chapter),
    );
    if (chosen == null || !mounted || chosen.id == _chapter.id) return;
    if (chosen.locked) {
      final url = chosen.webUrl.isEmpty ? widget.detail.webUrl : chosen.webUrl;
      if (url.isNotEmpty) await PlatformService.openUrl(url);
    } else {
      await _load(chosen);
    }
  }

  VoidCallback? _step(int by) {
    final target = index + by;
    if (target < 0 || target >= chapters.length || chapters[target].locked) {
      return null;
    }
    return () => _load(chapters[target]);
  }

  @override
  Widget build(BuildContext context) {
    final total = _pages.length;
    final url = _chapter.webUrl.isNotEmpty
        ? _chapter.webUrl
        : widget.detail.webUrl;
    final color = Theme.of(context).colorScheme;
    final bar = color.surface.withValues(alpha: .97);
    return Scaffold(
      backgroundColor: const Color(0xff111214),
      body: SafeArea(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _key.currentState?.move(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _key.currentState?.move(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                _key.currentState?.move(1),
            const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                _key.currentState?.move(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _key
                .currentState
                ?.move(_mode == ReadingMode.horizontalRightToLeft ? -1 : 1),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _key
                .currentState
                ?.move(_mode == ReadingMode.horizontalRightToLeft ? 1 : -1),
            const SingleActivator(LogicalKeyboardKey.space): () =>
                setState(() => _visible = !_visible),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.maybePop(context),
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              children: [
                Positioned.fill(
                  top: _visible ? 56 : 0,
                  bottom: _visible ? 48 : 0,
                  child: total > 0
                      ? _Pages(
                          key: _key,
                          pages: _pages,
                          dio: widget.source.dio,
                          mode: _mode,
                          initial: _page,
                          onChanged: _changed,
                          onTap: () => setState(() => _visible = !_visible),
                          onRefresh: () => _load(_chapter, _page),
                        )
                      : Center(
                          child: _error == null
                              ? const CircularProgressIndicator()
                              : SingleChildScrollView(
                                  padding: const EdgeInsets.all(28),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _error!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      Wrap(
                                        spacing: 12,
                                        children: [
                                          FilledButton.tonal(
                                            onPressed: () =>
                                                _load(_chapter, _page),
                                            child: const Text('重试'),
                                          ),
                                          if (url.isNotEmpty)
                                            OutlinedButton(
                                              onPressed: () =>
                                                  PlatformService.openUrl(url),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.white,
                                              ),
                                              child: const Text('在原站查看'),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: _chrome(
                    above: true,
                    child: Material(
                      color: bar,
                      child: Row(
                        children: [
                          const BackButton(),
                          Expanded(
                            child: InkWell(
                              onTap: _chooseChapter,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      widget.detail.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      _chapter.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '章节目录',
                            onPressed: _chooseChapter,
                            icon: const Icon(
                              Icons.format_list_bulleted_rounded,
                            ),
                          ),
                          IconButton(
                            tooltip: '下载本话',
                            onPressed: total == 0 || _saving ? null : _download,
                            icon: const Icon(Icons.download_outlined),
                          ),
                          PopupMenuButton<ReadingMode>(
                            tooltip: '阅读方向',
                            initialValue: _mode,
                            onSelected: _chooseMode,
                            icon: const Icon(
                              Icons.screen_rotation_alt_outlined,
                            ),
                            itemBuilder: (_) => [
                              for (final m in ReadingMode.values)
                                CheckedPopupMenuItem(
                                  value: m,
                                  checked: m == _mode,
                                  child: Text(switch (m) {
                                    ReadingMode.vertical => '上下滚动',
                                    ReadingMode.horizontalLeftToRight => '从左向右',
                                    ReadingMode.horizontalRightToLeft => '从右向左',
                                  }),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: _chrome(
                    above: false,
                    child: Material(
                      color: bar,
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: '上一话',
                            onPressed: _step(-1),
                            icon: const Icon(Icons.skip_previous_rounded),
                          ),
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: Slider(
                                min: 0,
                                max: (total > 1 ? total - 1 : 1).toDouble(),
                                value: _page
                                    .clamp(0, total > 1 ? total - 1 : 1)
                                    .toDouble(),
                                onChanged: total > 1
                                    ? (v) => _key.currentState?.jump(v.round())
                                    : null,
                              ),
                            ),
                          ),
                          Text(
                            total == 0 ? '—' : '${_page + 1} / $total',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          IconButton(
                            tooltip: '下一话',
                            onPressed: _step(1),
                            icon: const Icon(Icons.skip_next_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chrome({required bool above, required Widget child}) {
    final show = _visible || _pages.isEmpty;
    return IgnorePointer(
      ignoring: !show,
      child: AnimatedSlide(
        offset: show ? Offset.zero : Offset(0, above ? -1 : 1),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}

class ChapterPicker extends StatefulWidget {
  const ChapterPicker({
    super.key,
    required this.chapters,
    required this.current,
  });
  final List<ComicChapter> chapters;
  final ComicChapter current;
  @override
  State<ChapterPicker> createState() => _ChapterPickerState();
}

class _ChapterPickerState extends State<ChapterPicker> {
  String _query = '';
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset:
        (widget.chapters.indexOf(widget.current) - 2).clamp(
          0,
          widget.chapters.length,
        ) *
        56.0,
  );
  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _query.isEmpty
        ? widget.chapters
        : widget.chapters
              .where(
                (c) =>
                    c.title.toLowerCase().contains(_query) ||
                    c.index.toString() == _query,
              )
              .toList();
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索话数或标题',
                  ),
                  onChanged: (v) {
                    if (_scroll.hasClients) _scroll.jumpTo(0);
                    setState(() => _query = v.trim().toLowerCase());
                  },
                ),
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('没有匹配的章节'))
                    : ListView.builder(
                        controller: _scroll,
                        itemCount: rows.length,
                        itemExtent: 56,
                        itemBuilder: (context, i) {
                          final row = rows[i];
                          return ListTile(
                            selected: row.id == widget.current.id,
                            title: Text(
                              row.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: row.locked
                                ? const Icon(Icons.lock_outline, size: 19)
                                : null,
                            onTap: () => Navigator.pop(context, row),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pages extends StatefulWidget {
  const _Pages({
    super.key,
    required this.pages,
    required this.dio,
    required this.mode,
    required this.initial,
    required this.onChanged,
    required this.onTap,
    required this.onRefresh,
  });
  final List<ChapterImage> pages;
  final Dio dio;
  final ReadingMode mode;
  final int initial;
  final ValueChanged<int> onChanged;
  final VoidCallback onTap, onRefresh;
  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  final _scroll = ScrollController(keepScrollOffset: false);
  late final PageController _horizontal = PageController(
    initialPage: widget.initial,
    keepPage: false,
  );
  final _transform = TransformationController();
  late final int _origin = widget.initial;
  final _offsets = <double>[];
  double _width = 0;
  Offset _point = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_track);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _horizontal.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _metrics(double width) {
    if (_width == width) return;
    _width = width;
    _offsets
      ..clear()
      ..add(0);
    for (final page in widget.pages) {
      final aspect = (page.aspectRatio ?? .71).clamp(.02, 10.0);
      _offsets.add(_offsets.last + width / aspect);
    }
    final start = _offsets[_origin];
    for (int i = 0; i < _offsets.length; i++) {
      _offsets[i] -= start;
    }
  }

  void _track() {
    if (!_scroll.hasClients || _offsets.length < 2) return;
    final y = _scroll.offset + 1;
    int i = 0;
    while (i < widget.pages.length - 1 && _offsets[i + 1] <= y) {
      i++;
    }
    if (_scroll.position.extentAfter < 1 && _scroll.position.extentBefore > 1) {
      i = widget.pages.length - 1;
    }
    widget.onChanged(i);
  }

  void move(int by) {
    if (_scroll.hasClients) {
      final p = _scroll.position;
      _scroll.animateTo(
        (_scroll.offset + by * p.viewportDimension * .9).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 210),
        curve: Curves.easeOutCubic,
      );
    } else {
      jump(widget.initial + by);
    }
  }

  void jump(int page) {
    if (_zoomed) _reset();
    final target = page.clamp(0, widget.pages.length - 1);
    if (_horizontal.hasClients) _horizontal.jumpToPage(target);
    if (_scroll.hasClients) {
      final p = _scroll.position;
      _scroll.jumpTo(
        _offsets[target].clamp(p.minScrollExtent, p.maxScrollExtent),
      );
    }
    widget.onChanged(target);
  }

  void _reset() {
    _transform.value = Matrix4.identity();
    if (_zoomed) setState(() => _zoomed = false);
  }

  void _zoom() {
    if (_zoomed) {
      _reset();
      return;
    }
    _transform.value = Matrix4.identity()
      ..translateByDouble(-_point.dx, -_point.dy, 0, 1)
      ..scaleByDouble(2, 2, 1, 1);
    setState(() => _zoomed = true);
  }

  Widget _item(BuildContext context, int i) => _RemoteImage(
    key: ValueKey((widget.pages, i)),
    dio: widget.dio,
    image: widget.pages[i],
    number: i + 1,
    onRefresh: widget.onRefresh,
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.clamp(1.0, 1080.0);
        _metrics(width);
        final vertical = widget.mode == ReadingMode.vertical;
        final content = vertical
            ? Center(
                child: SizedBox(
                  width: width,
                  child: ReadingStrip(
                    controller: _scroll,
                    initialIndex: _origin,
                    itemCount: widget.pages.length,
                    itemExtentBuilder: (i) => _offsets[i + 1] - _offsets[i],
                    itemBuilder: _item,
                  ),
                ),
              )
            : PageView.builder(
                reverse: widget.mode == ReadingMode.horizontalRightToLeft,
                controller: _horizontal,
                itemCount: widget.pages.length,
                onPageChanged: widget.onChanged,
                itemBuilder: _item,
              );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTapDown: (d) => _point = d.localPosition,
          onDoubleTap: _zoom,
          child: InteractiveViewer(
            // Leave a mouse wheel to the underlying scroll view. Touch pinch
            // gestures and double click continue to control zoom.
            scaleFactor: 1e20,
            transformationController: _transform,
            minScale: 1,
            maxScale: 4,
            panEnabled: _zoomed,
            onInteractionEnd: (_) {
              final zoom = _transform.value.getMaxScaleOnAxis() > 1.01;
              if (!zoom) {
                _reset();
              } else if (!_zoomed) {
                setState(() => _zoomed = true);
              }
            },
            child: IgnorePointer(ignoring: _zoomed, child: content),
          ),
        );
      },
    );
  }
}

class _RemoteImage extends StatefulWidget {
  const _RemoteImage({
    super.key,
    required this.dio,
    required this.image,
    required this.number,
    required this.onRefresh,
  });
  final Dio dio;
  final ChapterImage image;
  final int number;
  final VoidCallback onRefresh;
  @override
  State<_RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<_RemoteImage> {
  CancelToken? _token;
  Uint8List? _bytes;
  bool _failed = false;
  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _fetch() async {
    _token?.cancel();
    final token = _token = CancelToken();
    final image = widget.image;
    if (_bytes != null || _failed) {
      setState(() {
        _failed = false;
        _bytes = null;
      });
    }
    try {
      final r = await widget.dio.get<List<int>>(
        image.url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: image.headers,
          followRedirects: false,
        ),
        cancelToken: token,
        onReceiveProgress: (received, total) {
          if (received > 32 * 1024 * 1024 || total > 32 * 1024 * 1024) {
            token.cancel('page too large');
          }
        },
      );
      if (!mounted || _token != token) return;
      final data = r.data;
      if (r.statusCode != 200 || data == null || data.isEmpty) {
        throw const FormatException();
      }
      setState(
        () => _bytes = data is Uint8List ? data : Uint8List.fromList(data),
      );
    } catch (_) {
      if (mounted && _token == token) setState(() => _failed = true);
    }
  }

  Widget _retry() => Center(
    child: SingleChildScrollView(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Text(
            '第 ${widget.number} 页加载失败',
            style: const TextStyle(color: Colors.white70),
          ),
          FilledButton.tonal(onPressed: _fetch, child: const Text('重试')),
          TextButton(
            onPressed: widget.onRefresh,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: const Text('刷新本话'),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (_failed) return _retry();
    final data = _bytes;
    if (data == null) {
      return const Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Image.memory(
      data,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: '第 ${widget.number} 页',
      errorBuilder: (_, _, _) => _retry(),
    );
  }
}
