import '../models/expense.dart';
import 'merchant_classifier.dart';
import 'payment_accounts.dart';
import 'location_service.dart';
import 'parse_template_store.dart';
import 'shop_rules.dart';

/// Result of parsing a captured payment notification.
class ParsedExpense {
  final double? amount;
  final String merchant;
  final String category;
  final String subCategory;
  final String paymentMethod;
  final String currency;

  /// Shop / store name, either extracted by a template or left for the user.
  final String shop;
  final String address;
  final double? lat;
  final double? lng;

  const ParsedExpense({
    this.amount,
    required this.merchant,
    required this.category,
    this.subCategory = '',
    this.paymentMethod = '',
    this.currency = 'RM',
    this.shop = '',
    this.address = '',
    this.lat,
    this.lng,
  });
}

/// Extracts amount / merchant / category / payment method from a raw payment
/// notification.
///
/// Order of resolution:
///   1. A user-defined [ParseTemplate] bound to the posting package (or a
///      generic template). Templates may pin the category / sub-category /
///      currency so a bank notification lands straight in 日常·电费.
///   2. The built-in generic regexes below + the merchant knowledge base.
class ExpenseParser {
  ExpenseParser._();

  /// Amount prefixed with a currency marker — the safest form.
  static final RegExp _currencyAmount = RegExp(
    r'(?:RM|MYR|S\$|SGD|USD|US\$|HKD|THB|IDR|PHP|VND|CNY|RMB|¥|€|£|\$)\s*'
    r'([0-9]{1,3}(?:,[0-9]{3})*(?:[.,][0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)',
    caseSensitive: false,
  );

  /// Bare number with 2 decimals (e.g. "5.50"), used when no currency marker
  /// is present. Requires decimals so timestamps like "04:16" are not caught.
  static final RegExp _bareDecimal = RegExp(
    r'([0-9]{1,3}(?:,[0-9]{3})*[.,][0-9]{2}|[0-9]+[.,][0-9]{2})',
  );

  /// Currency marker at the start of a match, used to detect the currency.
  static final RegExp _currencyMarker = RegExp(
    r'(RM|MYR|S\$|SGD|US\$|USD|HKD|THB|IDR|PHP|VND|CNY|RMB|¥|€|£|\$)',
    caseSensitive: false,
  );

  /// Infers the payment method from the posting package, then falls back to
  /// the notification text.
  static String paymentMethodFrom(String pkg, String text) {
    final lower = '$pkg $text'.toLowerCase();
    if (lower.contains('boost')) return 'Boost';
    if (lower.contains('touchngo') ||
        lower.contains('tng') ||
        lower.contains('touch n go')) {
      return 'Touch n Go';
    }
    if (lower.contains('grab')) return 'GrabPay';
    if (lower.contains('google pay') || lower.contains('googlepay')) {
      return 'Google Pay';
    }
    if (lower.contains('apple pay') || lower.contains('applepay')) {
      return 'Apple Pay';
    }
    if (lower.contains('duitnow') ||
        lower.contains('bank') ||
        lower.contains('transfer') ||
        lower.contains('debit') ||
        lower.contains('credit card') ||
        lower.contains('transaction')) {
      return '转账';
    }
    // Nothing recognisable: leave it empty so the form shows "not chosen"
    // instead of a fake 「其他」 that matches no account.
    return '';
  }

  /// Parses synchronously (amount + merchant + inferred method); category is
  /// resolved asynchronously through the [MerchantClassifier].
  static ParsedExpense parse(String title, String text, {String pkg = ''}) {
    final combined = '$title $text';
    return ParsedExpense(
      amount: _extractAmount(combined),
      merchant: _extractMerchant(title, text),
      category: '其他',
      paymentMethod: paymentMethodFrom(pkg, text),
      currency: _extractCurrency(combined),
    );
  }

