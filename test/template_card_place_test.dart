import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pkg = 'com.touchngo.tngwallet';
const _body =
    'You have paid RM 50.00 to Travel Pass for your My50 Pass. View details now.';

ParseTemplate _annotated({bool usePlace = true}) => const ParseTemplate(
      id: 'tng1',
      label: 'TNG',
      package: _pkg,
      sampleText: _body,
      shopFrom: 'between:your|.',
      placeFrom: '',
      paymentFrom: 'between:to|for',
      amountFrom: 'firstNumber',
      currencyFrom: 'marker',
    ).copyWith(usePlace: usePlace);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('an annotated template fills shop and card from its tapped words',
      () async {
    // A per-app template (not generic) used to be parsed from the generated
    // regex only, so the tapped payment position never reached the record.
    await ParseTemplateStore.saveAll([_annotated()]);
    final p = await ExpenseParser.parseAsync('TNG eWallet', _body, pkg: _pkg);

    expect(p.amount, 50.0);
    expect(p.shop, 'My50 Pass');
    expect(p.paymentMethod, 'Travel Pass');
  });

  test('usePlace=false keeps the record free of an address', () async {
    await ParseTemplateStore.saveAll([
      const ParseTemplate(
        id: 'tng2',
        label: 'TNG',
        package: _pkg,
        sampleText: 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.',
        shopFrom: 'between:at|-',
        placeFrom: 'between:-|.',
      ).copyWith(usePlace: false),
    ]);
    final p = await ExpenseParser.parseAsync(
        'TNG eWallet', 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.',
        pkg: _pkg, quick: true);

    expect(p.shop, 'SUSHIRO');
    expect(p.address, isEmpty);
    expect(p.placeAllowed, isFalse);
  });

  test('usePlace defaults on and still reads the branch', () async {
    await ParseTemplateStore.saveAll([
      const ParseTemplate(
        id: 'tng3',
        label: 'TNG',
        package: _pkg,
        sampleText: 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.',
        shopFrom: 'between:at|-',
        placeFrom: 'between:-|.',
      ),
    ]);
    final p = await ExpenseParser.parseAsync(
        'TNG eWallet', 'You have paid RM 12.00 at SUSHIRO - 1 UTAMA.',
        pkg: _pkg, quick: true);

    expect(p.address, '1 UTAMA');
    expect(p.placeAllowed, isTrue);
  });

  test('the place switch survives a JSON round-trip', () {
    final t = _annotated(usePlace: false);
    final back = ParseTemplate.fromJson(t.toJson());
    expect(back.usePlace, isFalse);
    // Older stored templates have no key at all: they keep places.
    final legacy = Map<String, dynamic>.from(t.toJson())..remove('usePlace');
    expect(ParseTemplate.fromJson(legacy).usePlace, isTrue);
  });
}
