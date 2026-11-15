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
}
