import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/pending_store.dart';
import '../widgets/category_style.dart';
import 'add_expense_screen.dart';
import 'pending_screen.dart';

class ExpenseListScreen extends StatefulWidget {
  const ExpenseListScreen({super.key});

  @override
  State<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends State<ExpenseListScreen> {
  final _repo = ExpenseRepository.instance;
  List<Expense> _expenses = [];
  double _monthTotal = 0;
  double _monthIncome = 0;
  double _myShare = 0;
  int _pendingCount = 0;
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
    // 记录 tab shows spending + repayments; income lives in its own tab.
    final expenses = await _repo.getLedger();
    final total = await _repo.monthTotal(DateTime.now());
    final income = await _repo.monthIncome(DateTime.now());
    final pending = await PendingStore.count();
    final now = DateTime.now();
    var mine = 0.0;
    for (final e in expenses) {
      final d = e.dateTime;
      if (e.isExpense && d.year == now.year && d.month == now.month) {
        mine += e.myShare;
      }
    }
    if (!mounted) return;
    setState(() {
      _expenses = expenses;
      _monthTotal = total;
      _monthIncome = income;
      _myShare = mine;
      _pendingCount = pending;
      _loading = false;
    });
  }

  Future<void> _openAdd([Expense? existing]) async {
    if (existing != null && (existing.isMove || existing.isSettle)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(existing.isMove
            ? '转账记录在「设置 → 账户转账」里修改或删除'
            : '结算记录在「设置 → 个人结算」里修改或删除'),
      ));
      return;
    }
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AddExpenseScreen(expense: existing)),
    );
    if (saved == true) _load();
  }

  /// Returns true when the record was deleted (used by swipe-to-delete).
  Future<bool> _confirmDelete(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: Text(
            '${e.displayName.isEmpty ? '' : '${e.displayName} '}RM ${e.amount.toStringAsFixed(2)}'),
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
    if (ok != true) return false;
    await _repo.delete(e.id!);
    return true;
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
                        _MonthHeader(total: _monthTotal, myShare: _myShare, income: _monthIncome),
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
                      if (_pendingCount > 0)
                        Card(
                          margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          color: Colors.orange.shade50,
                          child: ListTile(
                            leading: Icon(Icons.help_outline,
                                color: Colors.orange.shade800),
                            title: Text('有 $_pendingCount 条通知待确认'),
                            subtitle: const Text('点这里选择记账或忽略'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              await Navigator.of(context).push(
                                MaterialPageRoute(
                                    builder: (_) => const PendingScreen()),
                              );
                              _load();
                            },
                          ),
                        ),
                      _MonthHeader(total: _monthTotal, myShare: _myShare, income: _monthIncome),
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
      final dayTotal = items
          .where((e) => e.isExpense)
          .fold<double>(0, (s, e) => s + e.amount);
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
        widgets.add(Dismissible(
          key: ValueKey<int>(e.id ?? e.createdAt),
          direction: DismissDirection.horizontal,
          background: Container(
            color: Colors.blue.shade50,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 24),
            child: Row(
              children: const [
                Icon(Icons.edit_outlined, color: Colors.blue),
                SizedBox(width: 8),
                Text('编辑', style: TextStyle(color: Colors.blue)),
              ],
            ),
          ),
          secondaryBackground: Container(
            color: Colors.red.shade50,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: const [
                Text('删除', style: TextStyle(color: Colors.red)),
                SizedBox(width: 8),
                Icon(Icons.delete_outline, color: Colors.red),
              ],
            ),
          ),
          confirmDismiss: (direction) async {
            // Right-to-left swipe asks before deleting; left-to-right opens
            // the edit form and never removes the row.
            if (direction == DismissDirection.startToEnd) {
              await _openAdd(e);
              return false;
            }
            return await _confirmDelete(e);
          },
          child: _ExpenseTile(
            expense: e,
            onTap: () => _openAdd(e),
            onLongPress: () => _confirmDelete(e),
          ),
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
  final double income;
  const _MonthHeader(
      {required this.total, required this.myShare, required this.income});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;
    final net = income - total;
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
          const SizedBox(height: 6),
          Row(
            children: [
              _pill(scheme, '收入 RM ${income.toStringAsFixed(2)}'),
              const SizedBox(width: 8),
              _pill(scheme, '净现金流 ${net < 0 ? '-' : ''}RM ${net.abs().toStringAsFixed(2)}'),
            ],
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

  Widget _pill(ColorScheme scheme, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.onPrimary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text,
          style: TextStyle(color: scheme.onPrimary, fontSize: 11)),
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
    final isTransfer = expense.isTransfer;
    final isMove = expense.isMove;
    final isSettle = expense.isSettle;
    final color = (isTransfer || isMove || isSettle)
        ? Theme.of(context).colorScheme.tertiary
        : categoryColor(expense.category);
    final time = DateFormat('HH:mm').format(expense.dateTime);
    final parts = <String>[
      if (isMove)
        '${expense.fromAccount} → ${expense.toAccount}'
      else if (isSettle)
        '${expense.payerName == '我' ? '我还 ${expense.counterparty.trim()}' : '${expense.payerName} 还我'}'
            ' · ${expense.scope.label}'
      else if (isTransfer)
        '还款 → ${expense.counterparty.isEmpty ? '未填收款方' : expense.counterparty}'
      else
        expense.categoryLabel,
      time,
    ];
    if (expense.shop.isNotEmpty && expense.shop != expense.merchant) {
      parts.insert(0, expense.shop);
    }
    // 别人付款时付款方式本来就没有意义，不展示以免误读。
    final showPayment = expense.paymentMethod.isNotEmpty &&
        expense.paymentMethod != '其他' &&
        (expense.payerName == '我' || !expense.isExpense);
    if (showPayment) parts.add(expense.paymentMethod);
    if (expense.location.isNotEmpty) parts.add(expense.location);
    final firstLine = parts.join(' · ');
    final second = (isMove || isSettle) ? '' : _splitSummary();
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
                expense.displayName.isEmpty ? '未命名' : expense.displayName,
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
          // A record saved with 「记录地址」off is not waiting for a place —
          // nagging about it would contradict the switch.
          if (expense.placeEnabled &&
              expense.shop.isNotEmpty &&
              expense.location.isEmpty)
            Row(
              children: [
                Icon(Icons.error_outline,
                    size: 12, color: Colors.orange.shade700),
                const SizedBox(width: 4),
                Text('待选地点',
                    style: TextStyle(
                        fontSize: 11, color: Colors.orange.shade700)),
              ],
            ),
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
      trailing: Text(
          isTransfer ? '- $amountText' : amountText,
          style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 15,
              color: isTransfer
                  ? Theme.of(context).colorScheme.tertiary
                  : null)),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}
