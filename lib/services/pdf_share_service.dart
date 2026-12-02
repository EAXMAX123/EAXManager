/// 把本地下载好的本子打成一个 PDF，再交给系统分享面板
///
/// 只在本地拼图，不重新下载：JPG / PNG 直接嵌入原文件，
/// WebP / GIF 转成 JPEG；带密码时由 Android 原生侧的 PDFBox 加密。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app_info.dart';
import '../data/app_database.dart';
import '../jm/jm_storage.dart';
import '../source/comic_source.dart';
import '../state/app_services.dart';
import 'local_library.dart';
import 'pdf_writer.dart';
import 'platform_service.dart';

class PdfShareResult {
  const PdfShareResult({
    required this.path,
    required this.fileName,
    required this.pageCount,
    this.sizeBytes = 0,
    this.reused = false,
  });

  final String path;
  final String fileName;
  final int pageCount;
  final int sizeBytes;

  /// true 表示直接用了之前打包好的文件，没有重新生成
  final bool reused;
}

class PdfShareService {
  PdfShareService._();

  static Future<PdfShareResult> buildAlbumPdf({
    required SourceId sid,
    required String title,
    Iterable<int>? chapterIndexes,
    String? fileNameBase,
    String password = '',
    void Function(int done, int total)? onProgress,
  }) async {
    final localChapters = await LocalLibrary.chapters(sid);
    if (localChapters.isEmpty) {
      throw const PdfShareException('本地还没有下载好的章节');
    }

    final wanted = chapterIndexes?.toSet();
    final chapters = wanted == null
        ? localChapters
        : [
            for (final index in localChapters)
              if (wanted.contains(index)) index,
          ];
    if (chapters.isEmpty) {
      throw const PdfShareException('请先选择要分享的章节');
    }

    final chapterFiles = <List<File>>[];
    for (final chapter in chapters) {
      final dir = await LocalLibrary.chapterDir(sid, chapter);
      if (dir == null) continue;
      final files = await JmStorage.listImages(dir);
      if (files.isNotEmpty) chapterFiles.add(files);
    }

    final imagePaths = <String>[
      for (final files in chapterFiles)
        for (final file in files) file.path,
    ];
    final total = imagePaths.length;
    if (total == 0) {
      throw const PdfShareException('本地还没有可以导出的图片');
    }

    final requestedName = fileNameBase?.trim() ?? '';
    final baseName = requestedName.isEmpty
        ? _buildFileStem(
            title: title,
            chapters: chapters,
            allLocal: localChapters,
          )
        : _safeFileName(requestedName);
    final packageRoot = await _packageDir(sid);
    final key = sha256.convert(
      utf8.encode(
        jsonEncode([
          sid.source,
          sid.id,
          [...chapters]..sort(),
        ]),
      ),
    );
    final packageDir = await Directory(
      p.join(packageRoot.path, _packageLayout, key.toString()),
    ).create(recursive: true);
    final generation = await packageDir.createTemp('gen-');
    final target = File(p.join(generation.path, '$baseName.pdf'));
    final trimmed = password.trim();

    Directory? plaintextDir;
    var registered = false;
    try {
      // 有密码时，未加密的 PDF 只在应用私有缓存里生成。
      if (trimmed.isNotEmpty) {
        plaintextDir = await (await getTemporaryDirectory()).createTemp(
          'eax-pdf-',
        );
      }
      final outputPath = plaintextDir == null
          ? target.path
          : p.join(plaintextDir.path, 'source.pdf');
      final pageCount = await PdfWriter.buildToFile(
        imagePaths: imagePaths,
        outputPath: outputPath,
        title: title,
        author: AppInfo.name,
        creator: AppInfo.name,
        onProgress: onProgress,
      );

      if (plaintextDir != null) {
        final ok = await PlatformService.protectPdf(
          inputPath: outputPath,
          outputPath: target.path,
          password: trimmed,
        );
        if (!ok) {
          throw const PdfShareException('PDF 加密失败，请确认手机系统正常后重试');
        }
      }

      final size = await target.length();
      if (pageCount <= 0 || size == 0) {
        throw const PdfShareException('PDF 输出为空');
      }

      return await _withPackages(() async {
        await _invalidateSharedPaths();
        final dao = AppServices.I.dao;
        final previous = await dao.findPdfPackage(sid, chapters);
        await dao.upsertPdfPackage(
          sid: sid,
          title: title,
          chapters: chapters,
          filePath: target.path,
          pageCount: pageCount,
          sizeBytes: size,
          passwordSig: _passwordSignature(trimmed),
        );
        registered = true;
        AppServices.I.notifyPdfPackagesChanged();

        if (previous != null && _isGenerationPath(previous.filePath)) {
          await _deleteIfExists(File(previous.filePath));
          await _deleteDirectory(Directory(p.dirname(previous.filePath)));
        }
        return PdfShareResult(
          path: target.path,
          fileName: p.basename(target.path),
          pageCount: pageCount,
          sizeBytes: size,
        );
      });
    } on FileSystemException catch (error) {
      throw PdfShareException('PDF 保存失败：${error.message}');
    } finally {
      if (plaintextDir != null) {
        await _deleteDirectory(plaintextDir, recursive: true);
      }
      if (!registered) await _deleteDirectory(generation, recursive: true);
    }
  }

