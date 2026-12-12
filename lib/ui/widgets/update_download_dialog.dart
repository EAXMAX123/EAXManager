import 'dart:async';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../services/official_update.dart';
import '../../services/platform_service.dart';

Future<void> showVerifiedUpdateDownload(
  BuildContext context,
  OfficialAppUpdate update, {
  required HttpClient Function() createClient,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      _UpdateDownloadDialog(update: update, createClient: createClient),
);

class _UpdateDownloadDialog extends StatefulWidget {
  const _UpdateDownloadDialog({
    required this.update,
    required this.createClient,
  });

  final OfficialAppUpdate update;
  final HttpClient Function() createClient;

  @override
  State<_UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<_UpdateDownloadDialog> {
  HttpClient? _client;
  VerifiedUpdatePackage? _package;
  int? _percent;
  bool _downloading = true;
  bool _cancelled = false;
  bool _saving = false;
  String? _error;
  String? _savedTo;

  @override
  void initState() {
    super.initState();
    unawaited(_download());
  }

  @override
  void dispose() {
    _cancelled = true;
    _client?.close(force: true);
    final package = _package;
    if (package != null && !_saving) unawaited(package.dispose());
    super.dispose();
  }

  Future<void> _download() async {
    try {
      final client = _client = widget.createClient();
      final temp = await getTemporaryDirectory();
      if (_cancelled) return;
      final package = await widget.update.download(
        client: client,
        tempRoot: temp,
        verifyAndroidApk: Platform.isAndroid
            ? PlatformService.verifyUpdateApk
            : null,
        isCancelled: () => _cancelled,
        onProgress: (bytes, total) {
          final percent = bytes * 100 ~/ total;
          if (mounted && percent != _percent) {
            setState(() => _percent = percent);
          }
        },
      );
      if (!mounted || _cancelled) {
        await package.dispose();
        return;
      }
      setState(() => _package = package);
    } on UpdateDownloadException catch (error) {
      if (mounted && !_cancelled) setState(() => _error = error.message);
    } on Exception {
      if (mounted && !_cancelled) setState(() => _error = '无法下载或验证更新包，请重试。');
    } finally {
      _client?.close(force: true);
      _client = null;
      if (mounted && !_cancelled) setState(() => _downloading = false);
    }
  }

  void _retryDownload() {
    setState(() {
      _error = null;
      _percent = null;
      _downloading = true;
    });
    unawaited(_download());
  }

  Future<void> _save() async {
    final package = _package;
    if (package == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final String? savedTo;
      if (Platform.isAndroid) {
        final saved = await PlatformService.saveUpdateApk(package.file);
        savedTo = saved ? '已保存到你选择的位置。请用系统文件管理器打开 APK 更新。' : null;
      } else {
        final destination = await _saveWindowsZip(package.file);
        savedTo = destination == null ? null : '已保存到 $destination。请解压后运行。';
      }
      if (mounted && savedTo != null) setState(() => _savedTo = savedTo);
    } on Exception {
      if (mounted) setState(() => _error = '无法保存安装包，请选择可写的位置后重试。');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      } else {
        await package.dispose();
      }
    }
  }

  Future<String?> _saveWindowsZip(File source) async {
    final location = await FileSelectorPlatform.instance.getSaveLocation(
      options: SaveDialogOptions(suggestedName: widget.update.fileName),
      acceptedTypeGroups: const [
        XTypeGroup(label: 'ZIP', extensions: ['zip']),
      ],
    );
    if (location == null) return null;

    final destination = location.path;
    final stage = await Directory(p.dirname(destination))
        .createTemp('.eax-update-');
    try {
      final copy = await source.copy(
        p.join(stage.path, widget.update.fileName),
      );
      await copy.rename(destination);
      return destination;
    } finally {
      try {
        await stage.delete(recursive: true);
      } on FileSystemException {
        // 允许系统稍后清理已关闭的临时目录。
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _package != null;
    final saved = _savedTo;
    final percent = _percent;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text('更新 v${widget.update.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (saved != null)
              SelectableText(saved)
            else if (_downloading) ...[
              Text(switch (percent) {
                null => '正在读取 GitHub 官方发布记录…',
                100 => '正在校验安装包…',
                _ => '正在下载 $percent%',
              }),
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: percent == null || percent == 100 ? null : percent / 100,
              ),
            ] else if (ready)
              Text(
                Platform.isAndroid ? 'SHA-256、包名、版本和签名校验通过。' : 'SHA-256 校验通过。',
              ),
            if (_error case final error?) ...[
              if (ready) const SizedBox(height: 12),
              Text(error),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: Text(_downloading ? '取消' : '关闭'),
          ),
          if (ready && saved == null)
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? '正在保存…' : '保存安装包'),
            ),
          if (!_downloading && !ready && _error != null)
            FilledButton(onPressed: _retryDownload, child: const Text('重试')),
        ],
      ),
    );
  }
}
