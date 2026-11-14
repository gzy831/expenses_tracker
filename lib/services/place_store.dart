import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A shop / place the user saved: friendly name plus address and coordinates.
class SavedPlace {
  final String id;
  final String shop;
  final String address;
  final double? lat;
  final double? lng;

  const SavedPlace({
    required this.id,
    required this.shop,
    this.address = '',
    this.lat,
    this.lng,
  });

  String get label => address.isEmpty ? shop : '$shop — $address';

  Map<String, dynamic> toJson() => {
        'id': id,
        'shop': shop,
        'address': address,
        'lat': lat,
        'lng': lng,
      };

  factory SavedPlace.fromJson(Map<String, dynamic> j) => SavedPlace(
        id: (j['id'] ?? '').toString(),
        shop: (j['shop'] ?? '').toString(),
        address: (j['address'] ?? '').toString(),
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
      );
}

/// Persists the user's saved shops / locations and answers "which place is
/// this shop?" so captured notifications can pre-fill the location.
class PlaceStore {
  PlaceStore._();

  static const _key = 'saved_places';

  static Future<List<SavedPlace>> getAll() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => SavedPlace.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Inserts or updates a place. The same shop + address is kept unique.
  static Future<void> upsert(SavedPlace p) async {
    final all = await getAll();
    final idx = all.indexWhere((e) =>
        e.id == p.id ||
        (e.shop.toLowerCase() == p.shop.toLowerCase() &&
            e.address.toLowerCase() == p.address.toLowerCase()));
    if (idx >= 0) {
      all[idx] = SavedPlace(
        id: all[idx].id,
        shop: p.shop,
        address: p.address,
        lat: p.lat ?? all[idx].lat,
        lng: p.lng ?? all[idx].lng,
      );
    } else {
      all.add(p);
    }
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _key, jsonEncode(all.map((e) => e.toJson()).toList()));
  }

  static Future<void> remove(String id) async {
    final all = await getAll();
    all.removeWhere((e) => e.id == id);
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _key, jsonEncode(all.map((e) => e.toJson()).toList()));
  }

  /// Saved places whose shop name matches [shop] (case-insensitive substring).
  static Future<List<SavedPlace>> forShop(String shop) async {
    final s = shop.trim().toLowerCase();
    if (s.isEmpty) return const [];
    final all = await getAll();
    return all
        .where((p) => p.shop.toLowerCase().contains(s) ||
            s.contains(p.shop.toLowerCase()))
        .toList();
  }

  static Future<List<SavedPlace>> search(String query) async {
    final q = query.trim().toLowerCase();
    final all = await getAll();
    if (q.isEmpty) return all;
    return all
        .where((p) =>
            p.shop.toLowerCase().contains(q) ||
            p.address.toLowerCase().contains(q))
        .toList();
  }
}
