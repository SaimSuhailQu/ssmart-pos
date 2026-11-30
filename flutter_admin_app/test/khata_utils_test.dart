import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

void main() {
  group('khataBalanceFromEntries', () {
    test('LOAN adds, PAYMENT subtracts (map shape)', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 1000},
        'k2': {'type': 'PAYMENT', 'amount': 400},
        'k3': {'type': 'LOAN', 'amount': 250},
      };
      expect(khataBalanceFromEntries(entries), 850.0);
    });

    test('list shape works the same', () {
      final entries = [
        {'type': 'LOAN', 'amount': 500},
        {'type': 'PAYMENT', 'amount': 200},
      ];
      expect(khataBalanceFromEntries(entries), 300.0);
    });

    test('string amounts and missing type default to LOAN', () {
      final entries = {
        'k1': {'amount': '1000'},
        'k2': {'type': 'payment', 'amount': '250.5'},
      };
      expect(khataBalanceFromEntries(entries), 749.5);
    });

    test('negative sum is preserved (no clamping in the helper)', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 100},
        'k2': {'type': 'PAYMENT', 'amount': 300},
      };
      expect(khataBalanceFromEntries(entries), -200.0);
    });

    test('empty, null and garbage inputs give zero', () {
      expect(khataBalanceFromEntries({}), 0.0);
      expect(khataBalanceFromEntries([]), 0.0);
      expect(khataBalanceFromEntries(null), 0.0);
      expect(khataBalanceFromEntries({'k1': 'not-a-map'}), 0.0);
      expect(khataBalanceFromEntries({'k1': {'type': 'LOAN'}}), 0.0);
    });

    test('tombstoned entries are excluded (map keys, sync_id and id)', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 1000},
        'k2': {'type': 'LOAN', 'amount': 500, 'sync_id': 'gone-1'},
        'k3': {'type': 'PAYMENT', 'amount': 200, 'id': 'gone-2'},
      };
      expect(
        khataBalanceFromEntries(entries, deletedKeys: {'k2', 'gone-2'}),
        1000.0,
      );
    });

    test('tombstoned entries are excluded (list shape via sync_id/id)', () {
      final entries = [
        {'type': 'LOAN', 'amount': 1000},
        {'type': 'LOAN', 'amount': 500, 'sync_id': 'gone-1'},
      ];
      expect(
        khataBalanceFromEntries(entries, deletedKeys: {'gone-1'}),
        1000.0,
      );
      expect(khataBalanceFromEntries(entries), 1500.0);
    });
  });

  group('isRealCustomerPhone', () {
    test('placeholders are not real', () {
      expect(isRealCustomerPhone('0'), isFalse);
      expect(isRealCustomerPhone('00'), isFalse);
      expect(isRealCustomerPhone('0300'), isFalse);
      expect(isRealCustomerPhone('0300000000'), isFalse);
      expect(isRealCustomerPhone(''), isFalse);
      expect(isRealCustomerPhone(null), isFalse);
    });

    test('real Pakistani numbers are real', () {
      expect(isRealCustomerPhone('03108868690'), isTrue);
      expect(isRealCustomerPhone('0301-2345678'), isTrue);
      expect(isRealCustomerPhone('+92 310 8868690'), isTrue);
    });

    test('too few non-zero digits is a placeholder', () {
      // 7+ significant digits but fewer than 3 non-zero ones.
      expect(isRealCustomerPhone('0300000001'), isFalse);
    });
  });
}
