import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../screens/add_expense_screen.dart';

/// "收入" tab: income only, kept apart from spending so the 月总开销 headline
/// never mixes money coming in with money going out.
class IncomeScreen extends StatefulWidget {
  const IncomeScreen({super.key});

  @override
  State<IncomeScreen> createState() => _IncomeScreenState();
}

class _IncomeScreenState extends State<IncomeScreen> {
  final _repo = ExpenseRepository.instance;
  List<Expense> _items = [];
  double _monthIncome = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    _repo.addListener(_onChanged);
  }

  @override
  void dispose() {
    _repo.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() => _load();

  Future<void> _load() async {
    final items = await _repo.getByKind(RecordKind.income);
    final monthIncome = await _repo.monthIncome(DateTime.now());
    if (!mounted) return;
    setState(() {
      _items = items;
      _monthIncome = monthIncome;
      _loading = false;
    });
  }

  Future<void> _add([Expense? existing]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AddExpenseScreen(
          expense: existing,
          initialKind: RecordKind.income,
        ),
      ),
    );
    if (saved == true) _load();
  }

  Future<bool> _confirmDelete(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条收入？'),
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
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(title: const Text('收入')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                children: [
                  Container(
                    margin: const EdgeInsets.all(16),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${now.year}年${now.month}月 收入',
                            style: TextStyle(
                                color: scheme.onPrimaryContainer,
                                fontSize: 14)),
                        const SizedBox(height: 8),
                        Text('RM ${_monthIncome.toStringAsFixed(2)}',
                            style: TextStyle(
                                color: scheme.onPrimaryContainer,
                                fontSize: 30,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Text('收入不计入「月总开销」，只用来算净现金流',
                            style: TextStyle(
                                color: scheme.onPrimaryContainer
                                    .withValues(alpha: 0.8),
                                fontSize: 12)),
                      ],
                    ),
                  ),
                  if (_items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 60),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(Icons.savings_outlined,
                                size: 64, color: Colors.grey),
                            SizedBox(height: 12),
                            Text('暂无收入记录\n点右下角「记一笔收入」',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey)),
                          ],
                        ),
                      ),
                    ),
                  for (final e in _items)
                    Dismissible(
                      key: ValueKey<int>(e.id ?? e.createdAt),
                      direction: DismissDirection.horizontal,
                      background: Container(
                        color: Colors.blue.shade50,
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.only(left: 24),
                        child: const Row(
                          children: [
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
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text('删除', style: TextStyle(color: Colors.red)),
                            SizedBox(width: 8),
                            Icon(Icons.delete_outline, color: Colors.red),
                          ],
                        ),
                      ),
                      confirmDismiss: (direction) async {
                        if (direction == DismissDirection.startToEnd) {
                          await _add(e);
                          return false;
                        }
                        return await _confirmDelete(e);
                      },
                      child: ListTile(
                        leading: CircleAvatar(
                          radius: 18,
                          backgroundColor: scheme.primary.withValues(alpha: 0.12),
                          child: Icon(Icons.south_west,
                              size: 18, color: scheme.primary),
                        ),
                        title: Text(
                            e.merchant.isEmpty ? '未命名来源' : e.merchant,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          '${DateFormat('yyyy-MM-dd HH:mm').format(e.dateTime)}'
                          '${e.paymentMethod.isEmpty || e.paymentMethod == '其他' ? '' : ' · ${e.paymentMethod}'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: Text('+ RM ${e.amount.toStringAsFixed(2)}',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: scheme.primary)),
                        onTap: () => _add(e),
                        onLongPress: () => _confirmDelete(e),
                      ),
                    ),
                  const SizedBox(height: 88),
                ],
              ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(),
        icon: const Icon(Icons.add),
        label: const Text('记一笔收入'),
      ),
    );
  }
}
