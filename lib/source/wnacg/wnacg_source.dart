import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../../net/net_transport.dart';
import '../comic_source.dart';

/// WNACG 公开图集。站点页面结构参考 HentaiPark 的 AGPL-3.0 适配器：
/// https://github.com/twobirdsfly/Hentai-Park/blob/v0.15.6/assets/sources/wnacg.js
class WnacgSource extends ComicSource {
  WnacgSource({this._transport = const NetTransport(), Dio? dio})
    : _injectedDio = dio;

  static const _sites = ['www.wnacg.com', 'www.wn001.cfd'];
  static const _linkHosts = {
    ..._sites,
    'wnacg.com',
    'wn001.cfd',
    'www.wnacg.ru',
    'wnacg.ru',
    'www.wn002.cfd',
    'wn002.cfd',
    'www.wn10.cfd',
    'wn10.cfd',
  };
  static const _redirectCodes = {301, 302, 303, 307, 308};
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36';
  static final _imageHost = RegExp(r'^img[0-9]{0,2}\.(qy0\.ru|wnimg2\.cfd)$');
  static final _fileSuffix = RegExp(
    r'\.(webp|png|gif|jpe?g)$',
    caseSensitive: false,
  );
  static final _id = RegExp(r'^[0-9]{1,9}$');
  static final _idInput = RegExp(
    r'^(?:(?:WNACG|WN)\s*[-_:：#]?\s*)?([0-9]{1,9})$',
    caseSensitive: false,
  );
  static final _albumPath = RegExp(
    r'^/photos-(?:index|item|slide|list)-(?:page-[0-9]+-)?aid-'
    r'([0-9]{1,9})(?:-sid-[0-9]+)?(?:-page-[0-9]+)?\.html$',
  );
  static final _pagePath = RegExp(r'-page-([0-9]+)(?:-|\.html$)');
  static final _readerData = RegExp(r'\bmReader\.initData\s*\(\s*\{');
  static final _jsonTokens = RegExp(r'"(?:[^"\\]|\\.)*"|,\s*(?=[}\]])');

  NetTransport _transport;
  final Dio? _injectedDio;
  Dio? _dio;
  String _preferred = _sites.first;
  final _searchCursors = <(String, SearchMode, int), (String, String)>{};

  @override
  String get key => 'wnacg';
  @override
  String get name => '绅士漫画';
  @override
  String get folder => '绅士漫画';
  @override
  bool get needsLogin => false;
  @override
  Future<bool> ready() async => true;
  @override
  Future<bool?> setFavorite(String id, {required bool want}) async => null;
  @override
  Map<String, String> get imageHeaders => _headers(_preferred);

  @override
  Dio get dio => _injectedDio ?? (_dio ??= _createClient());

