import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:expense_tracker/services/payment_accounts.dart';
import 'package:expense_tracker/services/expense_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('identical shop, card and structure rows are stored only once',
      () async {
    const body = 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.';
    const variant = StructureVariant(
      id: 'v1',
      label: '结构 2',
      sampleText: body,
      shopFrom: 'between:at|-',
      placeFrom: 'between:-|.',
    );
    await ParseTemplateStore.saveAll([
      const ParseTemplate(
        id: 't1',
        label: 'TNG',
        package: 'com.touchngo.tngwallet',
        sampleText: body,
        shops: [
          ShopEntry(match: 'SUSHIRO - 1 UTAMA', name: 'SUSHIRO'),
          // Same shop, different spacing / dash: still the same entry.
          ShopEntry(match: 'sushiro 1 utama', name: 'SUSHIRO 1U'),
        ],
        paymentRules: [
          PaymentRule(trigger: 'Maybank Visa ••2607', accountId: 'a1'),
          PaymentRule(trigger: 'maybank visa ••2607 ', accountId: 'a1'),
        ],
        variants: [variant, variant],
      ),
    ]);

    final stored = (await ParseTemplateStore.getAll()).first;
    expect(stored.shops.length, 1);
    expect(stored.shops.first.name, 'SUSHIRO');
    expect(stored.paymentRules.length, 1);
    expect(stored.variants.length, 1);
  });

  test('a stored duplicate is flattened when the template is read back',
      () async {
    const body = 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.';
    await ParseTemplateStore.saveAll([
      const ParseTemplate(
        id: 't2',
        label: 'TNG',
        package: 'com.touchngo.tngwallet',
        sampleText: body,
        shops: [ShopEntry(match: 'SUSHIRO'), ShopEntry(match: 'sushiro')],
      ),
    ]);
    final tpl = await ParseTemplateStore.findForNotification(
        'com.touchngo.tngwallet', 'TNG', body);
    expect(tpl, isNotNull);
    expect(tpl!.shops.length, 1);
  });

  test('a card position from the template reaches the parsed record', () async {
    const body = 'You have paid RM 12.00 to Travel Pass for your My50 Pass.';
    await ParseTemplateStore.saveAll([
      const ParseTemplate(
        id: 't3',
        label: 'TNG',
        package: 'com.touchngo.tngwallet',
        sampleText: body,
        shopFrom: 'between:your|.',
        paymentFrom: 'between:to|for',
      ),
    ]);
    final p = await ExpenseParser.parseAsync('TNG', body,
        pkg: 'com.touchngo.tngwallet', quick: true);
    expect(p.paymentMethod, 'Travel Pass');
    expect(p.shop, 'My50 Pass');
  });
}
