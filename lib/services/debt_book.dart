import '../models/expense.dart';

/// One outstanding debt created by a split bill: [debtor] owes [creditor]
/// [remaining] RM that came from a bill paid in [month].
class DebtItem {
  final String debtor;
  final String creditor;
  final DateTime month;

  /// The record this share came from, so a settlement can be pinned to one
  /// exact bill instead of the oldest one.
  final int? expenseId;
  final double amount;
  double remaining;
  final String note;

  DebtItem({
    required this.debtor,
    required this.creditor,
    required this.month,
    this.expenseId,
    required this.amount,
    required this.remaining,
    this.note = '',
  });

  bool get settled => remaining <= 0.005;
}

/// Turns split bills plus repayment records into a running debt balance.
///
/// Rules (confirmed with the user):
/// * Only 支出 records create debts — the payer fronted the money, so every
///   other share holder owes the payer that share.
/// * A 还款 record (kind = transfer) moves money from its payer to
///   [Expense.counterparty] and is applied **FIFO by bill month**: the oldest
///   outstanding month is settled first.
/// * Anything repaid beyond the outstanding amount is kept as "prepaid" so it
///   is not silently lost.
class DebtBook {
  final List<DebtItem> items;
  final List<PrepaymentItem> prepayments;

  DebtBook._(this.items, this.prepayments);

  static DebtBook build(Iterable<Expense> records) {
    final items = <DebtItem>[];
    for (final e in records) {
      if (!e.isExpense) continue;
      final shares = e.personShares();
      for (final entry in shares.entries) {
        if (entry.key == e.payerName) continue;
        if (entry.value <= 0.004) continue;
        items.add(DebtItem(
          debtor: entry.key,
          creditor: e.payerName,
          month: e.billMonth,
          expenseId: e.id,
          amount: entry.value,
          remaining: entry.value,
          note: e.displayName,
        ));
      }
    }

    // Oldest bill month first, so repayments settle the oldest debt.
    items.sort((a, b) {
      final c = a.month.compareTo(b.month);
      return c != 0 ? c : a.debtor.compareTo(b.debtor);
    });

    // Repayments and settlements both clear debt; a settlement may name the
    // month or the exact shares it is meant for, and only falls back to the
    // oldest month when there is money left over.
    final payments = records
        .where((e) => e.isTransfer || e.isSettle)
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    final prepayments = <PrepaymentItem>[];
    for (final p in payments) {
      var left = p.amount;
      final from = p.payerName;
      final to = p.counterparty.trim();
      if (to.isEmpty) continue;

      final scope = p.isSettle ? p.scope : SettleScope.empty;
      if (!scope.isEmpty) {
        final month = scope.monthDate;
        for (final it in items) {
          if (left <= 0.004) break;
          if (it.debtor != from || it.creditor != to || it.settled) continue;
          if (month != null &&
              (it.month.year != month.year || it.month.month != month.month)) {
            continue;
          }
          if (scope.targets.isNotEmpty) {
            final pinned = scope.targets.any((t) =>
                t.person == it.debtor &&
                (t.expenseId == null || t.expenseId == it.expenseId));
            if (!pinned) continue;
          }
          final use = left >= it.remaining ? it.remaining : left;
          it.remaining -= use;
          left -= use;
        }
      }

      // Whatever the scope did not cover goes to the oldest outstanding bill.
      for (final it in items) {
        if (left <= 0.004) break;
        if (it.debtor != from || it.creditor != to || it.settled) continue;
        final use = left >= it.remaining ? it.remaining : left;
        it.remaining -= use;
        left -= use;
      }
      if (left > 0.004) {
        prepayments.add(PrepaymentItem(
          payer: from,
          payee: to,
          month: p.billMonth,
          amount: left,
        ));
      }
    }

    return DebtBook._(items, prepayments);
  }

  /// Everyone who still owes [me] → total amount.
  Map<String, double> owedToMe(String me) {
    final out = <String, double>{};
    for (final it in items) {
      if (it.settled || it.creditor != me) continue;
      out[it.debtor] = (out[it.debtor] ?? 0) + it.remaining;
    }
    return out;
  }

  /// Everyone [me] still owes → total amount.
  Map<String, double> iOwe(String me) {
    final out = <String, double>{};
    for (final it in items) {
      if (it.settled || it.debtor != me) continue;
      out[it.creditor] = (out[it.creditor] ?? 0) + it.remaining;
    }
    return out;
  }

  /// [me]'s own outstanding total (receivable − payable).
  double netFor(String me) =>
      _sum(owedToMe(me)) - _sum(iOwe(me));

  /// Net position with one person: positive = they still owe you,
  /// negative = you still owe them. This is the number 结算 shows.
  double netForPerson(String me, String person) =>
      (owedToMe(me)[person] ?? 0) - (iOwe(me)[person] ?? 0);

  double _sum(Map<String, double> m) =>
      m.values.fold<double>(0, (a, b) => a + b);

  /// Outstanding debts grouped by bill month for [person].
  ///
  /// [asCreditor] true → what others still owe this person;
  /// false → what this person still owes others.
  Map<DateTime, double> byMonth(String person, {required bool asCreditor}) {
    final out = <DateTime, double>{};
    for (final it in items) {
      if (it.settled) continue;
      if (asCreditor ? it.creditor != person : it.debtor != person) continue;
      out[it.month] = (out[it.month] ?? 0) + it.remaining;
    }
    return out;
  }

  /// Outstanding debts for one exact direction: [debtor] still owes
  /// [creditor]. Both sides must match, so the UI can show "P1 还欠我" and
  /// "我欠 P1" without mixing the two up.
  Map<DateTime, double> byMonthBetween({
    required String debtor,
    required String creditor,
  }) {
    final out = <DateTime, double>{};
    for (final it in items) {
      if (it.settled) continue;
      if (it.debtor != debtor || it.creditor != creditor) continue;
      out[it.month] = (out[it.month] ?? 0) + it.remaining;
    }
    return out;
  }

  /// Outstanding debts involving [person], optionally narrowed to one
  /// counterparty / one bill month.
  List<DebtItem> outstanding({
    required String person,
    bool asCreditor = true,
    String? counterparty,
    DateTime? month,
  }) {
    return items.where((it) {
      if (it.settled) return false;
      if (asCreditor ? it.creditor != person : it.debtor != person) {
        return false;
      }
      final other = asCreditor ? it.debtor : it.creditor;
      if (counterparty != null && counterparty.isNotEmpty &&
          other != counterparty) {
        return false;
      }
      if (month != null &&
          (it.month.year != month.year || it.month.month != month.month)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Prepayments (over-repaid) made by [person].
  List<PrepaymentItem> prepaidBy(String person) =>
      prepayments.where((p) => p.payer == person).toList();
}

class PrepaymentItem {
  final String payer;
  final String payee;
  final DateTime month;
  final double amount;

  PrepaymentItem({
    required this.payer,
    required this.payee,
    required this.month,
    required this.amount,
  });
}
