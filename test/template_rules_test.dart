import 'package:expense_tracker/services/catalog_store.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('template rules (monitor vs ignore)', () {
    const tng = 'com.touchngo.tngwallet';

    ParseTemplate addRule() => const ParseTemplate(
          id: 'add1',
          label: 'TNG 付款',
          package: tng,
          amountPattern: r'paid\s*RM\s*([0-9.]+)',
          merchantPattern: r'to\s+([A-Za-z0-9 ]+)',
          category: '购物',
          subCategory: '日用',
        );

    ParseTemplate ignoreRule() => const ParseTemplate(
          id: 'ign1',
          label: 'TNG 验证码',
          package: tng,
          amountPattern: r'验证码',
          ignore: true,
        );

    test('ignore rule wins for its message', () async {
      await ParseTemplateStore.saveAll([addRule(), ignoreRule()]);
      final d = await ParseTemplateStore.decide(tng, 'TNG', '验证码 123456，请勿分享');
      expect(d, isNotNull);
      expect(d!.ignore, isTrue);
    });

    test('payment message resolves to the add rule', () async {
      await ParseTemplateStore.saveAll([addRule(), ignoreRule()]);
      final d = await ParseTemplateStore.decide(
          tng, 'TNG', 'You have paid RM 20.00 to 7-ELEVEN');
      expect(d, isNotNull);
      expect(d!.ignore, isFalse);
      expect(d.id, 'add1');
    });

    test('findFor never returns an ignore template', () async {
      await ParseTemplateStore.saveAll([ignoreRule()]);
      final tpl = await ParseTemplateStore.findFor(tng, '验证码 123456');
      expect(tpl, isNull);
    });

    test('unrelated package falls back to nothing', () async {
      await ParseTemplateStore.saveAll([addRule()]);
      final d = await ParseTemplateStore.decide(
          'com.example.bank', 'Bank', 'You have paid RM 5.00');
      expect(d, isNull);
    });

    test('generic template applies to any captured app', () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
          id: 'gen',
          label: '通用付款',
          package: '',
          amountPattern: r'paid\s*RM\s*([0-9.]+)',
        ),
      ]);
      final d = await ParseTemplateStore.decide(
          'com.example.bank', 'Bank', 'You have paid RM 5.00');
      expect(d?.id, 'gen');
    });

    test('ignore/shop/place fields survive a JSON round-trip', () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
          id: 'x',
          label: 'x',
          package: tng,
          ignore: true,
          shopPattern: r'at\s+([A-Za-z0-9 ]+)',
          placeQuery: 'Sushiro 1 Utama',
          placeAddress: 'Jalan Ampang, Kuala Lumpur',
          placeLat: 3.16,
          placeLng: 101.71,
        ),
      ]);
      final all = await ParseTemplateStore.getAll();
      expect(all.single.ignore, isTrue);
      expect(all.single.shopPattern, isNotEmpty);
      expect(all.single.placeAddress, contains('Jalan Ampang'));
      expect(all.single.placeLat, closeTo(3.16, 0.001));
      expect(all.single.placeQuery, 'Sushiro 1 Utama');
    });
  });

  group('annotation -> regex', () {
    test('RM124.65 for myTNB_App produces working patterns', () {
      const sample = 'You have paid RM124.65 for myTNB_App.';
      final tpl = ParseTemplate(
        id: 't',
        label: 'myTNB',
        package: 'com.example.bank',
        sampleText: sample,
        amountSpan: const TextSpanRange(19, 26), // 124.65
        currencySpan: TextSpanRange(sample.indexOf('RM'), sample.indexOf('RM') + 2),
        merchantSpan: TextSpanRange(
            sample.indexOf('myTNB'), sample.indexOf('myTNB') + 9),
      );
      final g = ParseTemplateStore.generate(tpl);
      expect(g.currency, 'RM');

      final amount = RegExp(g.amountPattern, caseSensitive: false)
          .firstMatch(sample);
      expect(amount, isNotNull);
      expect((amount!.group(1) ?? amount.group(0)!).replaceAll(',', ''),
          '124.65');

      final merchant = RegExp(g.merchantPattern, caseSensitive: false)
          .firstMatch(sample);
      expect(merchant, isNotNull);
      expect(merchant!.group(1), startsWith('myTNB'));
    });
  });

  group('catalog store', () {
    test('new categories and sub-categories are visible to the form', () async {
      await CatalogStore.addCategory('宠物');
      await CatalogStore.addSubCategory('宠物', '猫粮');
      await CatalogStore.addParticipant('小明');

      final cats = await CatalogStore.getCategories();
      expect(cats, contains('宠物'));
      expect(cats, contains('日常')); // built-in kept

      final subs = await CatalogStore.subsFor('宠物');
      expect(subs, contains('猫粮'));

      final people = await CatalogStore.getParticipants();
      expect(people, ['小明']);
    });

    test('built-in categories are not duplicated', () async {
      await CatalogStore.addCategory('日常');
      final cats = await CatalogStore.getCategories();
      expect(cats.where((c) => c == '日常').length, 1);
    });
  });

  group('ignore rules need keywords', () {
    test('an ignore template without keywords matches nothing', () {
      final ign = ParseTemplate(
        id: 'i1',
        label: 'TNG',
        package: 'com.tng.wallet',
        ignore: true,
      );
      expect(ign.matches('You have paid RM8.00 to ANA SUP UTARA.'), isFalse);
    });

    test('an ignore template with a body keyword still matches', () {
      final ign = ParseTemplate(
        id: 'i2',
        label: 'TNG',
        package: 'com.tng.wallet',
        ignore: true,
        ignoreBodyKeywords: const ['cashback'],
      );
      expect(ign.matches('Enjoy RM2 cashback today'), isTrue);
      expect(ign.matches('You have paid RM8.00 to ANA SUP UTARA.'), isFalse);
    });

    test('a recording template still matches its own app', () {
      final rec = ParseTemplate(
        id: 'r1',
        label: 'TNG',
        package: 'com.tng.wallet',
        generic: true,
      );
      expect(rec.matches('You have paid RM8.00 to ANA SUP UTARA.'), isTrue);
    });
  });

  group('ignore template must not disable the recording one', () {
    test('an empty ignore rule does not block the app', () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
            id: 'rec', label: 'TNG', package: 'com.tng.wallet', generic: true),
        const ParseTemplate(
            id: 'ign', label: 'TNG ignore', package: 'com.tng.wallet',
            ignore: true),
      ]);
      final d = await ParseTemplateStore.decide('com.tng.wallet',
          'DuitNow Payment', 'You have paid RM8.00 to ANA SUP UTARA.');
      expect(d, isNotNull);
      expect(d!.ignore, isFalse);
    });
  });



