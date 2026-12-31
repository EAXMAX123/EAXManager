import 'package:html/parser.dart' as html;

import '../comic_source.dart';
import 'manga_source.dart';

const _api = 'comic.mkzcdn.com';
const _site = 'www.mkzhan.com';

class MkzhanSource extends MangaSource {
  MkzhanSource({super.transport, super.dio});
  @override
  String get key => 'mkzhan';
  @override
  String get host => _site;
  @override
  Set<String> get cdns => const {'oss.mkzcdn.com', 'content.mkzcdn.com'};
  @override
  bool validSite(Uri u) =>
      super.validSite(u) ||
      (u.scheme == 'https' &&
          u.host == _api &&
          u.port == 443 &&
          !u.authority.contains('@') &&
          !u.hasFragment);

  @override
  List<RankOption> get rankTimes => const [
    RankOption('free', '免费榜'),
    RankOption('ascension', '上升榜'),
    RankOption('ticket', '月票榜'),
    RankOption('comment', '热评榜'),
  ];

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty || page < 1) return empty(page);
    return _list('search', page, q);
  }

  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (page < 1 ||
        !rankTimes.any((e) => e.key == time) ||
        (page > 1 && time != 'free')) {
      return empty(page);
    }
    return _list(time, page, '');
  }

  Future<ComicSearchPage> _list(String kind, int page, String q) async {
    final search = kind == 'search';
    final free = kind == 'free';
    final url = Uri.https(
      host,
      search
          ? '/search/'
          : free
          ? '/category/'
          : '/top/$kind/',
      {
        if (search) 'keyword': q,
        if (free) 'is_free': '1',
        if (page > 1) 'page': '$page',
      },
    );
    final r = await request(url, retryTransient: true);
    if (r.uri != url) throw const SourceException('漫客栈页面发生跳转，请重试');
    final doc = html.parse(r.body);
    final cards = doc.querySelectorAll(
      search
          ? '.search-comic-list .common-comic-item'
          : free
          ? '.cate-comic-list .common-comic-item'
          : '.top-list__box-item',
    );
    // The empty state is followed by unrelated recommendations.
    if (search &&
        doc.querySelector('.search-page-wr')?.attributes['data-count'] == '0') {
      return empty(page);
    }
    final items = <ComicItem>[];
    final ids = <String>{};
    for (final card in cards) {
      final link = card.querySelector('.comic__title a');
      final id = RegExp(r'^/([1-9]\d{0,11})/$')
          .firstMatch(link?.attributes['href'] ?? '')
          ?.group(1);
      final title = mangaText(link);
      if (id == null || title.isEmpty || !ids.add(id)) continue;
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: mangaText(card.querySelector('.comic-author a')),
          coverUrl: cover(
            _https(card.querySelector('.cover img')?.attributes['data-src']),
          ),
          coverHeaders: imageHeaders,
          subtitle: mangaText(card.querySelector('.comic-feature')),
        ),
      );
    }
    if (items.isEmpty) throw const SourceException('漫客栈暂无可用列表');
    final more =
        (search || free) &&
        doc.querySelectorAll('a[href*="page="]').any((a) {
          final link = Uri.tryParse(a.attributes['href'] ?? '');
          return link != null &&
              link.path == url.path &&
              link.queryParameters['page'] == '${page + 1}';
        });
    final countText = search
        ? mangaText(doc.querySelector('.search_head'))
        : doc.body?.text ?? '';
    final count =
        (search ? RegExp(r'搜索结果（(\d+)）') : RegExp(r'共\s*(\d+)\s*条筛选结果'))
            .allMatches(countText)
            .lastOrNull;
    final total =
        int.tryParse(count?.group(1) ?? '') ??
        (page * items.length + (more ? 1 : 0));
    return ComicSearchPage(items: items, page: page, total: total, more: more);
  }

  Future<dynamic> _get(String path, String id, [String? chapter]) async {
    final obj = await jsonPage(
      Uri.https(_api, '/$path/', {
        'chapter_id': ?chapter,
        'comic_id': id,
        if (chapter != null) ...{'quality': '1', 'type': '1', 'format': '1'},
      }),
    );
    if (obj['code'].toString() != '200') {
      throw const SourceException('漫客栈未开放此内容');
    }
    return obj['data'];
  }

  @override
  Future<ComicDetail> detail(String id) async {
    requireId(id);
    final loaded = await Future.wait([
      _get('comic/info', id),
      _get('chapter/v1', id),
    ]);
    final work = loaded.first;
    final list = loaded.last;
    if (work is! Map ||
        work['comic_id'].toString() != id ||
        mangaString(work['title']).isEmpty ||
        work['status'].toString() != '1' ||
        list is! List) {
      throw const SourceException('漫客栈作品不可用');
    }
    final chapters = <ComicChapter>[];
    final ids = <String>{};
    for (final row in list) {
      if (row is! Map) throw const SourceException('漫客栈目录不完整');
      final cid = mangaWorkId(row['chapter_id']?.toString());
      if (cid == null || !ids.add(cid)) {
        throw const SourceException('漫客栈章节编号异常');
      }
      final index = chapters.length + 1;
      final title = mangaString(row['title']);
      chapters.add(
        ComicChapter(
          id: cid,
          index: index,
          title: title.isEmpty ? '第 $index 话' : title,
          webUrl: 'https://$host/$id/$cid.html',
          locked:
              row['price'].toString() != '0' ||
              row['is_vip'].toString() != '0' ||
              row['is_video'].toString() != '0',
        ),
      );
    }
    if (!chapters.any((e) => !e.locked)) {
      throw const SourceException('漫客栈目前没有可阅读的免费章节');
    }
    return ComicDetail(
      sid: SourceId(key, id),
      title: mangaString(work['title']),
      author: mangaString(work['author_title']),
      description: mangaString(work['content']),
      coverUrl: cover(_https(work['cover'])),
      coverHeaders: imageHeaders,
      chapters: chapters,
      webUrl: 'https://$host/$id/',
      meta: [MapEntry('公开章节', '${chapters.where((e) => !e.locked).length} 话')],
    );
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    checkChapter(detail, chapter);
    final data = await _get(
      'chapter/content/v1',
      requireId(detail.sid.id),
      requireId(chapter.id),
    );
    final pages = data is Map ? data['page'] : null;
    const error = SourceException('漫客栈没有返回完整的免费章节');
    if (pages is! List || pages.isEmpty) throw error;
    final images = <ChapterImage>[];
    final seen = <String>{};
    final urls = <String>{};
    for (final row in pages) {
      if (row is! Map) throw error;
      final id = mangaWorkId(row['page_id']?.toString());
      final url = _https(row['image']);
      if (id == null || !seen.add(id) || !urls.add(url)) throw error;
      final xy = RegExp(r'-(\d{2,5})x(\d{2,5})\.').firstMatch(url);
      final h = int.tryParse(xy?.group(2) ?? '') ?? 0;
      images.add(
        pageImage(
          url,
          images.length + 1,
          ratio: h > 0 ? int.parse(xy![1]!) / h : null,
        ),
      );
    }
    return ChapterPlan(images: images);
  }
}

String _https(dynamic value) =>
    mangaString(value).replaceFirst(RegExp(r'^http://'), 'https://');
