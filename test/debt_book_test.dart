import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/debt_book.dart';
import 'package:flutter_test/flutter_test.dart';

Expense _bill({
  required double amount,
  required String payer,
  required List<String> participants,
  required DateTime at,
  List<SplitGroup> splits = const [],
  bool payerParticipates = true,
}) =>
    Expense(
      amount: amount,
      merchant: '晚餐',
      category: '餐饮',
      note: '',
      createdAt: at.millisecondsSinceEpoch,
      payer: payer,
      participants: participants,
      payerParticipates: payerParticipates,
      splits: splits,
    );

Expense _repay({
  required double amount,
  required String from,
  required String to,
  required DateTime at,
}) =>
    Expense(
      amount: amount,
      merchant: '还款',
      category: '转账',
      subCategory: '还款',
      note: '',
      createdAt: at.millisecondsSinceEpoch,
      kind: RecordKind.transfer,
      counterparty: to,
      payer: from,
    );

void main() {
  test('split bill creates a debt for every other participant', () {
    final book = DebtBook.build([
      _bill(
        amount: 60,
        payer: '我',
        participants: ['P1', 'P2'],
        at: DateTime(2026, 9, 10),
      ),
    ]);
    expect(book.owedToMe('我')['P1'], closeTo(20, 0.001));
    expect(book.owedToMe('我')['P2'], closeTo(20, 0.001));
  });

  test('payer who does not participate bears no share; participants split all', () {
    final book = DebtBook.build([
      _bill(
        amount: 60,
        payer: '我',
        participants: ['P1', 'P2'],
        at: DateTime(2026, 9, 10),
        payerParticipates: false,
      ),
    ]);
    expect(book.owedToMe('我')['P1'], closeTo(30, 0.001));
    expect(book.owedToMe('我')['P2'], closeTo(30, 0.001));
  });

  test('payer name duplicated in participants is counted only once', () {
    final e = _bill(
      amount: 60,
      payer: '我',
      participants: ['我', 'P1'],
      at: DateTime(2026, 9, 10),
    );
    expect(e.splitCount, 2);
    final shares = e.personShares();
    expect(shares['我'], closeTo(30, 0.001));
    expect(shares['P1'], closeTo(30, 0.001));

    final book = DebtBook.build([e]);
    expect(book.owedToMe('我')['P1'], closeTo(30, 0.001));
  });

  test('explicit split groups use their own people', () {    final book = DebtBook.build([
      _bill(
        amount: 60,
        payer: '我',
        participants: ['P1', 'P2', 'P3'],
        at: DateTime(2026, 9, 10),
        splits: [
          SplitGroup(amount: 40, people: ['我', 'P1']),
          SplitGroup(amount: 20, people: ['P2', 'P3']),
        ],
      ),
    ]);
    expect(book.owedToMe('我')['P1'], closeTo(20, 0.001));
    // The payer fronted the whole bill, so P2/P3 each still owe the payer 10.
    expect(book.owedToMe('我')['P2'], closeTo(10, 0.001));
    expect(book.owedToMe('我')['P3'], closeTo(10, 0.001));
  });

  test('repayment settles the oldest bill month first (FIFO)', () {
    final book = DebtBook.build([
      _bill(amount: 30, payer: '我', participants: ['P1'], at: DateTime(2026, 8, 5)),
      _bill(amount: 40, payer: '我', participants: ['P1'], at: DateTime(2026, 9, 5)),
      _repay(amount: 25, from: 'P1', to: '我', at: DateTime(2026, 9, 20)),
    ]);
    // Bills: Aug 15 和 Sep 20 owed. Repayment 25 settles Aug (15) then 10 of
    // Sep, so only Sep keeps 10 outstanding.
    expect(book.owedToMe('我')['P1'], closeTo(10, 0.001));
    final aug = book.byMonth('我', asCreditor: true)[DateTime(2026, 8, 1)];
    final sep = book.byMonth('我', asCreditor: true)[DateTime(2026, 9, 1)];
    expect(aug, isNull);
    expect(sep, closeTo(10, 0.001));
    // Direction matters: P1 owes me in Sep, I owe P1 nothing.
    expect(
        book.byMonthBetween(debtor: 'P1', creditor: '我')[DateTime(2026, 9, 1)],
        closeTo(10, 0.001));
    expect(book.byMonthBetween(debtor: '我', creditor: 'P1'), isEmpty);
  });

  test('overpayment is surfaced as prepayment instead of vanishing', () {
    final book = DebtBook.build([
      _bill(amount: 30, payer: '我', participants: ['P1'], at: DateTime(2026, 8, 5)),
      _repay(amount: 50, from: 'P1', to: '我', at: DateTime(2026, 8, 20)),
    ]);
    expect(book.owedToMe('我'), isEmpty);
    expect(book.prepaidBy('P1').length, 1);
    expect(book.prepaidBy('P1').first.amount, closeTo(35, 0.001));
  });

  test('income and repayments never count as per-person consumption', () {
    final income = Expense(
      amount: 500,
      merchant: 'Gaji',
      category: '其他',
      note: '',
      createdAt: DateTime(2026, 9, 1).millisecondsSinceEpoch,
      kind: RecordKind.income,
      payer: '我',
      participants: ['P1'],
    );
    expect(income.personShares(), isEmpty);
    expect(income.isIncome, isTrue);
  });

  test('RM20 split into 3 keeps cent-level distribution readable', () {
    final e = _bill(
      amount: 20,
      payer: '我',
      participants: ['P1', 'P2'],
      at: DateTime(2026, 9, 1),
    );
    final shares = e.personShares();
    // 20/3 = 6.666..., app-level rounding happens in the split editor; the
    // debt book still balances to the bill total.
    expect(shares.values.fold<double>(0, (a, b) => a + b), closeTo(20, 0.01));
  });
}
