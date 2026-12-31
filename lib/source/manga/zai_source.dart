import '../comic_source.dart';
import 'manga_source.dart';

/// Public catalogue. No session, cookies or device registration.
class ZaiSource extends MangaSource {
  ZaiSource({super.transport, super.dio});
  @override
  String get key => 'zaimanhua';
  @override
  String get host => 'v4api.zaimanhua.com';
  @override
  Set<String> get cdns => const {'images.zaimanhua.com'};
  @override
  Map<String, String> get imageHeaders => const {
    'Referer': 'https://www.zaimanhua.com/',
  };

  @override
  List<RankOption> get rankTimes => const [
    RankOption('new', '最近更新'),
    RankOption('0', '日榜'),
    RankOption('1', '周榜'),
    RankOption('2', '月榜'),
    RankOption('3', '总榜'),
  ];
  @override
  List<RankOption> rankCategories(String time) => time == 'new'
      ? const []
      : const [
          RankOption('0', '人气'),
          RankOption('1', '吐槽'),
          RankOption('2', '订阅'),
        ];

  Future<dynamic> _api(String path, [Map<String, String>? query]) async {
    final doc = await jsonPage(Uri.https(host, '/app/v1/$path', query));
    if (doc['errno'] != null && doc['errno'] != 0) {
      throw const SourceException('再漫画暂未开放此内容或作品已下架');
    }
    return doc['data'];
  }

  List<ComicItem> _items(dynamic list) {
    if (list is! List) throw const SourceException('再漫画未返回作品列表');
    final items = <ComicItem>[];
    final seen = <String>{};
    for (final row in list.whereType<Map>()) {
      final id = _id(row['id']) ?? _id(row['comic_id']);
      final title = mangaString(row['title']);
      if (id == null || title.isEmpty || !seen.add(id)) continue;
      items.add(
        ComicItem(
          sid: SourceId(key, id),
          title: title,
          author: mangaString(row['authors']),
          subtitle: mangaString(row['types']),
          coverUrl: cover(mangaString(row['cover'])),
          coverHeaders: imageHeaders,
        ),
      );
    }
    return items;
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    if (keyword.trim().isEmpty || page < 1) return empty(page);
    final data = await _api('search/index', {
      'keyword': keyword.trim(),
      'page': '$page',
      'sort': '0',
      'size': '20',
    });
    if (data is! Map || data['page'] != page || data['total'] is! int) {
      throw const SourceException('再漫画搜索结果不完整');
    }
    return results(_items(data['list']), data['total'], page, 20);
  }

  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (page < 1 || !rankTimes.any((e) => e.key == time)) return empty(page);
    final latest = time == 'new';
    final type = rankCategories(time).any((e) => e.key == category)
        ? category
        : '0';
    final rows = latest
        ? await _api('comic/update/list/0/$page')
        : await _api('comic/rank/list', {
            'page': '$page',
            'rank_type': type,
            'by_time': time,
          });
    final items = _items(rows);
    final size = latest ? 20 : 10;
    final more = items.length == size && (latest || page < 10);
    return ComicSearchPage(
      items: items,
      page: page,
      total: (page - 1) * size + items.length + (more ? 1 : 0),
      more: more,
    );
  }

  @override
  Future<ComicDetail> detail(String id) async {
    final response = await _api('comic/detail/${requireId(id)}');
    final work = response is Map ? response['data'] : null;
    if (work is! Map ||
        _id(work['id']) != id ||
        mangaString(work['title']).isEmpty ||
        work['canRead'] != true ||
        work['chapters'] is! List ||
        [
          'is_lock',
          'is_need_login',
          'isHideChapter',
          'hidden',
        ].any((k) => _yes(work[k]))) {
      throw const SourceException('再漫画未开放此作品的公开阅读');
    }
    final py = mangaString(work['comic_py']);
    final link = RegExp(r'^[a-zA-Z0-9_-]{1,200}$').hasMatch(py)
        ? 'https://www.zaimanhua.com/info/$py.html'
        : '';
    final groups = work['chapters'] as List;
    final chapters = <ComicChapter>[];
    final seen = <String>{};
    for (final group in groups.whereType<Map>()) {
      final data = group['data'];
      if (data is! List) continue;
      final label = mangaString(group['title']);
      final prefix = groups.length > 1 && label.isNotEmpty ? '$label · ' : '';
      // Each volume is newest first. Keep volumes separate and do not
      // renumber visible chapters when a locked entry is encountered.
      for (final row in data.reversed.whereType<Map>()) {
        final cid = _id(row['chapter_id']);
        if (cid == null || !seen.add(cid)) continue;
        final title = mangaString(row['chapter_name']);
        final index = chapters.length + 1;
        chapters.add(
          ComicChapter(
            id: cid,
            index: index,
            title: prefix + (title.isEmpty ? '第 $index 话' : title),
            webUrl: link,
            locked:
                row['canRead'] != true ||
                _yes(row['is_fee']) ||
                _yes(row['is_lock']),
          ),
        );
      }
    }
    if (!chapters.any((e) => !e.locked)) {
      throw const SourceException('再漫画没有可读的公开章节');
    }
    return ComicDetail(
      sid: SourceId(key, id),
      title: mangaString(work['title']),
      author: _tags(work['authors']).join(' / '),
      tags: _tags(work['types']),
      description: mangaString(work['description']),
      webUrl: link,
      chapters: chapters,
      coverUrl: cover(mangaString(work['cover'])),
      coverHeaders: imageHeaders,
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
    final response = await _api('comic/chapter/$id/$ep');
    final c = response is Map ? response['data'] : null;
    if (c is! Map ||
        _id(c['comic_id']) != id ||
        _id(c['chapter_id']) != ep ||
        c['canRead'] != true ||
        _yes(c['is_fee'])) {
      throw const SourceException('再漫画未返回指定的公开章节');
    }
    final count = c['picnum'];
    final hd = c['page_url_hd'];
    final pages = hd is List && hd.isNotEmpty ? hd : c['page_url'];
    if (pages is! List ||
        pages.isEmpty ||
        pages.length != count ||
        pages.toSet().length != count) {
      throw const SourceException('再漫画图片不完整，请重试');
    }
    return ChapterPlan(
      images: [
        for (var i = 0; i < pages.length; i++)
          pageImage(mangaString(pages[i]), i + 1),
      ],
    );
  }
}

String? _id(dynamic v) => mangaWorkId(v?.toString());
bool _yes(dynamic value) => value == true || value == 1 || value == '1';
List<String> _tags(dynamic tags) => tags is List
    ? [
        for (final item in tags.whereType<Map>())
          if (mangaString(item['tag_name']).isNotEmpty)
            mangaString(item['tag_name']),
      ]
    : const [];
