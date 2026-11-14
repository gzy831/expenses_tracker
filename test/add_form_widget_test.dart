import 'package:expense_tracker/screens/add_expense_screen.dart';
import 'package:expense_tracker/services/catalog_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('runtime category shows up in the category dropdown', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await CatalogStore.addCategory('宠物');

    await tester.pumpWidget(const MaterialApp(home: AddExpenseScreen()));
    await tester.pumpAndSettle();

    // Open the category dropdown (the one labelled 分类).
    final categoryField = find.byWidgetPredicate(
      (w) => w is DropdownButtonFormField<String> &&
          w.decoration.labelText == '分类',
    );
    expect(categoryField, findsOneWidget);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();

    expect(find.text('宠物'), findsWidgets);
    expect(find.text('日常'), findsWidgets);
  });

  testWidgets('split switch creates one section holding the full amount',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MaterialApp(home: AddExpenseScreen()));
    await tester.pumpAndSettle();

    // Enter the bill amount.
    final amountField = find.byType(TextFormField).first;
    await tester.enterText(amountField, '10');
    await tester.pumpAndSettle();

    // Turn split bill on (the section is below the fold, so scroll first).
    await tester.scrollUntilVisible(find.text('Split bill 分账'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    final splitsSwitch = find.byType(Switch);
    expect(splitsSwitch, findsOneWidget);
    await tester.tap(splitsSwitch);
    await tester.pumpAndSettle();

    expect(find.text('分账组 1'), findsOneWidget);
    expect(find.textContaining('RM 10.00'), findsWidgets);

    // Add two more sections -> 3 sections, evenly split with cent rounding.
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.widgetWithText(TextButton, '加组'));
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(find.text('分账组 3'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('3.34'), findsWidgets);
    expect(find.text('3.33'), findsWidgets);
  });
}
