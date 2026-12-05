import 'package:flutter/foundation.dart';

import '../models/expense.dart';
import 'database_helper.dart';
import '../services/notification_listener.dart';

/// Central state holder: owns the database handle, all read/write operations,
/// and kicks off notification listening. Extends [ChangeNotifier] so the UI
/// refreshes automatically whenever an expense is added/changed/deleted
/// (including ones captured in the background from a notification).
class ExpenseRepository extends ChangeNotifier {
  ExpenseRepository._();
  static final ExpenseRepository instance = ExpenseRepository._();

  final _db = DatabaseHelper.instance;
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    await _db.database;
    NotificationListenerBridge.start(_db,
        onNew: () => notifyListeners(), onPending: () => notifyListeners());
    _initialized = true;
  }

  // ---- CRUD -------------------------------------------------------------

  Future<List<Expense>> getExpenses() async {
    final rows = await _db.query(
        'SELECT * FROM expenses ORDER BY created_at DESC');
    return rows.map(Expense.fromMap).toList();
  }

  /// Rows of one record kind ([RecordKind.expense] / income / transfer).
  Future<List<Expense>> getByKind(String kind) async {
    final rows = await _db.query(
        'SELECT * FROM expenses WHERE kind = ? ORDER BY created_at DESC',
        [kind]);
    return rows.map(Expense.fromMap).toList();
  }

  /// Spending + repayments, i.e. everything the "记录" tab shows.
  Future<List<Expense>> getLedger() async {
    final rows = await _db.query(
        "SELECT * FROM expenses "
        "WHERE kind IN ('expense', 'transfer', 'move', 'settle') "
        'ORDER BY created_at DESC');
    return rows.map(Expense.fromMap).toList();
  }

  Future<List<Expense>> expensesBetween(int startMs, int endMs) async {
    final rows = await _db.query(
      'SELECT * FROM expenses WHERE created_at BETWEEN ? AND ? ORDER BY created_at DESC',
      [startMs, endMs],
    );
    return rows.map(Expense.fromMap).toList();
  }

  Future<Expense> add(Expense e) async {
    final id = await _db.insert(e.toMap());
    e.id = id;
    notifyListeners();
    return e;
  }

  Future<void> update(Expense e) async {
    await _db.update(e.toMap());
    notifyListeners();
  }

  Future<void> delete(int id) async {
    await _db.delete(id);
    notifyListeners();
  }

  /// Re-broadcasts a change after the whole table was replaced outside this
  /// repository (cloud restore), so every listening screen reloads.
  void refreshAfterRestore() => notifyListeners();

  // ---- Stats -------------------------------------------------------------

  /// Total *spent* in the month containing [month]. Income and repayments are
  /// deliberately excluded so the headline number stays "开销".
  Future<double> monthTotal(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT COALESCE(SUM(amount), 0) AS total FROM expenses "
      "WHERE kind = 'expense' AND created_at >= ? AND created_at < ?",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return (rows.first['total'] as num).toDouble();
  }

  /// Income received in [month].
  Future<double> monthIncome(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT COALESCE(SUM(amount), 0) AS total FROM expenses "
      "WHERE kind = 'income' AND created_at >= ? AND created_at < ?",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return (rows.first['total'] as num).toDouble();
  }

  /// Repayments (money handed over) in [month].
  Future<double> monthTransfer(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT COALESCE(SUM(amount), 0) AS total FROM expenses "
      "WHERE kind = 'transfer' AND created_at >= ? AND created_at < ?",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return (rows.first['total'] as num).toDouble();
  }

  /// Sum per category for the month containing [month] (spending only).
  Future<Map<String, double>> categoryTotals(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT category, COALESCE(SUM(amount), 0) AS total FROM expenses "
      "WHERE kind = 'expense' AND created_at >= ? AND created_at < ? "
      "GROUP BY category",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    final out = <String, double>{};
    for (final r in rows) {
      out[r['category'] as String? ?? '其他'] = (r['total'] as num).toDouble();
    }
    return out;
  }

  /// Spending per payment method for [month] — "按付款方式看流水".
  Future<Map<String, double>> paymentTotals(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT payment_method, COALESCE(SUM(amount), 0) AS total FROM expenses "
      "WHERE kind = 'expense' AND created_at >= ? AND created_at < ? "
      "GROUP BY payment_method ORDER BY total DESC",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    final out = <String, double>{};
    for (final r in rows) {
      final k = (r['payment_method'] as String?) ?? '其他';
      out[k.isEmpty ? '其他' : k] = (r['total'] as num).toDouble();
    }
    return out;
  }

  /// Sum per day within [month] for the daily trend line (spending only).
  Future<Map<int, double>> dailyTotals(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await _db.query(
      "SELECT created_at, amount FROM expenses "
      "WHERE kind = 'expense' AND created_at >= ? AND created_at < ?",
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    final days = <int, double>{};
    for (final r in rows) {
      final d = DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int);
      final day = d.day;
      days[day] = (days[day] ?? 0) + (r['amount'] as num).toDouble();
    }
    return days;
  }

  /// Total spent per month for the last [months] months (oldest first).
  Future<List<MonthlyTotal>> monthlyTotals(int months) async {
    final now = DateTime.now();
    final startMonth = DateTime(now.year, now.month - months + 1, 1);
    final rows = await _db.query(
      "SELECT created_at, amount FROM expenses "
      "WHERE kind = 'expense' AND created_at >= ?",
      [startMonth.millisecondsSinceEpoch],
    );
    final totals = <int, double>{};
    for (final r in rows) {
      final d = DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int);
      final key = d.year * 100 + d.month;
      totals[key] = (totals[key] ?? 0) + (r['amount'] as num).toDouble();
    }
    final out = <MonthlyTotal>[];
    for (var i = months - 1; i >= 0; i--) {
      final m = DateTime(now.year, now.month - i, 1);
      final key = m.year * 100 + m.month;
      out.add(MonthlyTotal(m, totals[key] ?? 0));
    }
    return out;
  }

  /// All records, newest first — used by the debt book (needs every month, not
  /// only the current one) and by export.
  Future<List<Expense>> allForLedger() async {
    final rows = await _db.query('SELECT * FROM expenses ORDER BY created_at');
    return rows.map(Expense.fromMap).toList();
  }
}

class MonthlyTotal {
  final DateTime month;
  final double total;
  const MonthlyTotal(this.month, this.total);
}
