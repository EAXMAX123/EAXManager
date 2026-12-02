import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

/// Hitomi publishes a versioned B-tree. Only the visited nodes and the
/// matching list of gallery IDs are fetched.
class HitomiSearchIndex {
  HitomiSearchIndex(this.dio);
  final Dio dio;
  static const _root =
      'https://ltn.gold-usergeneratedcontent.net/galleriesindex/';
  static const _nodeSize = 464;
  late final Future<String> _version = _fetchVersion();

  Future<String> _fetchVersion() async {
    final res = await dio.get<String>(
      '${_root}version',
      queryParameters: {'_': DateTime.now().millisecondsSinceEpoch},
      options: Options(responseType: ResponseType.plain),
    );
    final version = res.data?.trim() ?? '';
    if (!RegExp(r'^\d+$').hasMatch(version)) {
      throw const FormatException('Hitomi 索引版本无效');
    }
    return version;
  }

  Future<ByteData> _range(String url, int offset, int length) async {
    if (offset < 0 || length < 4 || length > 40000004) {
      throw const FormatException('Hitomi 搜索索引块长度无效');
    }
    final end = offset + length - 1;
    final res = await dio.get<ResponseBody>(
      url,
      options: Options(
        headers: {
          'Range': 'bytes=$offset-$end',
          'Referer': 'https://hitomi.la/',
        },
        validateStatus: (status) => status == 206,
        receiveDataWhenStatusError: false,
        responseType: ResponseType.stream,
      ),
    );
    final stream = res.data!.stream;
    if (res.headers.value('content-range')?.split('/').first !=
        'bytes $offset-$end') {
      await stream.listen(null).cancel();
      throw const FormatException('Hitomi 返回的索引范围不匹配');
    }
    final data = Uint8List(length);
    var cursor = 0;
    await for (final chunk in stream) {
      if (cursor + chunk.length > length) {
        throw const FormatException('Hitomi 索引响应过长');
      }
      data.setRange(cursor, cursor + chunk.length, chunk);
      cursor += chunk.length;
    }
    if (cursor != length) throw const FormatException('Hitomi 索引响应不完整');
    return ByteData.sublistView(data);
  }

  Future<List<int>> search(String term) async {
    final normalized = term.trim().toLowerCase().replaceAll('_', ' ');
    if (normalized.isEmpty) return [];
    final key = ByteData.sublistView(
      Uint8List.fromList(sha256.convert(utf8.encode(normalized)).bytes),
    ).getUint32(0);
    final base = '${_root}galleries.${await _version}';
    final seen = <int>{};
    var address = 0;
    while (seen.add(address) && seen.length <= 32) {
      final node = await _range('$base.index', address, _nodeSize);
      final count = node.getUint32(0);
      if (count > 16) throw const FormatException('Hitomi 索引节点条目过多');
      var cursor = 4;
      var slot = count;
      var matched = false;
      for (var i = 0; i < count; i++) {
        if (node.getUint32(cursor) != 4) {
          throw const FormatException('Hitomi 搜索键长度无效');
        }
        final value = node.getUint32(cursor + 4);
        cursor += 8;
        if (slot == count && key <= value) {
          slot = i;
          matched = key == value;
        }
      }
      if (node.getUint32(cursor) != count) {
        throw const FormatException('Hitomi 索引条目不完整');
      }
      cursor += 4;
      if (matched) {
        final entry = cursor + slot * 12;
        final data = await _range(
          '$base.data',
          node.getUint64(entry),
          node.getUint32(entry + 8),
        );
        final size = data.getUint32(0);
        if (data.lengthInBytes != 4 + size * 4) {
          throw const FormatException('Hitomi 结果数量不匹配');
        }
        return List.generate(
          size,
          (i) => data.getUint32(4 + 4 * i),
          growable: false,
        );
      }
      address = node.getUint64(cursor + count * 12 + slot * 8);
      if (address == 0) return [];
    }
    throw const FormatException('Hitomi 搜索索引循环');
  }
}
