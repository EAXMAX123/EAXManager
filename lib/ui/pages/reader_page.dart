/// 阅读器：纵向滚动 + 音量键翻页 + 双击放大 + 进度记忆 + 章节切换
///
/// 阅读方向支持三种模式（持久化到 shared_preferences）：
///   - vertical：纵向连续滚动（默认，保持原有行为）
///   - horizontalLeftToRight：横向翻页，从左往右
///   - horizontalRightToLeft：横向翻页，从右往左
library;

import 'dart:async';
import 'dart:io';

import '../widgets/app_motion.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../../jm/jm_storage.dart';
import '../../services/image_aspect.dart';
import '../../services/local_library.dart';
import '../../services/platform_service.dart';
import '../../services/reading_progress_writer.dart';
import '../../source/comic_source.dart';
import '../../state/app_services.dart';
import '../widgets/reading_strip.dart';
import '../widgets/surfaces.dart';

import 'package:flutter/cupertino.dart' show CupertinoIcons;

/// 阅读方向（三种显式模式，不再依赖系统 locale）
enum ReadingMode { vertical, horizontalLeftToRight, horizontalRightToLeft }

/// shared_preferences 中保存阅读方向的键（独立于设置对象）
const String kReadingModePrefKey = 'reader_reading_mode_v1';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.sid,
    required this.albumTitle,
    required this.chapterIndex,
    this.chapterCount = 0,
    this.onExit,
  });

  final SourceId sid;
  final String albumTitle;
  final int chapterIndex;
  final int chapterCount;

  /// 退出阅读时干什么；给了就用它
  ///
  /// 电脑版阅读是单独一个窗口，里面没有上一层页面可以返回，
  /// 传进来的是「关掉这个窗口」。手机上不传，还是退回上一页。
  final VoidCallback? onExit;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);

  // 横向翻页控制器（仅在横向模式下创建，dispose 时按需释放）
  PageController? _pageController;
  ReadingMode _mode = ReadingMode.vertical;

  List<File> _files = const [];
  List<double> _ratios = const [];
  List<double> _heights = const [];
  List<double> _startOffsets = const [];
  double _metricsWidth = 0;
  bool _loading = true;
  String? _error;
  bool _showOverlay = true;
  final _scrub = ValueNotifier<double?>(null);

  int _currentIndex = 0;
  int _targetIndex = 0;
  bool _pageAnimating = false;
  Timer? _saveThrottle;
  int _initialIndex = 0;
  bool _switching = false;
  late final _progress = ReadingProgressWriter(
    (page) async {
      await AppServices.I.dao.updateReadProgress(
        widget.sid,
        widget.chapterIndex,
        page,
      );
      await AppServices.I.reloadLibrary();
    },
    onError: (error, stack) =>
        debugPrint('Reading progress save failed: $error'),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _loadModeAndContent();
    PlatformService.onVolumeKey = _onVolumeKey;
    PlatformService.setVolumeKeyEnabled(
      AppServices.I.settings.value.volumeKeyPageTurn,
    );
  }

  Future<void> _loadModeAndContent() async {
    if (Platform.isWindows) {
      await _load();
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kReadingModePrefKey);
      if (!mounted) return;
      _mode =
          ReadingMode.values.where((m) => m.name == raw).firstOrNull ??
          ReadingMode.vertical;
    } on Exception catch (error) {
      debugPrint('Reading mode load failed: $error');
    }
    if (!mounted) return;
    await _load();
  }

  bool get _isHorizontal => _mode != ReadingMode.vertical;

  bool get _isRtl => _mode == ReadingMode.horizontalRightToLeft;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_saveProgress());
    if (PlatformService.onVolumeKey == _onVolumeKey) {
      PlatformService.onVolumeKey = null;
      PlatformService.setVolumeKeyEnabled(false);
    }
    _saveThrottle?.cancel();
    _scrub.dispose();
    _scroll.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  /// 切换阅读模式：保持当前页，重建控制器
  Future<void> _changeMode(ReadingMode mode) async {
    if (mode == _mode) return;
    if (_loading || _files.isEmpty) return;
    final oldController = _pageController;
    setState(() {
      _mode = mode;
      _initialIndex = _currentIndex;
      _targetIndex = _currentIndex;
      _metricsWidth = 0;
      _pageController = _isHorizontal
          ? PageController(initialPage: _currentIndex, keepPage: false)
          : null;
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => oldController?.dispose(),
    );

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kReadingModePrefKey, mode.name);
    } on Exception catch (error) {
      debugPrint('Saving reading mode failed: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _saveThrottle?.cancel();
      unawaited(_saveProgress());
    }
  }

  Future<void> _load() async {
    try {
      await _loadLocalChapter();
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读取本地章节失败，请确认文件和存储权限：$error';
      });
    }
  }

  Future<void> _loadLocalChapter() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final root = AppServices.I.rootDir.value;
    if (root.isEmpty || root.startsWith('(')) {
      setState(() {
        _error = '没有存储权限，无法读取已下载的漫画';
        _loading = false;
      });
      return;
    }

    // 目录以数据库里记的落盘位置为准：换过下载目录的老书也能找到
    final dir = await LocalLibrary.chapterDir(widget.sid, widget.chapterIndex);
    final files = dir == null
        ? const <File>[]
        : await JmStorage.listImages(dir);

    if (!mounted) return;
    if (files.isEmpty) {
      final message = await _missingMessage();
      if (!mounted) return;
      setState(() {
        _error = message;
        _loading = false;
      });
      return;
    }

    // 先读尺寸再进列表：图片高度固定下来，滚动时 Sliver 不会因为
    // 图片解码先后而反复改高度，页码也就不会突然乱跳。
    final ratios = await ImageAspect.ratios(files);
    if (!mounted) return;

    final saved = await AppServices.I.dao.getBookshelf(widget.sid);
    if (!mounted) return;
    _initialIndex = saved != null && saved.lastChapter == widget.chapterIndex
        ? (saved.lastPage - 1).clamp(0, files.length - 1)
        : 0;
    _currentIndex = _initialIndex;
    _targetIndex = _initialIndex;
    _metricsWidth = 0;
    _heights = const [];
    _startOffsets = const [];

    // 横向模式：用保存的页作为初始页重新创建控制器
    if (_isHorizontal) {
      _pageController?.dispose();
      _pageController = PageController(
        initialPage: _initialIndex,
        keepPage: false,
      );
    }

    setState(() {
      _files = files;
      _ratios = ratios;
      _loading = false;
    });
  }

  /// 这一话没有图时给一句有用的话：本地到底有哪几话
  ///
  /// 光说「本章还没有下载」，用户只会以为是软件坏了——
  /// 其实是这一话没下、别的话下了，书架点进来默认开的那一话不对。
  Future<String> _missingMessage() async {
    final local = await LocalLibrary.chapters(widget.sid);
    if (local.isEmpty) return '本章还没有下载';
    final shown = local.take(6).join('、');
    final more = local.length > 6 ? '…' : '';
    return '本章还没有下载，本地有第 $shown$more 话';
  }

  /// 音量键翻页：音量上键往上翻（上一页），音量下键往下翻（下一页）
  void _onVolumeKey(int delta) {
    if (!AppServices.I.settings.value.volumeKeyPageTurn) return;
    // delta: +1 音量上键 -> 往上；-1 音量下键 -> 往下
    _page(-delta);
  }

  /// 翻页：direction 为 +1 往下（下一页），-1 往上
  void _page(int direction) {
    if (!mounted || _files.isEmpty) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;

    if (_isHorizontal) {
      _pageHorizontal(direction);
      return;
    }

    if (!_scroll.hasClients) return;
    if (_startOffsets.length != _files.length) {
      _ensureMetrics(MediaQuery.sizeOf(context).width);
    }
    if (_startOffsets.length != _files.length) return;

    // 动画还没跑完时接着按，按「上一次的目标页」继续加，
    // 不要拿还没滚到的当前位置当基准，否则连按会原地打转。
    final base = _pageAnimating ? _targetIndex : _currentIndex;
    var target = (base + direction).clamp(0, _files.length - 1);

    // 一页比屏幕高的时候，先回到本页顶部，再按才翻到上一页。
    if (direction < 0 && !_pageAnimating) {
      final pageStart = _startOffsets[_currentIndex];
      if (_scroll.offset - pageStart >
          _scroll.position.viewportDimension * 0.08) {
        target = _currentIndex;
      }
    }

    if (_pageAnimating && target == _targetIndex) return;
    _targetIndex = target;
    if (!_pageAnimating) unawaited(_animateToTargetPage());
  }

  /// 横向翻页：direction 为 +1 表示「下一页」（逻辑页 +1），-1 表示上一页
  ///
  /// RTL 模式下逻辑下一页在视觉左侧，由 PageView.reverse 处理，
  /// 页码本身仍按逻辑顺序递增。
  void _pageHorizontal(int direction) {
    _pageHorizontalTo((_targetIndex + direction).clamp(0, _files.length - 1));
  }

  Future<void> _animateToTargetPage() async {
    _pageAnimating = true;
    try {
      while (mounted && _scroll.hasClients) {
        final target = _targetIndex.clamp(0, _startOffsets.length - 1);
        final offset = _startOffsets[target].clamp(
          _scroll.position.minScrollExtent,
          _scroll.position.maxScrollExtent,
        );
        if (MediaQuery.disableAnimationsOf(context)) {
          _scroll.jumpTo(offset);
        } else {
          await _scroll.animateTo(
            offset,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          );
        }
        if (!mounted || _targetIndex == target) break;
      }
    } finally {
      _pageAnimating = false;
    }
  }

  void _scrollTo(double target) {
    final clamped = target.clamp(
      _scroll.position.minScrollExtent,
      _scroll.position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(clamped);
      return;
    }
    _scroll.animateTo(
      clamped,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  /// 电脑上的键盘：上下键、翻页键、空格翻页，F11 全屏，Esc 退出
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    if (_isHorizontal &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight)) {
      _page((key == LogicalKeyboardKey.arrowRight) != _isRtl ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.space) {
      _page(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.pageUp) {
      _page(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      if (_isHorizontal) {
        _pageHorizontalTo(0);
      } else {
        _targetIndex = 0;
        if (_scroll.hasClients) _scrollTo(_scroll.position.minScrollExtent);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      if (_isHorizontal) {
        if (_files.isNotEmpty) _pageHorizontalTo(_files.length - 1);
      } else {
        if (_files.isNotEmpty) _targetIndex = _files.length - 1;
        if (_scroll.hasClients) _scrollTo(_scroll.position.maxScrollExtent);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f11) {
      unawaited(_toggleFullScreen());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      unawaited(_exitFullScreenThenPop());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _pageHorizontalTo(int index) {
    final controller = _pageController;
    if (controller == null || !controller.hasClients) return;
    final target = index.clamp(0, _files.length - 1);
    _targetIndex = target;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpToPage(target);
    } else {
      unawaited(
        controller.animateToPage(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  bool get _desktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> _toggleFullScreen() async {
    if (!_desktop) return;
    try {
      await windowManager.setFullScreen(!await windowManager.isFullScreen());
    } on Object {
      // 桌面窗口管理器没接管时忽略
    }
  }

  Future<void> _exitFullScreenThenPop() async {
    if (_desktop) {
      try {
        if (await windowManager.isFullScreen()) {
          await windowManager.setFullScreen(false);
          return;
        }
      } on Object {
        // 忽略
      }
    }
    if (mounted) _exit();
  }

  /// 返回 / 关窗：手机上是退回上一页，电脑阅读窗口是关掉窗口
  void _exit() {
    final onExit = widget.onExit;
    if (onExit != null) {
      onExit();
      return;
    }
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  void _onScroll() {
    if (_isHorizontal || !_scroll.hasClients || _switching) return;
    _syncCurrentFromOffset();

    // 节流保存进度
    _saveThrottle?.cancel();
    _saveThrottle = Timer(const Duration(milliseconds: 600), _saveProgress);
  }

  /// 用固定的页面起始偏移算当前页，不再依赖 GlobalKey 的屏幕坐标
  void _syncCurrentFromOffset() {
    if (_startOffsets.length != _files.length || _startOffsets.isEmpty) return;

    final offset = _scroll.offset;
    var low = 0;
    var high = _startOffsets.length - 1;
    var found = 0;
    while (low <= high) {
      final mid = (low + high) >> 1;
      if (_startOffsets[mid] <= offset + 0.5) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    // 最后一页比视口短时，滚动到底仍应显示并记住末页。
    if (_scroll.position.extentBefore > .5 &&
        _scroll.position.extentAfter < .5) {
      found = _files.length - 1;
    }
    if (_currentIndex != found) setState(() => _currentIndex = found);
  }

  /// 横向模式下的页码变化回调
  void _onPageChanged(int index) {
    if (_currentIndex == index) return;
    setState(() {
      _currentIndex = index;
      _targetIndex = index;
    });
    _saveThrottle?.cancel();
    _saveThrottle = Timer(const Duration(milliseconds: 600), _saveProgress);
  }

  /// 按屏幕宽度把高宽比换成像素高度，并算出每页的起始偏移
  void _ensureMetrics(double width) {
    if (_files.isEmpty) return;
    if ((_metricsWidth - width).abs() < 0.5 &&
        _startOffsets.length == _files.length) {
      return;
    }

    _metricsWidth = width;
    final heights = List<double>.generate(_files.length, (index) {
      final ratio = index < _ratios.length
          ? _ratios[index]
          : ImageAspect.fallback;
      return (width * ratio).clamp(80.0, 20000.0);
    });

    final starts = List<double>.filled(_files.length, 0);
    final initial = _initialIndex.clamp(0, _files.length - 1);
    for (var i = initial - 1; i >= 0; i--) {
      starts[i] = starts[i + 1] - heights[i];
    }
    for (var i = initial + 1; i < _files.length; i++) {
      starts[i] = starts[i - 1] + heights[i - 1];
    }

    _heights = heights;
    _startOffsets = starts;
  }

  Future<void> _saveProgress() async {
    if (_loading || _error != null || _files.isEmpty) return;
    await _progress.save(_currentIndex + 1);
  }

  void _openZoom(int index) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        transitionDuration: AppMotion.duration(context),
        reverseTransitionDuration: AppMotion.duration(context, AppMotion.quick),
        transitionsBuilder: (context, animation, secondary, child) =>
            FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: animation
                    .drive(CurveTween(curve: AppMotion.ease))
                    .drive(Tween(begin: .94, end: 1.0)),
                child: child,
              ),
            ),
        pageBuilder: (_, _, _) =>
            _ZoomViewer(files: _files, initialIndex: index, reverse: _isRtl),
      ),
    );
  }

  Future<void> _switchChapter(int delta) async {
    final target = widget.chapterIndex + delta;
    if (target < 1) return;
    if (widget.chapterCount > 0 && target > widget.chapterCount) return;

    final dir = await LocalLibrary.chapterDir(widget.sid, target);
    final files = dir == null
        ? const <File>[]
        : await JmStorage.listImages(dir);
    if (!mounted) return;

    if (files.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('第 $target 话还没有下载')));
      return;
    }

    if (_switching) return;
    _switching = true;
    _saveThrottle?.cancel();
    await _saveProgress();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          sid: widget.sid,
          albumTitle: widget.albumTitle,
          chapterIndex: target,
          chapterCount: widget.chapterCount,
          onExit: widget.onExit,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _saveThrottle?.cancel();
          unawaited(_saveProgress());
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: _toggleOverlay,
          child: Focus(
            autofocus: true,
            onKeyEvent: _onKeyEvent,
            child: Stack(
              children: [
                Positioned.fill(child: _buildContent()),
                _overlay(top: true, child: _buildTopBar()),
                if (_files.isNotEmpty)
                  _overlay(
                    top: false,
                    child: ValueListenableBuilder<double?>(
                      valueListenable: _scrub,
                      builder: (context, value, _) => _buildBottomBar(value),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inbox_outlined, size: 56, color: Colors.white38),
            const SizedBox(height: 12),
            Text(
              _error!,
              style: const TextStyle(color: Colors.white70),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: _exit, child: const Text('返回')),
          ],
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final decodeWidth = (width * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(360, 1440);

    if (_isHorizontal) {
      return _buildHorizontalContent(decodeWidth);
    }

    _ensureMetrics(width);
    return ReadingStrip(
      controller: _scroll,
      initialIndex: _initialIndex,
      itemCount: _files.length,
      itemExtentBuilder: (index) =>
          index < _heights.length ? _heights[index] : null,
      itemBuilder: (context, index) {
        final height = index < _heights.length
            ? _heights[index]
            : width * ImageAspect.fallback;
        return SizedBox(
          height: height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleOverlay,
            onDoubleTap: () => _openZoom(index),
            child: Image.file(
              _files[index],
              fit: BoxFit.contain,
              width: double.infinity,
              height: height,
              cacheWidth: decodeWidth,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const Center(
                child: Text('图片损坏', style: TextStyle(color: Colors.white54)),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHorizontalContent(int decodeWidth) {
    return PageView.builder(
      key: ValueKey(_mode),
      controller: _pageController!,
      reverse: _isRtl != (Directionality.of(context) == TextDirection.rtl),
      physics: const PageScrollPhysics(),
      itemCount: _files.length,
      onPageChanged: _onPageChanged,
      itemBuilder: (context, index) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleOverlay,
          onDoubleTap: () => _openZoom(index),
          child: Center(
            child: Image.file(
              _files[index],
              fit: BoxFit.contain,
              cacheWidth: decodeWidth,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const Center(
                child: Text('图片损坏', style: TextStyle(color: Colors.white54)),
              ),
            ),
          ),
        );
      },
    );
  }

  void _toggleOverlay() {
    if (_scrub.value == null) setState(() => _showOverlay = !_showOverlay);
  }

  void _seekTo(int index) {
    if (_files.isEmpty) return;
    final target = index.clamp(0, _files.length - 1);
    _scrub.value = null;
    _targetIndex = target;
    if (_isHorizontal) {
      if (_pageController?.hasClients ?? false) {
        _pageController!.jumpToPage(target);
      }
    } else if (_scroll.hasClients && _startOffsets.length == _files.length) {
      final position = _scroll.position;
      _scroll.jumpTo(
        _startOffsets[target].clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  Widget _overlay({required bool top, required Widget child}) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 245);
    return Positioned(
      left: 12,
      right: 12,
      top: top ? 10 : null,
      bottom: top ? null : 10,
      child: SafeArea(
        top: top,
        bottom: !top,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: IgnorePointer(
              ignoring: !_showOverlay,
              child: ExcludeFocus(
                excluding: !_showOverlay,
                child: AnimatedSlide(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  offset: _showOverlay
                      ? Offset.zero
                      : Offset(0, top ? -.78 : .64),
                  child: AnimatedOpacity(
                    opacity: _showOverlay ? 1 : 0,
                    duration: duration,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return FrostedPanel(
      dark: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: '返回',
              icon: const Icon(
                CupertinoIcons.chevron_back,
                color: Colors.white,
              ),
              onPressed: _exit,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.albumTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: Colors.white, fontSize: 15),
                  ),
                  Text(
                    '第 ${widget.chapterIndex} 话',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (_files.isNotEmpty)
              IconButton(
                tooltip: '放大',
                icon: const Icon(
                  CupertinoIcons.zoom_in,
                  color: Colors.white,
                  size: 21,
                ),
                onPressed: () => _openZoom(_currentIndex),
              ),
            if (_desktop)
              IconButton(
                tooltip: '切换全屏',
                icon: const Icon(
                  CupertinoIcons.fullscreen,
                  color: Colors.white,
                  size: 19,
                ),
                onPressed: _toggleFullScreen,
              ),
            if (!Platform.isWindows)
              PopupMenuButton<ReadingMode>(
                tooltip: '阅读方向',
                icon: const Icon(
                  CupertinoIcons.arrow_left_right,
                  color: Colors.white,
                ),
                onSelected: (mode) => unawaited(_changeMode(mode)),
                itemBuilder: (context) => [
                  CheckedPopupMenuItem<ReadingMode>(
                    value: ReadingMode.vertical,
                    checked: _mode == ReadingMode.vertical,
                    child: const Text('纵向滚动'),
                  ),
                  CheckedPopupMenuItem<ReadingMode>(
                    value: ReadingMode.horizontalLeftToRight,
                    checked: _mode == ReadingMode.horizontalLeftToRight,
                    child: const Text('横向（从左往右）'),
                  ),
                  CheckedPopupMenuItem<ReadingMode>(
                    value: ReadingMode.horizontalRightToLeft,
                    checked: _mode == ReadingMode.horizontalRightToLeft,
                    child: const Text('横向（从右往左）'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(double? scrub) {
    final index = scrub?.round() ?? _currentIndex;
    final fraction =
        (scrub ?? _currentIndex.toDouble()) /
        (_files.length > 1 ? _files.length - 1 : 1);
    final compact = MediaQuery.sizeOf(context).height < 420;
    const figures = TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final previous = IconButton(
      icon: const Icon(CupertinoIcons.backward_end_fill, size: 19),
      tooltip: '上一话',
      color: Colors.white,
      disabledColor: Colors.white30,
      onPressed: widget.chapterIndex > 1 ? () => _switchChapter(-1) : null,
    );
    final next = IconButton(
      icon: const Icon(CupertinoIcons.forward_end_fill, size: 19),
      tooltip: '下一话',
      color: Colors.white,
      disabledColor: Colors.white30,
      onPressed:
          widget.chapterCount == 0 || widget.chapterIndex < widget.chapterCount
          ? () => _switchChapter(1)
          : null,
    );
    final slider = Directionality(
      textDirection: _isRtl ? TextDirection.rtl : TextDirection.ltr,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          overlayColor: Colors.white24,
          trackHeight: 4,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
          showValueIndicator: ShowValueIndicator.never,
        ),
        child: Slider(
          activeColor: Colors.white,
          inactiveColor: Colors.white24,
          value: scrub ?? index.toDouble(),
          max: (_files.length > 1 ? _files.length - 1 : 1).toDouble(),
          semanticFormatterCallback: (v) =>
              '第 ${v.round() + 1} 页，共 ${_files.length} 页',
          onChanged: _files.length < 2 ? null : (v) => _scrub.value = v,
          onChangeEnd: (v) => _seekTo(v.round()),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact)
          MotionSwap(
            alignment: Alignment.bottomCenter,
            distance: .16,
            scale: .84,
            child: scrub == null
                ? const SizedBox.shrink()
                : AnimatedAlign(
                    alignment: Alignment(
                      (_isRtl ? 1 - 2 * fraction : 2 * fraction - 1) * .72 -
                          .07,
                      0,
                    ),
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 85),
                    ),
                    curve: Curves.easeOutQuad,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: FrostedPanel(
                        dark: true,
                        radius: 14,
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.file(
                              _files[index],
                              width: 88,
                              height: 116,
                              fit: BoxFit.contain,
                              cacheWidth: 170,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => const SizedBox(
                                width: 88,
                                height: 116,
                                child: Center(
                                  child: Text(
                                    '无法预览',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        FrostedPanel(
          dark: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (compact) previous,
                    Expanded(child: slider),
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        '${index + 1} / ${_files.length}',
                        style: figures,
                      ),
                    ),
                    if (compact) next,
                  ],
                ),
                if (!compact)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      previous,
                      Flexible(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => _seekTo(0),
                          child: const Text(
                            '回到第 1 页',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      next,
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 单图放大查看：双指缩放 + 拖动
class _ZoomViewer extends StatefulWidget {
  const _ZoomViewer({
    required this.files,
    required this.initialIndex,
    required this.reverse,
  });
  final bool reverse;

  final List<File> files;
  final int initialIndex;

  @override
  State<_ZoomViewer> createState() => _ZoomViewerState();
}

class _ZoomViewerState extends State<_ZoomViewer> {
  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(Platform.isWindows ? '大图预览' : '双指缩放 / 拖动查看'),
      ),
      body: PageView.builder(
        controller: _controller,
        reverse:
            widget.reverse != (Directionality.of(context) == TextDirection.rtl),
        itemCount: widget.files.length,
        itemBuilder: (context, index) => InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(
            child: Image.file(widget.files[index], fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }
}
