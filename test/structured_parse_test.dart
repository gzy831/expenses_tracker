import 'package:expense_tracker/services/expense_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('structural parse of wallet notifications', () {
    void check(String text,
        {required double amount,
        required String shop,
        required String place,
        required String card}) {
      final p = ExpenseParser.parseStructured('Wallet', text);
      expect(p, isNotNull, reason: text);
      expect(p!.amount, amount);
      expect(p.shop, shop, reason: 'shop of "$text"');
      expect(p.address, place, reason: 'place of "$text"');
      expect(p.paymentMethod, card, reason: 'card of "$text"');
      expect(p.currency, 'RM');
    }

    test('sushiro with a branch suffix', () {
      check('SUSHIRO-1U MYR119.00 with Maybank Visa 2 Gold Card ••2607',
          amount: 119.00, shop: 'SUSHIRO', place: '1U',
          card: 'Maybank Visa 2 Gold Card ••2607');
    });

    test('mcdonalds with a branch suffix and a space before the amount', () {
      check('MCDONALDS-KT DAMANS MYR 34.95 with Maybank Visa 2 Gold Card ••2607',
          amount: 34.95, shop: 'MCDONALDS', place: 'KT DAMANS',
          card: 'Maybank Visa 2 Gold Card ••2607');
    });

    test('aeon with a mall name', () {
      check('AEON-BANDAR UTAMA MYR5.00 with Maybank Visa 2 Gold Card ••2607',
          amount: 5.00, shop: 'AEON', place: 'BANDAR UTAMA',
          card: 'Maybank Visa 2 Gold Card ••2607');
    });

    test('no separator keeps the whole name as the shop', () {
      check('PASARAYA MATAHARI U5 SUBA MYR7.05 with Maybank Visa 2 Gold Card ••2607',
          amount: 7.05, shop: 'PASARAYA MATAHARI U5 SUBA', place: '',
          card: 'Maybank Visa 2 Gold Card ••2607');
    });
  });

  group('per-app structure anchors', () {
    test('wallet defaults keep working', () {
      final p = ExpenseParser.parseStructured(
          '', 'SUSHIRO-1U MYR119.00 with Maybank Visa 2 Gold Card \u20222607');
      expect(p!.shop, 'SUSHIRO');
      expect(p.address, '1U');
      expect(p.paymentMethod, 'Maybank Visa 2 Gold Card \u20222607');
    });

    test('a different app can place the shop after a keyword', () {
      final p = ExpenseParser.parseStructured(
        '',
        'RM 12.00 paid to KFC using Maybank Visa \u20225730',
        shopFrom: 'after:to',
        placeFrom: '',
        paymentFrom: 'after:using',
      );
      expect(p!.amount, 12.0);
      expect(p.shop, 'KFC');
      expect(p.address, '');
      expect(p.paymentMethod, 'Maybank Visa \u20225730');
    });

    test('place after a keyword instead of a dash', () {
      final p = ExpenseParser.parseStructured(
        '',
        'RM 21.50 paid to TeaLive at Sunway Pyramid with Maybank Card',
        shopFrom: 'after:to',
        placeFrom: 'after:at',
        paymentFrom: 'after:with',
      );
      expect(p!.shop, 'TeaLive');
      expect(p.address, 'Sunway Pyramid');
    });
  });

  group('amount / currency anchors', () {
    test('foreign currency follows the symbol on the notification', () {
      final p = ExpenseParser.parseStructured(
          'Wallet', 'SUSHIRO-1U £10.00 with Maybank Visa 2 Gold Card ••2607');
      expect(p, isNotNull);
      expect(p!.currency, 'GBP');
      expect(p.amount, 10.00);
      expect(p.shop, 'SUSHIRO');
    });

    test('firstNumber picks the first amount, after:<word> the anchored one', () {
      const text =
          'SUSHIRO-1U 12.50 total 119.00 with Maybank Visa 2 Gold Card ••2607';
      final first = ExpenseParser.parseStructured('Wallet', text);
      expect(first!.amount, 12.50);
      final after =
          ExpenseParser.parseStructured('Wallet', text, amountFrom: 'after:total');
      expect(after!.amount, 119.00);
    });

    test('a pinned currency literal overrides the marker', () {
      final p = ExpenseParser.parseStructured('Wallet',
          'SUSHIRO-1U RM 119.00 with Maybank Visa 2 Gold Card ••2607',
          currencyFrom: 'USD');
      expect(p!.currency, 'USD');
      expect(p.amount, 119.00);
    });
  });
}
