import 'dart:isolate';

import 'package:html/parser.dart' as html;

import '../comic_source.dart';
import 'manga_source.dart';

const _domain = 'www.dongmanmanhua.cn';
const _images = {
  'cdn.dongmanmanhua.cn',
  'cdn-sns.dongmanmanhua.cn',
  'cdn-webtoon.dongmanmanhua.cn',
};
const _ref = {'Referer': 'https://$_domain/'};

Uri? _readerLink(String? value, String work, {String? episode}) {
  if (value == null || value.length > 2600 || value.contains('\\')) return null;
  final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != _domain ||
      uri.port != 443 ||
      uri.authority.contains('@') ||
      uri.hasFragment ||
      !uri.path.endsWith('/viewer') ||
      uri.queryParameters['title_no'] != work ||
      mangaWorkId(uri.queryParameters['episode_no']) == null ||
      (episode != null && episode != uri.queryParameters['episode_no'])) {
    return null;
  }
  return uri;
}

class DongmanSource extends MangaSource {
  DongmanSource({super.transport, super.dio});
  @override
  String get key => 'dongman';
  @override
  String get host => _domain;
  @override
  Set<String> get cdns => _images;

  // Reuse a freshly loaded first chapter once. No disk or persistent URLs.
  ({String work, String episode, DateTime time, List<_Page> pages})? _first;

  @override
  List<RankOption> get rankTimes => const [RankOption('genre', '分类排行')];
  @override
  List<RankOption> rankCategories(String time) => const [
    RankOption('2', '恋爱'),
    RankOption('4', '少年'),
    RankOption('7', '古风'),
    RankOption('9', '奇幻'),
    RankOption('3', '搞笑'),
    RankOption('5', '校园'),
    RankOption('1', '都市'),
    RankOption('8', '治愈'),
    RankOption('6', '悬疑'),
    RankOption('10', '励志'),
  ];
  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (page != 1) return empty(page);
    final genre = rankCategories(time).any((c) => c.key == category)
        ? category
        : '2';
    final r = await request(Uri.https(host, '/top', {'rankingGenre': genre}));
    final doc = html.parse(r.body);
    final items = <ComicItem>[];
    for (final link in doc.querySelectorAll(
      'a[data-sc-name="PC_genre-rank-module_genre-rank-list-item"]',
    )) {
      final path = Uri.tryParse(link.attributes['href'] ?? '');
      final id = mangaWorkId(path?.queryParameters['title_no']);
      final title = mangaText(link.querySelector('.subj'));
      if (id == null || title.isEmpty || path?.host != host) continue;
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: mangaText(link.querySelector('.author')),
          subtitle: mangaText(link.querySelector('.genre')),
          coverHeaders: imageHeaders,
          coverUrl: cover(link.querySelector('img')?.attributes['src']),
        ),
      );
    }
    if (items.isEmpty) throw const SourceException('咚漫榜单暂时无法读取');
    return results(items, items.length, 1, items.length);
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty || page < 1) return empty(page);
    final response = await request(
      Uri.https(host, '/search', {
        'keyword': q,
        if (page > 1) 'page': '$page',
        if (mode == SearchMode.author) 'searchMode': 'AUTHOR',
      }),
    );
    final doc = html.parse(response.body);
    final count = RegExp(r'recordCount:\s*([0-9]+)').firstMatch(response.body);
    if (count == null && doc.querySelector('.search_result') == null) {
      throw SourceException('$name 搜索页面异常');
    }
    final items = <ComicItem>[];
    // The sidebar contains unrelated trending titles even on zero-result pages.
    for (final item in doc.querySelectorAll('.card_lst li[data-title-no]')) {
      final id = mangaWorkId(item.attributes['data-title-no']);
      final title = mangaText(item.querySelector('.subj'));
      if (id == null || title.isEmpty) continue;
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: mangaText(item.querySelector('.author')),
          coverUrl: cover(item.querySelector('img')?.attributes['src']),
          coverHeaders: imageHeaders,
          subtitle: mangaText(item.querySelector('.genre')),
        ),
      );
    }
    return results(
      items,
      int.tryParse(count?.group(1) ?? '') ?? items.length,
      page,
      18,
    );
  }

  @override
  Future<ComicDetail> detail(String id) async {
    final address = Uri.https(host, '/episodeList', {'titleNo': requireId(id)});
    final r = await request(address);
    final doc = html.parse(r.body);
    final title = mangaText(doc.querySelector('h1.subj'));
    if (title.isEmpty ||
        (r.uri.queryParameters['title_no'] ??
                r.uri.queryParameters['titleNo']) !=
            id) {
      throw SourceException('$name 未返回所选作品');
    }
    final first = _readerLink(
      doc
              .querySelector('a[data-sc-name="PC_detail-page_read-first-btn"]')
              ?.attributes['href'] ??
          doc
              .querySelector('a.btn_type7[href*="episode_no="]')
              ?.attributes['href'],
      id,
    );
    final author = doc.querySelector('.author');
    author?.querySelectorAll('a').forEach((a) => a.remove());
    final summary = doc.querySelector('.summary');
    final coverUrl = mangaMeta(
      doc,
      'og:image',
    )?.replaceFirst(RegExp('^http:'), 'https:');
    var chapters = const <ComicChapter>[];
    if (first != null) {
      final raw = await request(first);
      final episode = first.queryParameters['episode_no']!;
      if (_readerLink(raw.uri.toString(), id, episode: episode) == null) {
        throw SourceException('$name 章节已变更');
      }
      final body = raw.body;
      final parsed = await Isolate.run(() => _parseFirst(body, id, episode));
      chapters = parsed.chapters;
      if (parsed.pages.isNotEmpty) {
        _first = (
          work: id,
          episode: episode,
          time: DateTime.now(),
          pages: parsed.pages,
        );
      }
    }
    return ComicDetail(
      sid: SourceId(key, id),
      title: title,
      author: mangaText(author),
      description: mangaText(summary),
      coverUrl: cover(coverUrl),
      coverHeaders: _ref,
      webUrl: r.uri.toString(),
      chapters: chapters,
      webOnly: chapters.isEmpty,
      tags: mangaText(doc.querySelector('h2.genre'))
          .split(' ')
          .where((t) => t.isNotEmpty)
          .toList(),
      meta: const [MapEntry('目录', '原站公开章节')],
    );
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    checkChapter(detail, chapter);
    final id = requireId(detail.sid.id);
    final ep = requireId(chapter.id);
    final link = _readerLink(chapter.webUrl, id, episode: ep);
    if (link == null) throw const SourceException('咚漫章节地址无效，请刷新目录');
    final saved = _first;
    List<_Page> images;
    if (saved != null &&
        saved.work == id &&
        saved.episode == ep &&
        DateTime.now().difference(saved.time) < const Duration(minutes: 2)) {
      images = saved.pages;
      _first = null;
    } else {
      final r = await request(link);
      if (_readerLink(r.uri.toString(), id, episode: ep) == null) {
        throw const SourceException('本话请在咚漫原站查看');
      }
      final body = r.body;
      images = await Isolate.run(() => _parsePages(body, id, ep));
    }
    if (images.isEmpty) throw const SourceException('本话暂未公开，请在咚漫原站查看');
    return ChapterPlan(
      images: [
        for (final row in images.indexed)
          pageImage(row.$2.url, row.$1 + 1, ratio: row.$2.ratio),
      ],
    );
  }
}