  Dio _createClient() =>
      Dio(
          BaseOptions(
            followRedirects: false,
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 20),
            headers: const {'User-Agent': _userAgent},
          ),
        )
        ..httpClientAdapter = IOHttpClientAdapter(
          createHttpClient: _transport.createClient,
        );

  void updateTransport(NetTransport transport) {
    if (transport.signature == _transport.signature) return;
    _transport = transport;
    _dio = null;
    _preferred = _sites.first;
    _searchCursors.clear();
  }

  static bool _plainHttps(Uri url) =>
      url.scheme == 'https' &&
      url.host.isNotEmpty &&
      !url.authority.contains('@') &&
      !url.hasPort &&
      !url.hasFragment;

  /// 解析数字、WNACG 编号或站点链接。实际请求始终使用已验证的内置线路。
  static String? parseWorkId(String raw) {
    final text = raw.trim();
    final number = _idInput.firstMatch(text)?.group(1);
    if (number != null) return number;
    final url = Uri.tryParse(text)?.removeFragment();
    if (url == null || !_plainHttps(url) || !_linkHosts.contains(url.host)) {
      return null;
    }
    return _albumPath.firstMatch(url.path)?.group(1);
  }

  static Map<String, String> _headers(String host) => {
    'Referer': 'https://$host/',
  };

  static String _text(dom.Element? element) =>
      (element?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

  static Uri? _siteLink(Uri base, String? value) {
    if (value == null) return null;
    final relative = Uri.tryParse(value);
    if (relative == null) return null;
    final uri = base.resolveUri(relative);
    return _plainHttps(uri) && _linkHosts.contains(uri.host) ? uri : null;
  }

  static String _imageUrl(Uri base, String? value) {
    if (value == null || value.trim().isEmpty) return '';
    final relative = Uri.tryParse(value.trim());
    if (relative == null) return '';
    final resolved = base.resolveUri(relative);
    final url = resolved.scheme == 'http' && !resolved.hasPort
        ? resolved.replace(scheme: 'https')
        : resolved;
    return _plainHttps(url) &&
            (_sites.contains(url.host) || _imageHost.hasMatch(url.host))
        ? url.toString()
        : '';
  }

  static String _cover(Uri base, dom.Element? image) => _imageUrl(
    base,
    image?.attributes['data-original'] ?? image?.attributes['src'],
  );

  static bool _isSearchPath(String path) =>
      path == '/search/' || path == '/search/index.php';

  // HTML 只处理合法线路内的已知路径跳转，图片客户端禁止重定向。
  Future<(String, Uri)> _read(Uri url) async {
    for (var count = 0; count < 4; count++) {
      final response = await dio.get<String>(
        url.toString(),
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
          headers: {'User-Agent': _userAgent, ..._headers(url.host)},
          validateStatus: (status) =>
              status == 200 || _redirectCodes.contains(status),
        ),
      );
      if (response.statusCode == 200) return (response.data ?? '', url);
      final next = _siteLink(url, response.headers.value('location'));
      if (next == null ||
          !_sites.contains(next.host) ||
          (next.path != url.path &&
              !(_isSearchPath(next.path) && _isSearchPath(url.path)))) {
        break;
      }
      url = next;
    }
    throw const SourceException('绅士漫画返回了无效跳转');
  }

  Future<T> _request<T>(
    Uri path,
    T Function(String body, Uri url) parse, {
    String? preferredHost,
    (String, String)? cursor,
  }) async {
    SourceException? invalidPage;
    final indicatedHost = cursor?.$1 ?? preferredHost;
    for (final host in {
      if (indicatedHost != null && _sites.contains(indicatedHost))
        indicatedHost,
      _preferred,
      ..._sites,
    }) {
      final target = path.replace(
        scheme: 'https',
        host: host,
        queryParameters: cursor != null && cursor.$1 == host
            ? {...path.queryParameters, 'c': cursor.$2}
            : null,
      );
      try {
        final (body, url) = await _read(target);
        final result = parse(body, url);
        _preferred = url.host;
        return result;
      } on DioException catch (error) {
        if (error.response?.statusCode == 404) {
          invalidPage ??= const SourceException('绅士漫画内容不存在或已下架');
        }
      } on SourceException catch (error) {
        invalidPage = error;
      } on FormatException {
        invalidPage = const SourceException('绅士漫画返回了无法解析的内容');
      }
    }
    throw invalidPage ?? const SourceException('绅士漫画线路暂时无法连接');
  }

  static Uri? _nextPage(
    dom.Document doc,
    Uri base,
    int page,
    bool Function(Uri) accepts,
  ) {
    for (final anchor in doc.querySelectorAll('.paginator a[href]')) {
      final link = _siteLink(base, anchor.attributes['href']);
      if (link == null || !accepts(link)) continue;
      final number = int.tryParse(
        _pagePath.firstMatch(link.path)?.group(1) ??
            link.queryParameters['p'] ??
            link.queryParameters['page'] ??
            '',
      );
      if (number == page + 1) return link;
    }
    return null;
  }

  static Uri _searchPath(String term, SearchMode mode, int page) {
    final tag = term.toLowerCase().startsWith('tag:')
        ? term.substring(4).trim()
        : mode == SearchMode.tag
        ? term
        : null;
    if (tag != null) {
      final value = tag.replaceFirstMapped(RegExp(r'^"(.*)"$'), (m) => m[1]!);
      return Uri(pathSegments: ['', 'albums-index-page-$page-tag-$value.html']);
    }
    if (term.isEmpty) {
      return Uri(
        path: page == 1 ? '/albums.html' : '/albums-index-page-$page.html',
      );
    }
    return Uri(
      path: '/search/',
      queryParameters: {
        'q': term,
        'f': '_all',
        's': 'create_time_DESC',
        'syn': 'yes',
        'p': '$page',
      },
    );
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    if (page < 1) return ComicSearchPage(items: const [], page: page);
    final term = keyword.trim();
    final id = mode == SearchMode.site || mode == SearchMode.work
        ? parseWorkId(term)
        : null;
    if (id != null) {
      if (page != 1) return ComicSearchPage(items: const [], page: page);
      final work = await detail(id);
      return ComicSearchPage(
        items: [
          ComicItem(
            sid: work.sid,
            title: work.title,
            author: work.author,
            coverUrl: work.coverUrl,
            coverHeaders: work.coverHeaders,
          ),
        ],
        page: page,
        total: 1,
      );
    }
    if (term.toLowerCase() == 'tag:' ||
        (mode == SearchMode.tag && term.isEmpty)) {
      return ComicSearchPage(items: const [], page: page);
    }

    final path = _searchPath(term, mode, page);
    final (result, next, responder) = await _request(path, (body, base) {
      final doc = html.parse(body);
      final cards = doc.querySelectorAll('.gallary_item');
      if (cards.isEmpty &&
          doc.querySelector('.gallary_wrap, .sr_compact') == null) {
        throw const SourceException('绅士漫画搜索结果格式已变化');
      }
      final seen = <String>{};
      final items = <ComicItem>[];
      for (final card in cards) {
        final anchor = card.querySelector('.title a[href]');
        final link = _siteLink(base, anchor?.attributes['href']);
        final workId = _albumPath.firstMatch(link?.path ?? '')?.group(1);
        final title = _text(anchor);
        if (workId == null || title.isEmpty || !seen.add(workId)) continue;
        items.add(
          ComicItem(
            sid: SourceId(key, workId),
            title: title,
            coverUrl: _cover(base, card.querySelector('.pic_box img')),
            coverHeaders: _headers(base.host),
            subtitle: _text(card.querySelector('.info_col')),
          ),
        );
      }
      final next = items.isEmpty
          ? null
          : _nextPage(
              doc,
              base,
              page,
              (url) => _isSearchPath(base.path)
                  ? _isSearchPath(url.path)
                  : url.path.startsWith('/albums-index-'),
            );
      final total = page * items.length + (next == null ? 0 : 1);
      return (
        ComicSearchPage(items: items, total: total, page: page),
        next,
        base.host,
      );
    }, cursor: _searchCursors[(term, mode, page)]);

    if (_isSearchPath(path.path) && next != null) {
      final value = next.queryParameters['c'];
      if (value != null && value.isNotEmpty && value.length <= 2048) {
        if (_searchCursors.length >= 64) {
          _searchCursors.remove(_searchCursors.keys.first);
        }
        // c 属于返回它的线路，切换线路时重新按页码查询。
        _searchCursors[(term, mode, page + 1)] = (responder, value);
      }
    }
    return result;
  }

  static Uri _detailPath(String id) => Uri(
    path: '/photos-index-aid-$id.html',
    queryParameters: const {'order': 'asc', 'mode': 'list'},
  );

  Future<(dom.Document, Uri)> _detailPage(String id, Uri path) =>
      _request(path, (body, base) {
        final doc = html.parse(body);
        final identity = RegExp(
          r'\bWNACG\s*' + id + r'(?![0-9])',
          caseSensitive: false,
        );
        if (_text(doc.querySelector('.userwrap h2')).isEmpty ||
            !doc
                .querySelectorAll('.uwconn label')
                .any((label) => identity.hasMatch(_text(label)))) {
          throw const SourceException('绅士漫画作品不存在或线路返回了其他作品');
        }
        return (doc, base);
      });

  @override
  Future<ComicDetail> detail(String id) async {
    final workId = parseWorkId(id);
    if (workId == null) throw const SourceException('绅士漫画作品编号无效');
    final (doc, base) = await _detailPage(workId, _detailPath(workId));
    final info = _text(doc.querySelector('.uwconn'));
    final chapters = doc.querySelector('#sr_pub') == null
        ? [ComicChapter(id: workId, title: '正文', index: 1)]
        : await _collection(workId, doc, base, info);
    final pages = RegExp(r'[頁页][數数]\s*[：:]\s*([0-9]+)')
        .firstMatch(info)
        ?.group(1);
    return ComicDetail(
      sid: SourceId(key, workId),
      title: _text(doc.querySelector('.userwrap h2')),
      description: _text(doc.querySelector('.uwconn p'))
          .replaceFirst(RegExp(r'^[簡简]介\s*[：:]\s*'), ''),
      coverUrl: _cover(base, doc.querySelector('.uwthumb img')),
      coverHeaders: _headers(base.host),
      tags: doc
          .querySelectorAll('.addtags a.tagshow')
          .map(_text)
          .where((tag) => tag.isNotEmpty)
          .toSet()
          .toList(),
      chapters: chapters,
      meta: [if (pages != null) MapEntry('页数', pages)],
      webUrl: base.resolve('/photos-index-aid-$workId.html').toString(),
    );
  }

  Future<List<ComicChapter>> _collection(
    String workId,
    dom.Document doc,
    Uri base,
    String info,
  ) async {
    final chapters = <String, ComicChapter>{};
    final count = int.tryParse(
      RegExp(r'章[節节]\s*[：:]\s*([0-9]+)').firstMatch(info)?.group(1) ?? '',
    );
    for (var page = 1; page <= 100; page++) {
      final before = chapters.length;
      for (final anchor in doc.querySelectorAll('a[data-chid]')) {
        final id = anchor.attributes['data-chid'] ?? '';
        if (!_id.hasMatch(id) || chapters.containsKey(id)) continue;
        final index = chapters.length + 1;
        final title = _text(anchor);
        chapters[id] = ComicChapter(
          id: id,
          title: title.isEmpty ? '第 $index 话' : title,
          index: index,
        );
      }
      if (chapters.length == before) break;
      final next = _nextPage(
        doc,
        base,
        page,
        (url) =>
            url.path.startsWith('/photos-index-') &&
            _albumPath.firstMatch(url.path)?.group(1) == workId,
      );
      if (next == null) {
        if (count == null || count == chapters.length) {
          return chapters.values.toList();
        }
        break;
      }
      if (page == 100) break;
      final path = Uri(
        path: next.path,
        queryParameters: {
          if (next.queryParameters['p'] == '${page + 1}') 'p': '${page + 1}',
          if (next.queryParameters['page'] == '${page + 1}')
            'page': '${page + 1}',
          'order': 'asc',
          'mode': 'list',
        },
      );
      (doc, base) = await _detailPage(workId, path);
    }
    throw const SourceException('绅士漫画合集章节清单不完整');
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    final id = chapter.id;
    if (!_id.hasMatch(id)) {
      throw const SourceException('绅士漫画章节编号无效');
    }
    final detailHost = Uri.tryParse(detail.webUrl)?.host;
    return _request(Uri(path: '/photos-item-aid-$id.html'), (body, base) {
      final data = _readPageData(body);
      final urls = data is Map ? data['page_url'] : null;
      if (urls is! List || urls.isEmpty) {
        throw const SourceException('绅士漫画未返回章节图片清单');
      }
      final images = <ChapterImage>[];
      for (final raw in urls) {
        final url = raw is String ? _imageUrl(base, raw) : '';
        final suffix = url.isEmpty
            ? null
            : _fileSuffix.firstMatch(Uri.parse(url).path)?.group(0);
        if (suffix == null) {
          throw const SourceException('绅士漫画返回了无效的章节图片地址');
        }
        images.add(
          ChapterImage(
            url: url,
            fileName: '${images.length + 1}${suffix.toLowerCase()}',
            headers: _headers(base.host),
          ),
        );
      }
      return ChapterPlan(images: images);
    }, preferredHost: _sites.contains(detailHost) ? detailHost : null);
  }

  // 只提取阅读器的 JSON 对象，处理字符串外的结尾逗号。
  static Object? _readPageData(String body) {
    final match = _readerData.firstMatch(body);
    if (match == null) throw const FormatException('Missing reader data');
    final start = match.end - 1;
    var depth = 0;
    var quoted = false;
    var escaped = false;
    for (var i = start; i < body.length; i++) {
      final char = body.codeUnitAt(i);
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (char == 92) {
          escaped = true;
        } else if (char == 34) {
          quoted = false;
        }
      } else if (char == 34) {
        quoted = true;
      } else if (char == 123) {
        depth++;
      } else if (char == 125 && --depth == 0) {
        final json = body
            .substring(start, i + 1)
            .replaceAllMapped(
              _jsonTokens,
              (token) => token[0]!.startsWith('"') ? token[0]! : '',
            );
        return jsonDecode(json);
      }
    }
    throw const FormatException('Incomplete reader data');
  }
}
