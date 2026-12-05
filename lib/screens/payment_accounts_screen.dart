import 'package:flutter/material.dart';

import '../services/account_balance.dart';
import '../services/payment_accounts.dart';
import '../widgets/payment_account_dialog.dart';

/// Grouped manager for payment accounts: one category (信用卡 / 银行卡 /
/// 电子钱包 / 现金 / 转账) holds as many concrete cards or wallets as the user
/// wants.
///
/// This screen is the single place accounts are created, and the same
/// [PaymentAccountStore] feeds the record form and the template editor, so a
/// card added here is immediately selectable in both.
class PaymentAccountsScreen extends StatefulWidget {
  const PaymentAccountsScreen({super.key});

  @override
  State<PaymentAccountsScreen> createState() => _PaymentAccountsScreenState();
}

class _PaymentAccountsScreenState extends State<PaymentAccountsScreen> {
  List<PaymentAccount> _accounts = [];
  Map<String, AccountBalance> _balances = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final accounts = await PaymentAccountStore.getAll();
    final balances = await AccountBalanceService.computeAll();
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _balances = {for (final b in balances) b.account.id: b};
      _loading = false;
    });
  }

  double get _totalBalance =>
      _balances.values.fold<double>(0, (sum, b) => sum + b.current);

  Future<void> _add([String? category]) async {
    final draft = await showPaymentAccountDialog(
      context,
      defaultCategory: category ?? PaymentCategories.creditCard,
    );
    if (draft == null) return;
    await savePaymentAccount(draft);
    await _load();
  }

  Future<void> _edit(PaymentAccount acct) async {
    final draft = await showPaymentAccountDialog(context, initial: acct);
    if (draft == null) return;
    await savePaymentAccount(draft);
    await _load();
  }

  Future<void> _delete(PaymentAccount acct) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这个账户？'),
        content: Text('「${acct.display}」\n已记在它名下的历史记录不会改动。'),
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
    if (ok != true) return;
    await PaymentAccountStore.remove(acct.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('付款方式')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    '按类别分组；一个类别下可以有多张卡 / 多个钱包。'
                    '记录表单和解析模板都从这里取账户，加一次就两边都能选。',
                    style: const TextStyle(
                        fontSize: 12, color: Colors.grey, height: 1.4),
                  ),
                ),
                Card(
                  margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.account_balance_wallet, size: 18),
                        const SizedBox(width: 8),
                        const Text('账户合计',
                            style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        Text(
                          'RM ${_totalBalance.toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ),
                for (final cat in PaymentCategories.all) _group(cat),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: const Text('新增账户'),
      ),
    );
  }

  Widget _group(String category) {
    final items = _accounts.where((a) => a.category == category).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
          child: Row(
            children: [
              Icon(_iconFor(category), size: 18, color: Colors.grey.shade700),
              const SizedBox(width: 6),
              Text(
                '$category（${items.length}）',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade800,
                ),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.add, size: 18),
                tooltip: '在「$category」下新增',
                onPressed: () => _add(category),
              ),
            ],
          ),
        ),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(40, 0, 16, 8),
            child: Text('还没有账户',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          )
        else
          for (final a in items)
            ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 40, right: 8),
              title: Text(a.display),
              subtitle: Text(
                [
                  if (a.last4.trim().isNotEmpty) '尾号 ${a.last4}',
                  if (_balances[a.id] != null)
                    '余额 RM ${_balances[a.id]!.current.toStringAsFixed(2)}'
                  else
                    '未设初始金额',
                  if (_balances[a.id] != null && a.balanceFrom.trim().isNotEmpty)
                    '自 ${a.balanceFrom}',
                ].join(' · '),
                style: const TextStyle(fontSize: 11),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    tooltip: '编辑',
                    onPressed: () => _edit(a),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, size: 20),
                    tooltip: '删除',
                    onPressed: () => _delete(a),
                  ),
                ],
              ),
              onTap: () => _edit(a),
            ),
        const Divider(height: 1),
      ],
    );
  }

  IconData _iconFor(String category) {
    switch (category) {
      case PaymentCategories.creditCard:
        return Icons.credit_card;
      case PaymentCategories.debitCard:
        return Icons.account_balance;
      case PaymentCategories.wallet:
        return Icons.wallet;
      case PaymentCategories.cash:
        return Icons.payments;
      case PaymentCategories.transfer:
        return Icons.swap_horiz;
      default:
        return Icons.payment;
    }
  }
}
