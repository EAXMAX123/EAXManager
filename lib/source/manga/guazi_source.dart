import 'dart:convert';
import 'dart:isolate';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../comic_source.dart';
import 'manga_source.dart';

const _site = 'www.guazimanhua.com';
const _origin = 'https://www.guazimanhua.com';
const _cdn = {'img.guazicdn.com'};
const _key = 'guazi';
const _referer = {'Referer': '$_origin/'};

/// Use the public catalogue and the images in the actual reading area.
/// No embedded scripts, third-party widgets or account cookies are loaded.
class GuaziSource extends MangaSource {
  GuaziSource({super.transport, super.dio});
  @override
  String get key => _key;
  @override
  String get host => _site;
  @override
  Set<String> get cdns => _cdn;

  @override
  List<RankOption> get rankTimes => const [
    RankOption('daily', '今日热门'),
    RankOption('hits', '人气榜'),
    RankOption('score', '高分榜'),
    RankOption('update', '最近更新'),
  ];

  @override
  List<RankOption> rankCategories(String time) => const [
    RankOption('all', '全部'),
    RankOption('338', '国漫'),
    RankOption('78', '日韩'),
    RankOption('77', '港台'),
    RankOption('43', '欧美'),
  ];

  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (page < 1) return empty(page);
    return _catalog({
      'sort': rankTimes.any((v) => v.key == time) ? time : 'daily',
      if (category != 'all' &&
          rankCategories(time).any((v) => v.key == category))
        'city': category,
    }, page);
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty || page < 1) return empty(page);
    return _catalog({'keyword': q}, page);
  }

  Future<String> _load(String path, Map<String, String> query) async {
    final url = Uri.https(host, path, query);
    final r = await request(url, retryTransient: true);
    if (r.uri != url) throw const SourceException('瓜子漫画页面已跳转，请重试');
    return r.body;
  }

  Future<ComicSearchPage> _catalog(Map<String, String> query, int page) async {
    final body = await _load('/category.php', {
      ...query,
      if (page > 1) 'page': '$page',
    });
    final doc = html.parse(body);
    final desc =
        doc.querySelector('meta[name="description"]')?.attributes['content'] ??
        '';
    final count = RegExp(r'共整理(\d+)部相关作品，当前展示第(\d+)页')
        .allMatches(desc)
        .lastOrNull;
    if (count == null || count[2] != '$page') {
      throw const SourceException('瓜子漫画暂时未返回所选页');
    }
    final total = int.tryParse(count[1]!) ?? 0;
    if (total == 0) return empty(page);
    final items = <ComicItem>[];
    final ids = <String>{};
    for (final card in doc.querySelectorAll('section.grid article.card')) {
      final link = card.querySelector('h3 a');
      final id = _siteId(link?.attributes['href'], 'comic');
      final title = _title(mangaText(link));
      if (id == null || title.isEmpty || !ids.add(id)) continue;
      final meta = mangaText(card.querySelector('.meta')).split(' · ');
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: meta.first,
          coverHeaders: imageHeaders,
          coverUrl: cover(
            card.querySelector('a.cover-wrap img')?.attributes['src'],
          ),
          subtitle: meta.skip(1).join(' · '),
        ),
      );
    }
    if (items.isEmpty) throw const SourceException('瓜子漫画暂时无法解析作品列表');
    final next =
        doc.querySelector(
          'nav.pager input[name="page"][value="${page + 1}"]',
        ) !=
        null;
    return ComicSearchPage(items: items, page: page, total: total, more: next);
  }

  @override
  Future<ComicDetail> detail(String id) async {
    final body = await _load('/comic.php', {'id': requireId(id)});
    // Large back catalogues may contain more than a thousand episodes.
    return Isolate.run(() => _parseBook(body, id));
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    checkChapter(detail, chapter);
    final id = requireId(detail.sid.id);
    final episode = requireId(chapter.id);
    final body = await _load('/chapter.php', {'id': episode});
    final doc = html.parse(body);
    if (_canonical(doc) != '$_origin/chapter.php?id=$episode' ||
        !doc
            .querySelectorAll('.reader-crumb a')
            .any((a) => _siteId(a.attributes['href'], 'comic') == id)) {
      throw const SourceException('瓜子漫画返回了其他章节，请刷新目录');
    }
    final labels = doc.querySelectorAll('.reader-page-index span');
    final count = int.tryParse(mangaText(labels.lastOrNull));
    final pages = doc.querySelectorAll(
      '[data-reader-images] img.reading-image',
    );
    const missing = SourceException('本话未公开或图片不完整，请稍后重试');
    if (count == null || count < 1 || pages.length != count) throw missing;
    final images = <int, ChapterImage>{};
    final urls = <String>{};
    for (final img in pages) {
      final i = int.tryParse(img.attributes['data-page'] ?? '');
      if (i == null || i < 1 || i > count || images.containsKey(i)) {
        throw missing;
      }
      final image = pageImage(img.attributes['src'], i);
      if (!urls.add(image.url)) throw missing;
      images[i] = image;
    }
    return ChapterPlan(images: [for (var i = 1; i <= count; i++) images[i]!]);
  }
}

