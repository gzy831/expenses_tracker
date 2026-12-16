import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pkg = 'com.touchngo.tngwallet';
const _body =
    'You have paid RM 50.00 to Travel Pass for your My50 Pass. View details now.';

ParseTemplate _generic({List<ShopEntry> shops = const [], bool usePlace = true}) =>
    ParseTemplate(
      id: 'tng1',
      label: 'TNG',
      package: _pkg,
      generic: true,
      sampleText: _body,
      shopFrom: 'between:your|.',
      placeFrom: '',
      paymentFrom: 'between:to|for',
      amountFrom: 'firstNumber',
      currencyFrom: 'marker',
      shops: shops,
    ).copyWith(usePlace: usePlace);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ShopEntry.usePlace', () {
    test('defaults to true and survives a json round trip', () {
      expect(ShopEntry.fromJson(const {'match': 'x'})?.usePlace, isTrue);

      const off = ShopEntry(match: 'TRAVEL PASS', name: 'Travel Pass', usePlace: false);
      expect(ShopEntry.fromJson(off.toJson())?.usePlace, isFalse);
      expect(ShopEntry.fromJson(off.toJson())?.name, 'Travel Pass');

      // copyWith without the flag keeps it, so an unrelated edit cannot
      // silently turn the address back on.
      expect(off.copyWith(name: 'Travel').usePlace, isFalse);

      // Clearing the address is what the list-row switch does.
      const withPlace = ShopEntry(
          match: 'OPERA', name: 'Opera', address: '1U', lat: 3.1, lng: 101.6);
      final cleared = withPlace.copyWith(usePlace: false, clearPlace: true);
      expect(cleared.address, isEmpty);
      expect(cleared.lat, isNull);
      expect(cleared.lng, isNull);
    });
  });

  group('shop list drives the address switch', () {
    test('a shop entry with usePlace=false leaves the record without address',
        () async {
      await ParseTemplateStore.saveAll([
        _generic(shops: const [
          ShopEntry(
            match: 'TRAVEL PASS',
            name: 'My50 Pass',
            address: 'KL Sentral',
            lat: 3.13,
            lng: 101.68,
            usePlace: false,
          ),
        ]),
      ]);

      final p = await ExpenseParser.parseAsync('TNG eWallet', _body, pkg: _pkg);
      expect(p.shop, 'My50 Pass');
      expect(p.address, isEmpty);
      expect(p.lat, isNull);
      expect(p.lng, isNull);
      expect(p.placeAllowed, isFalse);
    });

    test('a shop entry that keeps an address still fills it', () async {
      await ParseTemplateStore.saveAll([
        _generic(shops: const [
          ShopEntry(
            match: 'TRAVEL PASS',
            name: 'My50 Pass',
            address: 'KL Sentral',
            lat: 3.13,
            lng: 101.68,
          ),
        ]),
      ]);

      final p = await ExpenseParser.parseAsync('TNG eWallet', _body, pkg: _pkg,
          quick: true);
      expect(p.shop, 'My50 Pass');
      expect(p.address, 'KL Sentral');
      expect(p.placeAllowed, isTrue);
    });
  });

  group('Expense.placeEnabled', () {
    test('is true for an old row without the column', () {
      final e = Expense.fromMap(const {
        'id': 1,
        'amount': 12.5,
        'merchant': 'X',
        'category': 'c',
        'sub_category': 's',
        'note': '',
        'source_pkg': '',
        'raw_text': '',
        'created_at': 1767225600000,
        'updated_at': 1767225600000,
        'kind': 'expense',
      });
      expect(e.placeEnabled, isTrue);
    });

    test('round trips the off state through the row map', () {
      final e = Expense(
        amount: 1,
        merchant: 'X',
        category: 'c',
        subCategory: 's',
        note: '',
        sourcePkg: '',
        rawText: '',
        createdAt: 1767225600000,
        updatedAt: 1767225600000,
        placeEnabled: false,
      );
      final back = Expense.fromMap(e.toMap()..['id'] = 7);
      expect(back.placeEnabled, isFalse);
    });
  });
}
