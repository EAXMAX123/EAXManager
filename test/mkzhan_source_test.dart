import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/mkzhan_source.dart';

void main() {
  MkzhanSource make(List<Uri> reqs, String Function(RequestOptions) body) {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          reqs.add(o.uri);
          h.resolve(
            Response<ResponseBody>(
              requestOptions: o,
              statusCode: 200,
              data: ResponseBody.fromString(body(o), 200),
            ),
          );
        },
      ),
    );
    return MkzhanSource(dio: dio);
  }

  final search1 =
      '''<div class="search-page-wr" data-count="1"><div class="search-comic-list"><div class="search_head">“猫”搜索结果（1）</div><div class="common-comic-item"><a class="cover"><img data-src="https://oss.mkzcdn.com/a.jpg"></a><p class="comic__title"><a href="/101/">猫</a></p></div></div></div>''';
  final search0 =
      '''<div class="search-page-wr" data-count="0"><div class="search-comic-list"><div class="search_head">“猫”搜索结果（0）</div><div class="common-comic-item"><a class="cover"><img data-src="https://oss.mkzcdn.com/x.jpg"></a><p class="comic__title"><a href="/999/">推荐</a></p></div></div></div>''';
  final info =
      '{"code":"200","data":{"comic_id":"101","title":"猫","status":"1","cover":"http://oss.mkzcdn.com/a.jpg"}}';
  final chapters =
      '{"code":"200","data":[{"chapter_id":"11","title":"AA","is_vip":"0","price":"0","is_video":"0"},{"chapter_id":"12","title":"B","is_vip":"1","price":"0","is_video":"0"},{"chapter_id":"13","title":"C","is_vip":"0","price":"10","is_video":"0"},{"chapter_id":"14","title":"D","is_vip":"0","price":"0","is_video":"1"}]}';
  String page(String id, String img) =>
      '{"code":"200","data":{"page":[{"page_id":"$id","image":"$img"}]}}';
  String content(String pages) => '{"code":"200","data":{"page":$pages}}';
  String defaultBody(RequestOptions o) {
    final p = o.uri.path;
    if (p.contains('/search')) return search1;
    if (p.contains('/comic/info')) return info;
    if (p.contains('/chapter/v1')) return chapters;
    if (p.contains('/chapter/content')) {
      return page(
        '123',
        'http://content.mkzcdn.com/image/x-800x1400.jpg!page-800-x',
      );
    }
    return '{"code":"200","data":{}}';
  }

  test('搜索返回条目且 hasMore 正确', () async {
    final r = await make([], defaultBody).search('猫');
    expect(r.items.length, 1);
    expect(r.hasMore, false);
  });
  test('零搜索结果忽略推荐', () async {
    final r = await make([], (o) => search0).search('猫');
    expect(r.items, isEmpty);
    expect(r.hasMore, false);
  });
  test('详情解析章节与锁定状态', () async {
    final reqs = <Uri>[];
    final d = await make(reqs, defaultBody).detail('101');
    expect(d.chapters.length, 4);
    expect(d.chapters.first.index, 1);
    expect(d.chapters.first.locked, false);
    expect(d.chapters.skip(1).every((c) => c.locked), true);
    expect(reqs.length, 2);
  });
  test('章节图片域名校验并升级 https', () async {
    final reqs = <Uri>[];
    final s = make(reqs, defaultBody);
    final d = await s.detail('101');
    reqs.clear();
    final plan = await s.chapterPlan(d, d.chapters.first);
    expect(
      plan.images.single.url,
      'https://content.mkzcdn.com/image/x-800x1400.jpg!page-800-x',
    );
    expect(reqs.length, 1);
    expect(reqs.single.path, contains('/chapter/content/v1'));
  });
  test('恶意域名图片被拒绝', () async {
    final s = make(
      [],
      (o) => o.uri.path.contains('/chapter/content')
          ? content('[{"page_id":"123","image":"http://evil.com/x.jpg"}]')
          : defaultBody(o),
    );
    final d = await s.detail('101');
    await expectLater(
      s.chapterPlan(d, d.chapters.first),
      throwsA(isA<SourceException>()),
    );
  });
  test('重复 page_id 被拒绝', () async {
    final s = make(
      [],
      (o) => o.uri.path.contains('/chapter/content')
          ? content(
              '[{"page_id":"123","image":"http://content.mkzcdn.com/a.jpg"},{"page_id":"123","image":"http://content.mkzcdn.com/b.jpg"}]',
            )
          : defaultBody(o),
    );
    final d = await s.detail('101');
    await expectLater(
      s.chapterPlan(d, d.chapters.first),
      throwsA(isA<SourceException>()),
    );
  });
  test('锁定章节不发起内容请求', () async {
    final reqs = <Uri>[];
    final s = make(reqs, defaultBody);
    final d = await s.detail('101');
    reqs.clear();
    final locked = d.chapters.firstWhere((c) => c.locked);
    await expectLater(
      s.chapterPlan(d, locked),
      throwsA(isA<SourceException>()),
    );
    expect(reqs, isEmpty);
  });
  test('非法状态码抛出 SourceException', () async {
    final s = make(
      [],
      (o) => o.uri.path.contains('/comic/info')
          ? '{"code":"500","data":{}}'
          : defaultBody(o),
    );
    await expectLater(s.detail('101'), throwsA(isA<SourceException>()));
  });
  test('内容状态非法被拒绝', () async {
    final s = make(
      [],
      (o) => o.uri.path.contains('/chapter/content')
          ? '{"code":"500","data":{"page":[]}}'
          : defaultBody(o),
    );
    final d = await s.detail('101');
    await expectLater(
      s.chapterPlan(d, d.chapters.first),
      throwsA(isA<SourceException>()),
    );
  });
}
