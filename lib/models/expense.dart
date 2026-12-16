import 'dart:convert';

/// One split group inside a bill.
///
/// A bill can be divided into several groups, each with its own amount and its
/// own set of people. Example: a RM 60 dinner split as
///   40  -> me + person1 (20 each)
///   20  -> person2 + person3 (10 each)
/// The groups are summed by the caller to check they add up to the bill total.
class SplitGroup {
  double amount;
  List<String> people;

  SplitGroup({required this.amount, required this.people});

  factory SplitGroup.fromJson(Map<String, dynamic> j) => SplitGroup(
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        people: (j['people'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
      );

  Map<String, dynamic> toJson() => {'amount': amount, 'people': people};

  int get count => people.isEmpty ? 1 : people.length;

  double get perPerson => people.isEmpty ? amount : amount / people.length;

  SplitGroup copy() => SplitGroup(amount: amount, people: List.of(people));
}

/// Record type. One table stores three kinds of rows so a single list/stats
/// pipeline can filter them:
/// * [expense]  — 花出去的钱（默认，老数据全部归到这里）
/// * [income]   — 收到的钱（不计入"月总开销"）
/// * [transfer] — 还款 / 转账（谁还给谁），用于冲抵欠款
class RecordKind {
  RecordKind._();

  static const String expense = 'expense';
  static const String income = 'income';
  static const String transfer = 'transfer';

  /// Money moved between the user's own accounts (Maybank → TNG). Not income,
  /// not spending, no debt involved.
  static const String move = 'move';

  /// A personal settlement with someone: they pay the user (their debt shrinks
  /// and an account grows) or the user pays them (the other way round).
  static const String settle = 'settle';

  static const List<String> all = [
    expense,
    income,
    transfer,
    move,
    settle,
  ];

  static String label(String k) {
    switch (k) {
      case income:
        return '收入';
      case transfer:
        return '还款';
      case move:
        return '转账';
      case settle:
        return '结算';
      default:
        return '支出';
    }
  }

  static String safe(String? v) {
    final s = (v ?? '').trim();
    return all.contains(s) ? s : expense;
  }
}

/// Data model for a single expense record.
///
/// [amount] always stores the value converted to the base currency (RM) so the
/// statistics / monthly totals can sum across currencies. When the payment was
/// made in a foreign currency, [currencyAmount] keeps the original amount and
/// [fxRate] the manual rate used to convert it into RM.
class Expense {
  /// v3.9: the record is named by the shop; `merchant` is kept only so old
  /// rows and exports still read sensibly.
  String get displayName {
    if (shop.trim().isNotEmpty) return shop.trim();
    return merchant.trim();
  }

  /// The notification headline, which the listener keeps at the front of
  /// [note] as `标题 · 正文`. Empty for hand-typed records, and for records
  /// whose note was rewritten without the separator.
  String get notifyTitle {
    final raw = (rawText ?? '').trim();
    if (raw.isEmpty) return '';
    final cut = note.indexOf(' · ');
    if (cut > 0) {
      final title = note.substring(0, cut).trim();
      if (title.isNotEmpty && raw.startsWith(title)) return title;
    }
    final body = note.trim();
    if (body.isNotEmpty && raw != body && raw.endsWith(body)) {
      return raw.substring(0, raw.length - body.length).trim();
    }
    return '';
  }

  /// The notification body without the headline — exactly what the template
  /// editor's 示例通知原文 must show, so opening it from a record and from the
  /// scan page produce the same text.
  String get notifyBody {
    final raw = (rawText ?? '').trim();
    if (raw.isEmpty) return '';
    final title = notifyTitle;
    if (title.isNotEmpty && raw.startsWith(title)) {
      return raw.substring(title.length).trimLeft();
    }
    return raw;
  }

  int? id;
  double amount; // always in RM (or base currency) for aggregation
  String merchant;
  String category; // top-level category, e.g. 日常
  String subCategory; // optional sub-category, e.g. 电费
  String note;
  String? sourcePkg;
  String? rawText;
  int createdAt;
  int? updatedAt;

  // ---- Extended fields ------------------------------------------------
  String kind; // expense / income / transfer
  String counterparty; // transfer: 收款方（钱给了谁）；income: 可留空
  String paymentMethod; // Touch n Go / Boost / 现金 / 银行卡 ...
  String location; // human readable address / place
  String shop; // shop / store name (may repeat across branches)
  double? locationLat;
  double? locationLng;
  String payer; // who paid
  List<String> participants; // people splitting the bill (excl. payer)
  /// Whether the payer also bears a share of the bill. Defaults to true; when
  /// false the payer fronted the money but does not split the cost, so the
  /// whole bill is borne by [participants].
  bool payerParticipates;
  List<SplitGroup> splits; // optional explicit split groups
  String currency; // 'RM', 'USD', 'CNY' ...
  double? currencyAmount; // original amount in [currency] (null => == amount)
  double? fxRate; // rate used to convert [currencyAmount] to RM

  /// Account-to-account transfer (kind = move): the account money left.
  String fromAccount;

  /// Account-to-account transfer (kind = move): the account money landed in.
  String toAccount;

  /// Whether this record keeps an address at all. False = the form's
  /// 「记录地址」switch was off (a payment with no branch, or a template / shop
  /// entry that says this app carries no place). Kept on the row so re-opening
  /// the editor shows the same state instead of silently switching it back on.
  bool placeEnabled;

  /// Settlement scope as JSON (kind = settle): a bill month and/or the exact
  /// expense + participant shares this settlement is meant to clear. Empty
  /// means "oldest debt first".
  String settleScope;

  Expense({
    this.id,
    required this.amount,
    required this.merchant,
    required this.category,
    this.subCategory = '',
    required this.note,
    this.sourcePkg,
    this.rawText,
    required this.createdAt,
    this.updatedAt,
    this.kind = RecordKind.expense,
    this.counterparty = '',
    this.paymentMethod = '其他',
    this.location = '',
    this.shop = '',
    this.locationLat,
    this.locationLng,
    this.payer = '',
    this.participants = const [],
    this.payerParticipates = true,
    this.splits = const [],
    this.currency = 'RM',
    this.currencyAmount,
    this.fxRate,
    this.fromAccount = '',
    this.toAccount = '',
    this.settleScope = '',
    this.placeEnabled = true,
  });

  factory Expense.fromMap(Map<String, Object?> m) {
    final cur = (m['currency'] as String?) ?? 'RM';
    final curAmount = m['currency_amount'] as num?;
    final fx = m['fx_rate'] as num?;
    return Expense(
      id: m['id'] as int?,
      amount: (m['amount'] as num).toDouble(),
      merchant: (m['merchant'] as String?) ?? '',
      category: ExpenseCategory.safe((m['category'] as String?) ?? '其他'),
      subCategory: (m['sub_category'] as String?) ?? '',
      note: (m['note'] as String?) ?? '',
      sourcePkg: m['source_pkg'] as String?,
      rawText: m['raw_text'] as String?,
      createdAt: m['created_at'] as int,
      updatedAt: m['updated_at'] as int?,
      kind: RecordKind.safe(m['kind'] as String?),
      counterparty: (m['counterparty'] as String?) ?? '',
      paymentMethod: (m['payment_method'] as String?) ?? '其他',
      location: (m['location'] as String?) ?? '',
      shop: (m['shop'] as String?) ?? '',
      locationLat: (m['location_lat'] as num?)?.toDouble(),
      locationLng: (m['location_lng'] as num?)?.toDouble(),
      payer: (m['payer'] as String?) ?? '',
      participants: _decodeList(m['participants'] as String?),
      payerParticipates: _decodeBool(m['payer_participates'], true),
      splits: _decodeSplits(m['splits'] as String?),
      currency: cur,
      currencyAmount: curAmount?.toDouble(),
      fxRate: fx?.toDouble(),
      fromAccount: (m['from_account'] as String?) ?? '',
      toAccount: (m['to_account'] as String?) ?? '',
      settleScope: (m['settle_scope'] as String?) ?? '',
      placeEnabled: _decodeBool(m['place_enabled'], true),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'amount': amount,
        'merchant': merchant,
        'category': category,
        'sub_category': subCategory,
        'note': note,
        'source_pkg': sourcePkg,
        'raw_text': rawText,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'kind': kind,
        'counterparty': counterparty,
        'payment_method': paymentMethod,
        'location': location,
        'shop': shop,
        'location_lat': locationLat,
        'location_lng': locationLng,
        'payer': payer,
        'participants': jsonEncode(participants),
        'payer_participates': payerParticipates,
        'splits': jsonEncode(splits.map((e) => e.toJson()).toList()),
        'currency': currency,
        'currency_amount': currencyAmount,
        'fx_rate': fxRate,
        'from_account': fromAccount,
        'to_account': toAccount,
        'settle_scope': settleScope,
        'place_enabled': placeEnabled,
      };

  static bool _decodeBool(Object? raw, bool fallback) {
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) return raw == '1' || raw.toLowerCase() == 'true';
    return fallback;
  }

  static List<String> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final v = jsonDecode(raw);
      if (v is List) {
        return v.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
      }
    } catch (_) {}
    return const [];
  }

