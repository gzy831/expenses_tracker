import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';
import 'expense_parser.dart';
import 'payment_accounts.dart';
import 'shop_rules.dart';

/// A single word-like fragment of a notification sample, with its character
/// offsets in the original string. Used by the annotator UI and by the pattern
/// generator.
class TemplateToken {
  final String text;
  final int start;
  final int end;
  const TemplateToken(this.text, this.start, this.end);
}

/// Semi-visible character range inside the sample text. `null` range means the
/// field was not annotated.
class TextSpanRange {
  final int start;
  final int end; // exclusive
  const TextSpanRange(this.start, this.end);

  bool get isValid => start >= 0 && end > start;

  String slice(String text) =>
      isValid && end <= text.length ? text.substring(start, end) : '';

  bool containsToken(TemplateToken t) => start <= t.start && t.end <= end;

  bool isAdjacentTo(TemplateToken t, String text) {
    if (t.end == start) return text.substring(t.end, start).trim().isEmpty;
    if (t.start == end) return text.substring(end, t.start).trim().isEmpty;
    return false;
  }

  TextSpanRange union(TemplateToken t) =>
      TextSpanRange(math.min(start, t.start), math.max(end, t.end));

  Map<String, dynamic> toJson() => {'start': start, 'end': end};

  static TextSpanRange? fromJson(dynamic j) {
    if (j is Map) {
      final s = (j['start'] as num?)?.toInt() ?? -1;
      final e = (j['end'] as num?)?.toInt() ?? -1;
      if (s >= 0 && e > s) return TextSpanRange(s, e);
    }
    return null;
  }
}

/// One learned merchant: the words that identify it in a notification plus the
/// values written into the record. A wallet template collects these over time,
/// so a known shop needs no re-annotation while an unseen one still falls back
/// to the structural rules.
class ShopEntry {
  final String match;
  final String name;
  final String address;
  final String category;
  final String subCategory;

  /// Whether records for this shop keep an address. False = the shop has no
  /// branch worth recording (an online purchase, a subscription), so applying
  /// this template leaves the address empty instead of reusing an old one.
  final bool usePlace;

  /// Coordinates of the place picked from search, so a record can carry the
  /// real location without searching again on every notification.
  final double? lat;
  final double? lng;

