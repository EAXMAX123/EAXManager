/// 识图页：从相册选图，反查这是哪一本
///
/// 选图后自动查找来源并展示每条线路的结果。
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../widgets/press_row.dart';

import 'package:image_picker/image_picker.dart';

import '../../services/platform_service.dart';
import '../../source/image_search/image_search_models.dart';
import '../../state/app_services.dart';
import 'keyword_search_page.dart';

class ImageSearchPage extends StatefulWidget {
  const ImageSearchPage({super.key});

  @override
  State<ImageSearchPage> createState() => _ImageSearchPageState();
}

class _ImageSearchPageState extends State<ImageSearchPage>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _keyController = TextEditingController();

  Uint8List? _picked;
  String _pickedName = '';

  bool _busy = false;
  bool _picking = false;
  String _stage = '';
  String? _fatal;
  ImageSearchReport? _report;

  late double _threshold = AppServices.I.settings.value.imageSearchThreshold
      .toDouble();
  late bool _segment = AppServices.I.settings.value.imageSearchSegment;
  late bool _useIqdb = AppServices.I.settings.value.imageSearchUseIqdb;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _keyController.text = AppServices.I.settings.value.imageSearchKey;
  }

  @override
  void dispose() {
    _keyController.dispose();
    super.dispose();
  }

  // ==================== 选图与识图 ====================

  Future<void> _pick() async {
    if (_picking || _busy) return;
    setState(() => _picking = true);
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 32 * 1024 * 1024) {
        if (mounted) setState(() => _fatal = '请选择小于 32 MB 的图片');
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _picked = bytes;
        _pickedName = file.name;
        _report = null;
        _fatal = null;
      });
      await _run();
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _fatal = '打不开相册：$e');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _run() async {
    if (_busy) return;
    final bytes = _picked;
    if (bytes == null) {
      setState(() => _fatal = '先选一张图');
      return;
    }

    setState(() {
      _busy = true;
      _fatal = null;
      _report = null;
      _stage = '正在准备图片…';
    });

    try {
      final report = await AppServices.I.imageSearch.search(
        bytes,
        segmentRetry: _segment,
        threshold: _threshold,
        onProgress: (stage) {
          if (mounted) setState(() => _stage = stage);
        },
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _busy = false;
        _stage = '';
      });
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stage = '';
        _fatal = '识图失败：$e';
      });
    }
  }

  static bool _isWebLink(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  void _openKeywordSearch(String keyword) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => KeywordSearchPage(query: keyword)),
    );
  }

  // ==================== 设置 ====================

  Future<void> _saveKey() async {
    final settings = AppServices.I.settings.value;
    await AppServices.I.updateSettings(
      settings.copyWith(imageSearchKey: _keyController.text.trim()),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已保存')));
  }

  Future<void> _saveThreshold(double value) async {
    final settings = AppServices.I.settings.value;
    await AppServices.I.updateSettings(
      settings.copyWith(imageSearchThreshold: value.round()),
    );
  }

  Future<void> _saveSegment(bool value) async {
    setState(() => _segment = value);
    final settings = AppServices.I.settings.value;
    await AppServices.I.updateSettings(
      settings.copyWith(imageSearchSegment: value),
    );
  }

  Future<void> _saveUseIqdb(bool value) async {
    setState(() => _useIqdb = value);
    final settings = AppServices.I.settings.value;
    await AppServices.I.updateSettings(
      settings.copyWith(imageSearchUseIqdb: value),
    );
  }

  // ==================== 界面 ====================

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return ListView(
      padding: EdgeInsets.only(
        bottom: 32 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _pickCard(),
        _settingsTile(),
        if (_busy) _progressCard(),
        if (_fatal != null) _messageCard(_fatal!, isError: true),
        if (_report != null) ..._reportSection(_report!),
      ],
    );
  }

  Widget _pickCard() {
    final theme = Theme.of(context);
    if (_picked == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 32, 20, 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Column(
              children: [
                Icon(
                  Icons.image_search_outlined,
                  size: 44,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                Text('查找图片出处', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text('可用作品名或作者继续搜索', style: theme.textTheme.bodyMedium),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _busy || _picking ? null : _pick,
                  icon: const Icon(Icons.photo_library_outlined, size: 20),
                  label: const Text('选图并查询'),
                ),
                const SizedBox(height: 24),
                Text(
                  '文字识别在本机进行。查询时可能将图片发送给 EH、SauceNAO、Google Lens 和已启用的 IQDB。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 76,
                    height: 76,
                    child: _picked == null
                        ? Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.image_outlined,
                              color: theme.colorScheme.outline,
                            ),
                          )
                        : Image.memory(
                            _picked!,
                            fit: BoxFit.cover,
                            cacheWidth: 200,
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _picked == null ? '从相册选一张图' : '已选好图片',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _picked == null ? '选图后自动查询可用线路' : _pickedName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '选图后会向 EH、SauceNAO、Google Lens 和已启用的 IQDB 查询，'
              '需要时会上传图片，文字识别在本机运行，识到的标题候选可用于 EH 搜索。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_busy || _picking) ? null : _pick,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('选图并查询'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_picked == null || _busy || _picking)
                        ? null
                        : _run,
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('重新查'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _settingsTile() {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: const Icon(Icons.tune),
        title: const Text('识图设置'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          TextField(
            controller: _keyController,
            decoration: InputDecoration(
              labelText: 'SauceNAO API key（可留空）',
              helperText: '留空走匿名通道，每 30 秒只能搜 3 次',
              helperMaxLines: 2,
              suffixIcon: TextButton(
                onPressed: _saveKey,
                child: const Text('保存'),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('相似度门槛'),
              Expanded(
                child: Slider(
                  value: _threshold,
                  min: 30,
                  max: 90,
                  divisions: 12,
                  label: '${_threshold.round()}%',
                  onChanged: (v) => setState(() => _threshold = v),
                  onChangeEnd: _saveThreshold,
                ),
              ),
              SizedBox(
                width: 44,
                child: Text('${_threshold.round()}%', textAlign: TextAlign.end),
              ),
            ],
          ),
          Text(
            '整图匹配可信度不足时，长图会尝试局部区域',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _segment,
            onChanged: _saveSegment,
            title: const Text('分段重搜'),
            subtitle: const Text('整图认不出时切开再搜，命中率更高但更慢'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _useIqdb,
            onChanged: _saveUseIqdb,
            title: const Text('同时查 IQDB'),
            subtitle: const Text('免费不限量，但索引偏动画向，对本子帮助有限'),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: theme.colorScheme.outline,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'IQDB 可单独关闭。Lens 的结果可从查询报告打开。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _progressCard() {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 14),
            Expanded(child: Text(_stage.isEmpty ? '正在识图…' : _stage)),
          ],
        ),
      ),
    );
  }

  Widget _messageCard(String text, {bool isError = false}) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      color: isError
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.lightbulb_outline,
              size: 18,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }

  List<Widget> _reportSection(ImageSearchReport report) {
    final out = <Widget>[];

    if (report.notice.isNotEmpty) {
      out.add(_messageCard(report.notice));
    }

    if (report.recognizedText.isNotEmpty) {
      out.add(
        _linkSection('从图片读到的文字', [
          for (final line in report.recognizedText)
            ActionChip(
              label: Text(_short(line)),
              onPressed: () => _openKeywordSearch(line),
            ),
        ]),
      );
    }
    out.add(
      _linkSection('其他查询入口', [
        if (_isWebLink(report.lensUrl))
          TextButton(
            onPressed: () => PlatformService.openUrl(report.lensUrl),
            child: const Text('打开 Lens 结果'),
          ),
        TextButton(
          onPressed: () => PlatformService.openUrl('https://echicode.com/'),
          child: const Text('漫画内页反查'),
        ),
        TextButton(
          onPressed: () => PlatformService.openUrl('https://ascii2d.net/'),
          child: const Text('用 Ascii2D 搜'),
        ),
      ]),
    );
    final byImage = <ImageMatch>[];
    final galleries = <ImageMatch>[];
    final byText = <ImageMatch>[];
    for (final match in report.matches) {
      if (match.index == '文字检索') {
        byText.add(match);
      } else if (match.engine == 'E-Hentai') {
        galleries.add(match);
      } else {
        byImage.add(match);
      }
    }
    for (final (title, items) in [
      ('图像出处候选', byImage),
      ('相关画廊', galleries),
      ('文字检索候选', byText),
    ]) {
      if (items.isEmpty) continue;
      out.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
          child: Text(
            '$title ${items.length} 条',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      );
      out.addAll(items.map(_matchCard));
    }

    out.add(_attemptSummary(report));
    return out;
  }

  Widget _linkSection(String title, List<Widget> actions) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        Wrap(spacing: 8, runSpacing: 4, children: actions),
      ],
    ),
  );

  Widget _attemptSummary(ImageSearchReport report) {
    if (report.attempts.isEmpty) return const SizedBox.shrink();

    final lines = <String>[];
    for (final attempt in report.attempts) {
      lines.add(
        attempt.ok
            ? '${attempt.engine} · ${attempt.region}：${attempt.count} 条'
            : '${attempt.engine} · ${attempt.region}：失败（${attempt.error}）',
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(
        lines.join('\n'),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.outline),
      ),
    );
  }

  Widget _matchCard(ImageMatch match) {
    final theme = Theme.of(context);
    final reliable =
        match.exactMatch ||
        (!match.unscored &&
            match.similarity >= (match.engine == 'IQDB' ? 90 : _threshold));
    final keywords = match.keywords;

    return PressRow(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: !_isWebLink(match.thumbnailUrl)
                        ? Container(
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 20,
                              color: theme.colorScheme.outline,
                            ),
                          )
                        : Image.network(
                            match.thumbnailUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                              child: Icon(
                                Icons.broken_image_outlined,
                                size: 20,
                                color: theme.colorScheme.outline,
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _chip(
                            match.exactMatch
                                ? '同图收录'
                                : match.unscored
                                ? match.index == '文字检索'
                                      ? '文字候选'
                                      : '相似图候选'
                                : '${match.similarity.toStringAsFixed(1)}%',
                            reliable
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline,
                          ),
                          _chip(match.index, theme.colorScheme.tertiary),
                          _chip(match.engine, theme.colorScheme.secondary),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        match.title.isEmpty ? '（这个来源没给出作品名）' : match.title,
                        style: theme.textTheme.titleSmall,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (match.author.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '作者：${match.author}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (_extraFields(match).isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _extraFields(match),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final keyword in keywords.take(2))
                  FilledButton.icon(
                    onPressed: () => _openKeywordSearch(keyword),
                    icon: const Icon(Icons.search, size: 18),
                    label: Text('用「${_short(keyword)}」搜'),
                  ),
                if (_isWebLink(match.sourceUrl))
                  TextButton.icon(
                    onPressed: () => PlatformService.openUrl(match.sourceUrl),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('打开来源页'),
                  ),
                if (_isWebLink(match.originalImageUrl))
                  TextButton.icon(
                    onPressed: () =>
                        PlatformService.openUrl(match.originalImageUrl),
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: const Text('打开原图'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 标题和作者已经在上面显示了，这里只补别的字段
  static String _extraFields(ImageMatch match) {
    final parts = <String>[];
    for (final entry in match.fields.entries) {
      if (entry.key == 'Title' || entry.key == 'Author') continue;
      final value = entry.value.trim();
      if (value.isEmpty) continue;
      parts.add('${entry.key}：$value');
    }
    return parts.join('　');
  }

  static String _short(String text) =>
      text.length <= 14 ? text : '${text.substring(0, 14)}…';

  Widget _chip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
