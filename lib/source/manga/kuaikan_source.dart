import 'dart:isolate';

import 'package:html/parser.dart' as html;

import '../comic_source.dart';
import 'kk_catalog.dart';
import 'manga_source.dart';

class KuaikanSource extends MangaSource {
  KuaikanSource({super.transport, super.dio});
  @override
  String get key => 'kuaikan';
  @override
  String get host => 'www.kuaikanmanhua.com';
  @override
  Set<String> get cdns => const {'v3mh.com', 'kkmh.com', 'kuaikanmanhua.com'};

  @override
  List<RankOption> get rankTimes => const [
    RankOption('hot', '人气榜'),
    RankOption('free', '免费榜'),
  ];
  static const _boards = {
    'new': '2',
    'rising': '7',
    'korea': '11',
    'japan': '10',
    'romance': '6',
    'drama': '25',
    'complete': '12',
  };
  @override
  List<RankOption> rankCategories(String time) => time == 'free'
      ? const []
      : const [
          RankOption('all', '人气'),
          RankOption('new', '新作'),
          RankOption('rising', '飙升'),
          RankOption('japan', '日漫'),
          RankOption('korea', '韩漫'),
          RankOption('romance', '恋爱'),
          RankOption('drama', '剧情'),
          RankOption('complete', '完结'),
        ];
  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (page != 1) return empty(page);
    final board = time == 'free' ? '28' : _boards[category] ?? '9';
    final body = (await request(Uri.https(host, '/ranking/$board'))).body;
    try {
      final data = await Isolate.run(() => parseKkRanking(body));
      final doc = html.parse(body.split('window.__NUXT__=').first);
      final authors = {
        for (final e in doc.querySelectorAll('a.itemLink'))
          e.attributes['href']: mangaText(e.querySelector('.author')),
      };
      final items = <ComicItem>[];
      for (final row in data) {
        final id = mangaWorkId(row['id']?.toString());
        final title = mangaString(row['title']);
        if (id == null || title.isEmpty) continue;
        items.add(
          ComicItem(
            sid: SourceId(key, id),
            title: title,
            coverUrl: cover(
              mangaString(row['vertical_image_url'] ?? row['cover_image_url']),
            ),
            coverHeaders: imageHeaders,
            author: authors['/web/topic/$id'] ?? '',
            subtitle: mangaString(row['update_remind']),
          ),
        );
      }
      return results(items, items.length, 1, items.length);
    } on FormatException {
      throw const SourceException('快看榜单暂时无法读取，请稍后再试');
    }
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty || page < 1) return empty(page);
    const size = 20;
    final response = await data(
      Uri.https(host, '/v1/search/topic', {
        'q': q,
        'size': '$size',
        'since': '${(page - 1) * size}',
      }),
    );
    final result = response['data'];
    if (result is! Map || result['hit'] is! List) {
      throw SourceException('$name 搜索结果格式异常');
    }
    final items = <ComicItem>[];
    for (final hit in (result['hit'] as List).whereType<Map>()) {
      final id = mangaWorkId(hit['id']?.toString());
      final title = mangaString(hit['title']);
      if (id == null || title.isEmpty || hit['content_carrier'] == 1) continue;
      final user = hit['user'];
      final count = hit['comics_count'];
      final desc = mangaString(hit['sentence_desc']);
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: user is Map ? mangaString(user['nickname']) : '',
          subtitle: [
            if (count is int) '$count 话',
            if (desc.isNotEmpty) desc,
          ].join(' · '),
          coverUrl: cover(
            mangaString(hit['vertical_image_url'] ?? hit['cover_image_url']),
          ),
          coverHeaders: imageHeaders,
        ),
      );
    }
    return results(
      items,
      int.tryParse('${result['total']}') ?? items.length,
      page,
      size,
    );
  }

  @override
  Future<ComicDetail> detail(String id) async {
    final uri = Uri.https(host, '/web/topic/${requireId(id)}/');
    final body = (await request(uri)).body;
    try {
      return await Isolate.run(() => _parseTopic(body, id));
    } on FormatException {
      throw const SourceException('快看漫画目录暂时无法读取，请稍后重试');
    }
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    checkChapter(detail, chapter);
    final id = requireId(chapter.id);
    final uri = Uri.https(host, '/webs/comic-next/$id');
    final body = (await request(uri)).body;
    try {
      final rows = await Isolate.run(() => parseKkPages(body, id));
      if (rows.isEmpty) throw const SourceException('本话暂时没有公开图片');
      return ChapterPlan(
        images: [
          for (var i = 0; i < rows.length; i++)
            pageImage(rows[i].url, i + 1, ratio: rows[i].ratio),
        ],
      );
    } on FormatException {
      throw const SourceException('本话暂不支持直接阅读，请到快看漫画原站查看');
    }
  }
}

ComicDetail _parseTopic(String body, String expectedId) {
  final result = parseKkCatalog(body);
  if (result.id != expectedId) throw const FormatException('作品不匹配');
  final doc = html.parse(body.split('window.__NUXT__=').first);
  final title = mangaText(doc.querySelector('h3.title'));
  if (title.isEmpty) throw const FormatException('没有作品名');
  final author = mangaText(doc.querySelector('.nickname'));
  final raw =
      doc.querySelector('meta[name=description]')?.attributes['content'] ?? '';
  final url =
      doc.querySelector('.TopicHeader img.img[src]')?.attributes['src'] ??
      mangaMeta(doc, 'og:image');
  final chapters = <ComicChapter>[
    for (final item in result.chapters.indexed)
      ComicChapter(
        id: item.$2.id,
        index: item.$1 + 1,
        title: item.$2.title,
        locked: !item.$2.free,
        webUrl: 'https://www.kuaikanmanhua.com/web/comic/${item.$2.id}/',
      ),
  ];
  return ComicDetail(
    sid: SourceId('kuaikan', expectedId),
    title: title,
    author: author,
    coverUrl:
        allowedMangaImage(url, const {
          'kkmh.com',
          'v3mh.com',
          'kuaikanmanhua.com',
        }) ??
        '',
    coverHeaders: const {'Referer': 'https://www.kuaikanmanhua.com/'},
    description: raw.replaceFirst('$title简介：', '').trim(),
    chapters: chapters,
    webOnly: chapters.isEmpty,
    webUrl: 'https://www.kuaikanmanhua.com/web/topic/$expectedId/',
  );
}
