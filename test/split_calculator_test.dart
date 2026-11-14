import 'package:expense_tracker/services/split_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('evenSplit', () {
    test('RM10 into 3 -> 3.34 / 3.33 / 3.33', () {
      expect(SplitCalculator.evenSplit(1000, 3), [3.34, 3.33, 3.33]);
    });

    test('RM20 into 3 -> 6.67 / 6.67 / 6.66', () {
      expect(SplitCalculator.evenSplit(2000, 3), [6.67, 6.67, 6.66]);
    });

    test('RM60 into 3 -> 20 each', () {
      expect(SplitCalculator.evenSplit(6000, 3), [20.0, 20.0, 20.0]);
    });

    test('RM60 into 2 -> 30 each (40/20 manual case stays user-defined)', () {
      expect(SplitCalculator.evenSplit(6000, 2), [30.0, 30.0]);
    });

    test('single section keeps the whole bill', () {
      expect(SplitCalculator.evenSplit(12465, 1), [124.65]);
    });

    test('sum always equals the bill total', () {
      for (final total in [1000, 2000, 9999, 100, 12345]) {
        for (var n = 1; n <= 5; n++) {
          final shares = SplitCalculator.evenSplit(total, n);
          final sum = shares.fold<double>(0, (s, v) => s + v);
          expect(sum, closeTo(total / 100, 0.0001),
              reason: 'total=$total parts=$n');
        }
      }
    });

    test('zero / negative section count is safe', () {
      expect(SplitCalculator.evenSplit(1000, 0), isEmpty);
    });
  });
}
