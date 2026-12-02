import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../../net/net_transport.dart';
import '../comic_source.dart';
import 'hitomi_search_index.dart';

const _domain = 'gold-usergeneratedcontent.net';
const _base = 'https://ltn.$_domain';
const _home = 'https://hitomi.la';

class HitomiSource extends ComicSource {
  HitomiSource({this._transport = const NetTransport(), this._client});

  NetTransport _transport;
  Dio? _client;
  final _galleries = <String, Map<String, dynamic>>{};
  static const pageSize = 16;

  @override
  String get key => 'hitomi';
  @override
  String get name => 'Hitomi';
  @override
  String get folder => 'Hitomi';
  @override
  bool get needsLogin => false;
  @override
  Future<bool> ready() async => true;
  @override
  Future<bool?> setFavorite(String id, {required bool want}) async => null;
  @override
  int get imageConcurrencyOverride => 3;
  @override
  Map<String, String> get imageHeaders => const {'Referer': '$_home/'};
  @override
  Dio get dio => _client ??=
      (Dio(
          BaseOptions(
            headers: imageHeaders,
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 25),
          ),
        )
        ..httpClientAdapter = IOHttpClientAdapter(
          createHttpClient: _transport.createClient,
        ));

  void updateTransport(NetTransport value) {
    if (_transport.signature == value.signature) return;
    _transport = value;
    _client = null;
  }

  static final _validId = RegExp(r'^[0-9]{1,10}$');
  static final _validHash = RegExp(r'^[a-f0-9]{64}$');
  static String? _id(String text) {
    if (_validId.hasMatch(text)) return text;
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host != 'hitomi.la') return null;
    return RegExp(r'(?:-|/)(\d+)\.html$').firstMatch(uri.path)?.group(1);
  }

  Future<Map<String, dynamic>> _gallery(String id) async {
    final cached = _galleries[id];
    if (cached != null) return cached;
    if (!_validId.hasMatch(id)) throw const SourceException('Hitomi 作品编号无效');
    final res = await dio.get<String>(
      '$_base/galleries/$id.js',
      options: Options(responseType: ResponseType.plain),
    );
    final raw = (res.data ?? '').trim();
    final match = RegExp(r'^(?:var\s+)?galleryinfo\s*=\s*').firstMatch(raw);
    if (match == null) throw const SourceException('Hitomi 作品资料格式已变化');
    final json = jsonDecode(
      raw.substring(match.end).replaceFirst(RegExp(r';$'), ''),
    );
    if (json is! Map<String, dynamic> || json['id'].toString() != id) {
      throw const SourceException('Hitomi 作品资料不完整');
    }
    if (_galleries.length >= 48) _galleries.remove(_galleries.keys.first);
    _galleries[id] = json;
    return json;
  }

  static Iterable<Map> _maps(dynamic input) =>
      input is List ? input.whereType<Map>() : const [];
  static String _labels(dynamic values, String key) =>
      _maps(values).map((v) => v[key]).whereType<String>().join('、');
  static String _hash(Map file) {
    final hash = file['hash'];
    if (hash is! String || !_validHash.hasMatch(hash)) {
      throw const SourceException('Hitomi 图片记录无效');
    }
    return hash;
  }

  ComicItem _item(Map<String, dynamic> data) {
    final first = _maps(data['files']).firstOrNull;
    final h = first == null ? '' : _hash(first);
    return ComicItem(
      sid: SourceId(key, data['id'].toString()),
      title: data['title']?.toString() ?? '',
      author: _labels(data['artists'], 'artist'),
      subtitle: data['language_localname']?.toString() ?? '',
      mediaKind: data['type'] == 'anime'
          ? ComicMediaKind.video
          : ComicMediaKind.image,
      coverHeaders: imageHeaders,
      coverUrl: h.isEmpty
          ? ''
          : 'https://atn.$_domain/webpsmalltn/${h.substring(63)}/${h.substring(61, 63)}/$h.webp',
    );
  }

  Future<List<int>> _category(String area, String term) async {
    final path = '$_base/n/$area/${Uri.encodeComponent(term)}-all.nozomi';
    try {
      final response = await dio.get<List<int>>(
        path,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = Uint8List.fromList(response.data ?? []);
      if (bytes.length % 4 != 0) throw const SourceException('Hitomi 分类索引不完整');
      final data = ByteData.sublistView(bytes);
      return [for (var i = 0; i < bytes.length; i += 4) data.getUint32(i)];
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return [];
      rethrow;
    }
  }

  @override
  Future<ComicSearchPage> search(
    String keyword, {
    SearchMode mode = SearchMode.site,
    int page = 1,
  }) async {
    final term = keyword.trim().toLowerCase();
    if (page < 1 || term.isEmpty) {
      return ComicSearchPage(items: const [], page: page);
    }
    final direct = mode == SearchMode.site || mode == SearchMode.work
        ? _id(term)
        : null;
    List<int> ids;
    if (direct != null) {
      ids = [int.parse(direct)];
    } else {
      final area = switch (mode) {
        SearchMode.author => 'artist',
        SearchMode.actor => 'character',
        SearchMode.tag => 'tag',
        _ => null,
      };
      if (area != null) {
        if (mode == SearchMode.tag && !term.contains(':')) {
          final lists = await Future.wait([
            for (final prefix in ['', 'female:', 'male:'])
              _category(area, '$prefix$term'),
          ]);
          ids = lists.expand((list) => list).toSet().toList()
            ..sort((a, b) => b.compareTo(a));
        } else {
          ids = await _category(area, term);
        }
      } else {
        final index = HitomiSearchIndex(dio);
        final words = term.split(RegExp(r'\s+')).toSet();
        ids = await index.search(words.first);
        for (final word in words.skip(1)) {
          if (ids.isEmpty) break;
          final matches = (await index.search(word)).toSet();
          ids = ids.where(matches.contains).toList();
        }
      }
    }
    final start = (page - 1) * pageSize;
    final items = <ComicItem>[];
    final end = math.min(start + pageSize, ids.length);
    for (var i = start; i < end; i += 4) {
      final batch = await Future.wait(
        ids.sublist(i, math.min(i + 4, end)).map((id) async {
          try {
            return _item(await _gallery('$id'));
          } on DioException catch (e) {
            if (e.response?.statusCode == 404) return null;
            rethrow;
          }
        }),
      );
      items.addAll(batch.whereType<ComicItem>());
    }
    return ComicSearchPage(items: items, total: ids.length, page: page);
  }

  @override
  Future<ComicDetail> detail(String id) async {
    final data = await _gallery(id);
    final item = _item(data);
    return ComicDetail(
      sid: item.sid,
      title: item.title,
      author: item.author,
      coverUrl: item.coverUrl,
      coverHeaders: imageHeaders,
      mediaKind: item.mediaKind,
      webUrl: '$_home/reader/$id.html',
      chapters: [ComicChapter(id: id, title: '正文', index: 1)],
      tags: _maps(data['tags'])
          .map((v) => v['tag'])
          .whereType<String>()
          .toList(),
      meta: [
        MapEntry('页数', '${_maps(data['files']).length}'),
        MapEntry('语言', item.subtitle),
      ],
    );
  }

  @override
  Future<ChapterPlan> chapterPlan(
    ComicDetail detail,
    ComicChapter chapter,
  ) async {
    if (detail.mediaKind.isVideo) throw const SourceException('Hitomi 视频不支持下载');
    final files = _maps((await _gallery(detail.sid.id))['files']).toList();
    if (files.isEmpty) throw const SourceException('Hitomi 作品未返回图片清单');
    final script = await dio.get<String>(
      '$_base/gg.js',
      queryParameters: {'_': DateTime.now().millisecondsSinceEpoch},
      options: Options(responseType: ResponseType.plain),
    );
    final routing = HitomiImageRouting.parse(script.data ?? '');
    return ChapterPlan(
      images: [for (final f in files) routing.image(_hash(f), imageHeaders)],
    );
  }
}

