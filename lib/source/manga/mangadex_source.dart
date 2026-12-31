import '../comic_source.dart';
import 'manga_source.dart';

final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');
final _file = RegExp(
  r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,250}\.(?:jpg|jpeg|webp|gif|png)$',
  caseSensitive: false,
);
const _languages = ['zh', 'zh-hk'];
const _ratings = ['safe', 'suggestive'];
const _invalid = SourceException('MangaDex 未返回完整的中文章节');
String _id(String id) {
  if (!_uuid.hasMatch(id)) throw const SourceException('MangaDex 编号无效');
  return id;
}

String _local(dynamic value, [dynamic alternatives]) {
  if (value is! Map) return '';
  final texts = [
    value,
    if (alternatives is List) ...alternatives.whereType<Map>(),
  ];
  for (final code in [..._languages, 'en', 'ja-ro', 'ja']) {
    for (final row in texts) {
      final title = mangaString(row[code]);
      if (title.isNotEmpty) return title;
    }
  }
  return value.values.whereType<String>().firstOrNull ?? '';
}

List<Map> _links(Map row, String type) {
  final entries = row['relationships'];
  return entries is List
      ? entries.whereType<Map>().where((e) => e['type'] == type).toList()
      : [];
}

String _names(Map row, String type) {
  final names = <String>{};
  for (final link in _links(row, type)) {
    final attrs = link['attributes'];
    if (attrs is! Map) continue;
    final name = mangaString(attrs['name']);
    if (name.isNotEmpty) names.add(name);
  }
  return names.join(' / ');
}

/// Use the public MangaDex API, with no accounts or external reader links.
class MangaDexSource extends MangaSource {
  MangaDexSource({super.transport, super.dio});
  @override
  String get key => 'mangadex';
  @override
  String get host => 'api.mangadex.org';
  @override
  Set<String> get cdns => const {'uploads.mangadex.org', 'mangadex.network'};
  @override
  int get imageConcurrencyOverride => 2;
  @override
  Map<String, String> get imageHeaders => const {
    'User-Agent': 'EAXManager/2.1 (Flutter manga reader)',
  };
  @override
  List<RankOption> get rankTimes => const [
    RankOption('followedCount', '人气榜'),
    RankOption('latestUploadedChapter', '最近更新'),
    RankOption('rating', '高分榜'),
  ];

