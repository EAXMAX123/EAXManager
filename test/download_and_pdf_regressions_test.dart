import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:jm_reader/data/app_database.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/jm/jm_storage.dart';
import 'package:jm_reader/services/pdf_share_service.dart';
import 'package:jm_reader/source/chapter_downloader.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/source_registry.dart';
import 'package:jm_reader/state/app_services.dart';
import 'package:jm_reader/state/download_manager.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final services = AppServices.I;
  final dao = services.dao;
  late Directory temp;
  late String root;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eax-download-pdf-test-');
    root = p.join(temp.path, 'JM');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => temp.path,
    );
    services.rootDir.value = root;
    JmStorage.setRootOverride(root);
  });

  tearDownAll(() async {
    await (await AppDatabase.instance.database).close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null);
    services.rootDir.value = '';
    JmStorage.setRootOverride(null);
    await temp.delete(recursive: true);
  });

  test('部分失败可重试，重扫保留原任务，且重试只解析缺页', () async {
    final source = _TestSource();
    final manager = DownloadManager(
      dao: dao,
      sources: SourceRegistry()..register(source),
      settings: const AppSettings(
        maxConcurrentImages: 1,
        hideFromGallery: false,
      ),
    );
    services.downloads = manager;
    addTearDown(manager.dispose);
    await manager.init();
    expect(await manager.enqueueAlbum(_TestSource.album), 1);
    await _idle(manager);

    var task = (await dao.listTasks()).singleWhere(
      (task) => task.sid == _TestSource.album.sid,
    );
    expect(task.status, DownloadStatus.failed);
    expect(task.total, 2);
    expect(task.failed, 1);
    expect((await dao.getBookshelf(task.sid))?.downloaded, 0);

    await services.rescanLocalLibrary();
    expect(
      manager.tasks.where((row) => row.sid == task.sid).single.id,
      task.id,
    );
    expect(
      manager.tasks.firstWhere((row) => row.id == task.id).status,
      DownloadStatus.failed,
    );
    expect((await dao.getBookshelf(task.sid))?.downloaded, 0);

    source.failSecond = false;
    source.resolved.clear();
    source.requested.clear();
    await manager.retryTask(task.id);
    await _idle(manager);
    task = (await dao.listTasks()).singleWhere((row) => row.id == task.id);
    expect(task.status, DownloadStatus.done);
    expect(task.failed, 0);
    expect(source.resolved, [1]);
    expect(source.requested, ['/2']);
    expect(await JmStorage.countImages(task.dirPath), 2);
    expect((await dao.getBookshelf(task.sid))?.downloaded, 1);
  });

  test('绅士漫画拒绝伪图片，补下缺页后整章可按本地图片解码', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final requests = <String>[];
    final jpg = image.encodeJpg(image.Image(width: 2, height: 2));
    var serveSecond = false;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final page = options.uri.path;
          requests.add(page);
          handler.resolve(
            Response<List<int>>(
              requestOptions: options,
              data: page.endsWith('/2') && !serveSecond
                  ? '<html>Temporary error</html>'.codeUnits
                  : jpg,
              statusCode: 200,
            ),
          );
        },
      ),
    );
    final downloader = ChapterDownloader(dio: dio, retryPerImage: 0);
    final plan = ChapterPlan(
      images: [
        for (final page in [1, 2])
          ChapterImage(
            url: 'https://example.invalid/$page',
            fileName: '$page.jpg',
          ),
      ],
    );
    final first = await downloader.download(
      sid: const SourceId('wnacg', '123'),
      plan: plan,
      chapterIndex: 1,
      root: root,
    );
    expect(first.done, 2);
    expect(first.failed, 1);
    expect(await JmStorage.countImages(first.dir), 1);

    serveSecond = true;
    requests.clear();
    final second = await downloader.download(
      sid: const SourceId('wnacg', '123'),
      plan: plan,
      chapterIndex: 1,
      root: root,
    );
    expect(second.failed, 0);
    expect(second.skipped, 1);
    expect(requests, ['/2']);
    final files = await JmStorage.listImages(second.dir);
    expect(files, hasLength(2));
    for (final file in files) {
      expect(image.decodeImage(await file.readAsBytes()), isNotNull);
    }
  });

  test('漫画 CDN 使用不同于网址的图片编码，按内容保存并可续传，坏图依然失败', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final png = image.encodePng(image.Image(width: 8, height: 8));
    var bytes = png;
    var requests = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          requests++;
          h.resolve(
            Response<List<int>>(
              requestOptions: o,
              statusCode: 200,
              data: bytes,
            ),
          );
        },
      ),
    );
    final downloader = ChapterDownloader(dio: dio, retryPerImage: 0);
    Future<ChapterResult> run(int chapter) => downloader.download(
      sid: const SourceId('mkzhan', '132'),
      plan: ChapterPlan(
        images: [
          const ChapterImage(
            url: 'https://example.invalid/part.jpg',
            fileName: '1.jpg',
          ),
        ],
      ),
      chapterIndex: chapter,
      root: root,
    );
    final result = await run(1);
    expect(result.failed, 0);
    final file = (await JmStorage.listImages(result.dir)).single;
    expect(file.path, endsWith('.png'));
    expect(await file.readAsBytes(), png);
    expect((await run(1)).skipped, 1);
    expect(requests, 1);
    bytes = png.sublist(0, png.length - 12);
    expect((await run(2)).failed, 1);
  });

  test('绅士漫画重试补回损坏的本地页，截断的 PNG 不能算成功', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final png = image.encodePng(image.Image(width: 4, height: 4));
    var data = png;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<List<int>>(
              requestOptions: options,
              statusCode: 200,
              data: data,
            ),
          );
        },
      ),
    );
    final downloader = ChapterDownloader(dio: dio, retryPerImage: 0);
    Future<ChapterResult> run() => downloader.download(
      sid: const SourceId('wnacg', '124'),
      plan: ChapterPlan(
        images: [
          ChapterImage(url: 'https://example.invalid/1', fileName: '1.png'),
        ],
      ),
      chapterIndex: 1,
      root: root,
    );
    final result = await run();
    final page = (await JmStorage.listImages(result.dir)).single;
    await page.writeAsString('<html>error</html>');
    final retry = await run();
    expect(retry.skipped, 0);
    expect(await page.readAsBytes(), png);
    await page.delete();
    data = png.sublist(0, png.length - 12);
    expect((await run()).failed, 1);
    expect(await page.exists(), isFalse);
  });

  test('旧版隐藏的缺页任务重新显示为失败，完整任务不受影响', () async {
    const sid = SourceId('jm', 'old-downloads');
    await dao.upsertBookshelf(
      sid: sid,
      title: 'Fixture',
      author: '',
      coverUrl: '',
      tags: '',
      chapterCount: 2,
      downloaded: 2,
      rootPath: root,
    );
    DownloadTask oldTask(int index, int failed) => DownloadTask(
      id: 0,
      albumId: sid.id,
      albumTitle: 'Fixture',
      chapterId: '$index',
      chapterIndex: index,
      chapterTitle: 'Chapter $index',
      status: DownloadStatus.done,
      done: 3,
      total: 3,
      failed: failed,
      error: '',
      hidden: true,
    );
    await dao.upsertTask(oldTask(1, 1));
    await dao.upsertTask(oldTask(2, 0));
    await dao.recoverIncompleteTasks();
    final tasks = (await dao.listTasks()).where((task) => task.sid == sid);
    final incomplete = tasks.singleWhere((task) => task.chapterIndex == 1);
    final complete = tasks.singleWhere((task) => task.chapterIndex == 2);
    expect(incomplete.status, DownloadStatus.failed);
    expect(incomplete.hidden, isFalse);
    expect(incomplete.total, 3);
    expect(complete.status, DownloadStatus.done);
    expect(complete.hidden, isTrue);
    expect((await dao.getBookshelf(sid))?.downloaded, 1);
  });

  test('同名 PDF 并行生成时路径独立，失败重建保留旧包', () async {
    const sid = SourceId('jm', 'pdf-fixture');
    final jpeg = image.encodeJpg(image.Image(width: 12, height: 12));
    for (final index in [1, 2, 3, 4]) {
      final dir = await JmStorage.ensureDir(
        JmStorage.photoDir(root, sid.id, index),
      );
      await File(p.join(dir.path, '00001.jpg')).writeAsBytes(jpeg);
    }
    Future<PdfShareResult> build(List<int> chapters, {String password = ''}) =>
        PdfShareService.buildAlbumPdf(
          sid: sid,
          title: 'Fixture',
          chapterIndexes: chapters,
          fileNameBase: 'same name',
          password: password,
        );
    final results = await Future.wait([
      build([1, 2]),
      build([3, 4]),
    ]);
    final first = results.first;
    final second = results.last;
    expect(first.path, isNot(second.path));
    expect(first.fileName, 'same name.pdf');
    expect(second.fileName, first.fileName);
    final bytes = await File(first.path).readAsBytes();
    await expectLater(
      build([1, 2], password: 'native-call-fails-in-test'),
      throwsA(isA<PdfShareException>()),
    );
    expect(await File(first.path).readAsBytes(), bytes);
    final cached = await PdfShareService.findPackage(
      sid: sid,
      chapterIndexes: [2, 1],
    );
    expect(cached?.path, first.path);
    final stale = (await PdfShareService.packagesForAlbum(sid))
        .singleWhere((item) => item.filePath == first.path);
    final rebuilt = await build([1, 2]);
    await PdfShareService.deletePackage(stale);
    expect(await File(rebuilt.path).exists(), isTrue);
    expect(await File(second.path).exists(), isTrue);
  });

  test('旧版共用文件停止复用，原文件保留，独立旧包仍可用', () async {
    const sid = SourceId('jm', 'legacy-pdf');
    final shared = await File(p.join(temp.path, 'legacy-shared.pdf'))
        .writeAsString('old');
    final unique = await File(p.join(temp.path, 'legacy-unique.pdf'))
        .writeAsString('old');
    for (final (chapters, file) in [
      ([1], shared),
      ([2], shared),
      ([3], unique),
    ]) {
      await dao.upsertPdfPackage(
        sid: sid,
        title: 'Fixture',
        chapters: chapters,
        filePath: file.path,
        pageCount: 1,
        sizeBytes: 3,
        passwordSig: '',
      );
    }
    final visible = await PdfShareService.packagesForAlbum(sid);
    expect(visible.single.chapters, [3]);
    expect(
      await PdfShareService.findPackage(sid: sid, chapterIndexes: [1]),
      isNull,
    );
    expect(await File(shared.path).exists(), isTrue);
    expect(
      (await PdfShareService.findPackage(sid: sid, chapterIndexes: [3]))?.path,
      unique.path,
    );
  });
}

