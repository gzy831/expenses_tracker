import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Two-level category result: top-level category plus optional sub-category.
class MerchantCategory {
  final String category;
  final String subCategory;
  const MerchantCategory(this.category, [this.subCategory = '']);

  static const empty = MerchantCategory('其他', '');

  String get label =>
      subCategory.isEmpty ? category : '$category·$subCategory';

  @override
  String toString() => label;

  @override
  bool operator ==(Object other) =>
      other is MerchantCategory &&
      other.category == category &&
      other.subCategory == subCategory;

  @override
  int get hashCode => Object.hash(category, subCategory);
}

/// Auto-categorises a merchant into a top-level category and sub-category.
///
/// Priority order:
///   1. user-defined overrides (editable in Settings)
///   2. built-in merchant knowledge base (e.g. TNB -> 日常/电费)
///   3. keyword fallback
///   4. optional online lookup (off by default; falls back to 其他 on failure)
class MerchantClassifier {
  MerchantClassifier._();

  static const _kUserMap = 'merchant_category_map';
  static const _kOnline = 'merchant_online_enabled';

  // Built-in knowledge base:
  //   merchant substring (lowercase) -> [category, subCategory]
  static const Map<String, List<String>> _knowledge = {
    // ---- Shopping -------------------------------------------------------
    '7-eleven': ['购物', '日用'],
    'seven eleven': ['购物', '日用'],
    'seven-eleven': ['购物', '日用'],
    'family mart': ['购物', '日用'],
    'familymart': ['购物', '日用'],
    '99 speedmart': ['购物', '日用'],
    'convenience store': ['购物', '日用'],
    'convenience': ['购物', '日用'],
    'supermarket': ['购物', '日用'],
    'tesco': ['购物', '日用'],
    'lotus': ['购物', '日用'],
    'giant': ['购物', '日用'],
    'aeon': ['购物', '日用'],
    'market': ['购物', '日用'],
    'bakery': ['餐饮', '早餐'],
    'mid valley': ['购物', '日用'],
    'mall': ['购物', '日用'],
    'shopping': ['购物', '日用'],
    'shopee': ['购物', '日用'],
    'lazada': ['购物', '日用'],
    'amazon': ['购物', '日用'],
    'uniqlo': ['购物', '服饰'],
    'zara': ['购物', '服饰'],
    'h&m': ['购物', '服饰'],
    'fashion': ['购物', '服饰'],
    'clothing': ['购物', '服饰'],
    'apple store': ['购物', '数码'],
    'harvey norman': ['购物', '家居'],
    // ---- Food & drink ---------------------------------------------------
    'starbucks': ['餐饮', '咖啡'],
    'coffee': ['餐饮', '咖啡'],
    'cafe': ['餐饮', '咖啡'],
    'mcdonald': ['餐饮', '午餐'],
    'kfc': ['餐饮', '午餐'],
    'burger king': ['餐饮', '午餐'],
    'subway': ['餐饮', '午餐'],
    'domino': ['餐饮', '晚餐'],
    'pizza hut': ['餐饮', '晚餐'],
    'restaurant': ['餐饮', '晚餐'],
    'mamak': ['餐饮', '晚餐'],
    'hawker': ['餐饮', '晚餐'],
    'food court': ['餐饮', '晚餐'],
    'grab food': ['餐饮', '外卖'],
    'foodpanda': ['餐饮', '外卖'],
    'bubble tea': ['餐饮', '咖啡'],
    'milktea': ['餐饮', '咖啡'],
    // ---- Transport ------------------------------------------------------
    'grab': ['交通', '打车'],
    'taxi': ['交通', '打车'],
    'maxim': ['交通', '打车'],
    'e-hailing': ['交通', '打车'],
    'ride': ['交通', '打车'],
    'lrt': ['交通', '公交地铁'],
    'mrt': ['交通', '公交地铁'],
    'ktm': ['交通', '公交地铁'],
    'monorail': ['交通', '公交地铁'],
    'bus': ['交通', '公交地铁'],
    'petrol': ['交通', '油费'],
    'shell': ['交通', '油费'],
    'petronas': ['交通', '油费'],
    'caltex': ['交通', '油费'],
    'fuel': ['交通', '油费'],
    'toll': ['交通', '过路费'],
    'plus expressway': ['交通', '过路费'],
    'parking': ['交通', '停车'],
    'airasia': ['交通', '旅游'],
    // ---- Daily / utilities ---------------------------------------------
    'tnb': ['日常', '电费'],
    'mytenaga': ['日常', '电费'],
    'electric': ['日常', '电费'],
    'air selangor': ['日常', '水费'],
    'water': ['日常', '水费'],
    'unifi': ['日常', '网络'],
    'internet': ['日常', '网络'],
    'broadband': ['日常', '网络'],
    'maxis': ['日常', '话费'],
    'digi': ['日常', '话费'],
    'celcom': ['日常', '话费'],
    'telco': ['日常', '话费'],
    'phone': ['日常', '话费'],
    'rent': ['日常', '房租'],
    'insurance': ['日常', '保险'],
    'guardian': ['购物', '日用'],
    'watson': ['购物', '日用'],
    // ---- Entertainment ---------------------------------------------------
    'cinema': ['娱乐', '电影'],
    'gsc': ['娱乐', '电影'],
    'tgv': ['娱乐', '电影'],
    'movie': ['娱乐', '电影'],
    'netflix': ['娱乐', '订阅'],
    'spotify': ['娱乐', '订阅'],
    'youtube': ['娱乐', '订阅'],
    'steam': ['娱乐', '游戏'],
    'game': ['娱乐', '游戏'],
    // ---- Medical ---------------------------------------------------------
    'clinic': ['医疗', '门诊'],
    'hospital': ['医疗', '住院'],
    'pharmac': ['医疗', '药房'],
    'farmasi': ['医疗', '药房'],
    'doctor': ['医疗', '门诊'],
    'dental': ['医疗', '门诊'],
    'medical': ['医疗', '门诊'],
    // ---- Education --------------------------------------------------------
    'school': ['教育', '学费'],
    'tuition': ['教育', '学费'],
    'course': ['教育', '课程'],
    'university': ['教育', '学费'],
    'college': ['教育', '学费'],
    'bookshop': ['教育', '书籍'],
    // ---- Transfer ---------------------------------------------------------
    'transfer': ['转账', '转给他人'],
    'duitnow': ['转账', '转给他人'],
    'maybank': ['转账', '转给他人'],
    'cimb': ['转账', '转给他人'],
    'bank': ['转账', '转给他人'],
  };

