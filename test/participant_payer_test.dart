import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/screens/add_expense_screen.dart';
import 'package:expense_tracker/services/catalog_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('unselecting the payer drops them back into the suggestion list',
      (tester) async {
    SharedPreferences.setMockInitialValues({'default_payer': '颜小B'});
    await CatalogStore.addParticipant('蔡小妹');

    final e = Expense(
      amount: 149.90,
      merchant: 'OPERA',
      category: '购物',
      note: '',
      createdAt: DateTime(2026, 11, 20).millisecondsSinceEpoch,
      payer: '颜小B',
      participants: ['蔡小妹'],
      payerParticipates: true,
    );

    await tester.pumpWidget(MaterialApp(home: AddExpenseScreen(expense: e)));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('参与人'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    // While sharing, the payer sits in the selected row as a ChoiceChip.
    expect(find.widgetWithText(ChoiceChip, '颜小B'), findsOneWidget);

    // Untick the payer chip.
    await tester.tap(find.widgetWithText(ChoiceChip, '颜小B'));
    await tester.pumpAndSettle();

    // It leaves the selected row and reappears as an add suggestion chip.
    expect(find.widgetWithText(ChoiceChip, '颜小B'), findsNothing);
    expect(find.widgetWithText(ActionChip, '颜小B'), findsOneWidget);
  });
}
