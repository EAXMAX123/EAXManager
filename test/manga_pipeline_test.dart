import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as im;
import 'package:jm_reader/data/app_database.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/jm/jm_storage.dart';
import 'package:jm_reader/services/local_library.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/kk_catalog.dart';
import 'package:jm_reader/source/manga/kuaikan_source.dart';
import 'package:jm_reader/source/manga/dongman_source.dart';
import 'package:jm_reader/source/source_registry.dart';
import 'package:jm_reader/state/app_services.dart';
import 'package:jm_reader/state/download_manager.dart';
import 'package:path/path.dart' as p;

const _topic = r'''
<h3 class="title">演示作品</h3><div class="nickname">作者</div>
<script>window.__NUXT__=(function(a,b,c,d,e,$g,h,i,q){return {data:[{res:{data:{topic_info:{id:i,comics:[
{id:$g,title:h,is_free:d,locked:a,is_pay_comic:a,need_vip:a,is_vip_exclusive:a},
{id:12,title:"第二话",is_free:a,locked:d,is_pay_comic:d,need_vip:a,is_vip_exclusive:a},
{id:13,title:"第三话",is_free:d,locked:a,is_pay_comic:a,need_vip:a,is_vip_exclusive:a}
],first_comic_id:$g}}}}]}}(false,0,"",true,200,11,"第一话，【序\u0022】",101,Array(5)));</script>''';

String _body(int n) =>
    '''<script>window.__NUXT__=(function(a,b,url){return {comicInfo:{id:$n,locked:a,is_pay_comic:a,need_vip:a,comicImages:[{baseWidth:99,baseHeight:110,url:url}],is_vip_exclusive:a,is_free:b},nextComicInfo:{}}}(false,true,"https://img.kkmh.com/image/$n.jpg"));</script>''';

const _dmList =
    '''<h1 class="subj">测试书</h1><span class="author">测试者</span><a class="btn_type7" href="//www.dongmanmanhua.cn/BOY/demo/one/viewer?title_no=66&episode_no=1"></a>''';
const _dmReader = '''<head><meta property="og:url" content="https://www.dongmanmanhua.cn/BOY/demo/one/viewer?title_no=66&episode_no=1"></head>
<div id="_imageList"><img class="_images" width="100" height="120" data-url="https://cdn.dongmanmanhua.cn/page.jpg"></div>
<ul><li data-episode-no="1"><a href="//www.dongmanmanhua.cn/BOY/demo/one/viewer?title_no=66&episode_no=1"><span class="subj">一</span></a></li>
<li data-episode-no="3"><a href="//www.dongmanmanhua.cn/BOY/demo/three/viewer?title_no=66&episode_no=3"><span class="subj">三</span></a></li></ul>''';

