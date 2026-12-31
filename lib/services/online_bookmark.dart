import 'package:shared_preferences/shared_preferences.dart';

import '../source/comic_source.dart';

/// Online progress uses stable publisher chapter IDs. It never marks a book
/// downloaded, overwrites the local reader, or stores the publisher image URLs.
class OnlineBookmark {
  const OnlineBookmark(this.chapterId, this.page);
  final String chapterId;
  final int page;
  static String _key(SourceId id) => 'online_v1_${id.key}';

  static Future<OnlineBookmark?> read(SourceId id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final parts = prefs.getStringList(_key(id));
      if (parts == null || parts.length != 2) return null;
      return OnlineBookmark(parts.first, int.tryParse(parts.last) ?? 0);
    } on Exception {
      return null;
    }
  }

  Future<void> save(SourceId id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key(id), [chapterId, '$page']);
    } on Exception {
      // Browsing remains available when local preferences cannot be written.
    }
  }
}
