import 'package:expense_tracker/widgets/filter_word_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('picking words on the notification adds all of them',
      (tester) async {
    List<String>? picked;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                picked = await showFilterWordPicker(
                  ctx,
                  appLabel: 'MAE',
                  title: 'MAE',
                  text: 'You paid RM 20.00 to PARKSON, promo cashback',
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

    expect(find.text('给「MAE」加过滤词'), findsOneWidget);

    // Tap two words inside the body, the same gesture a template uses.
    await tester.tap(find.text('promo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('cashback'));
    await tester.pumpAndSettle();

    expect(find.text('已选 2 个'), findsOneWidget);
    await tester.tap(find.text('添加 2 个'));
    await tester.pumpAndSettle();

    expect(picked, ['promo', 'cashback']);
  });

  testWidgets('a word already filtering this app is not offered again',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () => showFilterWordPicker(
                ctx,
                appLabel: 'MAE',
                title: '',
                text: 'promo only',
                existing: const ['promo'],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Only 'only' is left to tap; 'promo' is already stored.
    expect(find.text('promo'), findsNothing);
    expect(find.text('only'), findsOneWidget);
  });
}
