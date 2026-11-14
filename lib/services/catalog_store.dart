import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';

/// Runtime-editable catalog of categories / sub-categories / participants.
///
/// The built-in lists in [ExpenseCategory] stay as the seed data; everything
/// the user adds here is persisted and merged on top, so a new category shows
/// up in every expense form (new and edit) immediately.
class CatalogStore {
  CatalogStore._();

  static const _kCategories = 'catalog_categories';
  static const _kSubs = 'catalog_subs';
  static const _kParticipants = 'catalog_participants';

  // ---- Categories --------------------------------------------------------

  /// Top-level categories: built-in order first, then user additions.
  static Future<List<String>> getCategories() async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCategories) ?? const <String>[];
    final out = <String>[...ExpenseCategory.all];
    for (final c in custom) {
      if (c.trim().isNotEmpty && !out.contains(c.trim())) out.add(c.trim());
    }
    return out;
  }

  static Future<void> addCategory(String name) async {
    final n = name.trim();
    if (n.isEmpty || ExpenseCategory.all.contains(n)) return;
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCategories) ?? <String>[];
    if (!custom.contains(n)) custom.add(n);
    await sp.setStringList(_kCategories, custom);
  }

  /// Removes a category the user created. Built-ins can only be hidden by
  /// ignoring them here — they are not deleted from [ExpenseCategory.all].
  static Future<void> removeCategory(String name) async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCategories) ?? <String>[];
    custom.removeWhere((e) => e == name);
    await sp.setStringList(_kCategories, custom);
  }

  static Future<bool> isCustomCategory(String name) async {
    final sp = await SharedPreferences.getInstance();
    final custom = sp.getStringList(_kCategories) ?? const <String>[];
    return custom.contains(name);
  }

  // ---- Sub-categories ----------------------------------------------------

  /// category -> subs, built-in suggestions merged with user additions.
  static Future<Map<String, List<String>>> getSubCategories() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kSubs);
    Map<String, List<String>> custom = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map;
        custom = decoded.map((k, v) => MapEntry(
              k.toString(),
              (v as List).map((e) => e.toString()).toList(),
            ));
      } catch (_) {}
    }
    final cats = await getCategories();
    final out = <String, List<String>>{};
    for (final c in cats) {
      final list = <String>[...ExpenseCategory.subsFor(c)];
      for (final s in custom[c] ?? const <String>[]) {
        if (s.trim().isNotEmpty && !list.contains(s.trim())) list.add(s.trim());
      }
      out[c] = list;
    }
    return out;
  }

  static Future<List<String>> subsFor(String category) async {
    final map = await getSubCategories();
    return map[category] ?? const [];
  }

  static Future<void> addSubCategory(String category, String sub) async {
    final s = sub.trim();
    if (s.isEmpty) return;
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kSubs);
    Map<String, dynamic> map = {};
    if (raw != null && raw.isNotEmpty) {
      try {
        map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
    }
    final list = (map[category] as List?)?.map((e) => e.toString()).toList() ??
        <String>[];
    if (!list.contains(s)) list.add(s);
    map[category] = list;
    await sp.setString(_kSubs, jsonEncode(map));
  }

  static Future<void> removeSubCategory(String category, String sub) async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kSubs);
    if (raw == null || raw.isEmpty) return;
    Map<String, dynamic> map;
    try {
      map = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return;
    }
    final list = (map[category] as List?)?.map((e) => e.toString()).toList();
    if (list == null) return;
    list.removeWhere((e) => e == sub);
    map[category] = list;
    await sp.setString(_kSubs, jsonEncode(map));
  }

  // ---- Participants ------------------------------------------------------

  static Future<List<String>> getParticipants() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getStringList(_kParticipants) ?? const [];
  }

  static Future<void> addParticipant(String name) async {
    final n = name.trim();
    if (n.isEmpty) return;
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_kParticipants) ?? <String>[];
    if (!list.contains(n)) list.add(n);
    await sp.setStringList(_kParticipants, list);
  }

  static Future<void> removeParticipant(String name) async {
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_kParticipants) ?? <String>[];
    list.removeWhere((e) => e == name);
    await sp.setStringList(_kParticipants, list);
  }
}
