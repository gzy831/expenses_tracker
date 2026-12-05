import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Card / wallet categories the user can file accounts under.
class PaymentCategories {
  static const creditCard = '信用卡';
  static const debitCard = '银行卡';
  static const wallet = '电子钱包';
  static const cash = '现金';
  static const transfer = '转账';

  static const all = [creditCard, debitCard, wallet, cash, transfer];
}

/// One concrete way of paying: "Maybank AMEX 信用卡 ····5730".
class PaymentAccount {
  final String id;

  /// Card brand / bank shown first: "Maybank AMEX".
  final String label;

  /// Last four digits, may be empty.
  final String last4;

  /// One of [PaymentCategories.all].
  final String category;

  /// Money the account held when tracking started, used as the baseline of
  /// the running balance shown on 账户余额.
  final double initialBalance;

  /// First day the balance counts from ('yyyy-MM-dd'). Empty = every record
  /// counts (the baseline is the account's balance before the first record).
  final String balanceFrom;

  const PaymentAccount({
    required this.id,
    required this.label,
    this.last4 = '',
    this.category = PaymentCategories.creditCard,
    this.initialBalance = 0,
    this.balanceFrom = '',
  });

  DateTime? get balanceStart {
    final raw = balanceFrom.trim();
    if (raw.length < 10) return null;
    return DateTime.tryParse(raw.substring(0, 10));
  }

  bool get hasInitial => initialBalance.abs() > 0.004 || balanceFrom.isNotEmpty;

  /// What gets written into the record: category is kept out of the text so
  /// the statistics can group by card, not just by type.
  String get display {
    final base = label.trim();
    final cat = category.trim();
    final name =
        (cat.isEmpty || base.endsWith(cat)) ? base : '$base $cat';
    if (last4.trim().isEmpty) return name;
    return '$name ····${last4.trim()}';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'last4': last4,
        'category': category,
        'initialBalance': initialBalance,
        'balanceFrom': balanceFrom,
      };

  static PaymentAccount fromJson(Map<String, dynamic> j) => PaymentAccount(
        id: (j['id'] ?? '').toString(),
        label: (j['label'] ?? '').toString(),
        last4: (j['last4'] ?? '').toString(),
        category: (j['category'] ?? PaymentCategories.creditCard).toString(),
        initialBalance: (j['initialBalance'] as num?)?.toDouble() ?? 0,
        balanceFrom: (j['balanceFrom'] ?? '').toString(),
      );

  PaymentAccount copyWith({
    String? label,
    String? last4,
    String? category,
    double? initialBalance,
    String? balanceFrom,
  }) =>
      PaymentAccount(
        id: id,
        label: label ?? this.label,
        last4: last4 ?? this.last4,
        category: category ?? this.category,
        initialBalance: initialBalance ?? this.initialBalance,
        balanceFrom: balanceFrom ?? this.balanceFrom,
      );
}

/// A rule that maps a fragment of the notification to a [PaymentAccount].
class PaymentRule {
  /// Text that must appear, e.g. "Maybankard 2 Amex Gold" or "ending 5730".
  final String trigger;

  /// [PaymentAccount.id] used when [trigger] matches.
  final String accountId;

  const PaymentRule({required this.trigger, required this.accountId});

  bool get isUsable => trigger.trim().isNotEmpty && accountId.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {'trigger': trigger, 'accountId': accountId};

  static PaymentRule? fromJson(dynamic j) {
    if (j is! Map) return null;
    final trigger = (j['trigger'] ?? '').toString().trim();
    final accountId = (j['accountId'] ?? '').toString().trim();
    if (trigger.isEmpty || accountId.isEmpty) return null;
    return PaymentRule(trigger: trigger, accountId: accountId);
  }
}

/// Persists the user's payment accounts.
class PaymentAccountStore {
  PaymentAccountStore._();

  static const _key = 'payment_accounts';

  static Future<List<PaymentAccount>> getAll() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => PaymentAccount.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveAll(List<PaymentAccount> list) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
        _key, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  static Future<PaymentAccount> add({
    required String label,
    String last4 = '',
    String category = PaymentCategories.creditCard,
    double initialBalance = 0,
    String balanceFrom = '',
  }) async {
    final all = await getAll();
    final acct = PaymentAccount(
      id: 'acc_${DateTime.now().microsecondsSinceEpoch}',
      label: label.trim(),
      last4: last4.trim(),
      category: category,
      initialBalance: initialBalance,
      balanceFrom: balanceFrom,
    );
    await saveAll([...all, acct]);
    return acct;
  }

  static Future<void> update(PaymentAccount acct) async {
    final all = await getAll();
    await saveAll(
        all.map((a) => a.id == acct.id ? acct : a).toList());
  }

  static Future<void> remove(String id) async {
    final all = await getAll();
    await saveAll(all.where((a) => a.id != id).toList());
  }

  /// Maps loose words from a notification ("Boost", "Maybank", "debit") onto
  /// one of the user's own accounts. Returns '' when nothing fits, so the form
  /// can leave the field empty instead of inventing a value such as 「其他」.
  /// Lower-case, punctuation-free form so "••2607", "··2607" and " 2607" are
  /// the same card for matching purposes.
  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static Future<String> matchDisplay(String hint) async {
    final h = hint.trim().toLowerCase();
    if (h.isEmpty) return '';
    final accounts = await getAll();
    if (accounts.isEmpty) return '';
    PaymentAccount? best;
    var bestScore = 0;
    final hn = _norm(hint);
    for (final a in accounts) {
      final hay = '${a.category} ${a.label} ${a.last4}'.toLowerCase();
      final hayN = _norm(hay);
      if (!hay.contains(h) &&
          !(hn.isNotEmpty && hayN.contains(hn)) &&
          !(hn.isNotEmpty && hn.contains(hayN))) {
        continue;
      }
      // Prefer the more specific account when several share a word.
      final score = h.length;
      if (score > bestScore) {
        bestScore = score;
        best = a;
      }
    }
    return best?.display ?? '';
  }

  /// Resolves the account for [text] using the template's [rules].
  /// Longest trigger wins so "Maybankard 2 Amex Gold" beats "Amex".
  static Future<String> resolve(
      List<PaymentRule> rules, String text) async {
    if (rules.isEmpty || text.trim().isEmpty) return '';
    final accounts = await getAll();
    final usable = rules.where((r) => r.isUsable).toList()
      ..sort((a, b) => b.trigger.length - a.trigger.length);
    final textN = _norm(text);
    for (final rule in usable) {
      final trig = rule.trigger.trim();
      // "similar to SQL LIKE": the keyword the user picked has to appear
      // somewhere in the notification, ignoring case, spaces and the dots of
      // a masked card number ("••2607" / "··2607" / "2607").
      final hitExact =
          RegExp(RegExp.escape(trig), caseSensitive: false).hasMatch(text);
      final trigN = _norm(trig);
      final hitLoose = trigN.isNotEmpty && textN.contains(trigN);
      if (!hitExact && !hitLoose) continue;
      final hits = accounts.where((a) => a.id == rule.accountId).toList();
      if (hits.isNotEmpty) return hits.first.display;
    }
    return '';
  }
}
