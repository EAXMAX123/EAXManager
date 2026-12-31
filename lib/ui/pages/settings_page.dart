/// 设置页
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;

import '../widgets/retained_tabs.dart';
import '../widgets/surfaces.dart';
import '../widgets/app_motion.dart';
import '../widgets/setting_slider_tile.dart';
import '../widgets/glass_segments.dart';

import '../../app_info.dart';
import '../../data/settings_store.dart';
import '../../jm/jm_storage.dart';
import '../../services/notification_service.dart';
import '../../services/platform_service.dart';
import '../../source/pixiv/pixiv_client.dart';
import '../../source/pixiv/pixiv_source.dart';
import '../../state/app_services.dart';
import '../widgets/file_browser_sheet.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  final TextEditingController _proxy = TextEditingController();
  final TextEditingController _domains = TextEditingController();
  final TextEditingController _ipMap = TextEditingController();
  final TextEditingController _updateUrl = TextEditingController();
  final TextEditingController _pixivApi = TextEditingController();
  final TextEditingController _pixivProxy = TextEditingController();
  final TextEditingController _rule34Key = TextEditingController();
  final TextEditingController _sharePassword = TextEditingController();

  int _group = 0;
  bool _inGroup = false;
  bool _storageGranted = false;

  static const _colorNames = <int, String>{
    AppSettings.defaultThemeSeed: '钴蓝',
    0xFFE91E63: '玫红',
    0xFF7C4DFF: '紫色',
    0xFF2196F3: '天蓝',
    0xFF009688: '青绿',
    0xFF4CAF50: '草绿',
    0xFFFF9800: '橙色',
    0xFF795548: '棕色',
    0xFF607D8B: '蓝灰',
  };

  Future<void> _chooseColor(AppSettings settings) async {
    final value = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 480),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '主题色',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      icon: const Icon(CupertinoIcons.xmark, size: 18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                  children: [
                    for (final e in _colorNames.entries)
                      ListTile(
                        minTileHeight: 52,
                        leading: Container(
                          width: 23,
                          height: 23,
                          decoration: BoxDecoration(
                            color: Color(e.key),
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: Text(e.value),
                        selected: settings.themeSeed == e.key,
                        trailing: settings.themeSeed == e.key
                            ? const Icon(CupertinoIcons.checkmark, size: 19)
                            : null,
                        onTap: () => Navigator.pop(ctx, e.key),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && value != null) {
      await _update(AppServices.I.settings.value.copyWith(themeSeed: value));
    }
  }

  Future<void> _chooseBackground(AppSettings settings) async {
    final picked = await FileBrowserSheet.show(
      context,
      title: '选择背景图',
      startPath: settings.backgroundColor.isEmpty
          ? null
          : settings.backgroundColor,
      extensions: const ['.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'],
    );
    if (mounted && picked != null) {
      await _update(
        AppServices.I.settings.value.copyWith(backgroundColor: picked),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _syncFromSettings();
    WidgetsBinding.instance.addObserver(this);
    _refreshStorageState();
  }

  /// 从系统设置页返回时刷新授权状态
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshStorageState();
  }

  Future<void> _refreshStorageState() async {
    if (!Platform.isAndroid) return;
    final granted = await PlatformService.hasAllFilesAccess();
    if (!mounted || granted == _storageGranted) return;
    setState(() => _storageGranted = granted);
  }

  void _syncFromSettings() {
    final s = AppServices.I.settings.value;
    _proxy.text = s.proxyUrl;
    _domains.text = s.customDomains.join(', ');
    _ipMap.text = s.customIpMap;
    _updateUrl.text = s.updateCheckUrl;
    _pixivApi.text = s.pixivApiBase;
    _pixivProxy.text = s.pixivImageProxy;
    _rule34Key.text = s.rule34ApiKey;
    _sharePassword.text = s.sharePdfPassword;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _proxy.dispose();
    _domains.dispose();
    _ipMap.dispose();
    _updateUrl.dispose();
    _pixivApi.dispose();
    _pixivProxy.dispose();
    _rule34Key.dispose();
    _sharePassword.dispose();
    super.dispose();
  }

  Future<void> _update(AppSettings next) => AppServices.I.updateSettings(next);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppSettings>(
      valueListenable: AppServices.I.settings,
      builder: (context, s, _) {
        const titles = ['下载与存储', '网络与图站', '阅读与分享', '通知与追更', '外观', '账号', '更新'];
        final sections = <List<Widget>>[
          <Widget>[
            ValueListenableBuilder<String>(
              valueListenable: AppServices.I.rootDir,
              builder: (context, root, _) => ExpansionTile(
                key: const PageStorageKey('download-folders'),
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('各来源下载目录'),
                subtitle: Text(
                  root.isEmpty ? '按来源选择保存位置' : root,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                children: [
                  _dirTile(
                    title: 'JM 下载目录',
                    hint: '留空用默认目录',
                    value: s.downloadDir,
                    effective: root,
                    apply: (dir) => s.copyWith(downloadDir: dir),
                  ),
                  _dirTile(
                    title: '哔咔下载目录',
                    hint: '留空放在 JM 目录旁边的 Pica',
                    value: s.picaDir,
                    effective: JmStorage.sourceRoot(root, 'pica'),
                    apply: (dir) => s.copyWith(picaDir: dir),
                  ),
                  _dirTile(
                    title: 'EH 下载目录',
                    hint: '留空放在 JM 目录旁边的 EH',
                    value: s.ehDir,
                    effective: JmStorage.sourceRoot(root, 'eh'),
                    apply: (dir) => s.copyWith(ehDir: dir),
                  ),
                  _dirTile(
                    title: 'Pixiv 下载目录',
                    hint: '留空放在 JM 目录旁边的 Pixiv',
                    value: s.pixivDir,
                    effective: JmStorage.sourceRoot(root, 'pixiv'),
                    apply: (dir) => s.copyWith(pixivDir: dir),
                  ),
                  _dirTile(
                    title: 'Rule34 下载目录',
                    hint: '留空放在 JM 目录旁边的 Rule34',
                    value: s.r34Dir,
                    effective: JmStorage.sourceRoot(root, 'r34'),
                    apply: (dir) => s.copyWith(r34Dir: dir),
                  ),
                  _dirTile(
                    title: 'SankakuBlack 下载目录',
                    hint: '留空放在 JM 目录旁边的 SankakuBlack',
                    value: s.sankakuDir,
                    effective: JmStorage.sourceRoot(root, 'sankaku'),
                    apply: (dir) => s.copyWith(sankakuDir: dir),
                  ),
                  _dirTile(
                    title: 'Hitomi 下载目录',
                    hint: '留空放在 JM 目录旁边的 Hitomi',
                    value: s.hitomiDir,
                    effective: JmStorage.sourceRoot(root, 'hitomi'),
                    apply: (dir) => s.copyWith(hitomiDir: dir),
                  ),
                  _dirTile(
                    title: '绅士漫画下载目录',
                    hint: '留空放在 JM 目录旁边的绅士漫画',
                    value: s.wnacgDir,
                    effective: JmStorage.sourceRoot(root, 'wnacg'),
                    apply: (dir) => s.copyWith(wnacgDir: dir),
                  ),
                  _dirTile(
                    title: '快看漫画下载目录',
                    hint: '留空放在 JM 目录旁边的快看漫画',
                    value: s.kuaikanDir,
                    effective: JmStorage.sourceRoot(root, 'kuaikan'),
                    apply: (dir) => s.copyWith(kuaikanDir: dir),
                  ),
                  _dirTile(
                    title: '咚漫漫画下载目录',
                    hint: '留空放在 JM 目录旁边的咚漫漫画',
                    value: s.dongmanDir,
                    effective: JmStorage.sourceRoot(root, 'dongman'),
                    apply: (dir) => s.copyWith(dongmanDir: dir),
                  ),
                  _dirTile(
                    title: '瓜子漫画下载目录',
                    hint: '留空放在 JM 目录旁边的瓜子漫画',
                    value: s.guaziDir,
                    effective: JmStorage.sourceRoot(root, 'guazi'),
                    apply: (dir) => s.copyWith(guaziDir: dir),
                  ),
                  _dirTile(
                    title: '再漫画下载目录',
                    hint: '留空放在 JM 目录旁边的再漫画',
                    value: s.zaimanhuaDir,
                    effective: JmStorage.sourceRoot(root, 'zaimanhua'),
                    apply: (dir) => s.copyWith(zaimanhuaDir: dir),
                  ),
                  _dirTile(
                    title: '漫客栈下载目录',
                    hint: '留空放在 JM 目录旁边的漫客栈',
                    value: s.mkzhanDir,
                    effective: JmStorage.sourceRoot(root, 'mkzhan'),
                    apply: (dir) => s.copyWith(mkzhanDir: dir),
                  ),
                  _dirTile(
                    title: 'MangaDex 中文下载目录',
                    hint: '留空放在 JM 目录旁边的MangaDex 中文',
                    value: s.mangadexDir,
                    effective: JmStorage.sourceRoot(root, 'mangadex'),
                    apply: (dir) => s.copyWith(mangadexDir: dir),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.manage_search),
              title: const Text('重新扫描本地文件'),
              subtitle: const Text(
                '将本地作品恢复到书架，'
                '清除已丢失文件的下载标记。',
              ),
              isThreeLine: true,
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                messenger.showSnackBar(const SnackBar(content: Text('正在扫描…')));
                final result = await AppServices.I.rescanLocalLibrary();
                final parts = <String>[
                  if (result.found > 0) '找回 ${result.found} 本',
                  if (result.cleared > 0) '清掉 ${result.cleared} 本的失效标记',
                ];
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      parts.isEmpty
                          ? '扫描完成：本地文件和书架记录对得上'
                          : '扫描完成：${parts.join('，')}',
                    ),
                  ),
                );
              },
            ),
            // 相册是手机上的概念，电脑上的「文件管理器」直接看文件夹，不用这套
            if (Platform.isAndroid) ...[
              SwitchListTile(
                secondary: const Icon(Icons.hide_image_outlined),
                title: const Text('下载目录不出现在相册'),
                subtitle: const Text(
                  '默认开启。下载的本子是几百张图片，不藏起来相册会被刷屏；'
                  '文件管理器里照样能找到，只是相册不显示',
                ),
                isThreeLine: true,
                value: s.hideFromGallery,
                onChanged: (v) async {
                  await _update(s.copyWith(hideFromGallery: v));
                  await AppServices.I.applyGalleryVisibility();
                },
              ),
              ListTile(
                leading: const Icon(Icons.cleaning_services_outlined),
                title: const Text('清理相册里的已下载图片'),
                subtitle: const Text('已经进了相册的图片不会自己消失，点这里让系统相册重新整理一遍'),
                isThreeLine: true,
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  await AppServices.I.applyGalleryVisibility(force: true);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('已通知系统相册重新整理，过几秒刷新相册看看')),
                  );
                },
              ),
            ],
            SettingSliderTile(
              icon: Icons.downloading,
              title: '同时下载章节数',
              value: s.maxConcurrentChapters,
              min: 1,
              max: 6,
              divisions: 5,
              onCommit: (v) => _update(
                AppServices.I.settings.value.copyWith(maxConcurrentChapters: v),
              ),
            ),
            SettingSliderTile(
              icon: Icons.photo_library_outlined,
              title: '每章同时下载图片数',
              value: s.maxConcurrentImages,
              min: 1,
              max: 12,
              divisions: 11,
              onCommit: (v) => _update(
                AppServices.I.settings.value.copyWith(maxConcurrentImages: v),
              ),
            ),
            SettingSliderTile(
              icon: Icons.high_quality_outlined,
              title: '图片质量',
              value: s.jpegQuality,
              min: 70,
              max: 100,
              divisions: 6,
              onCommit: (v) => _update(
                AppServices.I.settings.value.copyWith(jpegQuality: v),
              ),
            ),
            if (Platform.isAndroid)
              ListTile(
                leading: const Icon(Icons.storage_outlined),
                title: const Text('存储权限'),
                subtitle: Text(
                  _storageGranted
                      ? '已获得「所有文件访问」，可存到手机公共目录'
                      : '未获得，下载会存到应用私有目录（文件管理器不易查看）',
                ),
                onTap: () async {
                  if (!_storageGranted) {
                    await PlatformService.requestAllFilesAccess();
                  }
                  await Future<void>.delayed(const Duration(milliseconds: 400));
                  _storageGranted = await PlatformService.hasAllFilesAccess();
                  await AppServices.I.refreshRoot();
                  if (mounted) setState(() {});
                },
              ),
          ],
          <Widget>[
            _tile(
              icon: Icons.vpn_lock_outlined,
              title: '代理地址',
              subtitle: s.proxyUrl.isNotEmpty
                  ? s.proxyUrl
                  : (AppServices.I.systemProxy.isEmpty
                        ? '未设置（http:// 或 socks5:// 都支持）'
                        : '检测到系统代理 ${AppServices.I.systemProxy}，'
                              '点右边填入才能生效'),
              trailing: IconButton(
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _editText(
                  title: '代理地址',
                  controller: _proxy,
                  hint: 'http://127.0.0.1:7890 或 socks5://127.0.0.1:1080',
                  onSave: (v) => _update(s.copyWith(proxyUrl: v.trim())),
                ),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.travel_explore_outlined),
              title: const Text('强制使用真实 IP'),
              subtitle: Text(
                s.dnsBypass == 'on'
                    ? '始终直接用内置的真实 IP 连接'
                    : '默认：先按常规方式连接，连不上会自动改用真实 IP，一般不用动这里',
              ),
              value: s.dnsBypass == 'on',
              onChanged: (v) async {
                await _update(s.copyWith(dnsBypass: v ? 'on' : 'off'));
                await AppServices.I.refreshNetworkEnv();
              },
            ),
            ExpansionTile(
              leading: const Icon(Icons.tune_outlined),
              title: const Text('高级线路设置'),
              subtitle: const Text('自定义解析、域名和线路探测，平时不用动'),
              children: [
                _tile(
                  icon: Icons.edit_location_alt_outlined,
                  title: '自定义解析',
                  subtitle: s.customIpMap.trim().isEmpty
                      ? '手动指定「域名 = IP」。内置地址过期时用得上'
                      : '${s.customIpMap.trim().split('\n').where((e) => e.trim().isNotEmpty).length} 条规则',
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editText(
                      title: '自定义解析',
                      controller: _ipMap,
                      hint: 'www.cdngwc.cc = 104.21.10.153',
                      maxLines: 6,
                      onSave: (v) async {
                        await _update(s.copyWith(customIpMap: v));
                        await AppServices.I.refreshNetworkEnv();
                      },
                    ),
                  ),
                ),
                _tile(
                  icon: Icons.dns_outlined,
                  title: '自定义域名',
                  subtitle: s.customDomains.isEmpty
                      ? '自动选择（推荐）'
                      : s.customDomains.join(', '),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editText(
                      title: '自定义域名',
                      controller: _domains,
                      hint: '多个用逗号分隔，如 www.cdnhjk.net,www.cdngwc.cc',
                      onSave: (v) => _update(
                        s.copyWith(
                          customDomains: v
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('重新探测线路'),
                  subtitle: Text(
                    '当前：${AppServices.I.client.lineName}'
                    '（共 ${AppServices.I.client.lineCount} 条线路）\n'
                    '出现「连接被重置」时点这里换线路',
                  ),
                  isThreeLine: true,
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    messenger.showSnackBar(
                      const SnackBar(content: Text('正在探测…')),
                    );
                    try {
                      await AppServices.I.client.reprobe();
                      if (!mounted) return;
                      setState(() {});
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text('已切到 ${AppServices.I.client.lineName}'),
                        ),
                      );
                    } on Exception catch (e) {
                      messenger.showSnackBar(SnackBar(content: Text('$e')));
                    }
                  },
                ),
              ],
            ),

            ExpansionTile(
              leading: const Icon(Icons.cloud_outlined),
              title: const Text('Pixiv 镜像设置'),
              subtitle: const Text('数据镜像、图片反代和下载画质'),
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Pixiv 走的是第三方镜像'),
                  subtitle: const Text(
                    '官方接口和图片站国内都连不上，所以数据走公共镜像、图片走公共反代。'
                    '这些都是别人免费提供的服务，哪天挂了就得换一个——'
                    '下面两项留空就用内置的那一串，连不上会挨个自动试。',
                  ),
                  isThreeLine: true,
                ),
                _tile(
                  icon: Icons.cloud_outlined,
                  title: '数据镜像地址',
                  subtitle: s.pixivApiBase.trim().isEmpty
                      ? '内置 ${PixivConst.defaultApiBases.length} 个（api.cocomi.eu.org 等）'
                      : s.pixivApiBase.trim(),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editText(
                      title: '数据镜像地址',
                      controller: _pixivApi,
                      hint: '多个用逗号分隔，如 https://api.cocomi.eu.org',
                      maxLines: 3,
                      onSave: (v) =>
                          _update(s.copyWith(pixivApiBase: v.trim())),
                    ),
                  ),
                ),
                _tile(
                  icon: Icons.image_outlined,
                  title: '图片反代域名',
                  subtitle: s.pixivImageProxy.trim().isEmpty
                      ? '内置 ${PixivConst.defaultImageProxies.length} 个（i.pixiv.re 等）'
                      : s.pixivImageProxy.trim(),
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editText(
                      title: '图片反代域名',
                      controller: _pixivProxy,
                      hint: '只填域名，多个用逗号分隔，如 i.pixiv.re,i.pixiv.nl',
                      maxLines: 3,
                      onSave: (v) =>
                          _update(s.copyWith(pixivImageProxy: v.trim())),
                    ),
                  ),
                ),
                _tile(
                  icon: Icons.high_quality_outlined,
                  title: '下载画质',
                  subtitle: s.pixivQuality == PixivParsing.qualityLarge
                      ? '1200px 那一档，体积小很多，手机上基本看不出差别'
                      : '原图，一张两三兆，一话几十张会比较占地方',
                  trailing: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: PixivParsing.qualityOriginal,
                        label: Text('原图'),
                      ),
                      ButtonSegment(
                        value: PixivParsing.qualityLarge,
                        label: Text('1200px'),
                      ),
                    ],
                    selected: {s.pixivQuality},
                    showSelectedIcon: false,
                    onSelectionChanged: (v) =>
                        _update(s.copyWith(pixivQuality: v.first)),
                  ),
                ),
              ],
            ),
            ExpansionTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Rule34 / SankakuBlack'),
              subtitle: const Text('API Key、网页版和视频结果说明'),
              children: [
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('两个图站源'),
                  subtitle: const Text(
                    'Rule34 不填 Key 也能搜（走网页版，国内多数网络要挂梯子）；'
                    '填了免费 API Key 会换成官方接口，更快更稳。SankakuBlack 免登录。'
                    '两边搜到的视频都会标出来，但不能下载或内置播放，'
                    '可以到详情页打开原站观看。',
                  ),
                  isThreeLine: true,
                ),
                _tile(
                  icon: Icons.key_outlined,
                  title: 'Rule34 API Key',
                  subtitle: s.rule34ApiKey.trim().isEmpty
                      ? '可不填：留空走网页版；填了走官方接口'
                      : '已填写（${s.rule34ApiKey.trim().length} 位）',
                  trailing: IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editText(
                      title: 'Rule34 API Key',
                      controller: _rule34Key,
                      hint: '可留空；到 api.rule34.xxx 免费申请后也可填这里',
                      onSave: (v) =>
                          _update(s.copyWith(rule34ApiKey: v.trim())),
                    ),
                  ),
                ),
              ],
            ),
          ],
          <Widget>[
            // 电脑上没有音量键，翻页用方向键 / 空格（见阅读器里的说明）
            if (Platform.isAndroid)
              SwitchListTile(
                secondary: const Icon(Icons.volume_up_outlined),
                title: const Text('音量键翻页'),
                subtitle: const Text('阅读时用音量键上下滚动'),
                value: s.volumeKeyPageTurn,
                onChanged: (v) => _update(s.copyWith(volumeKeyPageTurn: v)),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.image_outlined),
              title: const Text('列表显示封面'),
              value: s.showCoverInList,
              onChanged: (v) => _update(s.copyWith(showCoverInList: v)),
            ),

            if (!PlatformService.isDesktop || s.sharePdfWithPassword)
              SwitchListTile(
                secondary: const Icon(Icons.lock_outline),
                title: const Text('导出的 PDF 带密码'),
                subtitle: const Text(
                  '分享本地本子时生成加密 PDF，收到的人需要输入密码才能打开；'
                  '密码只保存在本机',
                ),
                value: s.sharePdfWithPassword,
                onChanged: (v) async {
                  await _update(s.copyWith(sharePdfWithPassword: v));
                  if (v && s.sharePdfPassword.trim().isEmpty && mounted) {
                    await _editText(
                      title: '设置 PDF 打开密码',
                      controller: _sharePassword,
                      hint: '输入分享时使用的密码',
                      obscureText: true,
                      onSave: (value) =>
                          _update(s.copyWith(sharePdfPassword: value)),
                    );
                  }
                },
              ),
            if (!PlatformService.isDesktop)
              _tile(
                icon: Icons.password_outlined,
                title: 'PDF 打开密码',
                subtitle: s.sharePdfPassword.trim().isEmpty
                    ? '未设置；开启上面的开关后分享时会要求填写'
                    : '已设置（本机保存）',
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editText(
                    title: 'PDF 打开密码',
                    controller: _sharePassword,
                    hint: '留空表示下次分享时再填写',
                    obscureText: true,
                    onSave: (value) =>
                        _update(s.copyWith(sharePdfPassword: value.trim())),
                  ),
                ),
              ),
          ],
          <Widget>[
            ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: const Text('通知权限'),
              subtitle: Text('用于显示下载进度与完成提醒'),
              onTap: () async {
                final ok = await NotificationService.instance
                    .requestPermission();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(ok ? '已获得通知权限' : '未获得通知权限')),
                );
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.notifications_active_outlined),
              title: Text('后台检查更新'),
              subtitle: const Text('定时检查追更的本子有没有新章节'),
              value: s.autoCheckUpdate,
              onChanged: (v) => _update(s.copyWith(autoCheckUpdate: v)),
            ),
            SettingSliderTile(
              icon: Icons.schedule_outlined,
              title: '检查间隔',
              value: s.subscribeCheckInterval,
              min: 1800,
              max: 43200,
              divisions: 23,
              format: (seconds) => seconds < 3600
                  ? '${seconds ~/ 60} 分钟'
                  : seconds % 3600 == 0
                  ? '${seconds ~/ 3600} 小时'
                  : '${seconds / 3600} 小时',
              onCommit: (v) => _update(
                AppServices.I.settings.value.copyWith(
                  subscribeCheckInterval: v,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('立即检查一次'),
              subtitle: Text(
                AppServices.I.subscriptions.subscriptions.value.isEmpty
                    ? '还没有追更任何本子'
                    : '共 ${AppServices.I.subscriptions.subscriptions.value.length} 本订阅',
              ),
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                final updates = await AppServices.I.subscriptions.checkNow();
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      updates.isEmpty
                          ? '检查完成，暂无新章节'
                          : '发现 ${updates.length} 本有新章节',
                    ),
                  ),
                );
              },
            ),
          ],
          <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
              child: GlassSegments(
                labels: const ['跟随系统', '浅色', '深色'],
                index: switch (s.themeMode) {
                  'light' => 1,
                  'dark' => 2,
                  _ => 0,
                },
                onChanged: (i) => _update(
                  s.copyWith(themeMode: const ['system', 'light', 'dark'][i]),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.circle_lefthalf_fill),
              title: const Text('主题色'),
              subtitle: Text(_colorNames[s.themeSeed] ?? '自定义'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 19,
                    height: 19,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Icon(CupertinoIcons.chevron_forward, size: 17),
                ],
              ),
              onTap: () => _chooseColor(s),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.photo),
              title: const Text('背景图'),
              subtitle: Text(
                s.backgroundColor.isEmpty
                    ? '未设置'
                    : s.backgroundColor.split(RegExp(r'[/\\]')).last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => _chooseBackground(s),
              trailing: s.backgroundColor.isEmpty
                  ? const Icon(CupertinoIcons.chevron_forward, size: 17)
                  : IconButton(
                      icon: const Icon(CupertinoIcons.clear_circled, size: 21),
                      tooltip: '清除背景图',
                      onPressed: () => _update(s.copyWith(backgroundColor: '')),
                    ),
            ),
            SwitchListTile.adaptive(
              secondary: const Icon(CupertinoIcons.speedometer),
              title: const Text('减少动态效果'),
              subtitle: Text(
                !s.reduceMotion && MediaQuery.disableAnimationsOf(context)
                    ? '系统已开启'
                    : '简化切页、按压和进度动画',
              ),
              value: s.reduceMotion,
              onChanged: (v) => _update(s.copyWith(reduceMotion: v)),
            ),
          ],
          <Widget>[
            ValueListenableBuilder<String>(
              valueListenable: AppServices.I.account,
              builder: (context, account, _) => ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(account.isEmpty ? 'JM：未登录' : 'JM：$account'),
                subtitle: Text(
                  account.isEmpty
                      ? '登录后可浏览 JM 收藏夹、收藏本子'
                      : '收藏夹见「发现 → 收藏」；登录掉了会自动重登，不用手动再登',
                ),
                trailing: account.isEmpty
                    ? TextButton(onPressed: _loginJm, child: const Text('登录'))
                    : TextButton(
                        onPressed: () async {
                          await AppServices.I.logout();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已退出 JM 登录')),
                          );
                        },
                        child: const Text('退出'),
                      ),
              ),
            ),
            ValueListenableBuilder<String>(
              valueListenable: AppServices.I.picaAccount,
              builder: (context, account, _) => ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(account.isEmpty ? '哔咔：未登录' : '哔咔：$account'),
                subtitle: Text(
                  account.isEmpty ? '登录后才能搜索和下载哔咔的本子' : '在搜索页勾选「哔咔」即可搜到它的本子',
                ),
                trailing: account.isEmpty
                    ? TextButton(onPressed: _loginPica, child: const Text('登录'))
                    : TextButton(
                        onPressed: () async {
                          await AppServices.I.picaLogout();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已退出哔咔登录')),
                          );
                        },
                        child: const Text('退出'),
                      ),
              ),
            ),
            ValueListenableBuilder<String>(
              valueListenable: AppServices.I.ehAccount,
              builder: (context, account, _) => ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(account.isEmpty ? 'EH：未登录' : 'EH：已登录（ID $account）'),
                subtitle: Text(
                  account.isEmpty
                      ? '表站免登录也能搜；里站内容需要粘贴浏览器 Cookie'
                      : '在搜索页勾选「EH」即可搜到它的本子',
                ),
                trailing: account.isEmpty
                    ? TextButton(onPressed: _loginEh, child: const Text('登录'))
                    : TextButton(
                        onPressed: () async {
                          await AppServices.I.ehLogout();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已退出 EH 登录')),
                          );
                        },
                        child: const Text('退出'),
                      ),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('EH 使用 ExHentai（里站）'),
              subtitle: Text(
                s.ehUseEx
                    ? '走里站：需要 igneous Cookie，且必须一直挂着梯子'
                    : '走 E-Hentai 表站：免登录也能用',
              ),
              value: s.ehUseEx,
              onChanged: AppServices.I.setEhUseEx,
            ),
          ],
          <Widget>[
            ...[
              SwitchListTile(
                secondary: const Icon(Icons.system_update_alt),
                title: const Text('启动时检查新版本'),
                subtitle: const Text('联网时自动看一眼有没有新的安装包'),
                value: s.autoCheckAppUpdate,
                onChanged: (v) => _update(s.copyWith(autoCheckAppUpdate: v)),
              ),
              _tile(
                icon: Icons.link_outlined,
                title: '更新检查地址',
                subtitle: s.updateCheckUrl.trim().isEmpty
                    ? '默认用 EAXMAX123/eam-update（GitHub），点右边可以换成自己的'
                    : s.updateCheckUrl,
                trailing: IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _editText(
                    title: '更新检查地址',
                    controller: _updateUrl,
                    hint: AppInfo.defaultUpdateCheckUrl,
                    maxLines: 3,
                    onSave: (v) =>
                        _update(s.copyWith(updateCheckUrl: v.trim())),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('立即检查更新'),
                subtitle: Text('当前 ${AppInfo.fullVersionText}'),
                onTap: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  messenger.showSnackBar(
                    const SnackBar(content: Text('正在检查…')),
                  );
                  final result = await AppServices.I.checkAppUpdate(
                    manual: true,
                  );
                  messenger.showSnackBar(SnackBar(content: Text(result)));
                },
              ),
            ],
          ],
        ];

        const symbols = [
          CupertinoIcons.arrow_down_circle,
          CupertinoIcons.globe,
          CupertinoIcons.book,
          CupertinoIcons.bell,
          CupertinoIcons.paintbrush,
          CupertinoIcons.person_crop_circle,
          CupertinoIcons.arrow_clockwise_circle,
        ];
        final t = Theme.of(context);
        final c = t.colorScheme;
        final bottom = MediaQuery.paddingOf(context).bottom;
        final active = PageActivity.of(context);
        void select(int i) {
          FocusScope.of(context).unfocus();
          setState(() {
            _group = i;
            _inGroup = true;
          });
        }

        void back() {
          FocusScope.of(context).unfocus();
          setState(() => _inGroup = false);
        }

        return LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 760;
            Widget option(int index) {
              final chosen = wide && _group == index;
              final hint = switch (index) {
                4 => switch (s.themeMode) {
                  'dark' => '深色',
                  'light' => '浅色',
                  _ => '跟随系统',
                },
                6 => AppInfo.versionText,
                _ => '',
              };
              return MotionPress(
                scale: wide ? .97 : .982,
                child: ListTile(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: wide ? 12 : 16,
                    vertical: 4,
                  ),
                  selected: chosen,
                  minTileHeight: 56,
                  minLeadingWidth: 26,
                  horizontalTitleGap: 12,
                  leading: Icon(
                    symbols[index],
                    size: 23,
                    color: chosen || !wide ? c.tertiary : c.onSurfaceVariant,
                  ),
                  selectedTileColor: c.tertiary.withValues(alpha: .105),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(wide ? 13 : 0),
                  ),
                  title: Text(
                    titles[index],
                    style: t.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: chosen ? c.tertiary : c.onSurface,
                    ),
                  ),
                  trailing: wide
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hint.isNotEmpty &&
                                box.maxWidth >= 350 &&
                                MediaQuery.textScalerOf(context).scale(12) < 16)
                              Text(hint, style: t.textTheme.bodySmall),
                            const SizedBox(width: 7),
                            Icon(
                              CupertinoIcons.chevron_forward,
                              size: 15,
                              color: c.onSurfaceVariant,
                            ),
                          ],
                        ),
                  onTap: () => select(index),
                ),
              );
            }

            final indexList = ListView(
              key: const PageStorageKey('settings-directory'),
              padding: EdgeInsets.fromLTRB(20, 8, wide ? 0 : 20, 24 + bottom),
              children: [
                if (wide)
                  Material(
                    color: Colors.transparent,
                    child: Column(
                      children: [
                        for (final i in [4, 2, 0, 3, 1, 5, 6]) option(i),
                      ],
                    ),
                  )
                else ...[
                  ContentGroup(children: [option(4), option(2)]),
                  const SizedBox(height: 20),
                  ContentGroup(children: [option(0), option(3), option(1)]),
                  const SizedBox(height: 20),
                  ContentGroup(children: [option(5), option(6)]),
                ],
              ],
            );
            final panel = ListView(
              key: PageStorageKey('settings-$_group'),
              padding: EdgeInsets.fromLTRB(20, wide ? 8 : 0, 20, 32 + bottom),
              children: [
                if (wide)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Text(titles[_group], style: t.textTheme.titleLarge),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: back,
                        icon: const Icon(CupertinoIcons.chevron_back, size: 18),
                        label: Text(
                          titles[_group],
                          style: t.textTheme.titleMedium,
                        ),
                      ),
                    ),
                  ),
                ContentGroup(children: sections[_group]),
              ],
            );
            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 198, child: indexList),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MotionArrival(
                      trigger: _group,
                      initial: false,
                      offset: const Offset(0, 14),
                      child: panel,
                    ),
                  ),
                ],
              );
            }
            return PopScope(
              canPop: !active || !_inGroup,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop && active && _inGroup) back();
              },
              child: MotionPanel(
                showDetail: _inGroup,
                child: _inGroup ? panel : indexList,
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _loginJm() async {
    final input = await _askCredentials(
      title: '登录 JM',
      accountLabel: '用户名',
      accountHint: 'JM 账号用户名',
    );
    if (input == null) return;
    try {
      await AppServices.I.login(input.$1, input.$2);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('JM 登录成功')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('JM 登录失败：$e')));
    }
  }

  Future<void> _loginPica() async {
    final input = await _askCredentials(
      title: '登录哔咔',
      accountLabel: '邮箱',
      accountHint: '哔咔账号邮箱（注册时填的那个）',
    );
    if (input == null) return;
    try {
      await AppServices.I.picaLogin(input.$1, input.$2);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('哔咔登录成功')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('哔咔登录失败：$e')));
    }
  }

  /// EH 登录：粘贴浏览器里的 Cookie
  ///
  /// EH 没有能用的账号密码接口（登录要过论坛表单和验证码），第三方客户端
  /// 一律用复制 Cookie 的方式，这里也一样。
  Future<void> _loginEh() async {
    final cookie = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('登录 EH'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '在浏览器登录 E-Hentai / ExHentai 后，把 Cookie 整段复制过来。'
                '至少要含 ipb_member_id 和 ipb_pass_hash；要走里站还要有 igneous。',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cookie,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Cookie',
                  hintText: 'ipb_member_id=...; ipb_pass_hash=...; igneous=...',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('登录'),
          ),
        ],
      ),
    );

    final pasted = cookie.text.trim();
    cookie.dispose();
    if (confirmed != true || pasted.isEmpty) return;

    try {
      await AppServices.I.ehLogin(pasted);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('EH 登录成功')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('EH 登录失败：$e')));
    }
  }

  /// 弹出账号密码输入框，取消或没填全返回 null
  Future<(String, String)?> _askCredentials({
    required String title,
    required String accountLabel,
    required String accountHint,
  }) async {
    final account = TextEditingController();
    final password = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: account,
              autofocus: true,
              decoration: InputDecoration(
                labelText: accountLabel,
                hintText: accountHint,
              ),
            ),
            TextField(
              controller: password,
              obscureText: true,
              decoration: const InputDecoration(labelText: '密码'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('登录'),
          ),
        ],
      ),
    );

    final name = account.text.trim();
    final secret = password.text;
    account.dispose();
    password.dispose();

    if (confirmed != true || name.isEmpty || secret.isEmpty) return null;
    return (name, secret);
  }

  Widget _tile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    final stack =
        trailing != null &&
        trailing is! IconButton &&
        (MediaQuery.sizeOf(context).width < 480 ||
            MediaQuery.textScalerOf(context).scale(14) > 18);
    final tile = ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: stack ? null : trailing,
    );
    if (!stack) return tile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tile,
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: trailing,
        ),
      ],
    );
  }

  /// 一个源的下载目录设置
  ///
  /// 三个源各管各的目录，但书架是合起来显示的——在哪都能翻到，
  /// 不用为了「哔咔的书放哪」去改 JM 的目录。
  Widget _dirTile({
    required String title,
    required String hint,
    required String value,
    required String effective,
    required AppSettings Function(String dir) apply,
  }) => ListTile(
    leading: const Icon(Icons.folder_outlined),
    title: Text(title),
    subtitle: Text(value.isEmpty ? '$hint\n当前：$effective' : effective),
    isThreeLine: value.isEmpty,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.folder_open_outlined),
          tooltip: '选择目录',
          onPressed: () async {
            final picked = await FileBrowserSheet.show(
              context,
              title: '选择$title',
              startPath: value.isEmpty ? effective : value,
              pickDirectory: true,
            );
            if (picked != null) await _update(apply(picked));
          },
        ),
        IconButton(
          icon: const Icon(Icons.restart_alt),
          tooltip: '恢复默认',
          onPressed: () => _update(apply('')),
        ),
      ],
    ),
  );

  Future<void> _editText({
    required String title,
    required TextEditingController controller,
    required String hint,
    required ValueChanged<String> onSave,
    int maxLines = 1,
    bool obscureText = false,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: maxLines,
          obscureText: obscureText,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) onSave(result);
  }
}