Future<void> _idle(DownloadManager manager) async {
  final end = DateTime.now().add(const Duration(seconds: 6));
  while ((manager.isBusy || manager.pendingCount > 0) &&
      DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 30));
  }
  expect(manager.isBusy, isFalse);
  expect(manager.pendingCount, 0);
}

class _TestSource implements ComicSource {
  _TestSource() {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requested.add(options.uri.path);
          handler.resolve(
            Response<List<int>>(
              requestOptions: options,
              data: [1, 2, 3],
              statusCode: 200,
            ),
          );
        },
      ),
    );
  }

  static const album = ComicDetail(
    sid: SourceId('jm', 'download-fixture'),
    title: 'Fixture',
    chapters: [ComicChapter(id: 'upstream-id', index: 1, title: 'Chapter')],
  );

  bool failSecond = true;
  final resolved = <int>[];
  final requested = <String>[];

  @override
  final dio = Dio();

  @override
  String get key => album.sid.source;

  @override
  int? get imageConcurrencyOverride => null;

  @override
  Future<ComicDetail> detail(String albumId) async => album;

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async => ChapterPlan(
    images: [
      for (final page in [1, 2])
        ChapterImage(
          url: 'https://example.invalid/$page',
          fileName: '$page.jpg',
        ),
    ],
    resolve: (index, info) async {
      resolved.add(index);
      if (index == 1 && failSecond) {
        throw const SourceException('fixture failure');
      }
      return info;
    },
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