  /// Full async parse including two-level auto-categorisation. When [pkg] is
  /// given, a matching user template takes precedence over the built-in rules.
  static Future<ParsedExpense> parseAsync(
    String title,
    String text, {
    String pkg = '',
  }) async {
    ParsedExpense? base;
    final tpl = await ParseTemplateStore.findForNotification(pkg, title, text);
    if (tpl != null) {
      try {
        base = _parseWithTemplate(tpl, title, text);

        if (tpl.paymentRules.isNotEmpty) {
          final acct =
              await PaymentAccountStore.resolve(tpl.paymentRules, '$title $text');
          if (acct.isNotEmpty) {
            base = ParsedExpense(
              amount: base.amount,
              merchant: base.merchant,
              category: base.category,
              subCategory: base.subCategory,
              paymentMethod: acct,
              currency: base.currency,
              shop: base.shop,
              address: base.address,
              lat: base.lat,
              lng: base.lng,
            );
          }
        }

        // Place hint -> real address: search "<shop> <hint>" (e.g.
        // "SUSHIRO 1U") and keep the first hit. Best-effort with a short
        // budget so a slow network never stalls the notification path; the
        // raw hint stays if the lookup fails.
        if ((tpl.placeRules.isNotEmpty || tpl.placeQuery.trim().isNotEmpty) &&
            tpl.placeAddress.trim().isEmpty &&
            tpl.placeLat == null &&
            base.address.trim().isNotEmpty) {
          final hint = base.address.trim();
          // A keyword lifted from the message is combined with the shop name
          // ("SUSHIRO 1U"); a fixed query is used as typed.
          final q = tpl.placeRules.isNotEmpty
              ? '${base.shop.trim()} $hint'.trim()
              : hint;
          try {
            final res = await LocationService.searchPlaces(q, limit: 3)
                .timeout(const Duration(seconds: 8));
            if (res.places.isNotEmpty) {
              final p0 = res.places.first;
              if (p0.address.trim().isNotEmpty) {
                base = ParsedExpense(
                  amount: base.amount,
                  merchant: base.merchant,
                  category: base.category,
                  subCategory: base.subCategory,
                  paymentMethod: base.paymentMethod,
                  currency: base.currency,
                  shop: base.shop,
                  address: p0.address.trim(),
                  lat: p0.lat,
                  lng: p0.lng,
                );
              }
            }
          } catch (_) {
            // keep the hint as-is
          }
        }
      } catch (_) {
        base = null; // bad user regex -> fall back to generic rules
      }
    }
    base ??= parse(title, text, pkg: pkg);

    // A loose word ("Boost", "Maybank", "transfer") becomes one of the user's
    // own accounts when it matches; otherwise the field stays empty rather than
    // being filled with a value the dropdown does not contain.
    if (base.paymentMethod.isNotEmpty) {
      final matched = await PaymentAccountStore.matchDisplay(base.paymentMethod);
      if (matched.isNotEmpty && matched != base.paymentMethod) {
        base = ParsedExpense(
          amount: base.amount,
          merchant: base.merchant,
          category: base.category,
          subCategory: base.subCategory,
          paymentMethod: matched,
          currency: base.currency,
          shop: base.shop,
          address: base.address,
          lat: base.lat,
          lng: base.lng,
        );
      }
    }

    // A template that pins a category wins over the knowledge base.
    if (base.category.isNotEmpty && base.category != '其他') {
      return base;
    }

    final hint = '$title $text';
    final mc = await MerchantClassifier.classifyFull(base.merchant, hint);
    return ParsedExpense(
      amount: base.amount,
      merchant: base.merchant,
      category: mc.category,
      subCategory: mc.subCategory,
      paymentMethod: base.paymentMethod,
      currency: base.currency,
      shop: base.shop,
      address: base.address,
      lat: base.lat,
      lng: base.lng,
    );
  }

  /// Applies a user template. Empty fields fall back to the generic parser.
  static ParsedExpense _parseWithTemplate(
    ParseTemplate t,
    String title,
    String text,
  ) {
    final combined = '$title $text';

    double? amount;
    if (t.amountPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.amountPattern, combined);
      if (m != null) {
        amount = _toDouble(_groupOrWhole(m));
      }
    }
    amount ??= _extractAmount(combined);

