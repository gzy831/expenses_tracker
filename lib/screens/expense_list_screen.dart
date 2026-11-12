import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../widgets/category_style.dart';
import 'add_expense_screen.dart';

class ExpenseListScreen extends StatefulWidget {
  const ExpenseListScreen({super.key});

  @override
  State<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends State<ExpenseListScreen> {
  final _repo = ExpenseRepository.instance;
  List<Expense> _expenses = [];
  double _monthTotal = 0;
  double _myShare = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    _repo.addListener(_onRepoChanged);
  }

  @override
  void dispose() {
    _repo.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() => _load();

  Future<void> _load() async {
    final expenses = await _repo.getExpenses();
    final total = await _repo.monthTotal(DateTime.now());
    final now = DateTime.now();
    var mine = 0.0;
    for (final e in expenses) {
      final d = e.dateTime;
      if (d.year == now.year && d.month == now.month) {
        mine += e.myShare;
      }
    }
    if (!mounted) return;
    setState(() {
      _expenses = expenses;
      _monthTotal = total;
      _myShare = mine;
      _loading = false;
    });
  }

  Future<void> _openAdd([Expense? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AddExpenseScreen(expense: existing)),
    );
    if (saved == true) _load();
  }

  Future<void> _confirmDelete(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: Text(
            '${e.merchant.isEmpty ? '' : '${e.merchant} '}RM ${e.amount.toStringAsFixed(2)}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok == true) await _repo.delete(e.id!);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('开销记录')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _expenses.isEmpty
                  ? ListView(
                      children: [
                        _MonthHeader(total: _monthTotal, myShare: _myShare),
                        const Padding(
                          padding: EdgeInsets.only(top: 60),
                          child: Center(
                            child: Column(
                              children: [
                                Icon(Icons.receipt_long,
                                    size: 64, color: Colors.grey),
                                SizedBox(height: 12),
                                Text('暂无记录\n付款后会自动抓取，或点右下角手动添加',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: Colors.grey)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    )
                  : ListView(children: [
                      _MonthHeader(total: _monthTotal, myShare: _myShare),
                      ..._buildGroups(_expenses),
                      const SizedBox(height: 88),
                    ]),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openAdd(),
        icon: const Icon(Icons.add),
        label: const Text('添加'),
      ),
    );
  }

  List<Widget> _buildGroups(List<Expense> list) {
    final groups = <String, List<Expense>>{};
    for (final e in list) {
      groups.putIfAbsent(_dateLabel(e.dateTime), () => []).add(e);
    }
    final widgets = <Widget>[];
    groups.forEach((label, items) {
      final dayTotal = items.fold<double>(0, (s, e) => s + e.amount);
      widgets.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: Theme.of(context).textTheme.titleSmall),
            Text('RM ${dayTotal.toStringAsFixed(2)}',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
      ));
      for (final e in items) {
        widgets.add(_ExpenseTile(
          expense: e,
          onTap: () => _openAdd(e),
          onLongPress: () => _confirmDelete(e),
        ));
      }
    });
    return widgets;
  }

  String _dateLabel(DateTime d) {
    const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
    return '${d.year}年${d.month}月${d.day}日 周${weekdays[d.weekday - 1]}';
  }
}

class _MonthHeader extends StatelessWidget {
  final double total;
  final double myShare;
  const _MonthHeader({required this.total, required this.myShare});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [scheme.primary, scheme.tertiary],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${now.year}年${now.month}月 总开销',
              style: TextStyle(color: scheme.onPrimary, fontSize: 14)),
          const SizedBox(height: 8),
          Text(
            'RM ${total.toStringAsFixed(2)}',
            style: TextStyle(
                color: scheme.onPrimary,
                fontSize: 30,
                fontWeight: FontWeight.bold),
          ),
          if ((total - myShare).abs() > 0.01) ...[
            const SizedBox(height: 6),
            Text(
              '其中我承担 RM ${myShare.toStringAsFixed(2)}'
              ' · 他人 RM ${(total - myShare).toStringAsFixed(2)}',
              style: TextStyle(
                  color: scheme.onPrimary.withValues(alpha: 0.85),
                  fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _ExpenseTile extends StatelessWidget {
  final Expense expense;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _ExpenseTile({
    required this.expense,
    required this.onTap,
    required this.onLongPress,
  });

  String _splitSummary() {
    if (expense.hasSplits) {
      final parts = expense.splits.map((g) {
        final who = g.people.isEmpty ? expense.payerName : g.people.join('/');
        return 'RM${g.amount.toStringAsFixed(2)} $who各${g.perPerson.toStringAsFixed(2)}';
      });
      return '分账 ${expense.splits.length} 组 · ${parts.join(' · ')}';
    }
    if (expense.splitCount > 1) {
      return '人均 RM ${expense.splitPerPerson.toStringAsFixed(2)}';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final color = categoryColor(expense.category);
    final time = DateFormat('HH:mm').format(expense.dateTime);
    final parts = <String>[expense.categoryLabel, time];
    if (expense.paymentMethod != '其他' && expense.paymentMethod.isNotEmpty) {
      parts.add(expense.paymentMethod);
    }
    if (expense.location.isNotEmpty) parts.add(expense.location);
    final firstLine = parts.join(' · ');
    final second = _splitSummary();
    final amountText = expense.isForeignCurrency
        ? '${Currencies.options[expense.currency] ?? expense.currency} '
            '${expense.amountInCurrency.toStringAsFixed(2)}'
        : 'RM ${expense.amount.toStringAsFixed(2)}';
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.15),
        child: Icon(categoryIcon(expense.category), color: color),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
                expense.merchant.isEmpty ? '未命名商户' : expense.merchant,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
          if (expense.payer.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Icon(Icons.person,
                  size: 14, color: Theme.of(context).colorScheme.primary),
            ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(firstLine, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (second.isNotEmpty)
            Text(second,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.primary)),
        ],
      ),
      isThreeLine: second.isNotEmpty,
      trailing: Text(amountText,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}
