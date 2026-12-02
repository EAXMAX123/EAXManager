/// 以图搜图的编排
///
/// 合并各条识图线路的结果。整图匹配不足时，再用有限的局部候选补搜。
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../../net/net_transport.dart';
import '../comic_source.dart';
import '../eh/eh_client.dart';
import 'google_lens_client.dart';
import 'image_prep.dart';
import 'image_search_models.dart';
import 'iqdb_client.dart';
import 'saucenao_client.dart';

/// 进度回调：给界面显示「正在搜什么」
typedef ImageSearchProgress = void Function(String stage);

class ImageSearchService {
  ImageSearchService({
    required NetTransport transport,
    String sauceNaoKey = '',
    this.enableSauceNao = true,
    this.enableIqdb = true,
    this.enableEh = false,
    this.enableLens = false,
    this.recognizeText,
  }) : _transport = transport,
       _key = sauceNaoKey,
       _sauceNao = SauceNaoClient(transport: transport, apiKey: sauceNaoKey);

  NetTransport _transport;

  String _key;

  bool enableSauceNao;
  bool enableIqdb;
  final bool enableEh;
  final bool enableLens;
  final Future<List<String>> Function(Uint8List jpeg)? recognizeText;

  SauceNaoClient _sauceNao;

  IqdbClient? _iqdb;

  GoogleLensClient? _lens;

  NetTransport get transport => _transport;

  /// 换代理 / 换线路之后要重建客户端
  ///
  /// 这几个客户端都在构造时就把 transport 存下来了，只改字段是没用的 ——
  /// 那样用户改完代理，识图仍然走旧配置，而且不会有任何报错。
  set transport(NetTransport value) {
    if (value.signature == _transport.signature) return;
    _transport = value;
    _sauceNao = SauceNaoClient(transport: value, apiKey: _key);
    _iqdb = null;
    _lens = null;
  }

  IqdbClient get iqdb => _iqdb ??= IqdbClient(transport: _transport);

  GoogleLensClient get lens =>
      _lens ??= GoogleLensClient(transport: _transport);

  /// 两次 SauceNAO 请求之间至少隔这么久
  ///
  /// 匿名限速是「每 30 秒 3 次」，理论上要隔 10 秒才绝对安全。但绝大多数
  /// 情况只发一两次请求，隔 10 秒纯粹是浪费时间，所以这里只做基本间隔，
  /// 真被限速了再按服务器给的提示等。
  static const Duration _minGap = Duration(milliseconds: 1200);

  DateTime _lastSauceNao = DateTime.fromMillisecondsSinceEpoch(0);
  final _anonymousRequests = <DateTime>[];
  DateTime _lastEhSearch = DateTime.fromMillisecondsSinceEpoch(0);

  /// 改了 key 之后重新配置
  void configure({
    String? sauceNaoKey,
    bool? enableSauceNao,
    bool? enableIqdb,
  }) {
    if (sauceNaoKey != null) {
      _key = sauceNaoKey;
      _sauceNao.apiKey = sauceNaoKey;
    }
    if (enableSauceNao != null) this.enableSauceNao = enableSauceNao;
    if (enableIqdb != null) this.enableIqdb = enableIqdb;
  }

  /// 把图片传给 Google Lens，返回结果页地址
  ///
  /// 只有上传这一步在这里做，结果的解析在浏览器里进行（见 GoogleLensClient 的说明）。
  Future<String> lensUrl(Uint8List jpeg, {String filename = 'image.jpg'}) =>
      lens.resultUrl(jpeg, filename: filename);

