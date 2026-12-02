import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:jm_reader/data/app_database.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/jm/jm_storage.dart';
import 'package:jm_reader/services/pdf_share_service.dart';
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
