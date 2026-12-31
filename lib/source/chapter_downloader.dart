/// 通用章节下载引擎
///
/// 与具体源无关：拿 [ChapterPlan] 里的图片地址并发下载，
/// 失败按 [ChapterPlan.refresh] 换地址重试，JM 的乱序还原放在独立 isolate 里做。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../jm/jm_scramble.dart';
import '../jm/jm_storage.dart';
import 'comic_source.dart';
import 'image_worker_pool.dart';

/// 取消令牌
class DownloadCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  void throwIfCancelled() {
    if (_cancelled) throw const DownloadCancelledException();
  }
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => '已取消';
}

/// 单章下载进度
class ChapterProgress {
  const ChapterProgress({
    required this.done,
    required this.total,
    required this.failed,
  });

  final int done;
  final int total;
  final int failed;

  double get ratio => total == 0 ? 0 : done / total;
}

/// 下载结果
class ChapterResult {
  const ChapterResult({
    required this.dir,
    required this.done,
    required this.failed,
    required this.skipped,
  });

  final String dir;
  final int done;
  final int failed;
  final int skipped;
}

class ChapterDownloader {
  ChapterDownloader({
    required this.dio,
    this.maxConcurrentImages = 5,
    this.jpegQuality = 95,
    this.retryPerImage = 2,
    this.hideFromGallery = true,
  });

  final Dio dio;
  final int maxConcurrentImages;
  final int jpegQuality;
  final int retryPerImage;

  /// 下载目录要不要对系统相册隐藏
  final bool hideFromGallery;

  Future<ChapterResult> download({
    required SourceId sid,
    required ChapterPlan plan,
    required int chapterIndex,
    required String root,
    String? targetDir,
    void Function(ChapterProgress progress)? onProgress,
    DownloadCancelToken? cancelToken,
  }) async {
    // 视频不是图片序列，硬按图片下只会得到一堆坏文件。
    // 必须在建目录、写 .nomedia、发请求之前就退出。
    if (plan.mediaKind.isVideo) {
      throw const SourceException('视频内容暂不支持下载，请在详情页打开原站观看');
    }

    final dirPath =
        targetDir ??
        JmStorage.photoDir(
          JmStorage.sourceRoot(root, sid.source),
          sid.id,
          chapterIndex,
        );
    await JmStorage.ensureDir(dirPath);

    // 先把「别进相册」的标记放好再下图片。
    // 等图片落了盘再补标记就晚了——相册早把它们收进去了，
    // 而事后去媒体库里清记录在部分 ROM 上会连文件一起删掉。
    if (hideFromGallery) {
      await JmStorage.writeNoMedia([p.dirname(p.dirname(dirPath))]);
    }

    final total = plan.images.length;
    var done = 0;
    var failed = 0;
    var skipped = 0;
    final lock = _CounterLock();

    var cursor = 0;

    final savedPages = <int>{};
    for (final file in await JmStorage.listImages(dirPath)) {
      final index = int.tryParse(p.basenameWithoutExtension(file.path));
      if (index != null &&
          index > 0 &&
          index <= total &&
          await file.length() > 0 &&
          ((sid.source != 'wnacg' && !sid.isManga) ||
              _isCompleteImage(
                await file.readAsBytes(),
                p.extension(file.path).toLowerCase(),
              ))) {
        savedPages.add(index);
      }
    }

    Future<void> worker() async {
      while (true) {
        cancelToken?.throwIfCancelled();
        if (cursor >= total) return;
        final index = cursor++;

        if (savedPages.contains(index + 1)) {
          await lock.run(() {
            done++;
            skipped++;
          });
          onProgress?.call(
            ChapterProgress(done: done, total: total, failed: failed),
          );
          continue;
        }

        var image = plan.images[index];
        final resolver = plan.resolve;
        if (resolver != null) {
          try {
            image = await resolver(index, image);
          } on DownloadCancelledException {
            rethrow;
          } on Exception {
            // 解析地址失败只算这一张失败。EH 的图片地址要先进一次页面才拿得到，
            // 偶尔被限流很正常，不能因此让整话下载整体失败。
            await lock.run(() {
              done++;
              failed++;
            });
            onProgress?.call(
              ChapterProgress(done: done, total: total, failed: failed),
            );
            continue;
          }
        }
        // 乱序还原会重新编码，只能是 PNG / JPEG；不乱序的源原样保留格式，
        // 否则 GIF 会被改名成 .jpg，动图直接变成一张静态图。
        final suffix = plan.scrambleId.isEmpty
            ? _sourceSuffix(image.fileName)
            : _descrambleSuffix(image.fileName);
        final target = File(
          '$dirPath/${JmStorage.imageFileName(index + 1, suffix)}',
        );

        try {
          await _fetchOne(
            sid: sid,
            plan: plan,
            index: index,
            image: image,
            target: target,
            suffix: suffix,
            cancelToken: cancelToken,
          );
          await lock.run(() => done++);
        } on DownloadCancelledException {
          rethrow;
        } on Exception {
          await lock.run(() {
            done++;
            failed++;
          });
        }

        onProgress?.call(
          ChapterProgress(done: done, total: total, failed: failed),
        );
      }
    }

    final n = maxConcurrentImages.clamp(1, 16);
    await Future.wait([for (var i = 0; i < n; i++) worker()]);

    return ChapterResult(
      dir: dirPath,
      done: done,
      failed: failed,
      skipped: skipped,
    );
  }

