import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jm_reader/source/comic_source.dart';
import 'package:jm_reader/source/wnacg/wnacg_source.dart';

const _primary = 'https://www.wnacg.com';
const _backup = 'https://www.wn001.cfd';
const _cover = 'https://img5.qy0.ru/fixture/cover.jpg';
const _firstImage = 'https://img5.qy0.ru/fixture/001.jpg';
const _secondImage = 'https://img5.wnimg2.cfd/fixture/002.webp';
const _unauthorizedImage = 'https://img5.qy0.ru.fixture.invalid/001.jpg';

const _singleDetail = ComicDetail(
  sid: SourceId('wnacg', '101'),
  title: 'Fixture',
);
const _singleChapter = ComicChapter(id: '101', title: 'Fixture', index: 1);

void main() {
  test(
    'search encodes keywords and returns a trusted cover and source ID',
    () async {
      const keyword = '試閱 & +';
      final site = _FixtureSite((uri) {
        expect(uri.origin, _primary);
        expect(uri.path, '/search/');
        expect(uri.queryParameters, {
          'q': keyword,
          'f': '_all',
          's': 'create_time_DESC',
          'syn': 'yes',
          'p': '1',
        });
        return _html('''
<div class="gallary_wrap">
  <ul><li class="gallary_item">
    <div class="pic_box"><img data-original="$_cover" src="/placeholder.jpg"></div>
    <div class="title"><a href="/photos-index-aid-101.html">Fixture &amp; title</a></div>
  </li></ul>
</div>
''');
      });

      final results = await site.source.search(keyword);
      final item = results.items.single;
      expect(item.sid, const SourceId('wnacg', '101'));
      expect(item.title, 'Fixture & title');
      expect(item.coverUrl, _cover);
      expect(item.coverHeaders['Referer'], '$_primary/');
      expect(site.requests, hasLength(1));
    },
  );

  test(
    'single album resolves an ordered HTTPS image plan with Referer',
    () async {
      final site = _FixtureSite((uri) {
        expect(uri.origin, _primary);
        if (uri.path == '/photos-index-aid-101.html') {
          expect(uri.queryParameters, {'order': 'asc', 'mode': 'list'});
          return _html(_detailPage('101'));
        }
        expect(uri.path, '/photos-item-aid-101.html');
        return _html(
          _readerPage([_firstImage, _secondImage], trailingComma: true),
        );
      });

      final detail = await site.source.detail('101');
      expect(detail.sid, const SourceId('wnacg', '101'));
      expect(detail.title, 'Fixture album');
      expect(detail.tags, ['試閱']);
      expect(detail.coverUrl, _cover);

      final chapter = detail.chapters.single;
      expect(chapter.id, '101');
      expect(chapter.index, 1);

      final plan = await site.source.chapterPlan(detail, chapter);
      expect(plan.images.map((image) => image.url), [
        _firstImage,
        _secondImage,
      ]);
      expect(plan.images.map((image) => image.headers['Referer']), [
        '$_primary/',
        '$_primary/',
      ]);
      expect(
        plan.images
            .expand((image) => image.headers.keys)
            .map((key) => key.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(site.requests, hasLength(2));
    },
  );

  test(
    'collection follows its pagination and reads the selected chapter by ID',
    () async {
      final site = _FixtureSite((uri) {
        expect(uri.origin, _primary);
        switch (uri.path) {
          case '/photos-index-aid-201.html':
            return _html(
              _detailPage(
                '201',
                labels: '<label>章節：2</label>',
                chapters: '''
<div id="sr_pub" class="sr_compact">
  <a data-chid="202" href="/photos-index-aid-202.html">First fixture chapter</a>
</div>
<div class="paginator"><a class="next" href="/photos-index-page-2-aid-201.html">2</a></div>
''',
              ),
            );
          case '/photos-index-page-2-aid-201.html':
            expect(uri.queryParameters, {'order': 'asc', 'mode': 'list'});
            return _html(
              _detailPage(
                '201',
                labels: '<label>章節：2</label>',
                chapters: '''
<div id="sr_pub" class="sr_compact">
  <a data-chid="203" href="/photos-index-aid-203.html">Second fixture chapter</a>
</div>
<div class="paginator"><a href="/photos-index-aid-201.html">1</a></div>
''',
              ),
            );
          case '/photos-item-aid-203.html':
            return _html(_readerPage([_secondImage]));
          default:
            fail('Unexpected collection request $uri');
        }
      });

      final detail = await site.source.detail('201');
      expect(detail.chapters.map((chapter) => chapter.id), ['202', '203']);
      expect(detail.chapters.map((chapter) => chapter.index), [1, 2]);
      expect(detail.chapters.last.title, 'Second fixture chapter');
      final plan = await site.source.chapterPlan(detail, detail.chapters.last);
      expect(plan.images.single.url, _secondImage);
      expect(site.requests, hasLength(3));
    },
  );

  test('recognizes WNACG numbers and rejects lookalike work hosts', () {
    expect(WnacgSource.parseWorkId('101'), '101');
    expect(WnacgSource.parseWorkId('WNACG101'), '101');
    expect(
      WnacgSource.parseWorkId('$_backup/photos-index-aid-101.html'),
      '101',
    );
    expect(
      WnacgSource.parseWorkId(
        'https://www.wnacg.com.fixture.invalid/photos-index-aid-101.html',
      ),
      isNull,
    );
  });

  test('invalid chapter identifier fails before issuing a request', () async {
    final site = _FixtureSite((uri) => fail('Unexpected request $uri'));
    const chapter = ComicChapter(id: '../101', title: 'Invalid', index: 1);
    await expectLater(
      site.source.chapterPlan(_singleDetail, chapter),
      throwsA(isA<SourceException>()),
    );
    expect(site.requests, isEmpty);
  });

  final invalidReaders = {
    'empty image list': _readerPage([]),
    'executable rather than JSON image list':
        '<script>mReader.initData({"page_url": makePages()});</script>',
    'an image from an untrusted lookalike host': _readerPage([
      _firstImage,
      _unauthorizedImage,
    ]),
  };
  for (final entry in invalidReaders.entries) {
    test('rejects a reader with ${entry.key}', () async {
      final site = _FixtureSite((uri) {
        expect(uri.path, '/photos-item-aid-101.html');
        expect([_primary, _backup], contains(uri.origin));
        return _html(entry.value);
      });
      await expectLater(
        site.source.chapterPlan(_singleDetail, _singleChapter),
        throwsA(isA<SourceException>()),
      );
      expect(site.requests, isNotEmpty);
    });
  }

  test(
    'reader retries the backup after a 503 and uses that origin as Referer',
    () async {
      final site = _FixtureSite((uri) {
        expect(uri.path, '/photos-item-aid-101.html');
        if (uri.origin == _primary) return (status: 503, body: 'Unavailable');
        expect(uri.origin, _backup);
        return _html(_readerPage([_firstImage]));
      });

      final plan = await site.source.chapterPlan(_singleDetail, _singleChapter);
      expect(site.requests.map((uri) => uri.origin), [_primary, _backup]);
      expect(plan.images.single.url, _firstImage);
      expect(plan.images.single.headers['Referer'], '$_backup/');
    },
  );
}

String _detailPage(String id, {String labels = '', String chapters = ''}) =>
    '''
<div class="userwrap">
  <h2>Fixture album</h2>
  <div class="uwthumb"><img src="$_cover"></div>
  <div class="uwconn"><label>編號：WNACG$id</label>$labels</div>
  <div class="addtags"><a class="tagshow" href="/albums-index-tag-fixture.html">試閱</a></div>
</div>
$chapters
''';

String _readerPage(List<String> urls, {bool trailingComma = false}) {
  final json = jsonEncode(urls);
  final pages = trailingComma
      ? '${json.substring(0, json.length - 1)},]'
      : json;
  final afterPages = trailingComma ? ',' : '';
  return '''
<script>
mReader.initData({"note": "Fixture ,] quote: \\" and }", "page_url": $pages$afterPages});
</script>
''';
}

typedef _Reply = ({int status, String body});

_Reply _html(String body) => (status: 200, body: body);

class _FixtureSite implements HttpClientAdapter {
  _FixtureSite(this._respond) {
    _dio.httpClientAdapter = this;
  }

  final _Reply Function(Uri uri) _respond;
  final _dio = Dio();
  late final source = WnacgSource(dio: _dio);
  final requests = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    final reply = _respond(uri);
    return ResponseBody.fromString(
      reply.body,
      reply.status,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
