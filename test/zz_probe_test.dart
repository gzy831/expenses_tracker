import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';

const a = 'RM 1.30 was deducted via RFID for toll payment on 27-Dec-2026 20:55';
const b = 'RM 3.10 was deducted via RFID for toll payment on 27-Dec-2026 20:34';

void main() {
  test('probe 11 layouts', () {
    final variants = <StructureVariant>[
      StructureVariant(id: '2', sampleText: '', shopFrom: 'between:to|.', placeFrom: '', paymentFrom: 'currency', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '3', sampleText: '', shopFrom: 'between:ve successfully|currency', placeFrom: '', paymentFrom: 'between:into|.', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '4', sampleText: '', shopFrom: 'before:Sdn', placeFrom: '', paymentFrom: 'between:your|.', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '5', sampleText: a, shopFrom: 'between:for|payment', placeFrom: '', paymentFrom: 'between:via|for', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '6', sampleText: '', shopFrom: 'between:to|.', placeFrom: '', paymentFrom: 'between:has|to', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '7', sampleText: '', shopFrom: 'between:your|.', placeFrom: '', paymentFrom: 'before::', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '8', sampleText: '', shopFrom: 'between:to|.', placeFrom: '', paymentFrom: 'between:been|NGUYEN', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '9', sampleText: '', shopFrom: 'between:to|.', placeFrom: '', paymentFrom: 'currency', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '10', sampleText: '', shopFrom: 'between:at|.', placeFrom: '', paymentFrom: 'currency', amountFrom: 'firstNumber', currencyFrom: 'marker'),
      StructureVariant(id: '11', sampleText: a, shopFrom: 'between:for|payment', placeFrom: '', paymentFrom: 'between:via|for', amountFrom: 'firstNumber', currencyFrom: 'marker'),
    ];
    // virgin primary: never taught
    final primary = StructureVariant(id: 'primary', sampleText: a, shopFrom: '', placeFrom: 'dash', paymentFrom: '', amountFrom: 'firstNumber', currencyFrom: 'marker');
    final layouts = [primary, ...variants];
    for (final txt in [a, b]) {
      final (i, st) = ExpenseParser.pickLayout(layouts, '', txt);
      print('TEXT ${txt.substring(0, 12)} -> idx=$i shop=${st?.shop} pay=${st?.paymentMethod} amt=${st?.amount}');
      for (var k = 0; k < layouts.length; k++) {
        final s = ExpenseParser.parseStructured('', txt, shopFrom: layouts[k].shopFrom, placeFrom: layouts[k].placeFrom, paymentFrom: layouts[k].paymentFrom, amountFrom: layouts[k].amountFrom, currencyFrom: layouts[k].currencyFrom);
        print('   [$k] ${layouts[k].id}: ${s == null ? "null" : "shop=${s.shop} pay=${s.paymentMethod} amt=${s.amount}"}');
      }
    }
  });
}
