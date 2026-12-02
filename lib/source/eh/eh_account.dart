import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'eh_account_model.dart';

export 'eh_account_model.dart';

class EhAccountStore {
  EhAccountStore._();

  static const String _key = 'eh_account';

  static Future<EhAccount?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) return EhAccount.fromJson(json);
    } on FormatException {
      // 数据损坏时当作未登录
    }
    return null;
  }

  static Future<void> save(EhAccount account) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(account.toJson()));
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
