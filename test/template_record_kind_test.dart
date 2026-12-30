import 'dart:convert';

import 'package:expense_tracker/models/expense.dart';
import 'package:expense_tracker/services/expense_parser.dart';
import 'package:expense_tracker/services/notification_triage.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pkg = 'com.touchngo.tngwallet';
const _body =
    'You have paid RM 50.00 to Travel Pass for your My50 Pass. View details now.';

ParseTemplate _template({
  String kind = RecordKind.expense,
  String counterparty = '',
}) =>
    ParseTemplate(
      id: 'tng1',
      label: 'TNG',
      package: _pkg,
      generic: true,
      sampleText: _body,
      shopFrom: 'between:your|.',
      paymentFrom: 'between:to|for',
      amountFrom: 'firstNumber',
      currencyFrom: 'marker',
      recordKind: kind,
      counterparty: counterparty,
      shops: const [
        ShopEntry(match: 'TRAVEL PASS', name: 'My50 Pass', category: '交通'),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the template kind and counterparty survive a save / load', () async {
    final t = _template(kind: RecordKind.transfer, counterparty: '颜小B');
    final back = ParseTemplate.fromJson(
        jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>);
    expect(back.recordKind, RecordKind.transfer);
    expect(back.counterparty, '颜小B');
  });

  test('an older saved template still means 支出', () async {
    final t = _template();
    final json = t.toJson()..remove('recordKind')..remove('counterparty');
    final back = ParseTemplate.fromJson(json);
    expect(back.recordKind, RecordKind.expense);
    expect(back.counterparty, isEmpty);
  });

  test('a 还款 template makes the parse report a repayment', () async {
    await ParseTemplateStore.saveAll([
      _template(kind: RecordKind.transfer, counterparty: '颜小B'),
    ]);

    final p = await ExpenseParser.parseAsync('TNG eWallet', _body,
        pkg: _pkg, quick: true);

    expect(p.amount, 50.0);
    expect(p.kind, RecordKind.transfer);
    expect(p.counterparty, '颜小B');
  });

  test('a 收入 template makes the parse report income', () async {
    await ParseTemplateStore.saveAll([_template(kind: RecordKind.income)]);

    final p = await ExpenseParser.parseAsync('TNG eWallet', _body,
        pkg: _pkg, quick: true);

    expect(p.kind, RecordKind.income);
    expect(p.counterparty, isEmpty);
  });

  test('the scan card names the kind so 收入 is not read as 支出', () async {
    await ParseTemplateStore.saveAll([_template(kind: RecordKind.income)]);

    final r = await NotificationTriage.inspect(
      pkg: _pkg,
      title: 'TNG eWallet',
      text: _body,
    );

    expect(r.kind, TriageKind.recordable);
    expect(r.recordKind, RecordKind.income);
    expect(r.preview, startsWith('收入'));
  });
}