/// 只读取 CDN 公布的分片表和路径版本。
class HitomiImageRouting {
  HitomiImageRouting(this.prefix, this.normal, this.alternate, this.cases);
  final String prefix;
  final int normal, alternate;
  final Set<int> cases;
  factory HitomiImageRouting.parse(String script) {
    final prefix = RegExp("b:\\s*'(\\d+/)'").firstMatch(script)?.group(1);
    final normal = RegExp(r'var\s+o\s*=\s*([01]);')
        .firstMatch(script)
        ?.group(1);
    final alternate = RegExp(r'o\s*=\s*([01]);\s*break;')
        .firstMatch(script)
        ?.group(1);
    final cases = RegExp(r'case\s+(\d+)\s*:')
        .allMatches(script)
        .map((m) => int.parse(m[1]!))
        .toSet();
    if (prefix == null ||
        normal == null ||
        alternate == null ||
        cases.isEmpty) {
      throw const SourceException('Hitomi 图片线路格式已变化');
    }
    return HitomiImageRouting(
      prefix,
      int.parse(normal),
      int.parse(alternate),
      cases,
    );
  }
  ChapterImage image(String hash, Map<String, String> headers) {
    final shard = int.parse(
      hash.substring(63) + hash.substring(61, 63),
      radix: 16,
    );
    final server = 1 + (cases.contains(shard) ? alternate : normal);
    return ChapterImage(
      url: 'https://w$server.$_domain/$prefix$shard/$hash.webp',
      fileName: '$hash.webp',
      headers: headers,
    );
  }
}