  static List<SplitGroup> _decodeSplits(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final v = jsonDecode(raw);
      if (v is List) {
        return v
            .whereType<Map>()
            .map((e) => SplitGroup.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  DateTime get dateTime => DateTime.fromMillisecondsSinceEpoch(createdAt);

  bool get isIncome => kind == RecordKind.income;
  bool get isTransfer => kind == RecordKind.transfer;
  bool get isExpense => kind == RecordKind.expense;
  bool get isMove => kind == RecordKind.move;
  bool get isSettle => kind == RecordKind.settle;

  /// True when this record takes money out of / puts money into one of the
  /// user's own accounts. A bill paid by somebody else never does.
  bool get touchesMyAccount {
    if (isMove) return fromAccount.trim().isNotEmpty ||
        toAccount.trim().isNotEmpty;
    if (isExpense) return payerName == '我' && paymentMethod.trim().isNotEmpty;
    return paymentMethod.trim().isNotEmpty;
  }

  /// Settlement direction: true when the other person pays the user.
  bool get settlesIntoMyHand => isSettle && payerName != '我';

  SettleScope get scope => SettleScope.decode(settleScope);

  String get kindLabel => RecordKind.label(kind);

  /// First day of the bill month this record belongs to ("账单月份"): a
  /// repayment is allocated against the months the debt was created in, so
  /// grouping always uses this value.
  DateTime get billMonth => DateTime(dateTime.year, dateTime.month, 1);

  /// True when the payment was made in a currency other than the base RM.
  bool get isForeignCurrency => currency != 'RM';

  /// Original amount in the recorded currency (falls back to [amount]).
  double get amountInCurrency => currencyAmount ?? amount;

  /// Total number of people splitting the bill. The payer counts only when
  /// Total number of people splitting the bill. The payer counts only when
  /// [payerParticipates] is true; otherwise the participants split the bill.
  /// The payer name and participant list are de-duplicated so a name that
  /// appears on both sides is never counted twice.
  int get splitCount {
    final people = <String>{};
    if (payerParticipates) people.add(payerName);
    people.addAll(participants);
    final n = people.length;
    return n <= 0 ? 1 : n;
  }

  /// Amount each person owes for the simple AA case.
  double get splitPerPerson => splitCount <= 0 ? amount : amount / splitCount;

  /// True when the bill was divided into explicit split groups.
  bool get hasSplits => splits.isNotEmpty;

  /// Sum of every split group (should equal [amount]).
  double get splitGroupsTotal =>
      splits.fold<double>(0, (sum, g) => sum + g.amount);

  /// Display name of the person who paid; defaults to 我.
  String get payerName => payer.trim().isEmpty ? '我' : payer.trim();

  /// Per-person share of this bill in RM.
  ///
  /// * With explicit [splits]: each group is divided evenly among its people.
  /// * Without: the whole bill is split evenly between payer + participants.
  Map<String, double> personShares() {
    // Only real spending creates per-person shares; income and repayments
    // must never be counted as someone's consumption.
    if (!isExpense) return const {};
    final out = <String, double>{};
    if (splits.isNotEmpty) {
      for (final g in splits) {
        if (g.people.isEmpty) {
          out[payerName] = (out[payerName] ?? 0) + g.amount;
        } else {
          for (final p in g.people) {
            out[p] = (out[p] ?? 0) + g.perPerson;
          }
        }
      }
      return out;
    }
    final people = <String>[];
    if (payerParticipates) people.add(payerName);
    for (final p in participants) {
      if (!people.contains(p)) people.add(p);
    }
    if (people.isEmpty) {
      out[payerName] = amount;
      return out;
    }
    final each = amount / people.length;
    for (final p in people) {
      out[p] = each;
    }
    return out;
  }

  /// What the payer actually has to bear.
  double get myShare => personShares()[payerName] ?? 0;

  /// What other people owe the payer.
  double get othersShare => amount - myShare;

  /// Combined category label, e.g. 日常·电费.
  String get categoryLabel =>
      subCategory.trim().isEmpty ? category : '$category·$subCategory';
}

/// Fixed set of top-level expense categories used across the app.
class ExpenseCategory {
  ExpenseCategory._();

  static const List<String> all = [
    '餐饮',
    '交通',
    '购物',
    '娱乐',
    '日常',
    '医疗',
    '教育',
    '转账',
    '其他',
  ];

  /// Two-level categories: top level -> suggested sub-categories.
  /// Users may still type a free-form sub-category.
  static const Map<String, List<String>> subOptions = {
    '日常': ['电费', '水费', '网络', '话费', '房租', '保险', '日用品', '物业'],
    '餐饮': ['早餐', '午餐', '晚餐', '咖啡', '外卖', '聚餐'],
    '交通': ['油费', '停车', '公交地铁', '打车', '过路费', '保养'],
    '购物': ['日用', '服饰', '数码', '家居', '美妆'],
    '娱乐': ['电影', '订阅', '游戏', '旅游', '运动'],
    '医疗': ['门诊', '药房', '体检', '住院'],
    '教育': ['学费', '书籍', '课程', '文具'],
    '转账': ['转给他人', '还款', '代付'],
    '其他': ['其他'],
  };

  static bool contains(String c) => all.contains(c);

  /// Maps legacy values (生活 was renamed to 日常) onto the current set.
  static String safe(String c) {
    final v = c.trim();
    if (v.isEmpty) return '其他';
    if (v == '生活') return '日常';
    // Runtime-added categories (CatalogStore) are valid too, so keep them.
    return v;
  }

  static List<String> subsFor(String category) =>
      subOptions[category] ?? const [];
}

/// Predefined payment method choices shown in the add/edit form.
class PaymentMethods {
  PaymentMethods._();

  static const List<String> all = [
    'Touch n Go',
    'Boost',
    'GrabPay',
    'Google Pay',
    'Apple Pay',
    '银行卡',
    '信用卡',
    '现金',
    '转账',
    '其他',
  ];

  static String safe(String v) => all.contains(v) ? v : '其他';
}

/// Currencies offered in the form (ISO code -> native symbol).
class Currencies {
  Currencies._();

  static const Map<String, String> options = {
    'RM': 'RM', // Malaysian Ringgit
    'USD': '\$', // US Dollar
    'CNY': '¥', // Chinese Yuan
    'SGD': 'S\$', // Singapore Dollar
    'EUR': '€', // Euro
    'GBP': '£', // British Pound
    'THB': '฿', // Thai Baht
    'JPY': '¥', // Japanese Yen
    'AUD': 'A\$', // Australian Dollar
    'INR': '₹', // Indian Rupee
  };

  static bool isBase(String c) => c == 'RM';

  /// Best-effort mapping from a currency marker found in a notification.
  static String? fromMarker(String marker) {
    final m = marker.trim().toUpperCase();
    switch (m) {
      case 'RM':
      case 'MYR':
        return 'RM';
      case 'S\$':
      case 'SGD':
        return 'SGD';
      case 'US\$':
      case 'USD':
      case '\$':
        return 'USD';
      case 'CNY':
      case 'RMB':
        return 'CNY';
      case 'EUR':
      case '€':
        return 'EUR';
      case 'GBP':
      case '£':
        return 'GBP';
      case 'THB':
        return 'THB';
      case 'JPY':
        return 'JPY';
      case 'AUD':
        return 'AUD';
      case 'INR':
        return 'INR';
    }
    return null;
  }
}

/// One concrete share a settlement is meant to clear: the participant's part
/// of a specific expense record.
class SettleTarget {
  final int? expenseId;
  final String person;

  const SettleTarget({this.expenseId, required this.person});

  Map<String, dynamic> toJson() => {
        if (expenseId != null) 'expenseId': expenseId,
        'person': person,
      };

  static SettleTarget? fromJson(dynamic j) {
    if (j is! Map) return null;
    final person = (j['person'] ?? '').toString().trim();
    if (person.isEmpty) return null;
    return SettleTarget(
      expenseId: (j['expenseId'] as num?)?.toInt(),
      person: person,
    );
  }
}

/// Which debts a settlement is applied to first.
///
/// Empty scope = "oldest month first" (the behaviour 还款 already had).
/// A [month] pins the settlement to that bill month; [targets] pin it to
/// exactly those expense shares.
class SettleScope {
  final String month; // 'yyyy-MM', empty = any month
  final List<SettleTarget> targets;

  const SettleScope({this.month = '', this.targets = const []});

  static const SettleScope empty = SettleScope();

  bool get isEmpty => month.trim().isEmpty && targets.isEmpty;

  bool get hasMonth => month.trim().isNotEmpty;

  /// First day of the pinned month, or null.
  DateTime? get monthDate {
    final raw = month.trim();
    if (raw.length < 7) return null;
    final y = int.tryParse(raw.substring(0, 4));
    final m = int.tryParse(raw.substring(5, 7));
    if (y == null || m == null || m < 1 || m > 12) return null;
    return DateTime(y, m, 1);
  }

  String get label {
    final parts = <String>[];
    final md = monthDate;
    if (md != null) parts.add('${md.year}-${md.month.toString().padLeft(2, '0')} 月');
    if (targets.isNotEmpty) {
      parts.add('指定 ${targets.length} 笔');
    }
    return parts.isEmpty ? '全部（最早欠款优先）' : parts.join(' · ');
  }

  String encode() {
    if (isEmpty) return '';
    return jsonEncode({
      if (month.trim().isNotEmpty) 'month': month.trim(),
      if (targets.isNotEmpty)
        'targets': targets.map((e) => e.toJson()).toList(),
    });
  }

  static SettleScope decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final v = jsonDecode(raw);
      if (v is! Map) return empty;
      final month = (v['month'] ?? '').toString().trim();
      final targets = (v['targets'] is List)
          ? (v['targets'] as List)
              .map(SettleTarget.fromJson)
              .whereType<SettleTarget>()
              .toList()
          : <SettleTarget>[];
      return SettleScope(month: month, targets: targets);
    } catch (_) {
      return empty;
    }
  }
}
