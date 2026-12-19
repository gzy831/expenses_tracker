import 'package:expense_tracker/services/notification_triage.dart';
import 'package:expense_tracker/services/parse_template_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('keyword matching', () {
    test('ignores case', () {
      expect(ParseTemplateStore.keywordHit('Find Out More', 'find out more'),
          isTrue);
      expect(ParseTemplateStore.keywordHit('PARKSON', 'parkson'), isTrue);
      expect(ParseTemplateStore.keywordHit('promo', 'PROMO'), isTrue);
      expect(ParseTemplateStore.keywordHit('promo', 'promotion'), isFalse);
    });

    test('ignores line breaks and repeated spaces', () {
      expect(
        ParseTemplateStore.keywordHit(
            'Stay in the loop.\nFind Out\nMore', 'Find out more'),
        isTrue,
      );
      expect(
        ParseTemplateStore.keywordHit('promo   cashback', 'promo cashback'),
        isTrue,
      );
    });

    test('an empty word never matches', () {
      expect(ParseTemplateStore.keywordHit('anything', '   '), isFalse);
    });
  });

  group('a filter word is not case sensitive in the app rule', () {
    const pkg = 'com.grab.passenger';

    test('mixed case in the notification still gets filtered', () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
          id: 'g1',
          label: 'Grab',
          package: pkg,
          ignore: true,
          ignoreBodyKeywords: ['Find out more'],
        ),
      ]);

      final r = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Grab',
        text: 'One Family, One Ride Plan. FIND OUT MORE',
      );
      expect(r.kind, TriageKind.ignored);
      expect(r.reason, contains('Find out more'));

      final plain = await NotificationTriage.inspect(
        pkg: pkg,
        title: 'Grab',
        text: 'You paid RM 20.00 for your ride',
      );
      expect(plain.kind, isNot(TriageKind.ignored));
    });

    test('the line-broken form of the phrase still gets filtered', () async {
      await ParseTemplateStore.saveAll([
        const ParseTemplate(
          id: 'g2',
          label: 'Grab',
          package: pkg,
          ignore: true,
          ignoreBodyKeywords: ['find out more'],
        ),
      ]);

      final d = await ParseTemplateStore.decide(
          pkg, 'Grab', 'Real-time updates.\nFind Out\nMore');
      expect(d?.hitsIgnoreKeyword('Grab', 'Real-time updates.\nFind Out\nMore'),
          isTrue);
    });
  });

  group('highlights follow the same rule', () {
    test('a range covers the phrase across a line break', () {
      const text = 'Join now. Find Out\nMore today';
      final ranges = ParseTemplateStore.keywordRanges(text, ['find out more']);
      expect(ranges, hasLength(1));
      final slice = ranges.first.slice(text);
      expect(
        ParseTemplateStore.normalizeForMatch(slice),
        'find out more',
      );
    });

    test('no range when the phrase is absent', () {
      expect(
        ParseTemplateStore.keywordRanges('promo only', ['cashback']),
        isEmpty,
      );
    });
  });
}
