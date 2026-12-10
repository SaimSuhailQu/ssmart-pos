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

  group('guardedKhataBalance (v2.7.141)', () {
    test('2026-12-10 case: stale snapshot missing the just-written Rs. 1 udhaar never persists 0', () {
      // Saim: ledger read missed khata_sale_1796879565677_1796879568308,
      // so the plain recompute was 0 and the recompute persisted it.
      final stale = <String, dynamic>{};
      expect(
        guardedKhataBalance(
          stale,
          mustContainKey: 'khata_sale_1796879565677_1796879568308',
          knownEntryDelta: 1,
          floor: 1,
        ),
        1.0,
      );
    });

    test('snapshot missing the entry adds the known delta on top of the other entries', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 100},
        'k2': {'type': 'PAYMENT', 'amount': 40},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_sale_1_2',
          knownEntryDelta: 25,
        ),
        85.0,
      );
    });

    test('snapshot containing the entry is used as-is (no double count)', () {
      final entries = {
        'khata_sale_1_2': {'type': 'LOAN', 'amount': 25},
        'k1': {'type': 'LOAN', 'amount': 100},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_sale_1_2',
          knownEntryDelta: 25,
        ),
        125.0,
      );
    });

    test('a PAYMENT entry missing from the snapshot subtracts its delta', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 100},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_9',
          knownEntryDelta: -30,
        ),
        70.0,
      );
    });

    test('floor holds the optimistic balance when the snapshot computes lower', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 50},
      };
      // Optimistic balance was 80 (entry +50 already counted elsewhere).
      expect(
        guardedKhataBalance(entries, floor: 80),
        80.0,
      );
    });

    test('tombstoned entries stay excluded under the guard', () {
      final entries = {
        'k1': {'type': 'LOAN', 'amount': 100},
        'k2': {'type': 'LOAN', 'amount': 60},
      };
      expect(
        guardedKhataBalance(entries, deletedKeys: {'k2'}),
        100.0,
      );
    });
  });

  group('ledgerContainsEntry (v2.7.141)', () {
    test('matches by raw node key', () {
      expect(
        ledgerContainsEntry({'khata_sale_1_2': {'amount': 5}}, 'khata_sale_1_2'),
        isTrue,
      );
    });

    test('matches by sync_id / id inside a row', () {
      final entries = {
        'k9': {'sync_id': 'khata_sale_1_2', 'amount': 5},
        'k10': {'id': 'khata_7', 'amount': 3},
      };
      expect(ledgerContainsEntry(entries, 'khata_sale_1_2'), isTrue);
      expect(ledgerContainsEntry(entries, 'khata_7'), isTrue);
      expect(ledgerContainsEntry(entries, 'khata_nope'), isFalse);
    });
  });

  group('saleIdFromKhataSaleKey (v2.7.141)', () {
    test('sale id comes from the khata_sale_ key', () {
      expect(
        saleIdFromKhataSaleKey(
          'khata_sale_1796879258183_1796879259561',
          'Khata Bill #1796879258183',
        ),
        '1796879258183',
      );
    });

    test('falls back to the Khata Bill # marker', () {
      expect(
        saleIdFromKhataSaleKey('khata_abc', 'Khata Bill #1796879258183'),
        '1796879258183',
      );
    });

    test('Money entries return null', () {
      expect(saleIdFromKhataSaleKey('khata_abc', 'Cash'), isNull);
      expect(saleIdFromKhataSaleKey('khata_abc', null), isNull);
    });
  });

  group('newKhataEntryKey (v2.7.141)', () {
    test('keys are unique and carry the khata_ prefix', () {
      final a = newKhataEntryKey();
      final b = newKhataEntryKey();
      expect(a, startsWith('khata_'));
      expect(a, isNot(b));
    });
  });
}
