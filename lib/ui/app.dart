import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app_info.dart';
import '../data/app_docs.dart';
import '../data/settings_store.dart';
import '../state/app_services.dart';
import '../services/official_update.dart';
import '../services/platform_service.dart';
import 'pages/about_page.dart';
import 'pages/downloads_page.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/settings_page.dart';
import 'theme.dart';
import 'widgets/app_motion.dart';
import 'widgets/changelog_dialog.dart';
import 'widgets/desktop_window_frame.dart';
import 'widgets/mascot_navigation_bar.dart';
import 'widgets/retained_tabs.dart';
import 'widgets/update_download_dialog.dart';

class JmReaderApp extends StatelessWidget {
  const JmReaderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppSettings>(
      valueListenable: AppServices.I.settings,
      builder: (context, settings, _) {
        return MaterialApp(
          title: AppInfo.name,
          debugShowCheckedModeBanner: false,
          themeAnimationDuration:
              settings.reduceMotion ||
                  (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
              ? Duration.zero
              : AppMotion.glide,
          themeAnimationCurve: AppMotion.ease,
          builder: (context, child) {
            final data = MediaQuery.of(context);
            return MediaQuery(
              data: data.copyWith(
                disableAnimations:
                    settings.reduceMotion || data.disableAnimations,
              ),
              child: child!,
            );
          },
          themeMode: switch (settings.themeMode) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          theme: AppTheme.build(
            brightness: Brightness.light,
            seed: settings.themeSeed,
          ),
          darkTheme: AppTheme.build(
            brightness: Brightness.dark,
            seed: settings.themeSeed,
          ),
          home: AppTheme.backgroundDecor(
            imagePath: settings.backgroundColor,
            // 电脑上套一层自绘标题栏（最小化/最大化/关闭），手机不需要
            child: PlatformService.isDesktop
                ? const DesktopWindowFrame(child: RootShell())
                : const RootShell(),
          ),
        );
      },
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  static const _titles = ['发现', '书架', '下载', '设置', '关于'];

  /// 防止「自动检查」和「手动检查」同时把弹窗弹两遍
  bool _updateDialogOpen = false;

  /// 版本公告弹窗只开一个
  bool _changelogDialogOpen = false;

  /// 启动时的公告和更新提示按顺序来，避免两个弹窗叠在一起
  bool _startupNoticesDone = false;

  @override
  void initState() {
    super.initState();
    AppServices.I.pendingUpdate.addListener(_onUpdateFound);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupNotices());
    });
  }

  @override
  void dispose() {
    AppServices.I.pendingUpdate.removeListener(_onUpdateFound);
    super.dispose();
  }

  /// 自动检查和手动检查共用同一个更新入口。
  Future<void> _onUpdateFound() async {
    final services = AppServices.I;
    final update = services.pendingUpdate.value;
    if (update == null || _updateDialogOpen || !mounted) return;
    if (!_startupNoticesDone || _changelogDialogOpen) return;
    _updateDialogOpen = true;
    try {
      await services.markUpdateNotified(update.version);
      if (!mounted) return;

      final official = OfficialAppUpdate.forOffer(
        update,
        windows: Platform.isWindows,
      );
      final openCustom =
          official == null && services.canOpenCustomUpdate(update);
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('发现新版本 v${update.version}'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('当前版本 ${AppInfo.fullVersionText}'),
                if (update.notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(update.notes),
                ],
                if (openCustom) ...[
                  const SizedBox(height: 12),
                  const Text('这条下载地址来自你的自定义更新源，请自行核对安装包。'),
                ],
                if (official == null && !openCustom) ...[
                  const SizedBox(height: 12),
                  const Text('这次没有可用的安装包下载地址。'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('稍后'),
            ),
            if (official != null || openCustom)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(official != null ? '下载并校验' : '打开自定义来源'),
              ),
          ],
        ),
      );
      if (go != true || !mounted) return;
      if (official != null) {
        await showVerifiedUpdateDownload(
          context,
          official,
          createClient: services.createUpdateClient,
        );
      } else if (openCustom) {
        final target = await services.resolveDownloadUrl(update.url);
        if (mounted) await PlatformService.openUrl(target);
      }
    } finally {
      if (identical(services.pendingUpdate.value, update)) {
        services.pendingUpdate.value = null;
      }
      _updateDialogOpen = false;
      if (mounted && services.pendingUpdate.value != null) {
        unawaited(_onUpdateFound());
      }
    }
  }

  Future<void> _runStartupNotices() async {
    try {
      await _maybeShowChangelog();
    } catch (_) {
      // 公告读失败也不能把更新提示一起卡住
    } finally {
      _startupNoticesDone = true;
    }
    if (!mounted) return;
    if (AppServices.I.pendingUpdate.value != null) {
      await _onUpdateFound();
    }
  }

  /// 装好新版本后第一次打开，弹一次这一版改了什么
  Future<void> _maybeShowChangelog() async {
    if (_changelogDialogOpen || !mounted) return;
    final entry = Changelog.entryFor(AppInfo.version);
    if (entry == null) return;

    final seen = await ChangelogNoticeStore.load();
    if (!mounted || seen.trim() == AppInfo.version) return;

    _changelogDialogOpen = true;
    bool? openRecords;
    try {
      openRecords = await ChangelogDialog.show(context, entry);
      await ChangelogNoticeStore.save(AppInfo.version);
    } finally {
      _changelogDialogOpen = false;
    }

    if (!mounted) return;
    if (openRecords == true) {
      setState(() => _index = 4);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsNow = AppServices.I.settings.value;
    final hasImage = AppTheme.hasBackgroundImage(settingsNow.backgroundColor);
    // 电脑上窗口是横着的，导航放左边比压在底下顺手，也能少占一条边
    final wide = MediaQuery.sizeOf(context).width >= 900;

    // Constrain each page independently. A narrower page must not reflow the
    // hidden shelf (or its outgoing frame) when the selected tab changes.
    Widget page(Widget child, {double width = 880}) => wide
        ? Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width),
              child: SizedBox.expand(child: child),
            ),
          )
        : child;

    final content = RetainedTabs(
      index: _index,
      builders: [
        (_) => page(const HomePage(), width: 1240),
        (_) => page(const LibraryPage(), width: 1240),
        (_) => page(const DownloadsPage()),
        (_) => page(const SettingsPage()),
        (_) => page(const AboutPage()),
      ],
    );

    void select(int index) {
      if (index == _index) return;
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _index = index);
    }

    if (wide) {
      return Scaffold(
        backgroundColor: hasImage ? Colors.transparent : null,
        body: Row(
          children: [
            MascotNavigationRail(
              selectedIndex: _index,
              onDestinationSelected: select,
            ),
            VerticalDivider(
              width: .7,
              thickness: .7,
              color: Theme.of(context).dividerColor.withValues(alpha: 0.4),
            ),
            Expanded(
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.center,
                    child: AnimatedContainer(
                      duration: AppMotion.duration(context),
                      curve: AppMotion.ease,
                      constraints: BoxConstraints(
                        maxWidth: _index == 0 || _index == 1 ? 1240 : 880,
                      ),
                      child: _desktopHeader(context, hasImage),
                    ),
                  ),
                  Expanded(child: content),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final compact = keyboard || MediaQuery.sizeOf(context).height < 520;
    return Scaffold(
      extendBody: true,
      backgroundColor: hasImage ? Colors.transparent : null,
      appBar: compact
          ? null
          : AppBar(
              title: _pageTitle(
                context,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              backgroundColor: Colors.transparent,
              toolbarHeight: 74,
              titleSpacing: 20,
              centerTitle: false,
            ),
      body: SafeArea(top: compact, bottom: false, child: content),
      bottomNavigationBar: keyboard
          ? null
          : MascotNavigationBar(
              selectedIndex: _index,
              onDestinationSelected: select,
            ),
    );
  }

  Widget _desktopHeader(BuildContext context, bool hasImage) {
    final theme = Theme.of(context);
    return Container(
      height: 82,
      color: hasImage
          ? theme.colorScheme.surface.withValues(alpha: 0.88)
          : null,
      padding: const EdgeInsets.only(left: 20, right: 14),
      child: Row(
        children: [
          _pageTitle(
            context,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 32,
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          if (Platform.isWindows)
            ValueListenableBuilder<String>(
              valueListenable: AppServices.I.rootDir,
              builder: (context, directory, _) => IconButton(
                tooltip: '打开下载目录',
                icon: const Icon(Icons.folder_open_outlined),
                onPressed: directory.isEmpty || directory.startsWith('(')
                    ? null
                    : () async {
                        final opened =
                            await Directory(directory).exists() &&
                            await PlatformService.openUrl(directory);
                        if (!opened && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('无法打开目录：$directory')),
                          );
                        }
                      },
              ),
            ),
        ],
      ),
    );
  }

  Widget _pageTitle(BuildContext context, {TextStyle? style}) {
    final title = Text(
      _titles[_index],
      key: ValueKey(_index),
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    return MotionSwap(
      distance: .22,
      scale: .985,
      duration: AppMotion.quick,
      alignment: AlignmentDirectional.centerStart,
      child: title,
    );
  }
}
