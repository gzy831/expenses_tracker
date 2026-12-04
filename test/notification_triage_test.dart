import 'package:expense_tracker/services/app_filter_store.dart';
import 'package:expense_tracker/services/notification_triage.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('notification triage', () {
    const pkg = 'com.example.bank';

    test('a payment notification with an amount is recordable', () async {
      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Card Transaction',
        text: 'You have paid RM 20.00 to 7-ELEVEN',
      );
      expect(r.kind, TriageKind.recordable);
      expect(r.amount, 20.00);
    });

    test('no amount anywhere -> unparsable', () async {
      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Statement',
        text: 'Your statement is ready to view',
      );
      expect(r.kind, TriageKind.unparsable);
      expect(r.reason, contains('找不到金额'));
    });

    test('a per-app filter word hides the notification', () async {
      await AppFilterStore.setKeywords(pkg, ['statement'], label: 'Bank');
      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Card Transaction',
        text: 'Statement of RM 20.00 is ready',
      );
      expect(r.kind, TriageKind.ignored);
      expect(r.reason, contains('statement'));
    });

    test('the global promo keyword hides a notification without a template',
        () async {
      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Promotion',
        text: 'Get RM 5.00 cashback when you pay RM 50.00',
      );
      expect(r.kind, TriageKind.ignored);
      expect(r.reason, contains('通用过滤词'));
    });

    test('a template pointing at the wrong text -> unparsable with reason',
        () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
          id: 't1',
          label: 'Bank 付款',
          package: pkg,
          amountPattern: r'paid\s*RM\s*([0-9.]+)',
        ),
      ]);
      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Bank',
        text: 'Your balance is now available',
      );
      expect(r.kind, TriageKind.unparsable);
      expect(r.reason, contains('Bank 付款'));
      expect(r.reason, contains('没命中'));
    });
  });

  group('per-app filter words', () {
    const pkg = 'com.example.bank';

    test('words are stored as the app ignore rule', () async {
      await AppFilterStore.setKeywords(pkg, ['promo', 'OTP'], label: 'Bank');
      final d = await ParseTemplateStore.decide(
          pkg, 'Bank', 'Your OTP is 123456');
      expect(d, isNotNull);
      expect(d!.ignore, isTrue);
      expect(d.package, pkg);
    });

    test('adding the same word twice keeps one copy', () async {
      await AppFilterStore.addWord(pkg, 'promo', label: 'Bank');
      await AppFilterStore.addWord(pkg, 'PROMO', label: 'Bank');
      final words = await AppFilterStore.keywordsFor(pkg);
      expect(words, ['promo']);
    });

    test('removing the last word drops the rule', () async {
      await AppFilterStore.setKeywords(pkg, ['promo'], label: 'Bank');
      await AppFilterStore.removeWord(pkg, 'promo');
      expect(await AppFilterStore.keywordsFor(pkg), isEmpty);
      final all = await ParseTemplateStore.getAll();
      expect(all.where((t) => t.ignore && t.package == pkg), isEmpty);
    });

    test('candidate words skip numbers, punctuation and currency codes', () {
      final words = AppFilterStore.candidates(
          'MAE', 'You paid RM 20.00 to PARKSON, promo cashback');
      expect(words, contains('PARKSON'));
      expect(words, contains('promo'));
      expect(words, contains('cashback'));
      expect(words, isNot(contains('RM')));
      expect(words, isNot(contains('20.00')));
      expect(words, isNot(contains(',')));
      expect(words, isNot(contains('You'.toUpperCase())));
    });

    test('candidate words are de-duplicated and already-used words are left out',
        () {
      final words = AppFilterStore.candidates(
          'Promo', 'promo PROMO promo',
          exclude: ['promo']);
      expect(words, isEmpty);
      final again = AppFilterStore.candidates('Promo', 'promo parkson PROMO');
      expect(again.toSet().length, again.length);
      expect(again.first, 'Promo');
    });

    test('filters are kept per app', () async {
      await AppFilterStore.setKeywords(pkg, ['promo'], label: 'Bank');
      await AppFilterStore.setKeywords(
          'com.example.wallet', ['top up'], label: 'Wallet');
      final map = await AppFilterStore.allByPackage();
      expect(map[pkg], ['promo']);
      expect(map['com.example.wallet'], ['top up']);
    });
  });
}
