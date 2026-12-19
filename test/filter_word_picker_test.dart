import 'package:expense_tracker/services/app_filter_store.dart';
import 'package:expense_tracker/services/notification_triage.dart';
import 'package:expense_tracker/widgets/filter_word_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _body = 'You paid RM 20.00 to PARKSON, promo cashback';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('two tapped words become one phrase keyword', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () => showFilterWordPicker(
                ctx,
                appLabel: 'MAE',
                title: 'MAE',
                text: _body,
                existing: const [],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('给「MAE」加过滤词'), findsOneWidget);

    await tester.tap(find.text('promo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('cashback'));
    await tester.pumpAndSettle();

    // The words between the two taps belong to the phrase as well.
    expect(find.text('已选：promo cashback'), findsOneWidget);

    await tester.tap(find.text('加入过滤词'));
    await tester.pumpAndSettle();
    expect(find.text('已加 1 个过滤词'), findsOneWidget);
  });

  testWidgets('saving returns the whole list, deletions included',
      (tester) async {
    List<String>? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await showFilterWordPicker(
                  ctx,
                  appLabel: 'MAE',
                  title: '',
                  text: _body,
                  existing: const ['promo', 'PARKSON'],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Both stored words are shown, and the text marks where they hit.
    expect(find.text('已加 2 个过滤词'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'PARKSON'), findsOneWidget);

    // Delete PARKSON from the list — it must not come back on save.
    await tester.tap(find
        .descendant(
          of: find.widgetWithText(InputChip, 'PARKSON'),
          matching: find.byType(Icon),
        )
        .last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'PARKSON'), findsNothing);

    await tester.tap(find.text('保存（1 个）'));
    await tester.pumpAndSettle();
    expect(result, ['promo']);
  });

  testWidgets('a phrase with a missing word can be typed by hand',
      (tester) async {
    List<String>? result;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await showFilterWordPicker(
                  ctx,
                  appLabel: 'TNG',
                  title: '',
                  text: 'nothing useful',
                  existing: const [],
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'bill ready, OTP');
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(InputChip, 'bill ready'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'OTP'), findsOneWidget);

    await tester.tap(find.text('保存（2 个）'));
    await tester.pumpAndSettle();
    expect(result, ['bill ready', 'OTP']);
  });

  test('a phrase saved from the picker really filters that app', () async {
    // What the dialog returns is written back wholesale, so the scan screen's
    // save path is what the live listener reads too.
    const pkg = 'com.example.park';
    await AppFilterStore.setKeywords(pkg, ['promo cashback'], label: 'PARKSON');

    final hit = await NotificationTriage.inspect(
      pkg: pkg,
      title: 'PARKSON',
      text: 'You paid RM 20.00 to PARKSON, promo cashback today',
    );
    expect(hit.kind, TriageKind.ignored);

    final other = await NotificationTriage.inspect(
      pkg: pkg,
      title: 'PARKSON',
      text: 'You paid RM 20.00 to PARKSON',
    );
    expect(other.kind, isNot(TriageKind.ignored));
  });
}