  /// Lower-cased, separator-free form used for matching and de-duplicating.
  static String normalizeMatch(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[-–—@•·,;:|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  const ShopEntry({
    required this.match,
    this.name = '',
    this.address = '',
    this.category = '',
    this.subCategory = '',
    this.lat,
    this.lng,
    this.usePlace = true,
  });

  /// Same entry with a few fields replaced (used when editing a row).
  ShopEntry copyWith({
    String? match,
    String? name,
    String? address,
    String? category,
    String? subCategory,
    double? lat,
    double? lng,
    bool? usePlace,
    bool clearPlace = false,
  }) =>
      ShopEntry(
        match: match ?? this.match,
        name: name ?? this.name,
        address: clearPlace ? '' : (address ?? this.address),
        category: category ?? this.category,
        subCategory: subCategory ?? this.subCategory,
        lat: clearPlace ? null : (lat ?? this.lat),
        lng: clearPlace ? null : (lng ?? this.lng),
        usePlace: usePlace ?? this.usePlace,
      );

  /// Comparison key: a match with different spacing or a different dash must
  /// still be the same shop ("SUSHIRO - 1U" and "SUSHIRO 1U").
  String get normalizedKey => normalizeMatch(match);

  bool hits(String text) {
    final m = match.trim();
    if (m.isEmpty) return false;
    if (text.toLowerCase().contains(m.toLowerCase())) return true;
    // Same shop, different spacing or separator: "SUSHIRO - 1U" must also hit
    // "SUSHIRO-1U".
    final key = normalizedKey;
    if (key.isEmpty) return false;
    return normalizeMatch(text).contains(key);
  }

  Map<String, dynamic> toJson() => {
        'match': match,
        'name': name,
        'address': address,
        'category': category,
        'subCategory': subCategory,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        'usePlace': usePlace,
      };

  static ShopEntry? fromJson(dynamic j) {
    if (j is! Map) return null;
    final match = (j['match'] ?? '').toString().trim();
    if (match.isEmpty) return null;
    return ShopEntry(
      match: match,
      name: (j['name'] ?? '').toString(),
      address: (j['address'] ?? '').toString(),
      category: (j['category'] ?? '').toString(),
      subCategory: (j['subCategory'] ?? '').toString(),
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      usePlace: j['usePlace'] != false,
    );
  }
}

/// Result of turning annotations into regexes.
class GeneratedPatterns {
  final String amountPattern;
  final String currency;
  final String merchantPattern;
  const GeneratedPatterns({
    required this.amountPattern,
    required this.currency,
    required this.merchantPattern,
  });
}

/// A user-editable rule set used to extract fields from one app's payment
/// notification.
///
/// Two ways to author a template:
///   * **Annotate a real notification** — paste one sample, tap the words that
///     are the amount / currency / merchant; patterns are generated for you.
///   * **Write a regex by hand** — the pattern fields stay editable.
/// One taught layout of an app's notifications. An app always has a primary
/// structure on [ParseTemplate]; extra layouts live here so a second format
/// ("付款成功" vs "退款") can be taught without overwriting the first.
class StructureVariant {
  const StructureVariant({
    this.id = '',
    this.label = '',
    this.sampleText = '',
    this.shopFrom = 'amountBefore',
    this.placeFrom = 'dash',
    this.paymentFrom = 'after:with',
    this.amountFrom = 'firstNumber',
    this.currencyFrom = 'marker',
  });

  final String id;
  final String label;

  /// The notification this layout was taught from.
  final String sampleText;

  final String shopFrom;
  final String placeFrom;
  final String paymentFrom;
  final String amountFrom;
  final String currencyFrom;

  StructureVariant copyWith({
    String? label,
    String? sampleText,
    String? shopFrom,
    String? placeFrom,
    String? paymentFrom,
    String? amountFrom,
    String? currencyFrom,
  }) =>
      StructureVariant(
        id: id,
        label: label ?? this.label,
        sampleText: sampleText ?? this.sampleText,
        shopFrom: shopFrom ?? this.shopFrom,
        placeFrom: placeFrom ?? this.placeFrom,
        paymentFrom: paymentFrom ?? this.paymentFrom,
        amountFrom: amountFrom ?? this.amountFrom,
        currencyFrom: currencyFrom ?? this.currencyFrom,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'sampleText': sampleText,
        'shopFrom': shopFrom,
        'placeFrom': placeFrom,
        'paymentFrom': paymentFrom,
        'amountFrom': amountFrom,
        'currencyFrom': currencyFrom,
      };

  static StructureVariant fromJson(Map<String, dynamic> j) => StructureVariant(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        sampleText: (j['sampleText'] ?? '').toString(),
        shopFrom: (j['shopFrom'] ?? 'amountBefore').toString(),
        placeFrom: (j['placeFrom'] ?? 'dash').toString(),
        paymentFrom: (j['paymentFrom'] ?? 'after:with').toString(),
        amountFrom: (j['amountFrom'] ?? 'firstNumber').toString(),
        currencyFrom: (j['currencyFrom'] ?? 'marker').toString(),
      );
}

class ParseTemplate {
  final String id;
  final String label;

  /// Target app package name. Empty means "applies to any app" (generic).
  final String package;

  /// The sample notification text the user annotated.
  final String sampleText;

  /// The notification's title, kept apart from [sampleText] so an ignore rule
  /// can tell which words belong to the title and which to the body.
  final String sampleTitle;

  /// Annotated ranges inside [sampleText]; null means "not annotated".
  final TextSpanRange? amountSpan;
  final TextSpanRange? currencySpan;
  final TextSpanRange? merchantSpan;

  /// Regex used to pull the amount. Group 1 (or the whole match) is parsed as
  /// the number; commas and currency symbols are stripped.
  final String amountPattern;

  /// Regex used to pull the merchant. Group 1 (or the whole match) is used.
  final String merchantPattern;

  /// Optional fixed payment method for this template (e.g. "GrabPay").
  final String paymentMethod;

  /// Optional fixed top-level category (e.g. 日常).
  final String category;

  /// Optional fixed sub-category (e.g. 电费).
  final String subCategory;

  /// Optional fixed currency when the sample shows e.g. "RM".
  final String currency;

  /// When true this rule means "do not record this notification".
  /// Matching `ignore` rules are evaluated before any `add` rule.
  final bool ignore;

  /// Regex used to pull the shop / store name out of the notification.
  final String shopPattern;

  /// v3.9 shop-name rules (anchor / literal / self), applied in place of the
  /// legacy [shopPattern] when present.
  final List<ShopRule> shopRules;

  /// Place-keyword rules: the fragment that names the branch ("1U"), so a
  /// notification can be turned into a place search such as "SUSHIRO 1U".
  final List<ShopRule> placeRules;

  /// v3.9 payment rules: notification fragment -> payment account.
  final List<PaymentRule> paymentRules;

  /// Keywords that make this notification be ignored: matched against the
  /// body text only.
  final List<String> ignoreBodyKeywords;

  /// Keywords matched against the notification title only.
  final List<String> ignoreTitleKeywords;

  /// Fixed search text used when the notification carries no place keyword,
  /// e.g. "Sushiro 1 Utama". Resolved to coordinates at capture time.
  final String placeQuery;

  /// Fixed address the template should attach (e.g. "TNB 缴费" has no shop but
  /// the user always pays from home). Empty => ask / use the saved place of the
  /// extracted shop.

  final String placeAddress;

  /// Optional display name for the fixed place ("1U", "公司楼下"). When set it
  /// is written into the record instead of the long formatted address.
  final String placeName;

  /// Optional correction of the shop name ("SUSHIRO-1U" is incomplete; the
  /// search says "Sushiro 1 Utama"). Written into the record instead of the raw
  /// fragment. Empty => keep whatever the notification said.
  final String shopName;

  /// True for templates that must work on a whole family of notifications from
  /// one app: amount / currency / shop / place / card are read by position
  /// ("text before the amount", "after the dash", "after with"), so a new
  /// merchant does not need its own template.
  final bool generic;
  final List<ShopEntry> shops;
  /// Where this app puts each field. The structure belongs to the app: Wallet
  /// writes `SHOP-BRANCH 12.00 with CARD`, another app may write
  /// `RM 12.00 paid to SHOP using CARD`. Values: `amountBefore` / `after:<word>`
  /// for the shop, `dash` / `after:<word>` / empty for the branch, `after:<word>`
  /// for the card.
  final String shopFrom;
  final String placeFrom;
  final String paymentFrom;

  /// Where the amount and the currency live. `firstNumber` = the first amount
  /// written in the text; `after:<word>` / `before:<word>` = next to a keyword
  /// the user tapped. `marker` = read the symbol right next to the amount;
  /// a literal ("£") pins the currency no matter what the amount looks like.
  final String amountFrom;
  final String currencyFrom;

  /// Other layouts the same app uses. The pair above is the first; each entry
  /// is another taught arrangement, tried when its anchors appear in the
  /// notification.
  final List<StructureVariant> variants;

  /// Whether this app's notifications carry a place worth keeping. When false
  /// the record never gets an address (and no online lookup is attempted), so
  /// a payment notification without a branch does not invent one.
  final bool usePlace;

  /// What the records from this template are: 支出 / 收入 / 还款. Ignore rules
  /// carry 支出 and never use it.
  final String recordKind;

  /// For a 还款 template: who the money went back to. A repayment with nobody
  /// named cannot clear any debt, so the template records the name once here.
  final String counterparty;

  final double? placeLat;
  final double? placeLng;

  const ParseTemplate({
    required this.id,
    required this.label,
    this.package = '',
    this.sampleText = '',
    this.sampleTitle = '',
    this.amountSpan,
    this.currencySpan,
    this.merchantSpan,
    this.amountPattern = '',
    this.merchantPattern = '',
    this.paymentMethod = '',
    this.category = '',
    this.subCategory = '',
    this.currency = '',
    this.ignore = false,
    this.shopPattern = '',
    this.shopRules = const [],
    this.placeRules = const [],
    this.paymentRules = const [],
    this.ignoreBodyKeywords = const [],
    this.ignoreTitleKeywords = const [],
    this.placeQuery = '',
    this.placeAddress = '',
    this.placeName = '',
    this.shopName = '',
    this.generic = false,
    this.shops = const [],
    this.shopFrom = 'amountBefore',
    this.placeFrom = 'dash',
    this.paymentFrom = 'after:with',
    this.amountFrom = 'firstNumber',
    this.currencyFrom = 'marker',
    this.variants = const [],
    this.usePlace = true,
    this.recordKind = RecordKind.expense,
    this.counterparty = '',
    this.placeLat,
    this.placeLng,
  });

  bool get isGeneric => package.trim().isEmpty;

  /// True when this template has no extraction rule at all (matches anything
  /// posted by its target app).
  bool get isWildcard =>
      amountPattern.trim().isEmpty &&
      merchantPattern.trim().isEmpty &&
      shopPattern.trim().isEmpty &&
      shopRules.isEmpty &&
      placeRules.isEmpty &&
      paymentRules.isEmpty &&
      ignoreBodyKeywords.isEmpty &&
      ignoreTitleKeywords.isEmpty;

  /// Whether this template applies to [combined] (title + body).
  bool matches(String combined) {
    // An ignore rule that carries no regex at all is nothing but keywords: an
    // empty one means "not this notification", never "ignore everything this
    // app sends". Older ignore rules with a regex still match by it.
    if (ignore) {
      final hasPatterns = amountPattern.trim().isNotEmpty ||
          merchantPattern.trim().isNotEmpty ||
          shopPattern.trim().isNotEmpty;
      if (!hasPatterns) return hitsIgnoreKeyword('', combined);
    }
    if (isWildcard) return true;
    // Anchor-based templates (the ones the editor builds by tapping a real
    // notification) carry no regex at all — their rule is "this app + these
    // positions". Without this they never matched once a shop or card was
    // added, so the template was silently skipped.
    if (amountPattern.trim().isEmpty &&
        merchantPattern.trim().isEmpty &&
        shopPattern.trim().isEmpty) {
      return true;
    }
    bool test(String pattern) {
      if (pattern.trim().isEmpty) return false;
      try {
        return RegExp(pattern, caseSensitive: false, multiLine: true)
            .hasMatch(combined);
      } catch (_) {
        return false;
      }
    }

    return test(amountPattern) || test(merchantPattern) || test(shopPattern);
  }

  /// All ignore keywords joined for display purposes.
  String get ignoredKeywordsSummary =>
      [...ignoreBodyKeywords, ...ignoreTitleKeywords].join('、');

  /// True when a simple ignore keyword hits [title] or [text]. Evaluated
  /// before any extraction so a spam notification never reaches the parser.
  /// The keyword that made this notification ignored, for telling the user
  /// exactly which rule ate it. Null when no keyword hits.
  String? ignoreHitWord(String title, String text) {
    bool hit(String s, String keyword) =>
        ParseTemplateStore.keywordHit(s, keyword);

    for (final k in ignoreTitleKeywords) {
      if (hit(title, k)) return k;
    }
    for (final k in ignoreBodyKeywords) {
      if (hit('$title $text', k)) return k;
    }
    return null;
  }

  bool hitsIgnoreKeyword(String title, String text) {
    bool hit(String s, String keyword) =>
        ParseTemplateStore.keywordHit(s, keyword);

    for (final k in ignoreBodyKeywords) {
      if (hit('$title $text', k)) return true;
    }
    for (final k in ignoreTitleKeywords) {
      if (hit(title, k)) return true;
    }
    return false;
  }


  bool get hasAnnotation => amountSpan != null || merchantSpan != null;

  ParseTemplate copyWith({
    String? label,
    String? package,
    String? sampleText,
    String? sampleTitle,
    TextSpanRange? amountSpan,
    bool clearAmountSpan = false,
    TextSpanRange? currencySpan,
    bool clearCurrencySpan = false,
    TextSpanRange? merchantSpan,
    bool clearMerchantSpan = false,
    String? amountPattern,
    String? merchantPattern,
    String? paymentMethod,
    String? category,
    String? subCategory,
    String? currency,
    bool? ignore,
    String? shopPattern,
    List<ShopRule>? shopRules,
    List<ShopRule>? placeRules,
    List<PaymentRule>? paymentRules,
    List<String>? ignoreBodyKeywords,
    List<String>? ignoreTitleKeywords,
    String? placeQuery,
    String? placeAddress,
    String? placeName,
    String? shopName,
    bool? generic,
    List<ShopEntry>? shops,
    String? shopFrom,
    String? placeFrom,
    String? paymentFrom,
    String? amountFrom,
    String? currencyFrom,
    List<StructureVariant>? variants,
    bool? usePlace,
    String? recordKind,
    String? counterparty,
    double? placeLat,
    double? placeLng,
  }) =>
      ParseTemplate(
        id: id,
        label: label ?? this.label,
        package: package ?? this.package,
        sampleText: sampleText ?? this.sampleText,
        sampleTitle: sampleTitle ?? this.sampleTitle,
        amountSpan: clearAmountSpan ? null : (amountSpan ?? this.amountSpan),
        currencySpan:
            clearCurrencySpan ? null : (currencySpan ?? this.currencySpan),
        merchantSpan:
            clearMerchantSpan ? null : (merchantSpan ?? this.merchantSpan),
        amountPattern: amountPattern ?? this.amountPattern,
        merchantPattern: merchantPattern ?? this.merchantPattern,
        paymentMethod: paymentMethod ?? this.paymentMethod,
        category: category ?? this.category,
        subCategory: subCategory ?? this.subCategory,
        currency: currency ?? this.currency,
        ignore: ignore ?? this.ignore,
        shopPattern: shopPattern ?? this.shopPattern,
        shopRules: shopRules ?? this.shopRules,
        placeRules: placeRules ?? this.placeRules,
        paymentRules: paymentRules ?? this.paymentRules,
        ignoreBodyKeywords: ignoreBodyKeywords ?? this.ignoreBodyKeywords,
        ignoreTitleKeywords: ignoreTitleKeywords ?? this.ignoreTitleKeywords,
        placeQuery: placeQuery ?? this.placeQuery,
        placeAddress: placeAddress ?? this.placeAddress,
        placeName: placeName ?? this.placeName,
        shopName: shopName ?? this.shopName,
        generic: generic ?? this.generic,
        shops: shops ?? this.shops,
        shopFrom: shopFrom ?? this.shopFrom,
        placeFrom: placeFrom ?? this.placeFrom,
        paymentFrom: paymentFrom ?? this.paymentFrom,
        amountFrom: amountFrom ?? this.amountFrom,
        currencyFrom: currencyFrom ?? this.currencyFrom,
        variants: variants ?? this.variants,
        usePlace: usePlace ?? this.usePlace,
        recordKind: recordKind ?? this.recordKind,
        counterparty: counterparty ?? this.counterparty,
        placeLat: placeLat ?? this.placeLat,
        placeLng: placeLng ?? this.placeLng,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'package': package,
        'sampleText': sampleText,
        'sampleTitle': sampleTitle,
        'amountSpan': amountSpan?.toJson(),
        'currencySpan': currencySpan?.toJson(),
        'merchantSpan': merchantSpan?.toJson(),
        'amountPattern': amountPattern,
        'merchantPattern': merchantPattern,
        'paymentMethod': paymentMethod,
        'category': category,
        'subCategory': subCategory,
        'currency': currency,
        'ignore': ignore,
        'shopPattern': shopPattern,
        'shopRules': shopRules.map((e) => e.toJson()).toList(),
        'placeRules': placeRules.map((e) => e.toJson()).toList(),
        'paymentRules': paymentRules.map((e) => e.toJson()).toList(),
        'ignoreBodyKeywords': ignoreBodyKeywords,
        'ignoreTitleKeywords': ignoreTitleKeywords,
        'placeQuery': placeQuery,
        'placeAddress': placeAddress,
        'placeName': placeName,
        'shopName': shopName,
        'generic': generic,
        'shops': shops.map((e) => e.toJson()).toList(),
        'shopFrom': shopFrom,
        'placeFrom': placeFrom,
        'paymentFrom': paymentFrom,
        'amountFrom': amountFrom,
        'currencyFrom': currencyFrom,
        'variants': variants.map((e) => e.toJson()).toList(),
        'usePlace': usePlace,
        'recordKind': recordKind,
        'counterparty': counterparty,
        'placeLat': placeLat,
        'placeLng': placeLng,
      };

  factory ParseTemplate.fromJson(Map<String, dynamic> j) => ParseTemplate(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        package: (j['package'] ?? '').toString(),
        sampleText: (j['sampleText'] ?? '').toString(),
        sampleTitle: (j['sampleTitle'] ?? '').toString(),
        amountSpan: TextSpanRange.fromJson(j['amountSpan']),
        currencySpan: TextSpanRange.fromJson(j['currencySpan']),
        merchantSpan: TextSpanRange.fromJson(j['merchantSpan']),
        amountPattern: (j['amountPattern'] ?? '').toString(),
        merchantPattern: (j['merchantPattern'] ?? '').toString(),
        paymentMethod: (j['paymentMethod'] ?? '').toString(),
        category: (j['category'] ?? '').toString(),
        subCategory: (j['subCategory'] ?? '').toString(),
        currency: (j['currency'] ?? '').toString(),
        ignore: j['ignore'] == true,
        shopPattern: (j['shopPattern'] ?? '').toString(),
        shopRules: (j['shopRules'] as List? ?? const [])
            .map(ShopRule.fromJson)
            .whereType<ShopRule>()
            .toList(),
        placeRules: (j['placeRules'] as List? ?? const [])
            .map(ShopRule.fromJson)
            .whereType<ShopRule>()
            .toList(),
        paymentRules: (j['paymentRules'] as List? ?? const [])
            .map(PaymentRule.fromJson)
            .whereType<PaymentRule>()
            .toList(),
        ignoreBodyKeywords: (j['ignoreBodyKeywords'] as List? ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        ignoreTitleKeywords: (j['ignoreTitleKeywords'] as List? ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        placeQuery: (j['placeQuery'] ?? '').toString(),
        placeAddress: (j['placeAddress'] ?? '').toString(),
        placeName: (j['placeName'] ?? '').toString(),
        shopName: (j['shopName'] ?? '').toString(),
        generic: (j['generic'] as bool?) ?? false,
        shops: (j['shops'] as List? ?? const [])
            .map(ShopEntry.fromJson)
            .whereType<ShopEntry>()
            .toList(),
        shopFrom: (j['shopFrom'] ?? 'amountBefore').toString(),
        placeFrom: (j['placeFrom'] ?? 'dash').toString(),
        paymentFrom: (j['paymentFrom'] ?? 'after:with').toString(),
        amountFrom: (j['amountFrom'] ?? 'firstNumber').toString(),
        currencyFrom: (j['currencyFrom'] ?? 'marker').toString(),
        variants: ((j['variants'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => StructureVariant.fromJson(e.cast<String, dynamic>()))
            .toList(),
        usePlace: j['usePlace'] != false,
        recordKind: RecordKind.safe((j['recordKind'] ?? '').toString()),
        counterparty: (j['counterparty'] ?? '').toString(),
        placeLat: (j['placeLat'] as num?)?.toDouble(),
        placeLng: (j['placeLng'] as num?)?.toDouble(),
      );
}

/// Persists [ParseTemplate]s in SharedPreferences as a JSON list.
class ParseTemplateStore {
  /// Text normalised for keyword matching: lower case and one space between
  /// words. Notification bodies wrap lines and mix casing, so a filter word
  /// must not care about either — 「Find out more」 has to hit "Find Out\nMore".
  static String normalizeForMatch(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Case- and whitespace-insensitive "does [text] contain this phrase".
  static bool keywordHit(String text, String keyword) {
    final k = normalizeForMatch(keyword);
    if (k.isEmpty) return false;
    return normalizeForMatch(text).contains(k);
  }

  /// Where each keyword lands in [text], in raw offsets, so the pickers can
  /// highlight a hit even though the match ignores case and line breaks.
  static List<TextSpanRange> keywordRanges(
      String text, Iterable<String> words) {
    final norm = StringBuffer();
    final map = <int>[]; // normalized index -> raw index
    var lastWasSpace = true;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      final isSpace = RegExp(r'\s').hasMatch(ch);
      if (isSpace) {
        if (lastWasSpace) continue;
        norm.write(' ');
        lastWasSpace = true;
      } else {
        norm.write(ch.toLowerCase());
        lastWasSpace = false;
      }
      map.add(i);
    }
    var hay = norm.toString();
    while (hay.endsWith(' ') && map.isNotEmpty) {
      hay = hay.substring(0, hay.length - 1);
      map.removeLast();
    }
    final out = <TextSpanRange>[];
    for (final raw in words) {
      final k = normalizeForMatch(raw);
      if (k.isEmpty) continue;
      var i = hay.indexOf(k);
      while (i >= 0) {
        final last = i + k.length - 1;
        // A phrase that ends on a collapsed space stops at the word before it.
        var j = last;
        while (j >= i && hay[j] == ' ') {
          j--;
        }
        if (j >= i) out.add(TextSpanRange(map[i], map[j] + 1));
        i = hay.indexOf(k, i + k.length);
      }
    }
    return out;
  }


  ParseTemplateStore._();

  static const _key = 'parse_templates';

  static Future<List<ParseTemplate>> getAll() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) =>
              ParseTemplate.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Upserts one template without touching the others. A package holds at most
  /// one recording rule and one ignore rule, so saving a recording template
  /// never drops the ignore rule (this is what made creating a template from a
  /// record look like it deleted the earlier ones).
  static Future<ParseTemplate> upsert(ParseTemplate tpl) async {
    final all = await getAll();
    var outgoing = tpl;
    var idx = all.indexWhere((t) => t.id == tpl.id);
    if (idx < 0) {
      idx = all.indexWhere((t) =>
          t.package.trim() == tpl.package.trim() && t.ignore == tpl.ignore);
    }
    if (idx >= 0) {
      final prev = all[idx];
      // An ignore rule only ever grows: saving again must add keywords to the
      // app's single ignore template instead of replacing the ones already
      // taught (that is how a recording template behaves too).
      final keepKeywords = prev.ignore && tpl.ignore;
      // The editor loads the existing keywords, so the saved list is
      // authoritative: adding a word appends it and deleting a chip removes it.
      // An empty list means "the screen had nothing to show", so the stored
      // ones are kept instead of being wiped.
      List<String> pick(List<String> saved, List<String> prevList) {
        final clean = saved.where((e) => e.trim().isNotEmpty).toList();
        return clean.isEmpty ? prevList : clean;
      }

      outgoing = ParseTemplate.fromJson({
        ...tpl.toJson(),
        'id': prev.id,
        if (keepKeywords)
          'ignoreBodyKeywords':
              pick(tpl.ignoreBodyKeywords, prev.ignoreBodyKeywords),
        if (keepKeywords)
          'ignoreTitleKeywords':
              pick(tpl.ignoreTitleKeywords, prev.ignoreTitleKeywords),
      });
      all[idx] = outgoing;
    } else {
      all.add(outgoing);
    }
    await saveAll(all);
    return outgoing;
  }

  /// Add or update one shop entry in the recording template of [pkg].
  ///
  /// Used from the edit-record screen: the shop, address, category and
  /// sub-category already on the form are saved so the next notification from
  /// this app matches this entry locally. Returns false when there is no
  /// recording template for the app and [pkg] is empty.
  static Future<bool> upsertShopEntry(String pkg, ShopEntry entry) async {
    final all = await getAll();
    var idx = all.indexWhere((t) => t.package.trim() == pkg.trim() && !t.ignore);
    if (idx < 0) {
      if (pkg.trim().isEmpty) return false;
      final tpl = ParseTemplate(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        label: pkg.trim(),
        package: pkg.trim(),
        generic: true,
      );
      all.add(tpl);
      idx = all.length - 1;
    }
    final tpl = all[idx];
    final key = entry.normalizedKey;
    final shops = List.of(tpl.shops);
    final sIdx = shops.indexWhere((s) => s.normalizedKey == key);
    if (sIdx >= 0) {
      shops[sIdx] = shops[sIdx].copyWith(
        name: entry.name,
        address: entry.address,
        category: entry.category,
        subCategory: entry.subCategory,
        lat: entry.lat,
        lng: entry.lng,
      );
    } else {
      shops.add(entry);
    }
    all[idx] = tpl.copyWith(shops: shops);
    await saveAll(all);
    return true;
  }

  /// De-duplicates the per-template lists before they reach storage: two
  /// identical rows are indistinguishable in the editor and make the parser
  /// apply the same rule twice. Editing logic flattens them here too, so a
  /// duplicate that already sat on disk is repaired on the next save.
  static ParseTemplate _normalized(ParseTemplate t) {
    final shops = <ShopEntry>[];
    final shopKeys = <String>{};
    for (final s in t.shops) {
      if (shopKeys.add(s.normalizedKey)) shops.add(s);
    }
    final rules = <PaymentRule>[];
    final ruleKeys = <String>{};
    for (final r in t.paymentRules) {
      if (ruleKeys.add(r.trigger.trim().toLowerCase())) rules.add(r);
    }
    final variants = <StructureVariant>[];
    final variantKeys = <String>{};
    for (final v in t.variants) {
      final key = [
        v.shopFrom.trim().toLowerCase(),
        v.placeFrom.trim().toLowerCase(),
        v.paymentFrom.trim().toLowerCase(),
        v.amountFrom.trim().toLowerCase(),
        v.currencyFrom.trim().toLowerCase(),
        v.sampleText.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase(),
      ].join('|');
      if (variantKeys.add(key)) variants.add(v);
    }
    return ParseTemplate(
      id: t.id,
      label: t.label,
      package: t.package,
      sampleText: t.sampleText,
      sampleTitle: t.sampleTitle,
      amountSpan: t.amountSpan,
      currencySpan: t.currencySpan,
      merchantSpan: t.merchantSpan,
      amountPattern: t.amountPattern,
      merchantPattern: t.merchantPattern,
      paymentMethod: t.paymentMethod,
      category: t.category,
      subCategory: t.subCategory,
      currency: t.currency,
      ignore: t.ignore,
      shopPattern: t.shopPattern,
      shopRules: t.shopRules,
      placeRules: t.placeRules,
      paymentRules: rules,
      ignoreBodyKeywords: t.ignoreBodyKeywords,
      ignoreTitleKeywords: t.ignoreTitleKeywords,
      placeQuery: t.placeQuery,
      placeAddress: t.placeAddress,
      placeName: t.placeName,
      shopName: t.shopName,
      generic: t.generic,
      shops: shops,
      shopFrom: t.shopFrom,
      placeFrom: t.placeFrom,
      paymentFrom: t.paymentFrom,
      amountFrom: t.amountFrom,
      currencyFrom: t.currencyFrom,
      variants: variants,
      usePlace: t.usePlace,
      recordKind: t.recordKind,
      counterparty: t.counterparty,
      placeLat: t.placeLat,
      placeLng: t.placeLng,
    );
  }

  static Future<void> saveAll(List<ParseTemplate> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _key, jsonEncode(list.map((e) => _normalized(e).toJson()).toList()));
  }

  static bool _appliesTo(ParseTemplate t, String title, String text) {
    if (t.hitsIgnoreKeyword(title, text)) return true;
    return t.matches('$title $text');
  }

  /// Every template that applies to [pkg] + this notification, ordered the way
  /// they are evaluated: ignore rules first (app-scoped before generic), then
  /// recording rules.
  static Future<List<ParseTemplate>> candidatesFor(
      String pkg, String title, String text) async {
    final all = await getAll();
    final own = <ParseTemplate>[];
    final generic = <ParseTemplate>[];
    for (final t in all) {
      if (!_appliesTo(t, title, text)) continue;
      if (t.package.trim() == pkg) {
        own.add(t);
      } else if (t.isGeneric && pkg.isNotEmpty) {
        generic.add(t);
      }
    }
    final ignores = <ParseTemplate>[];
    final adds = <ParseTemplate>[];
    for (final t in [...own, ...generic]) {
      (t.ignore || t.hitsIgnoreKeyword(title, text) ? ignores : adds).add(t);
    }
    return [...ignores, ...adds];
  }

  /// The rule that decides what happens with this notification, if any.
  /// An `ignore` rule (explicit or keyword-driven) wins over a recording rule.
  /// Chooses the structure that should be used when the app has no template of
  /// its own: a template applies only if every anchor word it relies on appears
  /// in the notification and its structure actually yields an amount. This is
  /// how a new app that formats like a known one can reuse its structure
  /// without inheriting its merchant or card lists.
  static Future<ParseTemplate?> structureDonor(
      String title, String text) async {
    final raw = '$title $text';
    final lower = raw.toLowerCase();
    final all = await getAll();
    ParseTemplate? best;
    for (final t in all) {
      if (t.ignore || t.package.trim().isEmpty) continue;
      final words = [
        ExpenseParser.anchorWord(t.shopFrom),
        ExpenseParser.anchorWord(t.placeFrom),
        ExpenseParser.anchorWord(t.paymentFrom),
      ].whereType<String>();
      if (words.any((w) => !lower.contains(w.toLowerCase()))) continue;
      final parsed = ExpenseParser.parseStructured(
        title,
        text,
        shopFrom: t.shopFrom,
        placeFrom: t.placeFrom,
        paymentFrom: t.paymentFrom,
      );
      if (parsed?.amount == null) continue;
      // Prefer the template that explains the most fields.
      final score = (parsed!.shop.isNotEmpty ? 1 : 0) +
          (parsed.address.isNotEmpty ? 1 : 0) +
          (parsed.paymentMethod.isNotEmpty ? 1 : 0);
      if (best == null || score > 0) {
        best = t;
        break;
      }
    }
    return best;
  }

  static Future<ParseTemplate?> decide(
      String pkg, String title, String text) async {
    final list = await candidatesFor(pkg, title, text);
    if (list.isEmpty) return null;
    return list.first;
  }

  /// Picks the recording template for a notification, keeping title and body
  /// separate so title-keyword ignore rules can be evaluated.
  ///
  /// Among the templates that could apply, the one that actually resolves this
  /// notification wins over mere storage order: two rules for the same app (one
  /// taught, one created earlier and never taught) used to be chosen by order,
  /// so the same kind of notification opened with one rule one minute and the
  /// other rule the next minute.
  static Future<ParseTemplate?> findForNotification(
      String pkg, String title, String text) async {
    final list = await candidatesFor(pkg, title, text);
    ParseTemplate? best;
    var bestScore = -1;
    for (final t in list) {
      if (t.ignore || t.hitsIgnoreKeyword(title, text)) continue;
      final score = resolveScore(t, title, text);
      if (score > bestScore) {
        best = t;
        bestScore = score;
      }
    }
    if (best != null) return best;
    if (title.isNotEmpty || text.isNotEmpty) return null;
    return findFor(pkg);
  }

  /// How much a template actually pulls out of this notification: shop, card
  /// and branch count; the template taught from this very wording gets a small
  /// edge so a tie does not flip between two equally good rules.
  static int resolveScore(ParseTemplate t, String title, String text) {
    var score = 0;
    final layouts = [ExpenseParser.primaryVariant(t), ...t.variants];
    final parsed = ExpenseParser.pickLayout(layouts, title, text).$2;
    if (parsed != null) {
      if (parsed.shop.trim().isNotEmpty) score += 40;
      if (parsed.paymentMethod.trim().isNotEmpty) score += 30;
      if (parsed.address.trim().isNotEmpty) score += 10;
    }
    if (t.sampleText.trim().isNotEmpty &&
        normalizeForMatch(t.sampleText) == normalizeForMatch(text)) {
      score += 5;
    }
    return score;
  }

  /// Picks the template used to extract fields (skips ignore rules).
  /// This app's two templates, split by kind.
  static Future<(ParseTemplate?, ParseTemplate?)> pairFor(String pkg) async {
    final all = await getAll();
    ParseTemplate? rec;
    ParseTemplate? ign;
    for (final t in all) {
      if (t.package.trim() != pkg.trim()) continue;
      if (t.ignore) {
        ign ??= t;
      } else {
        rec ??= t;
      }
    }
    return (rec, ign);
  }
  static Future<ParseTemplate?> findFor(String pkg, [String sample = '']) async {
    if (sample.trim().isNotEmpty) {
      final list = await candidatesFor(pkg, '', sample);
      for (final t in list) {
        if (!t.ignore && !t.hitsIgnoreKeyword('', sample)) return t;
      }
      return null;
    }
    final all = await getAll();
    for (final t in all) {
      if (t.package.trim() == pkg && !t.ignore) return t;
    }
    for (final t in all) {
      if (t.isGeneric && !t.ignore) return t;
    }
    return null;
  }

  // ---- Tokenizer & pattern generation ------------------------------------

  /// Splits [sample] into word / number / punctuation fragments, keeping their
  /// character offsets. "RM124.65" becomes "RM" + "124.65"; "myTNB_App." keeps
  /// the trailing period as its own token.
  static List<TemplateToken> tokenize(String sample) {
    final out = <TemplateToken>[];
    final re = RegExp(
        r"[0-9][0-9,]*(?:\.[0-9]+)?|[A-Za-z_]+|[^\sA-Za-z0-9_]");
    for (final m in re.allMatches(sample)) {
      out.add(TemplateToken(m.group(0)!, m.start, m.end));
    }
    return out;
  }

  static bool _isNumeric(String s) =>
      RegExp(r'[0-9]').hasMatch(s) && RegExp(r'^\s*[0-9.,]+\s*$').hasMatch(s);

  /// The nearest word to the left of [position] that is glued to it (separated
  /// only by whitespace). Returns null when there is no usable anchor.
  static String? _leftAnchor(
      String sample, List<TemplateToken> toks, int position) {
    for (var i = toks.length - 1; i >= 0; i--) {
      final t = toks[i];
      if (t.end <= position) {
        if (t.start >= position) continue;
        final gap = sample.substring(t.end, position);
        if (gap.trim().isNotEmpty) return null;
        if (_isNumeric(t.text)) return null;
        return t.text;
      }
    }
    return null;
  }

  /// Turns annotations into regexes.
  ///
  /// The generated patterns anchor on the word immediately to the left of the
  /// annotated fragment, so "You have paid RM124.65 for myTNB_App." becomes
  /// `paid\s*RM\s*([0-9][0-9,]*\.?[0-9]*)` and `for\s*([A-Za-z0-9]...)`.
  static GeneratedPatterns generate(ParseTemplate t) {
    final sample = t.sampleText;
    final toks = tokenize(sample);
    final amount = t.amountSpan;
    final currency = t.currencySpan;
    final merchant = t.merchantSpan;

    // --- amount ---------------------------------------------------------
    var amountPattern = '';
    if (amount != null && amount.isValid) {
      final unitText = currency?.slice(sample) ?? '';
      final anchorPos = currency != null && currency.isValid
          ? currency.start
          : amount.start;
      final left = _leftAnchor(sample, toks, anchorPos);
      final anchorPart =
          left == null ? '' : '${RegExp.escape(left)}\\s*';
      final unitPart = unitText.isNotEmpty
          ? '${RegExp.escape(unitText)}\\s*'
          : r'(?:RM|MYR|SGD|US\$|S\$|\$|€|£|¥)?\s*';
      amountPattern = '$anchorPart$unitPart([0-9][0-9,]*\\.?[0-9]*)';
    }

    // --- currency -------------------------------------------------------
    final currencyCode = currency == null ? '' : currency.slice(sample).trim();
    final currencyIso = Currencies.fromMarker(currencyCode) ??
        (t.currency.isNotEmpty ? t.currency : '');

    // --- merchant -------------------------------------------------------
    var merchantPattern = '';
    if (merchant != null && merchant.isValid) {
      final left = _leftAnchor(sample, toks, merchant.start);
      final anchorPart =
          left == null ? '' : '${RegExp.escape(left)}\\s*';
      // Selected words: use the FIRST selected word as a required anchor and
      // keep the tail permissive, so a multi-word merchant
      // ("PASARAYA MATAHARI U5 SUBA") is captured as one value while still
      // tolerating a different branch/outlet suffix.
      final selectedTokens = toks.where((t) => merchant.containsToken(t)).toList();
      if (selectedTokens.length > 1) {
        final head = RegExp.escape(selectedTokens.first.text);
        merchantPattern =
            '$anchorPart($head[A-Za-z0-9 &\'_\\-./@]{0,60})';
      } else {
        merchantPattern =
            '$anchorPart([A-Za-z0-9][A-Za-z0-9 &\'_\\-./@]{0,40})';
      }
    }

    return GeneratedPatterns(
      amountPattern: amountPattern,
      currency: currencyIso,
      merchantPattern: merchantPattern,
    );
  }
}