  // 格式探测可能只检查文件头。重试和初次下载都核对容器长度或结束标志，
  // 无需在主线程解码整张大图。部分编码器会在结束标志后追加填充字节。
  static bool _isCompleteImage(Uint8List bytes, String suffix) {
    if (bytes.length < 16) return false;
    try {
      if (img.findDecoderForNamedImage('page$suffix')?.isValidFile(bytes) !=
          true) {
        return false;
      }
      if (suffix == '.webp') {
        return ByteData.sublistView(bytes).getUint32(4, Endian.little) + 8 ==
            bytes.length;
      }
      final end = switch (suffix) {
        '.jpg' || '.jpeg' => const [0xff, 0xd9],
        '.png' => const [0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82],
        '.gif' => const [0x3b],
        _ => null,
      };
      if (end == null) return false;
      var i = bytes.length - 1;
      while (i >= end.length && bytes[i] == 0) {
        i--;
      }
      for (var j = end.length - 1; j >= 0; j--) {
        if (bytes[i--] != end[j]) return false;
      }
      return true;
    } on RangeError {
      return false;
    } on Exception {
      return false;
    }
  }

  Future<void> _fetchOne({
    required SourceId sid,
    required ChapterPlan plan,
    required int index,
    required ChapterImage image,
    required File target,
    required String suffix,
    DownloadCancelToken? cancelToken,
  }) async {
    var current = image;
    final part = File('${target.path}.part');

    for (var attempt = 0; attempt <= retryPerImage; attempt++) {
      cancelToken?.throwIfCancelled();
      try {
        final resp = await dio.get<List<int>>(
          current.url,
          options: Options(
            responseType: ResponseType.bytes,
            headers: current.headers,
          ),
        );
        final bytes = resp.data;
        if (bytes == null || bytes.isEmpty) {
          throw const FormatException('图片响应为空');
        }

        if (sid.source == 'hitomi' &&
            (bytes.length < 12 ||
                String.fromCharCodes(bytes.take(4)) != 'RIFF' ||
                String.fromCharCodes(bytes.getRange(8, 12)) != 'WEBP')) {
          throw const FormatException('Hitomi 返回的内容不是 WebP 图片');
        }

        final raw = Uint8List.fromList(bytes);
        // Some CDNs negotiate WebP on a .jpg URL. Keep the encoded bytes
        // and validate the actual format before choosing the final filename.
        var outputPath = target.path;
        if (sid.isManga && !_isCompleteImage(raw, suffix)) {
          final actual = const ['.webp', '.jpg', '.png', '.gif']
              .where((ext) => ext != suffix && _isCompleteImage(raw, ext))
              .firstOrNull;
          if (actual == null) {
            throw const FormatException('漫画图片不完整或格式不正确');
          }
          outputPath = p.setExtension(target.path, actual);
        }
        if (sid.source == 'wnacg' && !_isCompleteImage(raw, suffix)) {
          throw const FormatException('绅士漫画返回的内容不是预期格式的图片');
        }

        final payload = await _prepare(
          raw,
          plan: plan,
          fileName: current.fileName,
          suffix: suffix,
        );
        cancelToken?.throwIfCancelled();
        await part.writeAsBytes(payload, flush: true);
        cancelToken?.throwIfCancelled();
        await part.rename(outputPath);
        return;
      } on DownloadCancelledException {
        rethrow;
      } on Exception {
        if (attempt >= retryPerImage) rethrow;
        // 换个地址再试（JM 会轮换图片 CDN 节点）
        current = plan.refresh?.call(index) ?? current;
        await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      } finally {
        try {
          if (await part.exists()) await part.delete();
        } on FileSystemException {
          // 下次写入时覆盖临时文件，重扫时也不会把它算作图片。
        }
      }
    }
  }

  Future<Uint8List> _prepare(
    Uint8List bytes, {
    required ChapterPlan plan,
    required String fileName,
    required String suffix,
  }) async {
    if (plan.scrambleId.isEmpty) return bytes;

    // 注意：算乱序段数用的是**去掉后缀**的文件名，和上游 jmcomic 一致
    final bare = JmScramble.trimSuffix(fileName);
    final num = JmScramble.getNum(plan.scrambleId, plan.scrambleAid, bare);
    if (num == 0) return bytes;

    // 解码与重排是 CPU 密集操作，交给常驻 isolate 池：
    // 既不阻塞 UI，也不会像 Isolate.run 那样每张图都新建销毁一个 isolate
    return ImageWorkerPool.instance.descramble(
      bytes: bytes,
      num: num,
      suffix: suffix,
      quality: jpegQuality,
    );
  }

  /// 不还原的原图：保留源格式，GIF / WebP 都按原样落盘
  static String _sourceSuffix(String sourceFileName) {
    final lower = sourceFileName.toLowerCase();
    for (final suffix in const ['.png', '.gif', '.webp', '.jpg', '.jpeg']) {
      if (lower.endsWith(suffix)) {
        return suffix == '.jpeg' ? '.jpg' : suffix;
      }
    }
    return '.jpg';
  }

  /// 还原后会重新编码，所以除了 PNG 一律按 JPEG 存
  static String _descrambleSuffix(String sourceFileName) =>
      sourceFileName.toLowerCase().endsWith('.png') ? '.png' : '.jpg';
}

/// 简单的异步计数器，避免并发写竞争
class _CounterLock {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(T Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) {
      try {
        completer.complete(action());
      } on Object catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }
}
