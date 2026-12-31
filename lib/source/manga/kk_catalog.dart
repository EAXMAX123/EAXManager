import 'dart:convert';

typedef KkChapter = ({String id, String title, bool free});
typedef KkCatalog = ({String id, List<KkChapter> chapters});

/// Kuaikan's server-rendered catalog stores shared scalars as function arguments.
/// This is a data parser: no JS evaluator, script loading, or evaluation of
/// expressions in the page. Only plain scalars from the two public lists matter.
class _CatalogData {
  final String body;
  final Map<String, dynamic> aliases;
  _CatalogData(this.body, this.aliases);

  static final _prefix = RegExp(r'window\.__NUXT__\s*=\s*\(function\(');
  static final _quotedOrArray = RegExp(r'"(?:[^"\\]|\\.)*"|Array\([0-9]+\)');
  static final _field = RegExp(
    r'([a-zA-Z_]\w*):("(?:[^"\\]|\\.)*"|[a-zA-Z0-9_$.-]+)',
  );
  static final _identifier = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*$');
  static const bad = FormatException('章节目录格式异常');

  factory _CatalogData.read(String html) {
    final m = _prefix.firstMatch(html);
    if (m == null) throw bad;
    final end = html.indexOf(')', m.end);
    final scriptEnd = html.indexOf('</script>', m.end);
    final limit = scriptEnd < 0 ? html.length : scriptEnd;
    if (end < 0 || end >= limit) throw bad;
    final names = html.substring(m.end, end).split(',');
    final call = html.lastIndexOf('}(', limit);
    final close = html.lastIndexOf('))', limit);
    if (call < end || close <= call + 2 || names.length > 100000) throw bad;
    final raw = html.substring(call + 2, close);
    // Array(n) is a placeholder for unrelated metadata. Never allocate it.
    final safe = raw.replaceAllMapped(
      _quotedOrArray,
      (m) => m[0]!.startsWith('"') ? m[0]! : 'null',
    );
    final args = jsonDecode('[$safe]') as List;
    if (args.length != names.length ||
        !names.every(_identifier.hasMatch) ||
        names.toSet().length != names.length) {
      throw bad;
    }
    return _CatalogData(
      html.substring(end, call),
      Map.fromIterables(names, args),
    );
  }

  dynamic scalar(String raw) {
    if (aliases.containsKey(raw)) return aliases[raw];
    if (raw == 'true' ||
        raw == 'false' ||
        raw == 'null' ||
        raw.startsWith('"')) {
      return jsonDecode(raw);
    }
    return num.tryParse(raw);
  }

  /// Parse a list of flat records at a known key. Never split quoted titles on
  /// commas, brackets, or braces. On unexpected data reject the whole catalog.
  Iterable<Map<String, dynamic>> rows(String marker, {int start = 0}) sync* {
    final index = body.indexOf(marker, start);
    if (index < 0) throw bad;
    var pos = index + marker.length;
    var count = 0;
    while (pos < body.length && body[pos] != ']') {
      if (++count > 20000 || body[pos++] != '{') throw bad;
      final values = <String, dynamic>{};
      while (pos < body.length && body[pos] != '}') {
        final m = _field.matchAsPrefix(body, pos);
        if (m == null || values.containsKey(m[1])) throw bad;
        values[m[1]!] = scalar(m[2]!);
        pos = m.end;
        if (pos >= body.length) throw bad;
        if (body[pos] == ',') {
          pos++;
        } else if (body[pos] != '}') {
          throw bad;
        }
      }
      if (++pos >= body.length) throw bad;
      yield values;
      if (body[pos] == ',') {
        pos++;
      } else if (body[pos] != ']') {
        throw bad;
      }
    }
    if (pos >= body.length) throw bad;
  }

  String objectId(String marker) {
    final i = body.indexOf(marker);
    if (i < 0) throw bad;
    final m = _field.matchAsPrefix(body, i + marker.length);
    if (m == null || m[1] != 'id') throw bad;
    final n = scalar(m[2]!);
    if (n is! int || n <= 0 || n > 999999999999) throw bad;
    return n.toString();
  }
}

bool _isPublic(Map<String, dynamic> c) =>
    c['is_free'] == true &&
    c['locked'] == false &&
    c['need_vip'] == false &&
    c['is_pay_comic'] == false &&
    c['is_vip_exclusive'] == false;

KkCatalog parseKkCatalog(String html) {
  final data = _CatalogData.read(html);
  const marker = 'topic_info:{';
  final id = data.objectId(marker);
  final seen = <int>{};
  final chapters = <KkChapter>[];
  for (final c in data.rows('comics:[', start: data.body.indexOf(marker))) {
    final number = c['id'];
    final title = c['title'];
    if (number is! int ||
        number <= 0 ||
        number > 999999999999 ||
        !seen.add(number) ||
        title is! String) {
      throw _CatalogData.bad;
    }
    chapters.add((id: number.toString(), title: title, free: _isPublic(c)));
  }
  return (id: id, chapters: chapters);
}

typedef KkPage = ({String url, double? ratio});
List<KkPage> parseKkPages(String html, String id) {
  final data = _CatalogData.read(html);
  const marker = 'comicInfo:{';
  if (data.objectId(marker) != id) throw _CatalogData.bad;
  final start = data.body.indexOf(marker);
  final end = data.body.indexOf('},nextComicInfo:', start);
  final split = data.body.indexOf('comicImages:[', start);
  final close = data.body.indexOf('],', split < 0 ? start : split);
  if (split < start || close < split || end < close) throw _CatalogData.bad;
  final flags = <String, dynamic>{};
  for (final m in _CatalogData._field.allMatches(
    data.body.substring(start, split) + data.body.substring(close + 2, end),
  )) {
    flags[m[1]!] = data.scalar(m[2]!);
  }
  if (!_isPublic(flags)) throw const FormatException('需要原站阅读');
  final pages = <KkPage>[];
  for (final image in data.rows('comicImages:[', start: start)) {
    final url = image['url'];
    final w = image['baseWidth'];
    final h = image['baseHeight'];
    if (url is! String) throw _CatalogData.bad;
    pages.add((
      url: url,
      ratio: w is num && h is num && w > 0 && h > 0 ? w / h : null,
    ));
  }
  return pages;
}

List<Map<String, dynamic>> parseKkRanking(String html) {
  final data = _CatalogData.read(html);
  final i = data.body.indexOf('topicData:{');
  if (i < 0) throw _CatalogData.bad;
  return data.rows('topics:[', start: i).toList();
}
