import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/manga/mangadex_source.dart';

void main() {
  const id = '123e4567-e89b-42d3-a456-426614174000';
  const ep = '123e4567-e89b-42d3-a456-426614174001';
  const grp = '123e4567-e89b-42d3-a456-426614174002';
  const foreign = '123e4567-e89b-42d3-a456-426614174003';
  const hash = 'abcd1234abcd1234abcd1234abcd1234';
  const goodBase = 'https://node.mangadex.network';

  MangaDexSource make(
    List<String> hits, {
    String base = goodBase,
    List<String> names = const ['1-test.png'],
    String? external,
    String? relManga,
  }) {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          hits.add(o.uri.toString());
          final p = o.uri.path;
          late Object obj;
          if (p == '/manga/$id') {
            obj = {
              'result': 'ok',
              'data': {
                'id': id,
                'type': 'manga',
                'attributes': {
                  'title': {'en': 'Test'},
                  'altTitles': [
                    {'zh': '测试'},
                  ],
                  'contentRating': 'safe',
                  'description': {},
                },
                'relationships': [],
              },
            };
          } else if (p == '/manga/$id/feed') {
            obj = {
              'result': 'ok',
              'offset': 0,
              'total': 1,
              'limit': 100,
              'data': [
                {
                  'id': ep,
                  'type': 'chapter',
                  'attributes': {
                    'chapter': '1',
                    'translatedLanguage': 'zh',
                    'externalUrl': external,
                    'isUnavailable': false,
                    'pages': 1,
                  },
                  'relationships': [
                    {'type': 'manga', 'id': relManga ?? id},
                    {
                      'type': 'scanlation_group',
                      'id': grp,
                      'attributes': {'name': 'ExampleGroup'},
                    },
                  ],
                },
              ],
            };
          } else if (p == '/at-home/server/$ep') {
            obj = {
              'result': 'ok',
              'baseUrl': base,
              'chapter': {'hash': hash, 'data': names},
            };
          } else {
            obj = {'result': 'error'};
          }
          h.resolve(
            Response<ResponseBody>(
              requestOptions: o,
              statusCode: 200,
              data: ResponseBody.fromString(jsonEncode(obj), 200),
            ),
          );
        },
      ),
    );
    return MangaDexSource(dio: dio);
  }

  final bad = throwsA(isA<SourceException>());

  test('详情优先使用本地化标题并包含汉化组署名', () async {
    final hits = <String>[];
    final s = make(hits);
    final d = await s.detail(id);
    expect(d.title, '测试');
    expect(d.chapters.first.title, contains('ExampleGroup'));
    expect(d.chapters.first.id, ep);
    expect(d.chapters.first.locked, isFalse);
  });

  test('章节计划生成有效图片 URL', () async {
    final hits = <String>[];
    final s = make(hits);
    final d = await s.detail(id);
    final plan = await s.chapterPlan(d, d.chapters.first);
    expect(plan.images.single.url, '$goodBase/data/$hash/1-test.png');
  });

  test('无效 UUID 在发请求前拒绝', () async {
    final hits = <String>[];
    final s = make(hits);
    await expectLater(s.detail(id.toUpperCase()), bad);
    await expectLater(s.detail('not-a-uuid'), bad);
    expect(hits, isEmpty);
  });

  test('拒绝不安全 CDN 地址', () async {
    final hits = <String>[];
    final s = make(hits, base: 'http://node.mangadex.network');
    final d = await s.detail(id);
    await expectLater(s.chapterPlan(d, d.chapters.first), bad);
  });

  test('拒绝路径穿越文件名', () async {
    final hits = <String>[];
    final s = make(hits, names: const ['../evil.png']);
    final d = await s.detail(id);
    await expectLater(s.chapterPlan(d, d.chapters.first), bad);
  });

  test('拒绝空页面列表', () async {
    final hits = <String>[];
    final s = make(hits, names: const []);
    final d = await s.detail(id);
    await expectLater(s.chapterPlan(d, d.chapters.first), bad);
  });

  test('拒绝其他漫画的章节', () async {
    final hits = <String>[];
    final s = make(hits, relManga: foreign);
    await expectLater(s.detail(id), bad);
  });

  test('拒绝外部链接章节', () async {
    final hits = <String>[];
    final s = make(hits, external: 'https://example.com/ch1');
    await expectLater(s.detail(id), bad);
  });
}
