import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The same app's two toll notifications: identical wording, different amount
// and time. Teaching one of them must not break the other.
const _first =
    'RM 1.30 was deducted via RFID for toll payment on 27-Dec-2026 20:55';
const _second =
    'RM 3.10 was deducted via RFID for toll payment on 27-Dec-2026 20:34';

const _pkg = 'my.com.tngdigital.ewallet';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a between rule with a missing stop word resolves nothing', () {
    // "between:for|payment" against a sentence with no "payment" after "for"
    // used to return the whole tail: shop = "toll payment on 27-Dec-2026 20:34".
    final st = ExpenseParser.parseStructured(
      '',
      'RM 3.10 was deducted for parking at Mid Valley',
      shopFrom: 'between:for|payment',
      paymentFrom: '',
      amountFrom: 'firstNumber',
    );
    expect(st, isNull);
  });

  test('a layout that resolves fields beats one whose anchors merely appear',
      () {
    // Taught from a different wording: its anchor words ("for", "via") also
    // appear in the toll notification, but it cannot resolve shop or card
    // there. It used to win on anchor count alone and left the editor with
    // empty rules.
    final noisy = StructureVariant(
      id: 'v0',
      label: 'food',
      sampleText: 'Paid RM 5.00 for lunch via card',
      shopFrom: 'between:for|via',
      paymentFrom: 'after:via',
      amountFrom: 'firstNumber',
    );
    final toll = StructureVariant(
      id: 'v1',
      label: 'toll',
      sampleText: _first,
      shopFrom: 'between:for|payment',
      paymentFrom: 'between:via|for',
      amountFrom: 'firstNumber',
    );
    final tpl = ParseTemplate(
      id: 't1',
      label: 'TNG',
      package: _pkg,
      generic: true,
      sampleText: _first,
      amountFrom: 'firstNumber',
      variants: [noisy, toll],
    );
    final layouts = [ExpenseParser.primaryVariant(tpl), ...tpl.variants];

    final (index, st) = ExpenseParser.pickLayout(layouts, '', _second);
    expect(index, 2, reason: 'the toll layout is the one that resolves fields');
    expect(st?.amount, 3.10);
    expect(st?.shop, 'toll');
    expect(st?.paymentMethod, 'RFID');
  });

  test('both notifications of the same wording parse through the template',
      () async {
    await ParseTemplateStore.saveAll([
      ParseTemplate(
        id: 't1',
        label: 'TNG',
        package: _pkg,
        generic: true,
        sampleText: _first,
        shopFrom: 'between:for|payment',
        paymentFrom: 'between:via|for',
        amountFrom: 'firstNumber',
        currencyFrom: 'marker',
      ),
    ]);

    for (final entry in {_first: 1.30, _second: 3.10}.entries) {
      final p = await ExpenseParser.parseAsync('Successful Toll Payment',
          entry.key, pkg: _pkg, quick: true);
      expect(p.amount, entry.value, reason: entry.key);
      expect(p.shop, 'toll', reason: entry.key);
      expect(p.paymentMethod, 'RFID', reason: entry.key);
      expect(p.placeAllowed, isTrue);
    }
  });
}
