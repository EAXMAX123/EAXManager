import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:html/dom.dart';

import '../../net/net_transport.dart';
import '../comic_source.dart';

final _positiveId = RegExp(r'^[1-9][0-9]{0,11}$');
final _hostLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _badUrl = RegExp(r'[\s\\\x00-\x1f\x7f]');

String? mangaWorkId(String? raw) =>
    raw != null && _positiveId.hasMatch(raw) ? raw : null;

String? allowedMangaImage(String? value, Set<String> hosts) {
  if (value == null ||
      value.isEmpty ||
      value.length > 4096 ||
      _badUrl.hasMatch(value)) {
    return null;
  }
  final raw = value.startsWith('//') ? 'https:$value' : value;
  final u = Uri.tryParse(raw);
  if (u == null ||
      u.scheme != 'https' ||
      !u.hasAuthority ||
      u.host.isEmpty ||
      u.port != 443 ||
      u.authority.contains('@') ||
      u.hasFragment ||
      u.path.isEmpty ||
      !u.host.split('.').every(_hostLabel.hasMatch) ||
      !hosts.any((h) => u.host == h || u.host.endsWith('.$h'))) {
    return null;
  }
  return u.toString();
}

String mangaText(Element? el) =>
    el?.text.trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
String mangaString(dynamic v) => v is String ? v.trim() : '';
String? mangaMeta(Document doc, String property) =>
    doc.querySelector('meta[property="$property"]')?.attributes['content'];

/// Only the publisher's own HTTPS pages, public chapter catalog and image CDNs.
/// Request headers and cookies from the account-based sources never enter this client.
abstract class MangaSource extends ComicSource {
  MangaSource({this._transport = const NetTransport(), Dio? dio})
    : _injected = dio;
  NetTransport _transport;
  final Dio? _injected;
  Dio? _client;
  String get host;
  Set<String> get cdns;

  @override
  String get name => mangaSourceNames[key]!;
  @override
  String get folder => name;
  @override
  bool get needsLogin => false;
  @override
  Future<bool> ready() async => true;
  @override
  Future<bool?> setFavorite(String id, {required bool want}) async => null;
  @override
  int get imageConcurrencyOverride => 3;
  @override
  Map<String, String> get imageHeaders => {'Referer': 'https://$host/'};

  @override
  Dio get dio =>
      _injected ??
      (_client ??=
          Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 18),
                followRedirects: false,
                headers: const {
                  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36',
                  'Accept-Language': 'zh-CN,zh;q=0.9',
                },
              ),
            )
            ..httpClientAdapter = IOHttpClientAdapter(
              createHttpClient: _transport.createClient,
            ));

  void updateTransport(NetTransport t) {
    if (t.signature == _transport.signature) return;
    _transport = t;
    _client?.close(force: false);
    _client = null;
  }

  String requireId(String id) =>
      mangaWorkId(id) ?? (throw SourceException('$name 作品编号无效'));

  String cover(String? url) => allowedMangaImage(url, cdns) ?? '';

  bool validSite(Uri u) =>
      u.scheme == 'https' &&
      u.host == host &&
      u.port == 443 &&
      !u.authority.contains('@') &&
      !u.hasFragment;

  /// Follow only same-origin redirects. Reject login / advertising hops at the
  /// individual adapter by also checking the final canonical work / chapter id.
  Future<({Uri uri, String body})> request(
    Uri address, {
    bool retryTransient = false,
  }) async {
    var uri = address;
    try {
      for (var i = 0; i <= 4 && validSite(uri); i++) {
        final response = await dio.getUri<ResponseBody>(
          uri,
          options: Options(
            headers: imageHeaders,
            followRedirects: false,
            validateStatus: (s) =>
                s == 200 || const {301, 302, 303, 307, 308}.contains(s),
            responseType: ResponseType.stream,
          ),
        );
        final data = response.data;
        if (data == null) break;
        if (response.statusCode != 200) {
          await data.stream.listen(null).cancel();
          final next = response.headers.value('location');
          if (next == null || next.contains('\\')) break;
          final target = uri.resolve(next);
          if (!validSite(target) || target.host != address.host) break;
          uri = target;
          continue;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final b in data.stream) {
          if (bytes.length + b.length > 18 * 1024 * 1024) {
            throw SourceException('$name 返回的页面过大，请在原站查看');
          }
          bytes.add(b);
        }
        return (
          uri: uri,
          body: utf8.decode(bytes.takeBytes(), allowMalformed: true),
        );
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (retryTransient &&
          (e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.connectionError ||
              const {502, 503, 504}.contains(status))) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        return request(address);
      }
      if (status == 404) throw SourceException('$name 暂无此作品或章节');
      if (status == 403 || status == 429) {
        throw SourceException('$name 暂时限制访问，请稍后再试');
      }
      throw SourceException('$name 暂时无法连接，请重试或换个来源');
    } on FormatException {
      throw SourceException('$name 页面地址无效');
    }
    throw SourceException('$name 未返回有效的作品页面');
  }

  /// Parse JSON returned directly by the selected site. Some readers use
  /// different envelopes, so each adapter checks its own success flags.
  Future<Map<String, dynamic>> jsonPage(Uri address) async {
    final r = await request(address, retryTransient: true);
    if (r.uri != address) throw SourceException('$name 页面跳转，请重试');
    try {
      final obj = jsonDecode(r.body);
      if (obj is Map<String, dynamic>) return obj;
    } on FormatException {
      throw SourceException('$name 暂时未返回可读取的数据');
    }
    throw SourceException('$name 页面格式异常');
  }

  Future<Map<String, dynamic>> data(Uri address) async {
    final r = await request(address);
    try {
      final obj = jsonDecode(r.body);
      if (obj is Map<String, dynamic> && obj['code'] == 200) return obj;
    } on FormatException {
      throw SourceException('$name 搜索页暂时不可用');
    }
    throw SourceException('$name 没有返回搜索结果，请稍后再试');
  }

  void checkChapter(ComicDetail detail, ComicChapter chapter) {
    if (detail.sid.source != key ||
        detail.webOnly ||
        chapter.locked ||
        !detail.chapters.any(
          (c) => c.id == chapter.id && c.index == chapter.index && !c.locked,
        )) {
      throw SourceException('该章节请在$name原站查看');
    }
  }

  ChapterImage pageImage(String? value, int number, {double? ratio}) {
    final url = allowedMangaImage(value, cdns);
    if (url == null) throw SourceException('$name 第 $number 页图片地址异常');
    final path = Uri.parse(url).path.toLowerCase();
    final extension =
        RegExp(r'\.(jpg|jpeg|png|webp|gif)(?=[.\-]|$)')
            .allMatches(path)
            .lastOrNull
            ?.group(1) ??
        'jpg';
    return ChapterImage(
      url: url,
      fileName: '$number.$extension',
      headers: imageHeaders,
      aspectRatio: ratio,
    );
  }

  ComicSearchPage empty(int page) =>
      ComicSearchPage(items: const [], page: page);

  ComicSearchPage results(
    List<ComicItem> items,
    int total,
    int page,
    int pageSize,
  ) => ComicSearchPage(
    items: items,
    page: page,
    total: total,
    more: items.isNotEmpty && pageSize * page < total,
  );
}