  static const Map<String, List<String>> _onlineKeywords = {
    '餐饮': [
      'restaurant', 'cafe', 'coffee', 'food', 'bakery', 'beverage',
      '吃', '餐', '咖啡', '奶茶', '食',
    ],
    '购物': [
      'retail', 'store', 'supermarket', 'convenience', 'shop', 'shopping',
      'mall', 'clothing', '便利店', '超市', '商店', '购物',
    ],
    '交通': [
      'transport', 'taxi', 'rail', 'transit', 'petrol', 'fuel', 'logistic',
      '交通', '运输', '加油站', '出行',
    ],
    '娱乐': [
      'entertainment', 'cinema', 'movie', 'theater', 'streaming', 'game',
      '娱乐', '电影', '游戏',
    ],
    '日常': [
      'utility', 'telecom', 'insurance', 'electric', 'water', 'internet',
      '生活', '水电', '保险', '通讯', 'utilities',
    ],
    '医疗': ['clinic', 'hospital', 'pharmacy', 'medical', '医疗', '医院', '药房'],
    '教育': ['school', 'education', 'tuition', '教育', '学校', '培训'],
    '转账': ['transfer', 'bank', 'finance', '转账', '银行', '汇款'],
  };

  /// Cached user overrides: merchant (lowercase) -> "category|subCategory".
  static Map<String, String> _userMap = {};
  static bool _loaded = false;

