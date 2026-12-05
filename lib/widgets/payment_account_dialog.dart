import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/payment_accounts.dart';

/// Shared dialog for creating or editing a payment account.
///
/// Used by Settings (manage accounts), the record form (quick add) and the
/// template editor (pick the account a notification's card maps to), so all
/// three stay on the same data model.
Future<PaymentAccount?> showPaymentAccountDialog(
  BuildContext context, {
  PaymentAccount? initial,
  String defaultCategory = PaymentCategories.creditCard,
}) async {
  final labelCtrl = TextEditingController(text: initial?.label ?? '');
  final last4Ctrl = TextEditingController(text: initial?.last4 ?? '');
  final balanceCtrl = TextEditingController(
      text: initial == null || initial.initialBalance == 0
          ? ''
          : initial.initialBalance.toStringAsFixed(2));
  var category = initial?.category ?? defaultCategory;
  var balanceFrom = initial?.balanceFrom ?? '';
  final isEdit = initial != null;

  final result = await showDialog<PaymentAccount?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(isEdit ? '编辑付款账户' : '新增付款账户'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: category,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '类别'),
              items: PaymentCategories.all
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setLocal(() => category = v ?? category),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: labelCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '名称',
                hintText: '例如 Maybank AMEX / TNG',
              ),
            ),
            TextField(
              controller: last4Ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '尾号（可选）',
                hintText: '5730',
              ),
            ),
            const SizedBox(height: 6),
            const Text('记录里显示为「名称 类别 ····尾号」',
                style: TextStyle(fontSize: 11, color: Colors.grey)),
            const SizedBox(height: 8),
            TextField(
              controller: balanceCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(
                labelText: '初始金额（可选）',
                hintText: '0.00',
                prefixText: 'RM ',
                helperText: '账户里原本有多少钱；留空或 0 表示从 0 开始算',
                helperMaxLines: 3,
              ),
            ),
            const SizedBox(height: 4),
            InkWell(
              onTap: () async {
                final now = DateTime.now();
                final base = balanceFrom.trim().isNotEmpty
                    ? DateTime.tryParse(balanceFrom) ?? now
                    : now;
                final picked = await showDatePicker(
                  context: ctx,
                  initialDate: base,
                  firstDate: DateTime(2000),
                  lastDate: DateTime(now.year + 5),
                  helpText: '初始金额从哪一天开始算',
                );
                if (picked != null) {
                  setLocal(() =>
                      balanceFrom = DateFormat('yyyy-MM-dd').format(picked));
                }
              },
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: '基准日期（可选）',
                  helperText: '只有这一天之后的记录才会加减余额；留空则全部记录都算',
                  helperMaxLines: 3,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        balanceFrom.trim().isEmpty ? '未设置（全部记录都算）' : balanceFrom,
                        style: TextStyle(
                            fontSize: 13,
                            color: balanceFrom.trim().isEmpty
                                ? Colors.grey
                                : null),
                      ),
                    ),
                    if (balanceFrom.trim().isNotEmpty)
                      IconButton(
                        tooltip: '清除',
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () => setLocal(() => balanceFrom = ''),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final label = labelCtrl.text.trim();
              if (label.isEmpty) return;
              final bal =
                  double.tryParse(balanceCtrl.text.trim().replaceAll(',', '')) ??
                      0;
              Navigator.pop(
                ctx,
                PaymentAccount(
                  id: initial?.id ?? '',
                  label: label,
                  last4: last4Ctrl.text.trim(),
                  category: category,
                  initialBalance: bal,
                  balanceFrom: balanceFrom.trim(),
                ),
              );
            },
            child: Text(isEdit ? '保存' : '添加'),
          ),
        ],
      ),
    ),
  );
  last4Ctrl.dispose();
  labelCtrl.dispose();
  balanceCtrl.dispose();
  return result;
}

/// Persists a dialog result: creates a new account or updates an existing one.
Future<PaymentAccount> savePaymentAccount(PaymentAccount draft) async {
  if (draft.id.isNotEmpty) {
    await PaymentAccountStore.update(draft);
    return draft;
  }
  return PaymentAccountStore.add(
    label: draft.label,
    last4: draft.last4,
    category: draft.category,
    initialBalance: draft.initialBalance,
    balanceFrom: draft.balanceFrom,
  );
}