  DateTime _next = DateTime.fromMillisecondsSinceEpoch(0);
  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, dynamic> query,
  ) async {
    final now = DateTime.now();
    if (_next.isBefore(now)) _next = now;
    final delay = _next.difference(now);
    _next = _next.add(const Duration(milliseconds: 260));
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final obj = await jsonPage(Uri.https(host, path, query));
    if (obj['result'] != 'ok') throw const SourceException('MangaDex 暂时不可用');
    return obj;
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    if (keyword.trim().isEmpty || page < 1) return empty(page);
    return _list({'title': keyword.trim()}, page);
  }

  @override
  Future<ComicSearchPage> rank({
    required String time,
    String category = '',
    int page = 1,
  }) async {
    if (!rankTimes.any((e) => e.key == time) || page < 1) return empty(page);
    return _list({'order[$time]': 'desc'}, page);
  }

  Future<ComicSearchPage> _list(Map<String, String> args, int page) async {
    const size = 20;
    final offset = (page - 1) * size;
    if (offset >= 10000) return empty(page);
    final obj = await _get('/manga', {
      ...args,
      'availableTranslatedLanguage[]': _languages,
      'includes[]': ['cover_art', 'author'],
      'contentRating[]': _ratings,
      'limit': '$size',
      'offset': '$offset',
    });
    final rows = obj['data'];
    if (rows is! List || obj['offset'] != offset || obj['total'] is! int) {
      throw _invalid;
    }
    final items = <ComicItem>[];
    for (final row in rows.whereType<Map>()) {
      final item = _item(row);
      if (item != null) items.add(item);
    }
    final total = obj['total'] as int;
    return results(items, total > 10000 ? 10000 : total, page, size);
  }

  ComicItem? _item(Map row) {
    final id = mangaString(row['id']);
    final a = row['attributes'];
    if (row['type'] != 'manga' ||
        !_uuid.hasMatch(id) ||
        a is! Map ||
        !_ratings.contains(a['contentRating'])) {
      return null;
    }
    final name = _local(a['title'], a['altTitles']);
    if (name.isEmpty) return null;
    final attrs = _links(row, 'cover_art').firstOrNull?['attributes'];
    final file = attrs is Map ? mangaString(attrs['fileName']) : '';
    return ComicItem(
      sid: SourceId(key, id),
      title: name,
      author: _names(row, 'author'),
      coverUrl: _file.hasMatch(file)
          ? 'https://uploads.mangadex.org/covers/$id/$file.256.jpg'
          : '',
      coverHeaders: imageHeaders,
      subtitle: 'MangaDex · 中文翻译',
    );
  }

  @override
  Future<ComicDetail> detail(String id) async {
    _id(id);
    final work = (await _get('/manga/$id', {
      'includes[]': ['cover_art', 'author'],
    }))['data'];
    final item = work is Map ? _item(work) : null;
    if (item == null || item.sid.id != id) throw _invalid;
    final episodes = <ComicChapter>[];
    final seen = <String>{};
    var offset = 0;
    do {
      final feed = await _get('/manga/$id/feed', {
        'translatedLanguage[]': _languages,
        'includes[]': ['scanlation_group'],
        'contentRating[]': _ratings,
        'limit': '100',
        'offset': '$offset',
        'order[chapter]': 'asc',
        'order[publishAt]': 'asc',
      });
      final rows = feed['data'];
      final total = feed['total'];
      if (rows is! List ||
          total is! int ||
          total > 10000 ||
          feed['offset'] != offset) {
        throw _invalid;
      }
      if (rows.isEmpty && offset < total) throw _invalid;
      for (final row in rows.whereType<Map>()) {
        final ep = mangaString(row['id']);
        final a = row['attributes'];
        if (row['type'] != 'chapter' ||
            !_uuid.hasMatch(ep) ||
            a is! Map ||
            !_links(row, 'manga').any((link) => link['id'] == id) ||
            !_languages.contains(a['translatedLanguage']) ||
            a['externalUrl'] != null ||
            a['isUnavailable'] != false ||
            a['pages'] is! int ||
            a['pages'] < 1 ||
            !seen.add(ep)) {
          continue;
        }
        final number = mangaString(a['chapter']);
        final title = mangaString(a['title']);
        final volume = mangaString(a['volume']);
        final group = _names(row, 'scanlation_group');
        final label = [
          if (volume.isNotEmpty) '第 $volume 卷',
          if (number.isNotEmpty) '第 $number 话' else if (title.isEmpty) '短篇',
          if (title.isNotEmpty) title,
          a['translatedLanguage'] == 'zh' ? '简中' : '繁中',
          if (group.isNotEmpty) group,
        ].join(' · ');
        episodes.add(
          ComicChapter(
            id: ep,
            index: episodes.length + 1,
            title: label,
            webUrl: 'https://mangadex.org/chapter/$ep',
            expectedPages: a['pages'],
          ),
        );
      }
      offset += rows.length;
      if (offset >= total) break;
    } while (true);
    if (episodes.isEmpty) {
      throw const SourceException('MangaDex 暂无可在应用内阅读的中文章节');
    }
    return ComicDetail(
      sid: item.sid,
      title: item.title,
      author: item.author,
      coverUrl: item.coverUrl,
      coverHeaders: imageHeaders,
      description: _local(work['attributes']['description']),
      chapters: episodes,
      webUrl: 'https://mangadex.org/title/$id',
      meta: const [MapEntry('来源', 'MangaDex · 译者见各话标题')],
    );
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    checkChapter(detail, chapter);
    _id(detail.sid.id);
    final ep = _id(chapter.id);
    final obj = await _get('/at-home/server/$ep', {'forcePort443': 'true'});
    final url = Uri.tryParse(mangaString(obj['baseUrl']));
    final info = obj['chapter'];
    if (url == null ||
        url.scheme != 'https' ||
        !url.host.endsWith('.mangadex.network') ||
        url.port != 443 ||
        url.authority.contains('@') ||
        url.hasQuery ||
        url.hasFragment ||
        (url.path.isNotEmpty && url.path != '/') ||
        info is! Map) {
      throw _invalid;
    }
    final hash = mangaString(info['hash']);
    final files = info['data'];
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(hash) ||
        files is! List ||
        files.isEmpty ||
        files.length != chapter.expectedPages ||
        files.toSet().length != files.length) {
      throw _invalid;
    }
    final images = <ChapterImage>[];
    for (final file in files) {
      if (file is! String || !_file.hasMatch(file)) throw _invalid;
      images.add(
        pageImage('${url.origin}/data/$hash/$file', images.length + 1),
      );
    }
    return ChapterPlan(images: images);
  }
}
