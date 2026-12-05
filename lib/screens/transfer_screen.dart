import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/expense_repository.dart';
import '../models/expense.dart';
import '../services/payment_accounts.dart';

/// 账户之间搬钱（Maybank → TNG 充值、提现等）。
///
/// 不产生消费、不产生收入、不碰欠款，只改变两个账户的余额。
class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key});

  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  final _repo = ExpenseRepository.instance;
  List<Expense> _items = [];
  List<PaymentAccount> _accounts = [];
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
    final items = await _repo.getByKind(RecordKind.move);
    final accounts = await PaymentAccountStore.getAll();
    if (!mounted) return;
    setState(() {
      _items = items;
      _accounts = accounts;
      _loading = false;
    });
  }

  Future<void> _add() async {
    if (_accounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('至少需要两个付款账户才能转账。先在「付款方式」里添加账户。')));
      return;
    }
    final draft = await showDialog<Expense>(
      context: context,
      builder: (_) => _TransferDialog(accounts: _accounts),
    );
    if (draft == null) return;
    await _repo.add(draft);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '已转账 RM ${draft.amount.toStringAsFixed(2)}：'
              '${draft.fromAccount} → ${draft.toAccount}')));
    }
  }

  Future<void> _delete(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这笔转账？'),
        content: Text('${e.fromAccount} → ${e.toAccount}\n'
            'RM ${e.amount.toStringAsFixed(2)}\n两个账户的余额会同步回退。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || e.id == null) return;
    await _repo.delete(e.id!);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('账户转账')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '还没有转账记录。\n\n'
                      '账户之间搬钱（例如 Maybank → TNG 充值）记在这里：'
                      '不产生消费、不算收入，只让两个账户的余额一减一加。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, height: 1.6),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final e in _items)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: const Icon(Icons.swap_horiz),
                          title: Text(
                            '${e.fromAccount} → ${e.toAccount}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            [
                              DateFormat('yyyy-MM-dd HH:mm')
                                  .format(e.dateTime),
                              if (e.note.trim().isNotEmpty) e.note.trim(),
                            ].join(' · '),
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'RM ${e.amount.toStringAsFixed(2)}',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.blueGrey.shade700),
                              ),
                              IconButton(
                                tooltip: '删除',
                                icon: const Icon(Icons.delete_outline, size: 20),
                                onPressed: () => _delete(e),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : _add,
        icon: const Icon(Icons.swap_horiz),
        label: const Text('转账'),
      ),
    );
  }
}

class _TransferDialog extends StatefulWidget {
  final List<PaymentAccount> accounts;

  const _TransferDialog({required this.accounts});

  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  final _amountCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  String? _from;
  String? _to;
  DateTime _date = DateTime.now();

  @override
  void initState() {
    super.initState();
    _from = widget.accounts.first.display;
    _to = widget.accounts.length > 1 ? widget.accounts[1].display : null;
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  List<DropdownMenuItem<String>> _options() => widget.accounts
      .map((a) => DropdownMenuItem(value: a.display, child: Text(a.display)))
      .toList();

  void _save() {
    final amount =
        double.tryParse(_amountCtrl.text.trim().replaceAll(',', ''));
    if (amount == null || amount <= 0) return;
    if (_from == null || _to == null) return;
    if (_from == _to) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('转出与转入不能是同一个账户')));
      return;
    }
    Navigator.pop(
      context,
      Expense(
        amount: amount,
        merchant: '账户转账',
        category: '转账',
        subCategory: '账户转账',
        note: _noteCtrl.text.trim(),
        createdAt: _date.millisecondsSinceEpoch,
        kind: RecordKind.move,
        fromAccount: _from!,
        toAccount: _to!,
        paymentMethod: '',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('账户转账'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _from,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '从哪个账户出',
                prefixIcon: Icon(Icons.call_made),
              ),
              items: _options(),
              onChanged: (v) => setState(() => _from = v),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _to,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '转到哪个账户',
                prefixIcon: Icon(Icons.call_received),
              ),
              items: _options(),
              onChanged: (v) => setState(() => _to = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _amountCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: '金额',
                prefixText: 'RM ',
                hintText: '0.00',
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event, size: 18),
              title: Text(DateFormat('yyyy-MM-dd').format(_date),
                  style: const TextStyle(fontSize: 13)),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(DateTime.now().year + 5),
                );
                if (picked != null) setState(() => _date = picked);
              },
            ),
            TextField(
              controller: _noteCtrl,
              decoration: const InputDecoration(
                labelText: '备注（可选）',
                hintText: '例如 TNG 充值',
              ),
            ),
            const SizedBox(height: 6),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '转账不计入消费和收入，只改变两个账户的余额。',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
