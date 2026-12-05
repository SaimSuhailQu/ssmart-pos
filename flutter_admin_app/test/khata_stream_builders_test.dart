import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_stream_builders.dart';

/// The pure khata-stream builders (v2.7.81): verbatim extractions of
/// the row-building loops the streams ran after a per-event
/// `deletedRef.get()`. Same rows, same tombstone rules, same order —
/// only the tombstone source changed (cached listener). These tests
/// pin the inherited semantics so the refactor cannot drift them.
void main() {
  group('deletedKeysFromValue', () {
    test('collects keys from a flat tombstone map', () {
      final keys = deletedKeysFromValue({
        'k1': true,
        'k2': 'deleted',
      });
      expect(keys, {'k1', 'k2'});
    });

    test('a null value is not a tombstone; false still counts', () {
      // Inherited rule, pinned: `v == true || v != null` — a false
      // value counts as deleted, only null does not.
      final keys = deletedKeysFromValue({'gone': null, 'alsoGone': false});
      expect(keys, {'alsoGone'});
    });

    test('non-map values yield no keys', () {
      expect(deletedKeysFromValue(null), isEmpty);
      expect(deletedKeysFromValue('nope'), isEmpty);
    });
  });

  group('deletedByCustomerFromValue', () {
    test('collects per-customer sets and skips non-map customers', () {
      final parsed = deletedByCustomerFromValue({
        'cust1': {'e1': true, 'e2': null},
        'cust2': 'not-a-map',
        'cust3': {'e3': true},
      });
      expect(parsed['cust1'], {'e1'});
      expect(parsed.containsKey('cust2'), isFalse);
      expect(parsed['cust3'], {'e3'});
    });
  });

  group('customerKhataEntriesFromData', () {
    test('filters tombstones by raw key, sync_id, and id', () {
      final data = {
        'raw1': {
          'amount': 100,
          'timestamp': '2026-12-05T10:00:00',
        },
        'raw2': {
          'amount': 200,
          'sync_id': 'sync-2',
          'timestamp': '2026-12-05T11:00:00',
        },
        'raw3': {
          'amount': 300,
          'id': 'id-3',
          'timestamp': '2026-12-05T12:00:00',
        },
        'raw4': {
          'amount': 400,
          'timestamp': '2026-12-05T13:00:00',
        },
      };
      final entries = customerKhataEntriesFromData(data, {
        'raw1',
        'sync-2',
        'id-3',
      });
      expect(entries.map((e) => e['amount']), [400]);
    });

    test('dedupes by sync_id with newest-first order and key stamps', () {
      final data = {
        'a': {
          'amount': 100,
          'sync_id': 's1',
          'timestamp': '2026-12-05T10:00:00',
        },
        'b': {
          'amount': 150,
          'sync_id': 's1',
          'timestamp': '2026-12-05T11:00:00',
        },
        'c': {
          'amount': 50,
          'timestamp': '2026-12-05T09:00:00',
        },
      };
      final entries = customerKhataEntriesFromData(data, const {});
      expect(entries.length, 2);
      expect(entries.first['amount'], 150);
      expect(entries.first['key'], 's1');
      expect(entries.first['raw_key'], 'b');
      expect(entries.last['key'], 'c');
    });

    test('null and list shapes', () {
      expect(customerKhataEntriesFromData(null, const {}), isEmpty);
      final fromList = customerKhataEntriesFromData([
        {'amount': 10, 'timestamp': '2026-12-05T10:00:00'},
        {'amount': 20, 'timestamp': '2026-12-05T11:00:00'},
      ], const {});
      expect(fromList.map((e) => e['amount']), [20, 10]);
    });
  });

  group('allKhataEntriesFromData', () {
    test('tombstones, dedupe, amount parsing, and defaults', () {
      final data = {
        'cust1': {
          'e1': {
            'amount': '250',
            'type': 'LOAN',
            'timestamp': '2026-12-05T10:00:00',
            'payment_method': 'JazzCash',
          },
          'e2': {
            'amount': 100,
            'sync_id': 's2',
            'timestamp': '2026-12-05T11:00:00',
          },
          'e2dup': {
            'amount': 100,
            'sync_id': 's2',
            'timestamp': '2026-12-05T11:00:00',
          },
        },
        'cust2': {
          'e1': {
            'amount': 500,
            'timestamp': '2026-12-05T09:00:00',
          },
        },
      };
      final entries = allKhataEntriesFromData(data, {
        'cust2': {'e1'},
      });
      expect(entries.length, 2);
      expect(entries[0].customerId, 'cust1');
      expect(entries[0].amount, 250.0);
      expect(entries[0].paymentMethod, 'JazzCash');
      expect(entries[0].type, 'LOAN');
      expect(entries[1].key, 's2');
      // Missing type reads as LOAN; missing method reads as Cash.
      expect(entries[1].type, 'LOAN');
      expect(entries[1].paymentMethod, 'Cash');
    });

    test('null data yields an empty list', () {
      expect(allKhataEntriesFromData(null, const {}), isEmpty);
    });
  });

  group('quickKhataLedgersFromData', () {
    test('skips non-quick keys and tombstoned entries', () {
      final data = {
        '123': {
          'e1': {'amount': 999, 'timestamp': '2026-12-05T10:00:00'},
        },
        'quick_abc': {
          'e1': {
            'amount': 100,
            'type': 'LOAN',
            'quick_name': 'Ramzan',
            'timestamp': '2026-12-05T10:00:00',
          },
          'e2': {
            'amount': 50,
            'type': 'LOAN',
            'quick_name': 'Ramzan',
            'timestamp': '2026-12-05T11:00:00',
          },
        },
      };
      final ledgers = quickKhataLedgersFromData(data, {
        'quick_abc': {'e2'},
      });
      expect(ledgers.length, 1);
      expect(ledgers.single.balance, 100.0);
      expect(ledgers.single.entryCount, 1);
    });

    test('a poisoned newest Customer entry repairs to the older name',
        () {
      final data = {
        'quick_ramzan': {
          'e1': {
            'amount': 130,
            'type': 'LOAN',
            'quick_name': 'Ramzan',
            'timestamp': '2026-12-03T10:00:00',
          },
          'e2': {
            'amount': 70,
            'type': 'LOAN',
            'quick_name': 'Customer',
            'timestamp': '2026-12-05T15:00:00',
          },
        },
      };
      final ledgers = quickKhataLedgersFromData(data, const {});
      expect(ledgers.single.displayName, 'Ramzan');
      expect(ledgers.single.balance, 200.0);
      expect(ledgers.single.entryCount, 2);
    });

    test('all-fallback ledgers keep the generic label', () {
      final data = {
        'quick_x': {
          'e1': {
            'amount': 40,
            'type': 'LOAN',
            'quick_name': 'Customer',
            'timestamp': '2026-12-05T10:00:00',
          },
        },
      };
      final ledgers = quickKhataLedgersFromData(data, const {});
      expect(ledgers.single.displayName, 'Quick khata');
    });

    test('non-map data yields an empty list; newest first', () {
      expect(quickKhataLedgersFromData(null, const {}), isEmpty);
      expect(quickKhataLedgersFromData([], const {}), isEmpty);
      final data = {
        'quick_old': {
          'e1': {
            'amount': 10,
            'type': 'LOAN',
            'quick_name': 'Old',
            'timestamp': '2026-12-01T10:00:00',
          },
        },
        'quick_new': {
          'e1': {
            'amount': 20,
            'type': 'LOAN',
            'quick_name': 'New',
            'timestamp': '2026-12-05T10:00:00',
          },
        },
      };
      final ledgers = quickKhataLedgersFromData(data, const {});
      expect(
        ledgers.map((l) => l.displayName),
        ['New', 'Old'],
      );
    });
  });
}