typedef _Page = ({String url, double? ratio});

List<_Page> _parsePages(String body, String work, String ep) {
  final endHead = body.indexOf('</head>');
  final i = body.indexOf('id="_imageList"');
  if (endHead < 0 || i < 0) return const [];
  final doc = html.parse(body.substring(0, endHead));
  final canonical = mangaMeta(
    doc,
    'og:url',
  )?.replaceFirst(RegExp('^http:'), 'https:');
  if (_readerLink(canonical, work, episode: ep) == null) return const [];
  final end = body.indexOf('</div>', i);
  if (end <= i) return const [];
  final pages = html.parseFragment('<div>${body.substring(i, end)}</div>');
  return [
    for (final img in pages.querySelectorAll('img._images'))
      (
        url: img.attributes['data-url'] ?? '',
        ratio: _aspect(img.attributes['width'], img.attributes['height']),
      ),
  ];
}

double? _aspect(String? width, String? height) {
  final w = double.tryParse(width ?? '') ?? 0;
  final h = double.tryParse(height ?? '') ?? 0;
  return w > 0 && h > 0 && w.isFinite && h.isFinite ? w / h : null;
}

/// Public viewer lists all web-readable episodes twice (top and bottom), unlike
/// the 10-row detail page. Parse only the first list in a worker isolate.
({List<ComicChapter> chapters, List<_Page> pages}) _parseFirst(
  String body,
  String work,
  String ep,
) {
  final pages = _parsePages(body, work, ep);
  if (pages.isEmpty) return (chapters: const [], pages: pages);
  final seen = <String, ComicChapter>{};
  final start = RegExp(r'<li\s+data-episode-no="([0-9]+)"');
  final anchor = RegExp(r'\shref="([^"]+)"');
  final label = RegExp(r'<span class="subj">([^<]*)</span>');
  for (final m in start.allMatches(body)) {
    final number = mangaWorkId(m[1]);
    if (number == null) continue;
    if (seen.containsKey(number)) break;
    final end = body.indexOf('</li>', m.end);
    if (end < 0 || end - m.start > 20000) continue;
    final segment = body.substring(m.end, end);
    final raw = anchor.firstMatch(segment)?[1]?.replaceAll('&amp;', '&');
    final url = _readerLink(raw, work, episode: number);
    if (url == null) continue;
    var title = label.firstMatch(segment)?[1]?.trim() ?? '';
    if (title.contains('&')) title = html.parseFragment(title).text ?? title;
    // Keep the publisher's numbers even if non-public episodes disappear.
    final index = int.parse(number);
    seen[number] = ComicChapter(
      id: number,
      index: index,
      title: title.isEmpty ? '第 $index 话' : title,
      webUrl: url.toString(),
    );
  }
  final chapters = seen.values.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  return (chapters: chapters, pages: pages);
}
