import 'package:flutter/material.dart';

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
  var category = initial?.category ?? defaultCategory;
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
              Navigator.pop(
                ctx,
                PaymentAccount(
                  id: initial?.id ?? '',
                  label: label,
                  last4: last4Ctrl.text.trim(),
                  category: category,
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
  );
}