  /// 识图主流程
  ///
  /// [segmentRetry] 打开时，整图认不出来会把图片切成上中下三段再各搜一次。
  /// [threshold] 是「够可信」的相似度门槛，低于它就认为还需要再试。
  Future<ImageSearchReport> search(
    Uint8List raw, {
    bool segmentRetry = true,
    double threshold = 60,
    ImageSearchProgress? onProgress,
  }) async {
    final attempts = <ImageSearchAttempt>[];
    final eh = enableEh ? EhClient(transport: _transport) : null;
    final collected = <ImageMatch>[];
    var lensResult = '';
    var text = <String>[];

    onProgress?.call('正在准备图片并检查原图出处…');
    final exactLookup = eh == null
        ? Future<List<ComicItem>>.value(const [])
        : _attempt(
            'E-Hentai',
            '原图指纹',
            attempts,
            () => _pacedEh(
              () => eh.findByImageHash(sha1.convert(raw).toString()),
            ),
          );
    final images = await _prepareImages(raw, segmentRetry);
    if (images == null || images.isEmpty) {
      if (eh != null) {
        collected.addAll(await _ehMatches(eh, await exactLookup, exact: true));
      }
      return ImageSearchReport(
        matches: collected,
        attempts: attempts,
        notice: collected.isNotEmpty
            ? ''
            : images == null
            ? '这张图解不开，请换一张图'
            : '图片太小，请换张清晰点的',
      );
    }

    final first = images.first;
    onProgress?.call('正在查询可用线路…');
    final results = await Future.wait([
      _queryAll(first.bytes, first.label, attempts),
      if (eh != null) _lookupEh(eh, exactLookup, first.bytes, attempts),
      if (enableLens)
        _attempt('Google Lens', first.label, attempts, () async {
          lensResult = await lensUrl(first.bytes)
              .timeout(const Duration(seconds: 14));
          return const <ImageMatch>[];
        }, usable: () => lensResult.isNotEmpty),
      if (recognizeText != null)
        _attempt('本机 OCR', first.label, attempts, () async {
          text =
              (await recognizeText!(first.bytes)
                      .timeout(const Duration(seconds: 10)))
                  .map((line) => line.trim())
                  .where((line) => line.length >= 2 && line.length <= 80)
                  .toSet()
                  .take(10)
                  .toList();
          return const <ImageMatch>[];
        }, usable: () => text.isNotEmpty),
    ]);
    collected.addAll(results.expand((items) => items));

    final visualSources = attempts
        .where(
          (attempt) =>
              attempt.ok && const ['SauceNAO', 'IQDB'].contains(attempt.engine),
        )
        .map((attempt) => attempt.engine)
        .toSet();
    if (visualSources.isNotEmpty &&
        !collected.any((m) => _reliableForRetry(m, threshold))) {
      for (final image in images.skip(1)) {
        onProgress?.call('正在查找${image.label}…');
        final extra = await _queryAll(
          image.bytes,
          image.label,
          attempts,
          only: visualSources,
        );
        collected.addAll(extra);
        if (extra.any((m) => _reliableForRetry(m, threshold))) break;
      }
    }
    if (eh != null &&
        !collected.any((m) => _reliableForRetry(m, threshold)) &&
        !attempts.any((a) => a.engine == 'E-Hentai' && !a.ok)) {
      final query = text
          .map((line) => line.replaceAll(RegExp(r'["*%~]'), ' ').trim())
          .where(
            (line) =>
                line.length >= 4 &&
                line.length <= 48 &&
                RegExp(r'[a-zA-Z\u3040-\u30ff\u3400-\u9fff]').hasMatch(line),
          )
          .firstOrNull;
      if (query != null) {
        onProgress?.call('正在用图片文字找作品…');
        final byTitle = await _attempt(
          'E-Hentai',
          '图片文字',
          attempts,
          () => _pacedEh(() async => (await eh.search('title:"$query"')).items),
        );
        collected.addAll(
          await _ehMatches(eh, byTitle, exact: false, fromText: true),
        );
      }
    }

    final merged = mergeMatches(collected);
    final failures = attempts.where((attempt) => !attempt.ok).length;
    return ImageSearchReport(
      matches: merged,
      attempts: attempts,
      lensUrl: lensResult,
      recognizedText: text,
      notice: failures == attempts.length && failures > 0
          ? '可用线路请求失败，请查看下方状态'
          : merged.isEmpty
          ? '已完成查询，暂无可核对的图像匹配'
          : '',
    );
  }

  static Future<List<ImageRegion>?> _prepareImages(Uint8List raw, bool crops) =>
      Isolate.run(() => ImagePrep.queryImages(raw, includeCrops: crops));

  Future<List<ImageMatch>> _lookupEh(
    EhClient client,
    Future<List<ComicItem>> exactLookup,
    Uint8List jpeg,
    List<ImageSearchAttempt> attempts,
  ) async {
    final exact = await exactLookup;
    if (exact.isNotEmpty) return _ehMatches(client, exact, exact: true);
    if (attempts.any((a) => a.engine == 'E-Hentai' && !a.ok)) return const [];
    final similar = await _attempt(
      'E-Hentai',
      '相似图',
      attempts,
      () => _pacedEh(() => client.findBySimilarImage(jpeg)),
    );
    return _ehMatches(client, similar, exact: false);
  }

  Future<T> _pacedEh<T>(Future<T> Function() query) async {
    const interval = Duration(seconds: 3);
    final elapsed = DateTime.now().difference(_lastEhSearch);
    if (elapsed < interval) await Future<void>.delayed(interval - elapsed);
    _lastEhSearch = DateTime.now();
    return query();
  }

  static bool _reliableForRetry(ImageMatch match, double threshold) =>
      match.exactMatch ||
      (!match.unscored &&
          match.sourceUrl.isNotEmpty &&
          match.similarity >=
              (match.engine == 'IQDB' ? threshold.clamp(90, 100) : threshold));

