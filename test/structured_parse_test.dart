import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:expense_tracker/services/payment_accounts.dart';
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

  group('template is found after the lists grow', () {
    test('shop + card lists do not stop the template from matching', () {
      final t = ParseTemplate(
        id: '1',
        label: 'Wallet',
        package: 'com.google.android.apps.walletnfcrel',
        sampleText: 'SUSHIRO-1U MYR119.00 with Maybank Visa 2 Gold Card ••2607',
        generic: true,
        shops: const [ShopEntry(match: 'SUSHIRO 1U', name: 'Sushi 1U')],
        paymentRules: const [
          PaymentRule(trigger: '••2607', accountId: 'acct-1')
        ],
      );
      expect(
          t.matches('MCDONALDS-KT DAMANS MYR 34.95 '
              'with Maybank Visa 2 Gold Card ••2607'),
          isTrue);
    });
  });

  group('ignore rules hold', () {
    test('a body keyword in the notification is ignored', () {
      final t = ParseTemplate(
        id: '2',
        label: 'Wallet',
        package: 'com.google.android.apps.walletnfcrel',
        ignore: true,
        ignoreBodyKeywords: const ['cashback'],
      );
      const text = 'Park at KLCC & Get RM2 Back Use LPR Parking at Suria KLCC '
          'to enjoy RM2 cashback.';
      expect(t.hitsIgnoreKeyword('', text), isTrue);
      expect(t.matches(text), isTrue);
    });

    test('title keywords only look at the title', () {
      final t = ParseTemplate(
        id: '3',
        label: 'Wallet',
        package: 'com.google.android.apps.walletnfcrel',
        ignore: true,
        ignoreTitleKeywords: const ['Promotion'],
      );
      expect(t.hitsIgnoreKeyword('Promotion: RM5 off', ''), isTrue);
      expect(t.hitsIgnoreKeyword('Payment', 'RM5 off promotion'), isFalse);
    });
  });

  group('structure listing', () {
    test('the taught layout that fits the text wins', () {
      final tpl = ParseTemplate(
        id: '5',
        label: 'Bank',
        package: 'com.bank',
        generic: true,
        shopFrom: 'amountBefore',
        placeFrom: 'dash',
        paymentFrom: 'after:with',
        variants: const [
          StructureVariant(
            id: 'v1',
            label: '退款到账',
            shopFrom: 'after:to',
            placeFrom: '',
            paymentFrom: 'after:via',
            amountFrom: 'firstNumber',
          ),
        ],
      );
      final st = ExpenseParser.structureWithVariants(
          tpl, '', 'RM 12.00 paid to SUSHIRO via Maybank Visa 2607');
      expect(st, isNotNull);
      expect(st!.amount, 12.0);
      expect(st.shop, 'SUSHIRO');
      expect(st.paymentMethod, contains('Maybank'));
    });

    test('the primary layout still wins when its anchors fit', () {
      final tpl = ParseTemplate(
        id: '6',
        label: 'Wallet',
        package: 'com.wallet',
        generic: true,
        shopFrom: 'amountBefore',
        placeFrom: 'dash',
        paymentFrom: 'after:with',
        variants: const [
          StructureVariant(id: 'v2', shopFrom: 'after:to'),
        ],
      );
      final st = ExpenseParser.structureWithVariants(
          tpl, '', 'SUSHIRO-1U 119.00 with Maybank Visa 2607');
      expect(st, isNotNull);
      expect(st!.shop, 'SUSHIRO');
      expect(st.address, '1U');
    });
  });

  group('between rules', () {
    const sample = "You've successfully reloaded RM 50.00 into Touch 'n Go "
        'Card. View more details now!';

    test('shop stops at the currency', () {
      final p = ExpenseParser.parseStructured(
        '',
        sample,
        shopFrom: 'between:successfully|currency',
        placeFrom: '',
        paymentFrom: 'between:into|.',
      );
      expect(p, isNotNull);
      expect(p!.shop, 'reloaded');
      expect(p.currency, 'RM');
      expect(p.amount, 50.0);
    });

    test('payment stops at the sentence punctuation', () {
      final p = ExpenseParser.parseStructured(
        '',
        sample,
        shopFrom: 'between:successfully|currency',
        placeFrom: '',
        paymentFrom: 'between:into|.',
      );
      expect(p!.paymentMethod, "Touch 'n Go Card");
    });
  });

  group('nothing is guessed before the user taps', () {
    test('empty shop/place/payment specs leave them blank', () {
      final p = ExpenseParser.parseStructured(
        '',
        'You have paid RM 8.00 to ANA SUP UTARA.',
        shopFrom: '',
        placeFrom: '',
        paymentFrom: '',
      );
      expect(p, isNotNull);
      expect(p!.amount, 8.0);
      expect(p.shop, isEmpty);
      expect(p.address, isEmpty);
      expect(p.paymentMethod, isEmpty);
    });
  });

  group('a tapped branch stops at the tapped words', () {
    test('between:-|PARKSON keeps only 1 UTAMA', () {
      final p = ExpenseParser.parseStructured(
        '',
        "You've just spent RM 291.40 at PARKSON GRAND - 1 UTAMA PARKSON 1 "
            'UTAMA LOT G 320, F 320,1 UTAMA SHOPPING PETALING JAYA with your '
            'Maybankard 2 Amex Gold Public ending 5730. View your receipt now.',
        shopFrom: 'between:at|GRAND',
        placeFrom: 'between:-|PARKSON',
        paymentFrom: 'between:with your|.',
      );
      expect(p, isNotNull);
      expect(p!.amount, 291.40);
      expect(p.shop, 'PARKSON');
      expect(p.address, '1 UTAMA');
      expect(p.paymentMethod, 'Maybankard 2 Amex Gold Public ending 5730');
    });
  });

  group('glued separators', () {
    test('a dash written without spaces still ends the shop', () {
      final p = ExpenseParser.parseStructured(
        '',
        "You've just spent RM 291.40 at PARKSON GRAND-1 UTAMA PARKSON 1 UTAMA "
            'LOT G320,F320,1 UTAMA SHOPPING PETALING JAYA with your Maybankard '
            '2 Amex Gold Public ending 5730.',
        shopFrom: 'between:at|-',
        placeFrom: 'between:-|with',
        paymentFrom: 'between:your|.',
      );
      expect(p, isNotNull);
      expect(p!.shop, 'PARKSON GRAND');
      expect(p.paymentMethod, 'Maybankard 2 Amex Gold Public ending 5730');
      expect(p.address.startsWith('1 UTAMA'), isTrue);
    });
  });
}