Dio _mock(List<Uri> seen) {
  final dio = Dio();
  final jpg = im.encodeJpg(im.Image(width: 99, height: 110));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (opts, handler) {
        final u = opts.uri;
        seen.add(u);
        if (u.host == 'img.kkmh.com') {
          handler.resolve(
            Response<List<int>>(
              requestOptions: opts,
              data: jpg,
              statusCode: 200,
            ),
          );
          return;
        }
        final String body = switch (u.path) {
          '/web/topic/101/' => _topic.replaceAll('\n', ''),
          '/webs/comic-next/11' => _body(11),
          '/webs/comic-next/13' => _body(13),
          '/episodeList' => _dmList,
          '/BOY/demo/one/viewer' => _dmReader,
          '/search' => '<h3 class="search_result">0</h3><a href="/other?title_no=88">其他推荐</a>',
          '/v1/search/topic' => jsonEncode({
            'code': 200,
            'data': {
              'total': 21,
              'hit': [
                {'id': 101, 'title': '演示作品'},
              ],
            },
          }),
          _ => throw StateError('unexpected request $u'),
        };
        handler.resolve(
          Response<ResponseBody>(
            requestOptions: opts,
            data: ResponseBody.fromString(body, 200),
            statusCode: 200,
          ),
        );
      },
    ),
  );
  return dio;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final app = AppServices.I;
  late Directory temp;
  late Dio http;
  late List<Uri> seen;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('eax-manga-fixture-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => temp.path,
    );
    app.rootDir.value = p.join(temp.path, 'JM');
    JmStorage.setRootOverride(app.rootDir.value);
  });
  setUp(() {
    seen = [];
    http = _mock(seen);
  });
  tearDown(() => http.close(force: true));
  tearDownAll(() async {
    await (await AppDatabase.instance.database).close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null);
    JmStorage.setRootOverride(null);
    app.rootDir.value = '';
    await temp.delete(recursive: true);
  });

  test('快看目录处理中文引号和别名，字段缺失时禁止阅读', () {
    final body = _topic.replaceAll('\n', '');
    final r = parseKkCatalog(body);
    expect(r.chapters.first.title, '第一话，【序"】');
    expect(r.chapters.map((c) => c.free), [true, false, true]);
    expect(
      parseKkCatalog(body.replaceFirst('need_vip:a,', '')).chapters.first.free,
      false,
    );
    expect(
      () => parseKkCatalog(body.replaceFirst('false,0', 'unknown(),0')),
      throwsFormatException,
    );
    expect(() => parseKkPages(_body(13), '11'), throwsFormatException);
    expect(
      () => parseKkPages(_body(11).replaceFirst('locked:a', 'locked:b'), '11'),
      throwsFormatException,
    );
  });
  test('搜索翻页、整本入队、锁定跳过、书架离线重读与去重', () async {
    final s = KuaikanSource(dio: http);
    final page = await s.search('书 & #1', page: 2);
    expect(seen.single.queryParameters['q'], '书 & #1');
    expect(seen.single.queryParameters['since'], '20');
    expect(page.hasMore, false);
    final book = await s.detail(page.items.single.sid.id);
    final manager = DownloadManager(
      dao: app.dao,
      sources: SourceRegistry()..register(s),
      settings: const AppSettings(
        hideFromGallery: false,
        maxConcurrentChapters: 1,
      ),
    );
    app.downloads = manager;
    addTearDown(manager.dispose);
    await manager.init();
    await expectLater(
      manager.enqueueChapter(detail: book, chapter: book.chapters[1]),
      throwsA(isA<SourceException>()),
    );
    expect(await manager.enqueueAlbum(book), 2);
    final end = DateTime.now().add(const Duration(seconds: 10));
    while ((manager.isBusy || manager.pendingCount > 0) &&
        DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    expect(manager.isBusy, false);
    expect(
      manager.tasks.map((t) => t.status),
      everyElement(DownloadStatus.done),
    );
    expect((await app.dao.getBookshelf(book.sid))?.downloaded, 2);
    expect(seen.any((u) => u.path.endsWith('/12')), false);
    final before = seen.length;
    expect(await manager.enqueueAlbum(book), 0);
    expect(await LocalLibrary.chapters(book.sid), [1, 3]);
    final folder = await LocalLibrary.chapterDir(book.sid, 3);
    expect(folder, contains('快看漫画'));
    final pages = await JmStorage.listImages(folder!);
    expect(im.decodeImage(await pages.single.readAsBytes())?.height, 110);
    expect(seen.length, before);
  });
  test('未开放目录的作品不能生成可下载的虚拟单章', () async {
    final s = KuaikanSource(dio: http);
    const d = ComicDetail(
      sid: SourceId('kuaikan', '77'),
      title: '未开放',
      webOnly: true,
    );
    expect(d.canReadOnline, false);
    expect(d.chapterCount, 0);
    final manager = DownloadManager(
      dao: app.dao,
      sources: SourceRegistry()..register(s),
      settings: const AppSettings(),
    );
    addTearDown(manager.dispose);
    await expectLater(manager.enqueueAlbum(d), throwsA(isA<SourceException>()));
    expect(seen, isEmpty);
  });
  test('咚漫搜索不混入推荐，公开话缺号时保持目录位置，复用首话', () async {
    final s = DongmanSource(dio: http);
    expect((await s.search('不存在')).items, isEmpty);
    final d = await s.detail('66');
    expect(d.chapters.map((c) => c.index), [1, 3]);
    final p = await s.chapterPlan(d, d.chapters.first);
    expect(p.images.single.aspectRatio, closeTo(100 / 120, .0001));
    expect(seen.length, 3);
    expect(p.images.single.headers['Referer'], 'https://www.dongmanmanhua.cn/');
  });
}
