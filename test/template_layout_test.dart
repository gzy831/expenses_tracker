import 'package:flutter_test/flutter_test.dart';
import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';

// The notification the user taught by hand: shop is "My50 Pass", card is
// "Travel Pass", amount 50.00.
const _text =
    'Travel Pass: You have paid RM 50.00 for your My50 Pass. View your updated pass details now.';

void main() {
  test('the layout taught from this exact text wins over older layouts',
      () {
    final layouts = <StructureVariant>[
      // An early experiment: "to" does not exist here, so it reads nothing.
      const StructureVariant(
        id: 'v1',
        label: '结构 5',
        sampleText: 'Travel Pass: You have paid RM 35.00 for to your pass.',
        shopFrom: 'between:to|.',
        placeFrom: '',
        paymentFrom: 'between:for|.',
      ),
      // The one the user just taught from this notification.
      const StructureVariant(
        id: 'v7',
        label: '结构 7',
        sampleText: _text,
        shopFrom: 'between:your|.',
        placeFrom: '',
        paymentFrom: 'before::',
        amountFrom: 'firstNumber',
        currencyFrom: 'marker',
      ),
    ];

    final (index, parsed) = ExpenseParser.pickLayout(layouts, 'MAE', _text);
    expect(index, 1);
    expect(parsed!.amount, 50.0);
    expect(parsed.shop, 'My50 Pass');
    // Why the older layout was wrong: "for" as a stop word swallows "your".
    final stale = ExpenseParser.parseStructured(
      'MAE',
      _text,
      shopFrom: 'between:for|.',
      paymentFrom: '',
    );
    expect(stale!.shop, 'your My50 Pass');
  });

  test('an exact-sample layout wins even when it sits first', () {
    final layouts = <StructureVariant>[
      const StructureVariant(
        id: 'v7',
        label: '结构 7',
        sampleText: _text,
        shopFrom: 'between:your|.',
        paymentFrom: 'before::',
      ),
      const StructureVariant(
        id: 'v5',
        label: '结构 5',
        sampleText: 'Other notification with for | . markers',
        shopFrom: 'between:for|.',
        paymentFrom: 'between:with|.',
      ),
    ];

    final (index, parsed) = ExpenseParser.pickLayout(layouts, 'MAE', _text);
    expect(index, 0);
    expect(parsed!.shop, 'My50 Pass');
  });

  test('a multi-word ignore keyword matches the same phrase only', () {
    const tpl = ParseTemplate(
      id: 't1',
      label: 'MAE',
      ignoreBodyKeywords: ['payment successful'],
    );

    expect(
      tpl.hitsIgnoreKeyword('MAE', 'Payment successful. RM 50.00 to Travel Pass'),
      isTrue,
    );
    // Same words, different order: not a phrase hit.
    expect(
      tpl.hitsIgnoreKeyword('MAE', 'successful payment RM 50.00'),
      isFalse,
    );
  });
}