  static Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_kUserMap);
    if (raw != null && raw.isNotEmpty) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) {
          _userMap = v.map((k, v) => MapEntry(k.toString(), v.toString()));
        }
      } catch (_) {}
    }
    _loaded = true;
  }

  /// Parses a stored override value ("购物" or "日常|电费") into two levels.
  static MerchantCategory _parseOverride(String value) {
    final idx = value.indexOf('|');
    if (idx < 0) return MerchantCategory(value.trim());
    return MerchantCategory(
      value.substring(0, idx).trim(),
      value.substring(idx + 1).trim(),
    );
  }

  /// Save/update a user-defined mapping. [subCategory] is optional.
  static Future<void> setUserMapping(String merchant, String category,
      [String subCategory = '']) async {
    await _ensureLoaded();
    final v = subCategory.trim().isEmpty
        ? category.trim()
        : '${category.trim()}|${subCategory.trim()}';
    _userMap[merchant.trim().toLowerCase()] = v;
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kUserMap, jsonEncode(_userMap));
  }

  static Future<void> removeUserMapping(String merchant) async {
    await _ensureLoaded();
    _userMap.remove(merchant.trim().toLowerCase());
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kUserMap, jsonEncode(_userMap));
  }

  static Future<Map<String, String>> getUserMappings() async {
    await _ensureLoaded();
    return Map.of(_userMap);
  }

  static Future<bool> isOnlineEnabled() async {
    final sp = await SharedPreferences.getInstance();
    return sp.getBool(_kOnline) ?? false;
  }

  static Future<void> setOnlineEnabled(bool value) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kOnline, value);
  }

  /// Full two-level classification. [merchant] empty or unknown -> 其他.
  static Future<MerchantCategory> classifyFull(
      String merchant, [String hint = '']) async {
    final m = merchant.trim().toLowerCase();
    if (m.isEmpty) {
      // Nothing but a hint: only keyword fallback makes sense.
      final byHint = _keywordFallbackFull(hint.toLowerCase());
      return byHint ?? MerchantCategory.empty;
    }
    await _ensureLoaded();
    // 1. user override (exact or substring)
    for (final entry in _userMap.entries) {
      if (m == entry.key || m.contains(entry.key) || entry.key.contains(m)) {
        return _parseOverride(entry.value);
      }
    }
    // 2. built-in knowledge base
    for (final entry in _knowledge.entries) {
      if (m.contains(entry.key)) {
        return MerchantCategory(entry.value[0],
            entry.value.length > 1 ? entry.value[1] : '');
      }
    }
    // 3. keyword fallback on hint + merchant
    final byHint = _keywordFallbackFull('$hint $merchant'.toLowerCase());
    if (byHint != null) return byHint;
    // 4. optional online lookup
    if (await isOnlineEnabled()) {
      final online = await _onlineClassify(merchant);
      if (online != null) return online;
    }
    return MerchantCategory.empty;
  }

  /// Backwards-compatible single-level API.
  static Future<String> classify(String merchant, [String hint = '']) async {
    final r = await classifyFull(merchant, hint);
    return r.category;
  }

  static MerchantCategory? _keywordFallbackFull(String lower) {
    for (final entry in _knowledge.entries) {
      if (lower.contains(entry.key)) {
        return MerchantCategory(entry.value[0],
            entry.value.length > 1 ? entry.value[1] : '');
      }
    }
    return null;
  }

  /// Lightweight online lookup: queries a search page for the merchant and
  /// matches category keywords in the returned text. Best effort only; any
  /// failure (no network, timeout) returns null and the caller falls back.
  static Future<MerchantCategory?> _onlineClassify(String merchant) async {
    try {
      final uri = Uri.parse(
          'https://html.duckduckgo.com/html/?q=${Uri.encodeComponent('$merchant company type business')}');
      final resp = await http
          .get(uri, headers: const {'User-Agent': 'Mozilla/5.0'})
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final body = resp.body.toLowerCase();
      for (final entry in _onlineKeywords.entries) {
        for (final kw in entry.value) {
          if (body.contains(kw)) return MerchantCategory(entry.key);
        }
      }
    } catch (_) {}
    return null;
  }
}
