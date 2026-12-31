import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/zai_source.dart';

void main() {
  final searchBody = {
    'errno': 0,
    'data': {
      'page': 1,
      'size': 20,
      'total': 1,
      'list': [
        {'id': 101, 'title': '示例', 'comic_id': 0},
      ],
    },
  };
  Map<String, dynamic> detailBody({int errno = 0}) {
    if (errno != 0) return {'errno': errno, 'errmsg': '下架'};
    return {
      'errno': 0,
      'data': {
        'data': {
          'id': 101,
          'title': '示例',
          'canRead': true,
          'is_lock': 0,
          'is_need_login': 0,
          'isHideChapter': 0,
          'hidden': 0,
          'is_fee': 0,
          'chapters': [
            {
              'title': '连载',
              'data': [
                {
                  'chapter_id': 13,
                  'chapter_order': 3,
                  'chapter_name': '三',
                  'canRead': true,
                  'is_fee': false,
                },
                {
                  'chapter_id': 12,
                  'chapter_order': 2,
                  'chapter_name': '二',
                  'canRead': true,
                  'is_fee': true,
                },
                {
                  'chapter_id': 11,
                  'chapter_order': 1,
                  'chapter_name': '一',
                  'canRead': true,
                  'is_fee': false,
                },
              ],
            },
          ],
        },
      },
    };
  }

  Map<String, dynamic> chapterBody({
    int comicId = 101,
    int chapterId = 11,
    int picnum = 2,
    List<String>? hd,
    List<String>? low,
  }) => {
    'errno': 0,
    'data': {
      'data': {
        'chapter_id': chapterId,
        'comic_id': comicId,
        'canRead': true,
        'picnum': picnum,
        'page_url_hd':
            hd ??
            [
              'https://images.zaimanhua.com/a.jpg',
              'https://images.zaimanhua.com/b.jpg',
            ],
        'page_url': ?low,
      },
    },
  };
  Dio makeDio(Map<String, Map<String, dynamic>> routes, [List<String>? log]) {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          log?.add(o.uri.path);
          final body = routes[o.uri.path];
          if (body == null) {
            h.reject(
              DioException(
                requestOptions: o,
                message: 'no route: ${o.uri.path}',
              ),
            );
            return;
          }
          h.resolve(
            Response<ResponseBody>(
              requestOptions: o,
              statusCode: 200,
              data: ResponseBody.fromString(
                jsonEncode(body),
                200,
                headers: {
                  'content-type': ['application/json'],
                },
              ),
            ),
          );
        },
      ),
    );
    return dio;
  }

  Future<void> expectErr(Future Function() f) async {
    await expectLater(Future.sync(f), throwsA(isA<SourceException>()));
  }

  test('search解析与详情正序', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/search/index': searchBody,
        '/app/v1/comic/detail/101': detailBody(),
      }),
    );
    final r = await s.search('示例');
    expect(r.items.single.sid.id, '101');
    final d = await s.detail('101');
    expect(d.chapters.map((c) => '${c.id}:${c.index}:${c.locked}').toList(), [
      '11:1:false',
      '12:2:true',
      '13:3:false',
    ]);
  });

  test('高清优先', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/comic/detail/101': detailBody(),
        '/app/v1/comic/chapter/101/11': chapterBody(
          low: ['https://images.zaimanhua.com/low.jpg'],
        ),
      }),
    );
    final d = await s.detail('101');
    final p = await s.chapterPlan(d, d.chapters.first);
    expect(p.images.map((e) => e.url).toList(), [
      'https://images.zaimanhua.com/a.jpg',
      'https://images.zaimanhua.com/b.jpg',
    ]);
  });

  test('收费章直接拒绝且不发送请求', () async {
    final log = <String>[];
    final s = ZaiSource(
      dio: makeDio({'/app/v1/comic/detail/101': detailBody()}, log),
    );
    final d = await s.detail('101');
    final locked = d.chapters.firstWhere((c) => c.id == '12');
    await expectErr(() => s.chapterPlan(d, locked));
    expect(log.where((p) => p.contains('/comic/chapter/')), isEmpty);
  });

  test('串书拒绝', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/comic/detail/101': detailBody(),
        '/app/v1/comic/chapter/101/11': chapterBody(comicId: 999),
      }),
    );
    final d = await s.detail('101');
    await expectErr(() => s.chapterPlan(d, d.chapters.first));
  });

  test('返回章节不匹配拒绝', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/comic/detail/101': detailBody(),
        '/app/v1/comic/chapter/101/11': chapterBody(chapterId: 12),
      }),
    );
    final d = await s.detail('101');
    await expectErr(() => s.chapterPlan(d, d.chapters.first));
  });

  test('页数不足拒绝', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/comic/detail/101': detailBody(),
        '/app/v1/comic/chapter/101/11': chapterBody(
          picnum: 2,
          hd: ['https://images.zaimanhua.com/a.jpg'],
        ),
      }),
    );
    final d = await s.detail('101');
    await expectErr(() => s.chapterPlan(d, d.chapters.first));
  });

  test('恶意图域名拒绝', () async {
    final s = ZaiSource(
      dio: makeDio({
        '/app/v1/comic/detail/101': detailBody(),
        '/app/v1/comic/chapter/101/11': chapterBody(
          picnum: 1,
          hd: ['https://evil.example/a.jpg'],
        ),
      }),
    );
    final d = await s.detail('101');
    await expectErr(() => s.chapterPlan(d, d.chapters.first));
  });

  test('非法ID拒绝且不发送请求', () async {
    final log = <String>[];
    final s = ZaiSource(dio: makeDio({}, log));
    await expectErr(() => s.detail('abc'));
    expect(log, isEmpty);
  });

  test('下架非零errno拒绝', () async {
    final s = ZaiSource(
      dio: makeDio({'/app/v1/comic/detail/101': detailBody(errno: 1)}),
    );
    await expectErr(() => s.detail('101'));
  });
}
