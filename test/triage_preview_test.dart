import 'package:expense_tracker/services/notification_triage.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pkg = 'com.touchngo.tngwallet';
const _body =
    'You have paid RM 50.00 to Travel Pass for your My50 Pass. View details now.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a template that recognises the notification also reports its fields',
      () async {
    // The scan card used to say only "认出金额 RM 50.00" because triage threw
    // away everything else the very same parse had resolved.
    await ParseTemplateStore.saveAll([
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
        shops: const [
          ShopEntry(match: 'TRAVEL PASS', name: 'My50 Pass', category: '交通'),
        ],
      ),
    ]);

    final r = await NotificationTriage.inspect(
      pkg: _pkg,
      title: 'TNG eWallet',
      text: _body,
    );

    expect(r.kind, TriageKind.recordable);
    expect(r.amount, 50.0);
    expect(r.shop, 'My50 Pass');
    expect(r.payment, 'Travel Pass');
    expect(r.preview, contains('My50 Pass'));
    expect(r.preview, contains('Travel Pass'));
  });

  test('an unparsable notification carries no preview', () async {
    final r = await NotificationTriage.inspect(
      pkg: 'com.example.none',
      title: 'Hello',
      text: 'Your balance is now available',
    );
    expect(r.kind, TriageKind.unparsable);
    expect(r.preview, isEmpty);
  });
}
