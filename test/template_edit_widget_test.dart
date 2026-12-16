import 'package:expense_tracker/screens/template_edit_screen.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _body = 'You have paid RM 50.00 to Travel Pass for your My50 Pass.';

const _tpl = ParseTemplate(
  id: 't1',
  label: 'TNG',
  package: 'com.touchngo.tngwallet',
  sampleText: _body,
  shopFrom: 'between:your|.',
  placeFrom: 'between:-|.',
  paymentFrom: 'between:to|for',
);

Future<void> _pump(WidgetTester tester, ParseTemplate tpl) async {
  await tester.pumpWidget(MaterialApp(
    home: TemplateEditScreen(
      existing: tpl,
      apps: const [
        {'package': 'com.touchngo.tngwallet', 'label': 'TNG'}
      ],
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('re-opening a template shows its words on the chips',
      (tester) async {
    await _pump(tester, _tpl);
    expect(find.textContaining('店名「My50 Pass」'), findsOneWidget);
    expect(find.textContaining('付款方式「Travel Pass」'), findsOneWidget);
  });

  testWidgets('the × on a chip drops that selection and its rule',
      (tester) async {
    await _pump(tester, _tpl);
    final chip = find.ancestor(
      of: find.textContaining('付款方式「Travel Pass」'),
      matching: find.byType(FilterChip),
    );
    expect(chip, findsOneWidget);

    await tester.tap(find.descendant(of: chip, matching: find.byIcon(Icons.close)));
    await tester.pumpAndSettle();

    // Label falls back to the plain field name and the preview loses the card.
    expect(find.text('付款方式'), findsOneWidget);
    expect(find.textContaining('付款方式 Travel Pass'), findsNothing);
  });

  testWidgets('the place switch turns the address off for this app',
      (tester) async {
    await _pump(tester, _tpl);
    expect(find.text('记录地址'), findsOneWidget);
    expect(find.textContaining('地点'), findsWidgets);

    await tester.ensureVisible(find.text('记录地址'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记录地址'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<Switch>(find.byType(Switch).first).value, isFalse);

    // Saving returns the template with places switched off.
    ParseTemplate? saved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                saved = await Navigator.of(ctx).push<ParseTemplate>(
                  MaterialPageRoute(
                    builder: (_) => const TemplateEditScreen(
                      existing: _tpl,
                      apps: [
                        {'package': 'com.touchngo.tngwallet', 'label': 'TNG'}
                      ],
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('记录地址'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记录地址'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('保存'), 400,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.usePlace, isFalse);
    expect(saved!.placeFrom, isEmpty);
  });

  testWidgets('a shop entry can turn its address off straight from the row',
      (tester) async {
    final tpl = _tpl.copyWith(shops: const [
      ShopEntry(
        match: 'TRAVEL PASS',
        name: 'My50 Pass',
        address: 'KL Sentral',
        lat: 3.13,
        lng: 101.68,
      ),
    ]);
    await _pump(tester, tpl);

    final row = find.ancestor(
      of: find.text('My50 Pass'),
      matching: find.byType(ListTile),
    );
    await tester.scrollUntilVisible(
      find.textContaining('匹配「TRAVEL PASS」'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('KL Sentral'), findsOneWidget);

    final sw = tester.widget<Switch>(find.descendant(
      of: find.ancestor(
          of: find.textContaining('匹配「TRAVEL PASS」'),
          matching: find.byType(ListTile)),
      matching: find.byType(Switch),
    ));
    expect(sw.value, isTrue);

    await tester.tap(find.descendant(
      of: find.ancestor(
          of: find.textContaining('匹配「TRAVEL PASS」'),
          matching: find.byType(ListTile)),
      matching: find.byType(Switch),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('不记录地址'), findsOneWidget);
    expect(find.textContaining('KL Sentral'), findsNothing);
    expect(row, findsOneWidget);
  });
}
