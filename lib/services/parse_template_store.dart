import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../models/expense.dart';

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
class ParseTemplate {
  final String id;
  final String label;

  /// Target app package name. Empty means "applies to any app" (generic).
  final String package;

  /// The sample notification text the user annotated.
  final String sampleText;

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

  const ParseTemplate({
    required this.id,
    required this.label,
    this.package = '',
    this.sampleText = '',
    this.amountSpan,
    this.currencySpan,
    this.merchantSpan,
    this.amountPattern = '',
    this.merchantPattern = '',
    this.paymentMethod = '',
    this.category = '',
    this.subCategory = '',
    this.currency = '',
  });

  bool get isGeneric => package.trim().isEmpty;

  bool get hasAnnotation => amountSpan != null || merchantSpan != null;

  ParseTemplate copyWith({
    String? label,
    String? package,
    String? sampleText,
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
  }) =>
      ParseTemplate(
        id: id,
        label: label ?? this.label,
        package: package ?? this.package,
        sampleText: sampleText ?? this.sampleText,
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
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'package': package,
        'sampleText': sampleText,
        'amountSpan': amountSpan?.toJson(),
        'currencySpan': currencySpan?.toJson(),
        'merchantSpan': merchantSpan?.toJson(),
        'amountPattern': amountPattern,
        'merchantPattern': merchantPattern,
        'paymentMethod': paymentMethod,
        'category': category,
        'subCategory': subCategory,
        'currency': currency,
      };

  factory ParseTemplate.fromJson(Map<String, dynamic> j) => ParseTemplate(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        package: (j['package'] ?? '').toString(),
        sampleText: (j['sampleText'] ?? '').toString(),
        amountSpan: TextSpanRange.fromJson(j['amountSpan']),
        currencySpan: TextSpanRange.fromJson(j['currencySpan']),
        merchantSpan: TextSpanRange.fromJson(j['merchantSpan']),
        amountPattern: (j['amountPattern'] ?? '').toString(),
        merchantPattern: (j['merchantPattern'] ?? '').toString(),
        paymentMethod: (j['paymentMethod'] ?? '').toString(),
        category: (j['category'] ?? '').toString(),
        subCategory: (j['subCategory'] ?? '').toString(),
        currency: (j['currency'] ?? '').toString(),
      );
}

/// Persists [ParseTemplate]s in SharedPreferences as a JSON list.
class ParseTemplateStore {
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

  static Future<void> saveAll(List<ParseTemplate> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  /// Picks the best template for a package: an exact package match wins, then
  /// a generic (package-less) template, otherwise null.
  static Future<ParseTemplate?> findFor(String pkg) async {
    final all = await getAll();
    if (pkg.isNotEmpty) {
      for (final t in all) {
        if (t.package.trim() == pkg) return t;
      }
    }
    for (final t in all) {
      if (t.isGeneric) return t;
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
        r"[0-9][0-9,]*(?:\.[0-9]+)?|[A-Za-z_][A-Za-z0-9_]*|[^\sA-Za-z0-9_]");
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
      merchantPattern =
          '$anchorPart([A-Za-z0-9][A-Za-z0-9 &\'_\\-./@]{0,40})';
    }

    return GeneratedPatterns(
      amountPattern: amountPattern,
      currency: currencyIso,
      merchantPattern: merchantPattern,
    );
  }
}
