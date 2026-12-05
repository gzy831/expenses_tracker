import 'package:flutter_test/flutter_test.dart';
import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/account_balance.dart';
import 'package:expense_tracker/services/debt_book.dart';
import 'package:expense_tracker/services/payment_accounts.dart';

Expense _bill({
  required double amount,
  required String payer,
  List<String> participants = const [],
  int? id,
  DateTime? at,
  String payment = '其他',
}) =>
    Expense(
      id: id,
      amount: amount,
      merchant: '测试',
      category: '日常',
      note: '',
      createdAt: (at ?? DateTime(2026, 10, 5)).millisecondsSinceEpoch,
      payer: payer,
      participants: participants,
      paymentMethod: payment,
    );

Expense _settle({
  required double amount,
  required String payer,
  required String counterparty,
  SettleScope? scope,
  DateTime? at,
  String payment = '现金',
}) =>
    Expense(
      amount: amount,
      merchant: '个人结算',
      category: '转账',
      subCategory: '结算',
      note: '',
      createdAt: (at ?? DateTime(2026, 10, 20)).millisecondsSinceEpoch,
      kind: RecordKind.settle,
      payer: payer,
      counterparty: counterparty,
      paymentMethod: payment,
      settleScope: (scope ?? SettleScope.empty).encode(),
    );

void main() {
  test('100 欠款减掉对方垫付的 20 后净额为 80', () {
    final bill = _bill(amount: 200, payer: '我', participants: ['我', 'A']);
    final settle = _settle(amount: 20, payer: 'A', counterparty: '我');
    final debt = DebtBook.build([bill, settle]);
    expect(debt.netForPerson('我', 'A'), closeTo(80, 0.01));
    expect(debt.owedToMe('我')['A'], closeTo(80, 0.01));
    expect(debt.iOwe('我'), isEmpty);
  });

  test('付款人不是我就只扣他的欠款，不进我的账户', () {
    final bill = _bill(amount: 200, payer: 'A', participants: ['我', 'A']);
    final debt = DebtBook.build([bill]);
    expect(debt.netForPerson('我', 'A'), closeTo(-100, 0.01));
    expect(debt.iOwe('我')['A'], closeTo(100, 0.01));

    final acct = PaymentAccount(
      id: 'a1',
      label: '现金',
      category: PaymentCategories.cash,
      initialBalance: 500,
    );
    final bal = AccountBalanceService.compute(acct, [bill]);
    expect(bal.current, 500, reason: '别人付的钱不该动我的账户');
  });

  test('账户余额按初始金额加减，转账与结算都算进去', () {
    final acct = PaymentAccount(
      id: 'a1',
      label: 'Maybank',
      category: PaymentCategories.debitCard,
      initialBalance: 1000,
      balanceFrom: '2026-10-01',
    );
    final display = acct.display;
    final records = <Expense>[
      _bill(amount: 200, payer: '我', payment: display), // -200
      Expense(
        amount: 50,
        merchant: '薪水',
        category: '收入',
        note: '',
        createdAt: DateTime(2026, 10, 3).millisecondsSinceEpoch,
        kind: RecordKind.income,
        paymentMethod: display, // +50
      ),
      Expense(
        amount: 100,
        merchant: '账户转账',
        category: '转账',
        note: '',
        createdAt: DateTime(2026, 10, 4).millisecondsSinceEpoch,
        kind: RecordKind.move,
        fromAccount: display,
        toAccount: 'TNG',
        paymentMethod: '',
      ), // -100 从这个账户出
      _settle(amount: 20, payer: 'A', counterparty: '我'),
    ];
    final bal = AccountBalanceService.compute(acct, records);
    // 1000 − 200 + 50 − 100；现金结算不进这个账户。
    expect(bal.current, closeTo(750, 0.01));
    expect(bal.delta, closeTo(-250, 0.01));
  });

  test('基准日期之前的记录不参与余额', () {
    final acct = PaymentAccount(
      id: 'a1',
      label: 'Maybank',
      category: PaymentCategories.debitCard,
      initialBalance: 100,
      balanceFrom: '2026-10-10',
    );
    final records = [
      _bill(
          amount: 30,
          payer: '我',
          payment: acct.display,
          at: DateTime(2026, 10, 1)),
      _bill(
          amount: 20,
          payer: '我',
          payment: acct.display,
          at: DateTime(2026, 10, 12)),
    ];
    expect(AccountBalanceService.compute(acct, records).current,
        closeTo(80, 0.01));
  });

  test('指定月份的结算只冲那个月，其他月份继续挂账', () {
    final sep = _bill(
      id: 1,
      amount: 100,
      payer: '我',
      participants: ['我', 'A'],
      at: DateTime(2026, 9, 8),
    );
    final oct = _bill(
      id: 2,
      amount: 100,
      payer: '我',
      participants: ['我', 'A'],
      at: DateTime(2026, 10, 8),
    );
    final settle = _settle(
      amount: 50,
      payer: 'A',
      counterparty: '我',
      scope: const SettleScope(month: '2026-10'),
    );
    final debt = DebtBook.build([sep, oct, settle]);
    expect(debt.netForPerson('我', 'A'), closeTo(50, 0.01));
    final months = debt.byMonthBetween(debtor: 'A', creditor: '我');
    expect(months[DateTime(2026, 10)] ?? 0, closeTo(0, 0.01));
    expect(months[DateTime(2026, 9)] ?? 0, closeTo(50, 0.01));
  });

  test('指定某一笔记录结算时只冲那一笔', () {
    final first = _bill(
      id: 11,
      amount: 100,
      payer: '我',
      participants: ['我', 'A'],
      at: DateTime(2026, 9, 1),
    );
    final second = _bill(
      id: 22,
      amount: 100,
      payer: '我',
      participants: ['我', 'A'],
      at: DateTime(2026, 9, 20),
    );
    final settle = _settle(
      amount: 50,
      payer: 'A',
      counterparty: '我',
      scope: const SettleScope(
          targets: [SettleTarget(expenseId: 22, person: 'A')]),
    );
    final debt = DebtBook.build([first, second, settle]);
    final item22 = debt.items.firstWhere((i) => i.expenseId == 22);
    final item11 = debt.items.firstWhere((i) => i.expenseId == 11);
    expect(item22.remaining, closeTo(0, 0.01));
    expect(item11.remaining, closeTo(50, 0.01));
    expect(debt.netForPerson('我', 'A'), closeTo(50, 0.01));
  });

  test('多付的部分记为预付，欠款清零', () {
    final bill = _bill(amount: 200, payer: '我', participants: ['我', 'A']);
    final settle = _settle(amount: 150, payer: 'A', counterparty: '我');
    final debt = DebtBook.build([bill, settle]);
    expect(debt.netForPerson('我', 'A'), closeTo(0, 0.01));
    expect(debt.prepaidBy('A').single.amount, closeTo(50, 0.01));
  });
}
