import 'package:flutter_test/flutter_test.dart';
import 'package:expense_tracker/services/shop_rules.dart';

void main() {
  const sample =
      "Maybank2u: Card Transaction · You've just spent RM 2,588.00 at "
      'TRIP.COM KLN 00000 000 with your Maybankard 2 Amex Gold Public '
      'ending 5730. View your receipt now.';

  group('anchor mode (A)', () {
    test('captures the text after the anchor up to a stop word', () {
      const rule = ShopRule(
        mode: ShopRuleMode.anchor,
        triggers: ['at'],
        stopWords: ['with', 'on', 'using', 'via', '-'],
      );
      final out = ShopRuleEngine.resolve([rule], sample);
      expect(out, 'TRIP.COM');
    });

    test('keeps multi-word names that have no trailing digits', () {
      const rule = ShopRule(
        mode: ShopRuleMode.anchor,
        triggers: ['at'],
        stopWords: ['with', 'on'],
      );
      final out = ShopRuleEngine.resolve(
          [rule], 'Wallet: You paid MYR7.05 at PASARAYA MATAHARI U5 SUBA');
      expect(out, 'PASARAYA MATAHARI U5 SUBA');
    });

    test('reads backwards when direction is before', () {
      const rule = ShopRule(
        mode: ShopRuleMode.anchor,
        triggers: ['paid'],
        after: false,
        stopWords: ['to'],
      );
      final out = ShopRuleEngine.resolve([rule], 'Cash paid to 7-Eleven');
      expect(out, 'Cash');
    });
  });

  group('literal mode (B)', () {
    test('replaces a trigger with the configured name', () {
      const rule = ShopRule(
        mode: ShopRuleMode.literal,
        triggers: ['TRIP.COM'],
        value: 'trip 旅行社',
      );
      expect(ShopRuleEngine.resolve([rule], sample), 'trip 旅行社');
    });
  });

  group('self mode (C)', () {
    test('uses the matched fragment as-is', () {
      const rule = ShopRule(
        mode: ShopRuleMode.self,
        triggers: ['PASARAYA MATAHARI'],
      );
      expect(
        ShopRuleEngine.resolve(
            [rule], 'Wallet: You paid MYR7.05 at PASARAYA MATAHARI U5 SUBA'),
        'PASARAYA MATAHARI',
      );
    });
  });

  test('priority: literal > self > anchor', () {
    const literal = ShopRule(
        mode: ShopRuleMode.literal, triggers: ['TRIP.COM'], value: 'trip 旅行社');
    const self = ShopRule(mode: ShopRuleMode.self, triggers: ['spent']);
    const anchor =
        ShopRule(mode: ShopRuleMode.anchor, triggers: ['at'], stopWords: ['with']);
    expect(ShopRuleEngine.resolve([anchor, self, literal], sample), 'trip 旅行社');
    expect(ShopRuleEngine.resolve([anchor, self], sample), 'spent');
    expect(ShopRuleEngine.resolve([anchor], sample), 'TRIP.COM');
  });

  test('no match leaves the shop empty', () {
    const rule = ShopRule(mode: ShopRuleMode.anchor, triggers: ['at']);
    expect(ShopRuleEngine.resolve([rule], 'You have paid RM10.00 for TNB.'), '');
  });
}