String? _canonical(Document doc) =>
    doc.querySelector('link[rel="canonical"]')?.attributes['href'];

// Some catalogue titles contain literal numeric escapes for parentheses.
String _title(String raw) => raw.replaceAllMapped(
  RegExp(r'&#(40|41)(?!\d);?'),
  (match) => match[1] == '40' ? '(' : ')',
);

String? _siteId(String? link, String type) {
  if (link == null) return null;
  final path = link.startsWith(_origin) ? link.substring(_origin.length) : link;
  final prefix = '/$type.php?id=';
  if (!path.startsWith(prefix)) return null;
  return mangaWorkId(path.substring(prefix.length));
}

ComicDetail _parseBook(String body, String id) {
  const invalid = SourceException('瓜子漫画未返回所选作品或完整目录');
  final doc = html.parse(body);
  final url = '$_origin/comic.php?id=$id';
  if (_canonical(doc) != url) throw invalid;
  Map<String, dynamic>? story;
  Map<String, dynamic>? catalog;
  for (final node in doc.querySelectorAll(
    'script[type="application/ld+json"]',
  )) {
    try {
      final obj = jsonDecode(node.text);
      if (obj is! Map || obj['@graph'] is! List) continue;
      final rows = (obj['@graph'] as List).whereType<Map<String, dynamic>>();
      final work = rows
          .where((r) => r['@type'] == 'ComicStory' && r['url'] == url)
          .firstOrNull;
      if (work == null) continue;
      story = work;
      catalog = rows.where((r) => r['@type'] == 'ItemList').firstOrNull;
      break;
    } on FormatException {
      continue;
    }
  }
  final title = _title(mangaString(story?['name']));
  final chapters = <ComicChapter>[];
  // The structured preview lists only the first 50 chapters of long series.
  // Use the entire, newest-first directory, never the "latest" or ad cards.
  final preview = catalog?['itemListElement'];
  final links = doc
      .querySelectorAll('[data-mobile-chapter-list] a[href]')
      .reversed
      .toList();
  if (story == null ||
      title.isEmpty ||
      preview is! List ||
      preview.isEmpty ||
      links.isEmpty ||
      links.length != catalog?['numberOfItems'] ||
      preview.length > links.length) {
    throw invalid;
  }
  final ids = <String>{};
  for (final (i, link) in links.indexed) {
    final cid = _siteId(link.attributes['href'], 'chapter');
    if (cid == null || !ids.add(cid)) throw invalid;
    if (i < preview.length) {
      final row = preview[i];
      if (row is! Map ||
          row['position'] != i + 1 ||
          _siteId(mangaString(row['url']), 'chapter') != cid) {
        throw invalid;
      }
    }
    final name = mangaText(link);
    chapters.add(
      ComicChapter(
        id: cid,
        title: name.isEmpty ? '第 ${i + 1} 话' : name,
        index: i + 1,
        webUrl: '$_origin/chapter.php?id=$cid',
      ),
    );
  }
  final author = story['author'];
  final genres = story['genre'];
  return ComicDetail(
    sid: SourceId(_key, id),
    title: title,
    author: mangaString(author is Map ? author['name'] : author),
    description: mangaString(story['description']),
    coverUrl: allowedMangaImage(mangaString(story['image']), _cdn) ?? '',
    coverHeaders: _referer,
    webUrl: url,
    chapters: chapters,
    tags: genres is List ? genres.whereType<String>().toList() : const [],
    meta: [
      if (mangaString(story['dateModified']).isNotEmpty)
        MapEntry('更新', mangaString(story['dateModified'])),
    ],
  );
}
