import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/data/settings_store.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/guazi_source.dart';

void main() {
  test('旧版单独选中拷贝时只换到瓜子，混合选择不重复，目录往返不丢失', () {
    AppSettings read(List<String> ids) =>
        AppSettings.fromJson({'enabledSources': ids, 'sourcesVersion': 5});
    expect(read(['copymanga']).enabledSources, ['guazi']);
    expect(read(['jm', 'kuaikan']).enabledSources, ['jm', 'kuaikan']);
    final mixed = read(['dongman', 'copymanga', 'jm', 'guazi'])
        .copyWith(guaziDir: 'D:/test');
    expect(mixed.enabledSources, ['dongman', 'guazi', 'jm']);
    expect(AppSettings.fromJson(mixed.toJson()).guaziDir, 'D:/test');
    expect(mangaSourceNames.keys, isNot(contains('copymanga')));
  });

  group('瓜子漫画', () {
    Dio mockDio(Map<String, String> routes, {List<String>? seen}) {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, handler) {
            expect(o.uri.host, 'www.guazimanhua.com');
            seen?.add(o.uri.path);
            final body = routes[o.uri.path];
            if (body == null) {
              handler.reject(
                DioException(requestOptions: o, message: '未模拟 ${o.uri.path}'),
              );
              return;
            }
            handler.resolve(
              Response<ResponseBody>(
                requestOptions: o,
                statusCode: 200,
                data: ResponseBody.fromString(body, 200),
              ),
            );
          },
        ),
      );
      return dio;
    }

    String chapterHtml(String comicId, String index, String images) =>
        '''
<link rel="canonical" href="https://www.guazimanhua.com/chapter.php?id=34">
<nav class="reader-crumb"><a href="/comic.php?id=$comicId">小猫</a></nav>
<button class="reader-page-index">$index</button>
<section data-reader-images>$images</section>
''';

    const searchHtml = '''
<meta name="description" content="共整理1部相关作品，当前展示第1页。">
<section class="grid"><article class="card">
<a class="cover-wrap" href="/comic.php?id=12"><img src="https://img.guazicdn.com/cover.jpg"></a>
<h3><a href="/comic.php?id=12">小猫</a></h3>
<div class="meta">作者 · 冒险</div>
</article></section>
''';

    const detailHtml = '''
<link rel="canonical" href="https://www.guazimanhua.com/comic.php?id=12">
<script type="application/ld+json">{"@graph":[{"@type":"ComicStory","url":"https://www.guazimanhua.com/comic.php?id=12","name":"小猫","image":"https://img.guazicdn.com/cover.jpg","author":{"name":"作者"}},{"@type":"ItemList","numberOfItems":1,"itemListElement":[{"@type":"ListItem","position":1,"name":"第一话","url":"https://www.guazimanhua.com/chapter.php?id=34"}]}]}</script>
<div data-mobile-chapter-list><a href="/chapter.php?id=34">第一话</a></div>
''';

    const page12 = '''
<img class="reading-image" src="https://img.guazicdn.com/1.jpg" data-page="1">
<img class="reading-image" src="https://img.guazicdn.com/2.jpg" data-page="2">
''';

    test('临时网络超时仅补试一次，访问受限不重试', () async {
      for (final status in [0, 403, 429, 404]) {
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        var tries = 0;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              tries++;
              h.reject(
                DioException(
                  requestOptions: o,
                  type: status == 0
                      ? DioExceptionType.receiveTimeout
                      : DioExceptionType.badResponse,
                  response: status == 0
                      ? null
                      : Response(requestOptions: o, statusCode: status),
                ),
              );
            },
          ),
        );
        await expectLater(
          GuaziSource(dio: dio).search('小猫'),
          throwsA(isA<SourceException>()),
        );
        expect(tries, status == 0 ? 2 : 1);
      }
    });

    test('正常链路', () async {
      final seen = <String>[];
      final source = GuaziSource(
        dio: mockDio({
          '/category.php': searchHtml,
          '/comic.php': detailHtml,
          '/chapter.php': chapterHtml(
            '12',
            '<span>1</span>/<span>2</span>',
            page12,
          ),
        }, seen: seen),
      );

      final result = await source.search('小猫');
      expect(result.items, hasLength(1));
      final item = result.items.first;
      expect(item.sid.id, '12');
      expect(item.title, '小猫');
      expect(item.author, '作者');
      expect(item.coverUrl, 'https://img.guazicdn.com/cover.jpg');
      expect(result.hasMore, isFalse);

      final d = await source.detail('12');
      expect(d.title, '小猫');
      expect(d.chapters, isNotEmpty);
      final plan = await source.chapterPlan(d, d.chapters.first);
      expect(plan.images.map((e) => e.url).toList(), [
        'https://img.guazicdn.com/1.jpg',
        'https://img.guazicdn.com/2.jpg',
      ]);
      expect(seen, ['/category.php', '/comic.php', '/chapter.php']);
    });

    test('串书失败', () async {
      final source = GuaziSource(
        dio: mockDio({
          '/comic.php': detailHtml,
          '/chapter.php': chapterHtml(
            '99',
            '<span>1</span>/<span>2</span>',
            page12,
          ),
        }),
      );
      final d = await source.detail('12');
      await expectLater(
        source.chapterPlan(d, d.chapters.first),
        throwsA(isA<SourceException>()),
      );
    });

    test('缺页失败', () async {
      final source = GuaziSource(
        dio: mockDio({
          '/comic.php': detailHtml,
          '/chapter.php': chapterHtml(
            '12',
            '<span>1</span>/<span>2</span>',
            '<img class="reading-image" src="https://img.guazicdn.com/1.jpg" data-page="1">',
          ),
        }),
      );
      final d = await source.detail('12');
      await expectLater(
        source.chapterPlan(d, d.chapters.first),
        throwsA(isA<SourceException>()),
      );
    });

    test('恶意图片域名失败', () async {
      final source = GuaziSource(
        dio: mockDio({
          '/comic.php': detailHtml,
          '/chapter.php': chapterHtml(
            '12',
            '<span>1</span>/<span>1</span>',
            '<img class="reading-image" src="https://evil.example/1.jpg" data-page="1">',
          ),
        }),
      );
      final d = await source.detail('12');
      await expectLater(
        source.chapterPlan(d, d.chapters.first),
        throwsA(isA<SourceException>()),
      );
    });

    test('非法数字 ID 无网络', () async {
      final seen = <String>[];
      final source = GuaziSource(dio: mockDio({}, seen: seen));
      await expectLater(source.detail('abc'), throwsA(isA<SourceException>()));
      expect(seen, isEmpty);
    });

    test('错序图片按页码排序', () async {
      const reversed = '''
<img class="reading-image" src="https://img.guazicdn.com/2.jpg" data-page="2">
<img class="reading-image" src="https://img.guazicdn.com/1.jpg" data-page="1">
''';
      final source = GuaziSource(
        dio: mockDio({
          '/comic.php': detailHtml,
          '/chapter.php': chapterHtml(
            '12',
            '<span>1</span>/<span>2</span>',
            reversed,
          ),
        }),
      );
      final d = await source.detail('12');
      final plan = await source.chapterPlan(d, d.chapters.first);
      expect(plan.images.map((e) => e.url).toList(), [
        'https://img.guazicdn.com/1.jpg',
        'https://img.guazicdn.com/2.jpg',
      ]);
    });

    test('长篇以完整章节为准，不限于结构化摘要，跳过列表外的推荐', () async {
      final extra = [
        for (var i = 128; i > 1; i--)
          '<a href="/chapter.php?id=${33 + i}">第$i话</a>',
      ].join();
      final full = detailHtml
          .replaceFirst('"numberOfItems":1', '"numberOfItems":128')
          .replaceFirst(
            'data-mobile-chapter-list>',
            'data-mobile-chapter-list>$extra',
          );
      final source = GuaziSource(
        dio: mockDio({
          '/comic.php': '$full<a href="/chapter.php?id=28">推荐</a>',
        }),
      );
      final d = await source.detail('12');
      expect(d.chapters.length, 128);
      expect(d.chapters.first.id, '34');
      expect(d.chapters.last.id, '161');
      expect(d.chapters.last.index, 128);
    });
    test('章节缺失、首话错位、第三方目录链接不进入书架', () async {
      for (final bad in [
        detailHtml.replaceFirst('"numberOfItems":1', '"numberOfItems":2'),
        detailHtml.replaceFirst(
          'href="/chapter.php?id=34"',
          'href="/chapter.php?id=45"',
        ),
        detailHtml.replaceFirst(
          'href="/chapter.php?id=34"',
          'href="https://bad.invalid/chapter.php?id=34"',
        ),
      ]) {
        final source = GuaziSource(dio: mockDio({'/comic.php': bad}));
        await expectLater(source.detail('12'), throwsA(isA<SourceException>()));
      }
    });
    test('无结果不混入推荐，能识别下一页，重复页面不会无限翻页', () async {
      final empty = GuaziSource(
        dio: mockDio({
          '/category.php': searchHtml.replaceFirst('共整理1部', '共整理0部'),
        }),
      );
      expect((await empty.search('无')).items, isEmpty);
      final first = searchHtml.replaceFirst('共整理1部', '共整理37部');
      final source = GuaziSource(
        dio: mockDio({
          '/category.php':
              '$first<nav class="pager"><input name="page" value="2"></nav>',
        }),
      );
      expect((await source.search('小猫')).hasMore, isTrue);
      await expectLater(
        source.search('小猫', page: 2),
        throwsA(isA<SourceException>()),
      );
    });
    test('推荐图不计入页数，重复页码、重复图都不能生成完整下载', () async {
      for (final bad in [
        page12.replaceFirst('data-page="2"', 'data-page="1"'),
        page12.replaceFirst('2.jpg', '1.jpg'),
      ]) {
        final source = GuaziSource(
          dio: mockDio({
            '/comic.php': detailHtml,
            '/chapter.php': chapterHtml(
              '12',
              '<span>1</span>/<span>2</span>',
              bad,
            ),
          }),
        );
        final d = await source.detail('12');
        await expectLater(
          source.chapterPlan(d, d.chapters.first),
          throwsA(isA<SourceException>()),
        );
      }
    });
  });
}