group('shop list upsert from the record screen', () {
  const pkg = 'com.mae.life';

  test('adds an entry, then updates the same shop by normalized match', () async {
    await ParseTemplateStore.upsertShopEntry(
      pkg,
      const ShopEntry(
        match: 'PARKSON-1U',
        name: 'PARKSON',
        address: '1U',
        category: '购物',
        subCategory: '服饰',
      ),
    );
    var all = await ParseTemplateStore.getAll();
    expect(all.length, 1);
    var e = all.first.shops.single;
    expect(e.name, 'PARKSON');

    // Different dash / spacing must still resolve to the same entry.
    await ParseTemplateStore.upsertShopEntry(
      pkg,
      const ShopEntry(
        match: 'PARKSON 1U',
        name: 'Parkson Grand 1 Utama',
        address: 'Petaling Jaya',
        category: '购物',
        subCategory: '服饰',
      ),
    );
    all = await ParseTemplateStore.getAll();
    expect(all.first.shops.length, 1);
    e = all.first.shops.single;
    expect(e.name, 'Parkson Grand 1 Utama');
    expect(e.address, 'Petaling Jaya');
  });

  test('returns false when the package is empty', () async {
    final ok = await ParseTemplateStore.upsertShopEntry(
      '',
      const ShopEntry(match: 'X'),
    );
    expect(ok, false);
  });
});
}