  Future<List<ImageMatch>> _ehMatches(
    EhClient client,
    List<ComicItem> items, {
    required bool exact,
    bool fromText = false,
  }) async {
    return Future.wait(
      items.take(8).indexed.map((entry) async {
        final (index, item) = entry;
        final id = EhClient.parseGalleryId(item.sid.id);
        if (id == null) return null;
        var author = '';
        if (index == 0) {
          try {
            final gallery = await client
                .gallery(item.sid.id)
                .timeout(const Duration(seconds: 4));
            author = gallery.tags
                .where((tag) => tag.startsWith('artist:'))
                .map((tag) => tag.substring(7))
                .join('、');
          } on Exception {
            // 详情取不到时仍保留查询返回的标题和画廊链接。
          }
        }
        return ImageMatch(
          engine: 'E-Hentai',
          index: fromText ? '文字检索' : 'EH 画廊',
          similarity: exact ? 100 : 0,
          exactMatch: exact,
          unscored: !exact,
          title: item.title,
          author: author,
          sourceUrl: client.galleryUrl(id.$1, id.$2),
          thumbnailUrl: item.coverUrl,
        );
      }),
    ).then((matches) => matches.whereType<ImageMatch>().toList());
  }

  Future<List<T>> _attempt<T>(
    String engine,
    String region,
    List<ImageSearchAttempt> attempts,
    Future<List<T>> Function() query, {
    bool Function()? usable,
  }) async {
    try {
      final results = await query().timeout(const Duration(seconds: 16));
      attempts.add(
        ImageSearchAttempt(
          engine: engine,
          region: region,
          count: usable == null ? results.length : (usable() ? 1 : 0),
        ),
      );
      return results;
    } on Exception catch (error) {
      attempts.add(
        ImageSearchAttempt(
          engine: engine,
          region: region,
          error: _message(error),
        ),
      );
      return const [];
    }
  }

  /// 同一个图块同时问两个站
  Future<List<ImageMatch>> _queryAll(
    Uint8List bytes,
    String region,
    List<ImageSearchAttempt> attempts, {
    Set<String>? only,
  }) async {
    final results = await Future.wait([
      if (enableSauceNao && (only == null || only.contains('SauceNAO')))
        _askSauceNao(bytes, region, attempts),
      if (enableIqdb && (only == null || only.contains('IQDB')))
        _askIqdb(bytes, region, attempts),
    ]);
    return [for (final list in results) ...list];
  }

  Future<List<ImageMatch>> _askSauceNao(
    Uint8List bytes,
    String region,
    List<ImageSearchAttempt> attempts,
  ) async {
    return _attempt('SauceNAO', region, attempts, () async {
      final gap = DateTime.now().difference(_lastSauceNao);
      if (gap < _minGap) await Future<void>.delayed(_minGap - gap);
      final now = DateTime.now();
      if (_key.trim().isEmpty) {
        _anonymousRequests.removeWhere(
          (time) => now.difference(time).inSeconds >= 30,
        );
        if (_anonymousRequests.length >= 3) {
          throw const SourceException('SauceNAO 已达到匿名查询频率，请稍后再试');
        }
        _anonymousRequests.add(now);
      }
      _lastSauceNao = now;
      return _sauceNao.search(bytes);
    });
  }

  Future<List<ImageMatch>> _askIqdb(
    Uint8List bytes,
    String region,
    List<ImageSearchAttempt> attempts,
  ) => _attempt('IQDB', region, attempts, () => iqdb.search(bytes));

  /// 合并两个站的结果：同一个来源页面只留相似度最高的那条
  static List<ImageMatch> mergeMatches(List<ImageMatch> items) {
    final byKey = <String, ImageMatch>{};
    for (final item in items) {
      final key = item.dedupeKey;
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = item;
        continue;
      }
      final winner =
          item.exactMatch ||
              (!existing.exactMatch && item.similarity > existing.similarity)
          ? item
          : existing;
      final other = identical(winner, item) ? existing : item;
      byKey[key] = ImageMatch(
        engine: winner.engine,
        index: winner.index,
        similarity: winner.similarity,
        title: winner.title.isEmpty ? other.title : winner.title,
        author: winner.author.isEmpty ? other.author : winner.author,
        fields: {...other.fields, ...winner.fields},
        originalImageUrl: winner.originalImageUrl.isEmpty
            ? other.originalImageUrl
            : winner.originalImageUrl,
        sourceUrl: winner.sourceUrl,
        thumbnailUrl: winner.thumbnailUrl.isEmpty
            ? other.thumbnailUrl
            : winner.thumbnailUrl,
        exactMatch: winner.exactMatch,
        unscored: winner.unscored,
      );
    }
    final out = byKey.values.toList()..sort(_compare);
    return out;
  }

  static int _compare(ImageMatch a, ImageMatch b) {
    int tier(ImageMatch match) => match.exactMatch
        ? 3
        : match.similarity >= 80 && match.title.isNotEmpty
        ? 2
        : match.unscored
        ? 1
        : 0;
    final byTier = tier(b).compareTo(tier(a));
    return byTier == 0 ? b.similarity.compareTo(a.similarity) : byTier;
  }

  static String _message(Object error) {
    if (error is TimeoutException) return '请求超时';
    if (error is DioException) return '网络请求失败';
    if (error is SourceException) return error.message;
    if (error is ImageSearchThrottled) return error.message;
    return error.toString();
  }
}
