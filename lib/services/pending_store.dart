import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A captured notification that no template ruled on, waiting for the user to
/// decide 记账 or 忽略.
class PendingNotification {
  final String id;
  final String package;
  final String title;
  final String text;
  final int time;

  const PendingNotification({
    required this.id,
    required this.package,
    required this.title,
    required this.text,
    required this.time,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'package': package,
        'title': title,
        'text': text,
        'time': time,
      };

  factory PendingNotification.fromJson(Map<String, dynamic> j) =>
      PendingNotification(
        id: (j['id'] ?? '').toString(),
        package: (j['package'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        text: (j['text'] ?? '').toString(),
        time: (j['time'] as num?)?.toInt() ?? 0,
      );
}

/// Queue of notifications the user still has to classify.
class PendingStore {
  PendingStore._();

  static const _key = 'pending_notifications';
  static const _max = 60;

  static Future<List<PendingNotification>> getAll() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) =>
              PendingNotification.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> add(PendingNotification p) async {
    final all = await getAll();
    // De-dupe by package + text + minute.
    final dup = all.any((e) =>
        e.package == p.package &&
        e.text == p.text &&
        (e.time - p.time).abs() < 60000);
    if (dup) return;
    all.insert(0, p);
    final trimmed = all.take(_max).toList();
    await _save(trimmed);
  }

  static Future<void> remove(String id) async {
    final all = await getAll();
    all.removeWhere((e) => e.id == id);
    await _save(all);
  }

  static Future<void> clear() async => _save([]);

  static Future<int> count() async => (await getAll()).length;

  static Future<void> _save(List<PendingNotification> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }
}