  /// 找一份和这次选择完全一致的本地 PDF；文件被删了就顺手清掉记录
  static Future<PdfShareResult?> findPackage({
    required SourceId sid,
    required Iterable<int> chapterIndexes,
    String password = '',
  }) async {
    final chapters = chapterIndexes.toSet().toList()..sort();
    if (chapters.isEmpty) return null;
    return _withPackages(() async {
      await _invalidateSharedPaths();
      final item = await AppServices.I.dao.findPdfPackage(
        sid,
        chapters,
        passwordSig: _passwordSignature(password.trim()),
      );
      if (item == null) return null;
      final size = await _validSize(item);
      if (size == null) return null;

      return PdfShareResult(
        path: item.filePath,
        fileName: p.basename(item.filePath),
        pageCount: item.pageCount,
        sizeBytes: size,
        reused: true,
      );
    });
  }

  /// 书架「已打包」页用：列出全部可用记录。
  static Future<List<PdfPackageItem>> listPackages() => _withPackages(() async {
    await _invalidateSharedPaths();
    return _validPackages(await AppServices.I.dao.listPdfPackages());
  });

  /// 详情页用：这本书已经打包过哪些章节组合。
  static Future<List<PdfPackageItem>> packagesForAlbum(SourceId sid) =>
      _withPackages(() async {
        await _invalidateSharedPaths();
        return _validPackages(
          await AppServices.I.dao.listPdfPackagesByAlbum(sid),
        );
      });

  /// 删除一份本地 PDF；只删 PDF，不动下载的图片。
  static Future<void> deletePackage(PdfPackageItem item) =>
      _withPackages(() async {
        await _invalidateSharedPaths();
        final dao = AppServices.I.dao;
        final current = await dao.findPdfPackage(item.sid, item.chapters);
        if (current == null ||
            current.id != item.id ||
            current.filePath.isEmpty ||
            current.filePath != item.filePath) {
          return;
        }
        await dao.deletePdfPackage(item.id);
        await _deleteIfExists(File(item.filePath));
        if (_isGenerationPath(item.filePath)) {
          await _deleteDirectory(Directory(p.dirname(item.filePath)));
        }
        AppServices.I.notifyPdfPackagesChanged();
      });

  /// 「第1-3,5话」这种给人看的章节范围
  static String formatChapters(Iterable<int> chapters) {
    final sorted = chapters.toSet().toList()..sort();
    if (sorted.isEmpty) return '无章节';

    final parts = <String>[];
    var start = sorted.first;
    var previous = start;
    for (final index in sorted.skip(1)) {
      if (index == previous + 1) {
        previous = index;
        continue;
      }
      parts.add(start == previous ? '$start' : '$start-$previous');
      start = index;
      previous = index;
    }
    parts.add(start == previous ? '$start' : '$start-$previous');
    return '第${parts.join(',')}话';
  }

