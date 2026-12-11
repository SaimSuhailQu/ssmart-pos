import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/read_bounds.dart';

/// Pure tests for the batch-4a bounds (v2.7.158, production-readiness
/// batch 4): the stock-loop deadline math and the legacy mirror query
/// values. Both are pure so a stall can never hide behind them — the
/// timeouts they feed are the difference between a checkout that
/// finishes and one that hangs for minutes on a slow connection.
void main() {
  group('stockTxSlice', () {
    test('plenty of budget left caps at the 10s single-transaction timeout',
        () {
      expect(stockTxSlice(const Duration(seconds: 20)),
          const Duration(seconds: 10));
      expect(stockTxSlice(const Duration(seconds: 10)),
          const Duration(seconds: 10));
    });

    test('a short remaining budget is used as-is', () {
      expect(stockTxSlice(const Duration(seconds: 5)),
          const Duration(seconds: 5));
      expect(stockTxSlice(const Duration(milliseconds: 500)),
          const Duration(milliseconds: 500));
    });

    test('an exhausted budget slices to zero, so the item is skipped', () {
      expect(stockTxSlice(Duration.zero), Duration.zero);
      expect(stockTxSlice(const Duration(seconds: -3)), Duration.zero);
    });

    test('the loop budget is 15s', () {
      expect(stockLoopBudget, const Duration(seconds: 15));
    });
  });

  group('legacyMirrorIdQueryValues', () {
    test('a numeric id tries the string form, then the int form', () {
      expect(legacyMirrorIdQueryValues('42'), ['42', 42]);
    });

    test('a non-numeric id tries the string form only', () {
      expect(legacyMirrorIdQueryValues('abc'), ['abc']);
      expect(legacyMirrorIdQueryValues('quick_148fbf0bcf2415a0'),
          ['quick_148fbf0bcf2415a0']);
    });
  });
}
