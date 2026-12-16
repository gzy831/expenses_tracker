import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/add_expense_screen.dart';
import 'package:expense_tracker/services/payment_accounts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pump(WidgetTester tester, Expense? e) async {
  await tester.pumpWidget(MaterialApp(home: AddExpenseScreen(expense: e)));
  await tester.pumpAndSettle();
}

Expense _cardByOther() => Expense(
      amount: 50,
      merchant: 'My50 Pass',
      shop: 'My50 Pass',
      category: '交通',
      paymentMethod: 'Travel Pass',
      payer: '颜小B',
      note: 'TNG',
      rawText: 'TNG You have paid RM 50.00',
      createdAt: DateTime(2026, 12, 1).millisecondsSinceEpoch,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('someone else paid: the card is still shown and changeable',
      (tester) async {
    await PaymentAccountStore.add(label: 'Maybank Visa', last4: '2607');
    await _pump(tester, _cardByOther());

    final cardField = find.byWidgetPredicate(
      (w) =>
          w is DropdownButtonFormField<String> &&
          w.decoration.labelText == '付款方式',
    );
    expect(cardField, findsOneWidget);

    await tester.tap(cardField);
    await tester.pumpAndSettle();
    final acct = (await PaymentAccountStore.getAll()).first.display;
    await tester.tap(find.text(acct).last);
    await tester.pumpAndSettle();

    expect(find.text(acct), findsWidgets);
  });

  testWidgets('the address switch hides the place field and clears it',
      (tester) async {
    final e = _cardByOther()..location = 'Kuala Lumpur';
    await _pump(tester, e);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('记录地址'), 300,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(find.text('地点 / 地址'), findsOneWidget);

    await tester.tap(find.text('记录地址'));
    await tester.pumpAndSettle();

    expect(find.text('地点 / 地址'), findsNothing);
    // The switch stays reachable so the address can be turned back on.
    expect(find.text('这条记录不存地址'), findsOneWidget);
  });

  testWidgets('a record saved without an address opens with the switch off',
      (tester) async {
    // Regression: the form used to set the switch to on in initState, so a
    // record whose address was turned off came back with the switch on and the
    // choice looked like it had never been saved.
    final e = _cardByOther()
      ..location = ''
      ..placeEnabled = false;
    await _pump(tester, e);

    final tile = tester.widget<SwitchListTile>(find.byWidgetPredicate(
      (w) => w is SwitchListTile && w.title is Text && (w.title as Text).data == '记录地址',
    ));
    expect(tile.value, isFalse);
    expect(find.text('地点 / 地址'), findsNothing);
    expect(find.text('这条记录不存地址'), findsOneWidget);
  });
}
