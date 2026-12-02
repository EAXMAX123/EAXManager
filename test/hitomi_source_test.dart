import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/hitomi/hitomi_source.dart';
import 'package:jm_reader/source/hitomi/hitomi_search_index.dart';

void main() {
  const term = 'illustration';
  final key = ByteData.sublistView(
    Uint8List.fromList(sha256.convert(utf8.encode(term)).bytes),
  ).getUint32(0);
  Uint8List node(int value, {int child = 0}) {
    final b = ByteData(464)
      ..setUint32(0, 1)
      ..setUint32(4, 4)
      ..setUint32(8, value)
      ..setUint32(12, 1)
      ..setUint64(16, 12)
      ..setUint32(24, 12)
      ..setUint64(28, child);
    return b.buffer.asUint8List();
  }

  Dio fixture({bool badRange = false}) {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          if (req.uri.path.endsWith('/version')) {
            handler.resolve(
              Response(requestOptions: req, data: '123', statusCode: 200),
            );
            return;
          }
          final range = req.headers['Range'];
          final Uint8List bytes;
          if (req.uri.path.endsWith('galleries.123.index') &&
              range == 'bytes=0-463') {
            bytes = node(key + 1, child: 464);
          } else if (req.uri.path.endsWith('galleries.123.index') &&
              range == 'bytes=464-927') {
            bytes = node(key);
          } else if (req.uri.path.endsWith('galleries.123.data') &&
              range == 'bytes=12-23') {
            bytes =
                (ByteData(12)
                      ..setUint32(0, 2)
                      ..setUint32(4, 101)
                      ..setUint32(8, 102))
                    .buffer
                    .asUint8List();
          } else {
            fail('unexpected request ${req.uri.path} $range');
          }
          final rangeHeader = badRange
              ? 'bytes 0-3/100'
              : '${range.toString().replaceFirst('=', ' ')}/2048';
          handler.resolve(
            Response(
              requestOptions: req,
              statusCode: 206,
              data: ResponseBody.fromBytes(
                bytes,
                206,
                headers: {
                  'content-range': [rangeHeader],
                },
              ),
            ),
          );
        },
      ),
    );
    return dio;
  }

  test('keyword search reads a child node and the matching ID range', () async {
    expect(await HitomiSearchIndex(fixture()).search(term), [101, 102]);
  });
  test('bad range is reported as an error', () async {
    await expectLater(
      HitomiSearchIndex(fixture(badRange: true)).search(term),
      throwsFormatException,
    );
  });
  test('direct links, cover, ordered pages and both CDN shards', () async {
    final dio = Dio();
    final first = '0' * 64, second = '0' * 63 + '1';
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          final String body;
          if (req.uri.path == '/galleries/123.js') {
            body =
                'var galleryinfo = ${jsonEncode({
                  'id': '123',
                  'title': 'Example',
                  'artists': [
                    {'artist': 'Author'},
                  ],
                  'tags': [
                    {'tag': 'drawings'},
                  ],
                  'files': [
                    {'hash': first},
                    {'hash': second},
                  ],
                  'language_localname': 'English',
                })};';
          } else if (req.uri.path == '/gg.js') {
            body = "gg = {m:function(g){var o = 0; switch(g){case 256: o = 1; break;}return o;},b:'456/'};";
          } else {
            fail('unexpected request ${req.uri}');
          }
          handler.resolve(
            Response(requestOptions: req, data: body, statusCode: 200),
          );
        },
      ),
    );
    final source = HitomiSource(client: dio);
    final result = await source.search('https://hitomi.la/reader/123.html#1');
    expect(result.items.single.author, 'Author');
    expect(result.items.single.coverUrl, endsWith('$first.webp'));
    final detail = await source.detail('123');
    expect(detail.tags, ['drawings']);
    final plan = await source.chapterPlan(detail, detail.chapters.single);
    expect(plan.images.map((e) => Uri.parse(e.url).host), [
      'w1.gold-usergeneratedcontent.net',
      'w2.gold-usergeneratedcontent.net',
    ]);
    expect(plan.images.last.url, endsWith('/456/256/$second.webp'));
    expect(plan.images.first.headers['Referer'], 'https://hitomi.la/');
  });
  test('bare tag merges gender-specific results and removes duplicate IDs', () async {
    final dio = Dio();
    final paths = <String>{};
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          final path = Uri.decodeFull(req.uri.path).replaceAll('%3A', ':');
          paths.add(path);
          if (path.endsWith('.nozomi')) {
            final ids = path.contains('female:')
                ? [3, 2]
                : path.contains('male:')
                ? [2, 1]
                : <int>[];
            final bytes = ByteData(4 * ids.length);
            for (var i = 0; i < ids.length; i++) {
              bytes.setUint32(i * 4, ids[i]);
            }
            handler.resolve(
              Response(
                requestOptions: req,
                statusCode: 200,
                data: bytes.buffer.asUint8List(),
              ),
            );
          } else {
            final id = RegExp(r'/galleries/(\d+)\.js').firstMatch(path)![1]!;
            handler.resolve(
              Response(
                requestOptions: req,
                statusCode: 200,
                data:
                    'var galleryinfo = {"id":"$id","title":"Test","files":[]};',
              ),
            );
          }
        },
      ),
    );
    final res = await HitomiSource(client: dio)
        .search('gloves', mode: SearchMode.tag);
    expect(res.items.map((item) => item.sid.id), ['3', '2', '1']);
    expect(paths.where((p) => p.endsWith('.nozomi')), hasLength(3));
  });
  test('invalid CDN rules or gallery identifiers are rejected', () async {
    expect(
      () => HitomiImageRouting.parse('html'),
      throwsA(isA<SourceException>()),
    );
    await expectLater(
      HitomiSource().detail('../other'),
      throwsA(isA<SourceException>()),
    );
  });
}
