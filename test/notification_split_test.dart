import 'package:flutter_test/flutter_test.dart';
import 'package:expense_tracker/models/expense.dart';

Expense _rec({
  required String note,
  required String? raw,
}) =>
    Expense(
      amount: 50,
      merchant: 'TNG',
      category: '交通',
      note: note,
      rawText: raw,
      createdAt: DateTime(2026, 12, 8).millisecondsSinceEpoch,
    );

void main() {
  const body = 'Travel Pass: You have paid RM 50.00 for your My50 Pass. '
      'View your updated pass details now.';

  test('标题从备注里拆出，正文与扫描页一致', () {
    final e = _rec(note: 'Payment successful · $body', raw: 'Payment successful $body');
    expect(e.notifyTitle, 'Payment successful');
    expect(e.notifyBody, body);
  });

  test('备注被改过时用原文前缀回退拆标题', () {
    final e = _rec(note: body, raw: 'Payment successful $body');
    expect(e.notifyTitle, 'Payment successful');
    expect(e.notifyBody, body);
  });

  test('手打的记录没有标题，正文就是备注', () {
    final e = _rec(note: '午餐 RM 20', raw: null);
    expect(e.notifyTitle, isEmpty);
    expect(e.notifyBody, isEmpty);
  });

  test('没有标题的通知整段都是正文', () {
    final e = _rec(note: body, raw: body);
    expect(e.notifyTitle, isEmpty);
    expect(e.notifyBody, body);
  });
}