    String merchant = '';
    if (t.merchantPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.merchantPattern, combined);
      if (m != null) merchant = _cleanMerchant(_groupOrWhole(m));
    }
    if (merchant.isEmpty) merchant = _extractMerchant(title, text);

    String shop = '';
    if (t.shopRules.isNotEmpty) {
      shop = ShopRuleEngine.resolve(t.shopRules, combined);
    }
    if (shop.isEmpty && t.shopPattern.trim().isNotEmpty) {
      final m = _firstMatch(t.shopPattern, combined);
      if (m != null) shop = _cleanMerchant(_groupOrWhole(m));
    }
    if (shop.isEmpty && !t.ignore) shop = merchant;
    if (shop.isNotEmpty) merchant = shop;

    final method = t.paymentMethod.trim().isNotEmpty
        ? t.paymentMethod.trim()
        : paymentMethodFrom('', combined);

    final currency = t.currency.trim().isNotEmpty
        ? t.currency.trim()
        : _extractCurrency(combined);

    // Place hint: when the template has no fixed address, the notification
    // itself may name the branch ("... 1U ..."). It is kept as the address and
    // resolved to a real place in [parseAsync].
    String placeHint = '';
    if (t.placeRules.isNotEmpty) {
      placeHint = ShopRuleEngine.resolve(t.placeRules, combined).trim();
    }
    final fixedPlace = t.placeAddress.trim();
    final fixedQuery = t.placeQuery.trim();
    // A rename only applies when the template really pins a place, otherwise
    // the hint must stay searchable.
    final alias = t.placeName.trim();
    final pinned = fixedPlace.isNotEmpty || t.placeLat != null;
    final resolvedAddress = (alias.isNotEmpty && pinned)
        ? alias
        : (fixedPlace.isNotEmpty
            ? fixedPlace
            : (placeHint.isNotEmpty ? placeHint : fixedQuery));

    return ParsedExpense(
      amount: amount,
      merchant: merchant,
      category: t.category.trim().isEmpty ? '其他' : t.category.trim(),
      subCategory: t.subCategory.trim(),
      paymentMethod: method,
      currency: currency,
      shop: shop,
      address: resolvedAddress,
      lat: t.placeLat,
      lng: t.placeLng,
    );
  }

  static RegExpMatch? _firstMatch(String pattern, String haystack) {
    final re = RegExp(pattern, caseSensitive: false, multiLine: true);
    return re.firstMatch(haystack);
  }

  static String _groupOrWhole(RegExpMatch m) =>
      (m.groupCount >= 1 && m.group(1) != null) ? m.group(1)! : m.group(0)!;

  /// Strips trailing punctuation a generated pattern may have swallowed.
  static String _cleanMerchant(String raw) => raw
      .trim()
      .replaceAll(RegExp(r'[.,;:，。；：]+$'), '')
      .replaceAll(RegExp(r'\s+via\s*\w*$'), '')
      .trim();

  static double? _toDouble(String raw) {
    var s = raw.replaceAll(RegExp(r'[^0-9.,]'), '');
    if (s.contains('.') && s.contains(',')) {
      s = s.replaceAll(',', ''); // 1,234.56 -> thousands separator
    } else if (s.contains(',')) {
      final parts = s.split(',');
      if (parts.length == 2 && parts[1].length <= 2) {
        s = '${parts[0]}.${parts[1]}'; // 5,50 -> comma as decimal
      } else {
        s = s.replaceAll(',', ''); // 1,234 -> thousands separator
      }
    }
    return double.tryParse(s);
  }

  static String _extractCurrency(String combined) {
    final m = _currencyMarker.firstMatch(combined);
    if (m == null) return 'RM';
    return Currencies.fromMarker(m.group(1)!) ?? 'RM';
  }

  static double? _extractAmount(String combined) {
    final cm = _currencyAmount.firstMatch(combined);
    if (cm != null) {
      final v = _toDouble(cm.group(1)!);
      if (v != null && v > 0) return v;
    }
    final dm = _bareDecimal.firstMatch(combined);
    if (dm != null) {
      final v = _toDouble(dm.group(1)!);
      if (v != null && v > 0) return v;
    }
    return null;
  }

  static String _extractMerchant(String title, String text) {
    // Prefer "to XXX via ..." first so Boost's "7-Eleven via Boost" keeps the
    // merchant (7-Eleven) and drops the wallet name.
    final patterns = [
      RegExp(r"(?:paid\s+to|pay\s+to|payment\s+to)\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{1,40}?)\s+via\b",
          caseSensitive: false),
      RegExp(r"\bto\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{1,40}?)\s+via\b",
          caseSensitive: false),
      RegExp(r"(?:paid\s+to|pay\s+to|payment\s+to)\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})",
          caseSensitive: false),
      RegExp(r"\bto\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})\b",
          caseSensitive: false),
      RegExp(r"\bat\s+([A-Za-z0-9][A-Za-z0-9 &'\.\-]{2,40})\b",
          caseSensitive: false),
      // Bank style: "You have paid RM124.65 for myTNB_App."
      RegExp(r"\bfor\s+([A-Za-z0-9][A-Za-z0-9 &'\._\-]{2,40})",
          caseSensitive: false),
    ];
    for (final reg in patterns) {
      final m = reg.firstMatch(text) ?? reg.firstMatch(title);
      if (m != null) {
        final name = _cleanMerchant(m.group(1)!);
        if (!_looksLikeWalletApp(name)) return name;
      }
    }
    // Fallback: use the title if it reads like a merchant name.
    final t = title.trim();
    if (t.isNotEmpty && !_looksLikeWalletApp(t) && !t.contains('RM')) {
      return _cleanMerchant(t);
    }
    return '';
  }

  static bool _looksLikeWalletApp(String s) {
    final lower = s.toLowerCase();
    return lower.contains('wallet') ||
        lower.contains('touch') ||
        lower.contains('boost') ||
        lower.contains('grab') ||
        lower.contains('bank') ||
        lower.contains('payment') ||
        lower.contains('success') ||
        lower.contains('you have') ||
        lower.contains('transaction') ||
        lower.contains('tng');
  }
}