  static const _packageLayout = 'packages-v2';
  static Future<void> _packageOperations = Future<void>.value();

  static Future<T> _withPackages<T>(Future<T> Function() action) {
    final next = _packageOperations.then((_) => action());
    _packageOperations = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  static Future<void> _invalidateSharedPaths() async {
    if (await AppServices.I.dao.invalidateSharedPdfPaths() > 0) {
      AppServices.I.notifyPdfPackagesChanged();
    }
  }

  static Future<List<PdfPackageItem>> _validPackages(
    List<PdfPackageItem> items,
  ) async {
    return [
      for (final item in items)
        if (await _validSize(item) != null) item,
    ];
  }

  static Future<int?> _validSize(PdfPackageItem item) async {
    // 旧版路径冲突时无法确认文件属于哪组章节，保留原文件，等待重新打包。
    if (item.filePath.isEmpty) return null;
    final file = File(item.filePath);
    final size = await file.exists() ? await file.length() : 0;
    if (size > 0 && (item.sizeBytes == 0 || item.sizeBytes == size)) {
      return size;
    }
    await AppServices.I.dao.deletePdfPackage(item.id);
    AppServices.I.notifyPdfPackagesChanged();
    return null;
  }

  static bool _isGenerationPath(String path) {
    final generation = p.dirname(path);
    final keyDir = p.dirname(generation);
    return p.basename(generation).startsWith('gen-') &&
        p.basename(p.dirname(keyDir)) == _packageLayout;
  }

  static Future<void> _deleteDirectory(
    Directory dir, {
    bool recursive = false,
  }) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: recursive);
    } on FileSystemException {
      // 文件可能仍被分享端打开。
    }
  }

  /// PDF 放下载目录下的「已打包」，文件管理器里也能找到；
  /// 公共目录写不了时退回应用自己的文档目录。
  static Future<Directory> _packageDir(SourceId sid) async {
    final root = AppServices.I.rootDir.value.trim();
    if (root.isNotEmpty && !root.startsWith('(')) {
      final dir = Directory(
        p.join(JmStorage.sourceRoot(root, sid.source), '已打包'),
      );
      try {
        await dir.create(recursive: true);
        return dir;
      } on FileSystemException {
        // 没权限就换私有目录，不能让分享直接失败
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'EAX打包'));
    await dir.create(recursive: true);
    return dir;
  }

  static String _buildFileStem({
    required String title,
    required List<int> chapters,
    required List<int> allLocal,
  }) {
    if (chapters.length == allLocal.length) return _safeFileName(title);

    final suffix = chapters.length == 1
        ? ' - 第${chapters.first}话'
        : chapters.length <= 8
        ? ' - ${formatChapters(chapters)}'
        : ' - 已选${chapters.length}话-${_shortHash(chapters.join(','))}';
    return '${_safeFileName(title, maxLength: 80 - suffix.length)}$suffix';
  }

  static String _shortHash(String value) {
    var hash = 2166136261;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0').substring(0, 6);
  }

  /// 只用来判断「这次的密码设置和上次打包时是不是一样」，
  /// 不保存明文密码。
  static String _passwordSignature(String password) {
    if (password.isEmpty) return '';
    return sha256.convert(utf8.encode(password)).toString();
  }

  static String _safeFileName(String title, {int maxLength = 80}) {
    var name = title.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    while (name.startsWith('.')) {
      name = name.substring(1).trimLeft();
    }
    if (name.isEmpty) name = 'EAX分享';
    if (maxLength < 1) maxLength = 1;
    if (name.length > maxLength) name = name.substring(0, maxLength);
    return name;
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 删不掉就让后面的写覆盖它
    }
  }
}

class PdfShareException implements Exception {
  const PdfShareException(this.message);

  final String message;

  @override
  String toString() => message;
}
