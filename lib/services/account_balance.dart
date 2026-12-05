import '../models/expense.dart';
import '../db/expense_repository.dart';
import 'payment_accounts.dart';

/// Running balance of one payment account.
class AccountBalance {
  final PaymentAccount account;
  final double initial;

  /// Initial + everything that moved through the account.
  final double current;

  /// Records that actually touched this account.
  final int recordCount;

  const AccountBalance({
    required this.account,
    required this.initial,
    required this.current,
    required this.recordCount,
  });

  double get delta => current - initial;
}

/// Sums every record that touched a payment account.
///
/// Only money that really moved matters: a bill paid by somebody else, an
/// income that never landed in an account, or a settlement the other person
/// made without naming an account never change these numbers.
class AccountBalanceService {
  AccountBalanceService._();

  static Future<List<AccountBalance>> computeAll() async {
    final accounts = await PaymentAccountStore.getAll();
    final records = await ExpenseRepository.instance.allForLedger();
    return accounts.map((a) => compute(a, records)).toList();
  }

  static AccountBalance compute(PaymentAccount account, List<Expense> records) {
    final display = account.display;
    final start = account.balanceStart;
    var total = account.initialBalance;
    var count = 0;
    for (final e in records) {
      if (start != null && e.dateTime.isBefore(start)) continue;
      final d = _deltaFor(e, display);
      if (d == 0) continue;
      // A zero delta can still be a real (zero-amount) record; only count
      // rows that name this account.
      if (!_touches(e, display)) continue;
      total += d;
      count++;
    }
    return AccountBalance(
      account: account,
      initial: account.initialBalance,
      current: total,
      recordCount: count,
    );
  }

  static bool _touches(Expense e, String display) {
    if (e.isMove) {
      return e.fromAccount.trim() == display || e.toAccount.trim() == display;
    }
    return e.paymentMethod.trim() == display;
  }

  static double _deltaFor(Expense e, String display) {
    if (e.isExpense) {
      // Only the user's own money leaves an account.
      if (e.payerName != '我') return 0;
      return e.paymentMethod.trim() == display ? -e.amount : 0;
    }
    if (e.isIncome) {
      return e.paymentMethod.trim() == display ? e.amount : 0;
    }
    if (e.isTransfer) {
      if (e.paymentMethod.trim() != display) return 0;
      if (e.payerName == '我') return -e.amount; // 我还钱给别人
      if (e.counterparty.trim() == '我') return e.amount; // 别人还钱给我
      return 0;
    }
    if (e.isMove) {
      var d = 0.0;
      if (e.fromAccount.trim() == display) d -= e.amount;
      if (e.toAccount.trim() == display) d += e.amount;
      return d;
    }
    if (e.isSettle) {
      if (e.paymentMethod.trim() != display) return 0;
      return e.payerName == '我' ? -e.amount : e.amount;
    }
    return 0;
  }
}
