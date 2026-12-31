import 'package:shared_preferences/shared_preferences.dart';

/// 保存用户在发现页提交的最近搜索关键词。
class SearchHistoryStore {
  const SearchHistoryStore({this.key = storageKey});
  final String key;
  static const storageKey = 'search_history';
  static const maxEntries = 6;

  Future<List<String>> read() async {
    final prefs = await SharedPreferences.getInstance();
    return List<String>.of(prefs.getStringList(key) ?? const <String>[]);
  }

  /// 将关键词移到顶部，去重后保留最近 [maxEntries] 条。
  Future<List<String>> add(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return read();
    final prefs = await SharedPreferences.getInstance();
    final current = List<String>.of(
      prefs.getStringList(key) ?? const <String>[],
    );
    final next = <String>[
      trimmed,
      ...current.where((e) => e != trimmed).take(maxEntries - 1),
    ];
    await prefs.setStringList(key, next);
    return next;
  }

  /// 删除单条历史记录，保留其余顺序。
  Future<List<String>> remove(String query) async {
    final prefs = await SharedPreferences.getInstance();
    final current = List<String>.of(
      prefs.getStringList(key) ?? const <String>[],
    );
    final next = current.where((e) => e != query).toList(growable: false);
    await prefs.setStringList(key, next);
    return next;
  }
}
