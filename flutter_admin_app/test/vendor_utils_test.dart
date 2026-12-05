import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart';

void main() {
  group('poNum', () {
    test('nums, numeric strings, null and garbage', () {
      expect(poNum(42), 42.0);
      expect(poNum(42.5), 42.5);
      expect(poNum('42.5'), 42.5);
      expect(poNum(null), 0.0);
      expect(poNum('abc'), 0.0);
    });
  });

  group('poList', () {
    test('list passthrough, map values, null', () {
      expect(poList([1, 2]), [1, 2]);
      expect(poList({'a': 1, 'b': 2}), [1, 2]);
      expect(poList(null), isEmpty);
      expect(poList({'a': null, 'b': 5}), [5]);
    });

    test('keyed-map rows take their Firebase key as id when id-less', () {
      // The live PO #18 shape: payments stored as {recordId: {...}}
      // with no `id` field inside. The key is the only identity.
      final rows = poList({
        '1796483696415': {'amount': 8800},
        '1796483696500': {'id': 42, 'amount': 100},
      });
      expect(rows[0]['id'], '1796483696415');
      expect(rows[0]['amount'], 8800);
      // An existing inner id always wins over the key.
      expect(rows[1]['id'], 42);
      // The stored node is never mutated: the source map is untouched.
      final source = {
        '1796483696415': {'amount': 8800},
      };
      poList(source);
      expect((source['1796483696415'] as Map).containsKey('id'), isFalse);
    });

    test('explicit null id is replaced by the map key', () {
      final rows = poList({
        'k1': {'id': null, 'amount': 5},
      });
      expect(rows[0]['id'], 'k1');
    });
  });

  group('poPaymentStatus', () {
    test('Paid / Partially Paid / Unpaid', () {
      expect(poPaymentStatus(1000, 1000), 'Paid');
      expect(poPaymentStatus(1000, 1500), 'Paid');
      expect(poPaymentStatus(1000, 400), 'Partially Paid');
      expect(poPaymentStatus(1000, 0), 'Unpaid');
      expect(poPaymentStatus(0, 0), 'Unpaid');
      expect(poPaymentStatus(0, 500), 'Partially Paid');
    });
  });

  group('resolveVendorRecordIndex', () {
    test('exact id match wins: int, string, and double ids', () {
      final rows = [
        {'id': 101, 'amount': 100},
        {'id': '202', 'amount': 200},
        {'id': 303.0, 'amount': 300},
      ];
      expect(resolveVendorRecordIndex(rows, 101), 0);
      expect(resolveVendorRecordIndex(rows, '101'), 0);
      expect(resolveVendorRecordIndex(rows, '202'), 1);
      expect(resolveVendorRecordIndex(rows, 202), 1);
      expect(resolveVendorRecordIndex(rows, 303.0), 2);
      expect(resolveVendorRecordIndex(rows, '303.0'), 2);
    });

    test('id match beats the positional fallback', () {
      // Target 0 is both a valid index and a stored id elsewhere: the
      // id row wins, it must not resolve to position 0.
      final rows = [
        {'amount': 100},
        {'id': 0, 'amount': 200},
      ];
      expect(resolveVendorRecordIndex(rows, 0), 1);
    });

    test('id-less index fallback: the sheet UI ?? idx case', () {
      final rows = [
        {'id': 101, 'amount': 100},
        {'amount': 200},
        {'id': null, 'amount': 300},
        {'amount': 400},
      ];
      expect(resolveVendorRecordIndex(rows, 1), 1);
      expect(resolveVendorRecordIndex(rows, 2), 2);
      expect(resolveVendorRecordIndex(rows, 3), 3);
      expect(resolveVendorRecordIndex(rows, '2'), 2);
    });

    test('no fallback when the row at the index HAS an id', () {
      final rows = [
        {'id': 101, 'amount': 100},
        {'id': 202, 'amount': 200},
      ];
      // Stale/wrong ids: previous behavior (-1) is preserved.
      expect(resolveVendorRecordIndex(rows, 0), -1);
      expect(resolveVendorRecordIndex(rows, 1), -1);
      expect(resolveVendorRecordIndex(rows, 999), -1);
    });

    test('out-of-bounds and negative indexes are not found', () {
      final rows = [
        {'amount': 100},
        {'amount': 200},
      ];
      expect(resolveVendorRecordIndex(rows, 2), -1);
      expect(resolveVendorRecordIndex(rows, 99), -1);
      expect(resolveVendorRecordIndex(rows, -1), -1);
      expect(resolveVendorRecordIndex(rows, '-1'), -1);
    });

    test('non-index targets never fall back', () {
      final rows = [
        {'amount': 100},
      ];
      expect(resolveVendorRecordIndex(rows, 'abc'), -1);
      expect(resolveVendorRecordIndex(rows, 0.5), -1);
      expect(resolveVendorRecordIndex(rows, 1.5), -1);
      expect(resolveVendorRecordIndex(rows, ''), -1);
    });

    test('empty list is not found', () {
      expect(resolveVendorRecordIndex([], 0), -1);
      expect(resolveVendorRecordIndex([], 'abc'), -1);
    });

    test('map-shaped list input via poList: keyed rows are found by key', () {
      // Firebase map nodes normalize in insertion order, and a keyed
      // row's identity is its map key — not its position. The sheet's
      // `row['id'] ?? idx` rule therefore passes the key, and the
      // positional fallback no longer applies to keyed rows.
      final rows = poList({
        'a': {'id': 11, 'amount': 10},
        'b': {'amount': 20},
      });
      expect(resolveVendorRecordIndex(rows, 11), 0);
      expect(resolveVendorRecordIndex(rows, 'b'), 1);
      expect(resolveVendorRecordIndex(rows, 1), -1);
    });

    test('non-map rows never match', () {
      final rows = ['not-a-map', 42];
      expect(resolveVendorRecordIndex(rows, 0), -1);
      expect(resolveVendorRecordIndex(rows, 1), -1);
    });

    test('never matches by amount or any other field', () {
      final rows = [
        {'id': 101, 'amount': 999},
      ];
      expect(resolveVendorRecordIndex(rows, 999), -1);
    });
  });

  group('resolvePoChildKey', () {
    test('map collection: key match wins over id field', () {
      // Node keyed "18" whose id field says 28 (merge history): the UI
      // addresses it by key, so "18" must resolve to key "18".
      final collection = {
        '18': {'id': 28, 'vendor_name': 'Coca Cola'},
        '-push1': {'id': 18, 'vendor_name': 'Other'},
      };
      expect(resolvePoChildKey(collection, '18'), '18');
    });

    test('map collection: id-field match returns the entry key, never the id', () {
      // Push-keyed node whose id field is 18: the ref must use the key.
      final collection = {
        '-push1': {'id': 18, 'vendor_name': 'Coca Cola Falak Naz'},
        '-push2': {'id': 19, 'vendor_name': 'Other'},
      };
      expect(resolvePoChildKey(collection, '18'), '-push1');
      expect(resolvePoChildKey(collection, '19'), '-push2');
    });

    test('map collection: no match is null', () {
      expect(
          resolvePoChildKey({
            'a': {'id': 1},
          }, '99'),
          isNull);
      expect(resolvePoChildKey({}, '18'), isNull);
    });

    test('list collection: contiguous ids resolve by id scan', () {
      final collection = [
        {'id': 11},
        {'id': 18},
        {'id': 28},
      ];
      expect(resolvePoChildKey(collection, '18'), '1');
      expect(resolvePoChildKey(collection, '28'), '2');
    });

    test('list collection: holes shift positions, index must not win over id', () {
      // Deletions left ids 11, 18, 28 at positions 0, 1, 2. Asking for
      // "18" must find the node whose id field is 18 (index 1). Asking
      // for "2" must NOT return index 2: that element's id is 28, a
      // different PO, so there is no match.
      final collection = [
        {'id': 11},
        {'id': 18},
        {'id': 28},
      ];
      expect(resolvePoChildKey(collection, '18'), '1');
      expect(resolvePoChildKey(collection, '2'), isNull);
      expect(resolvePoChildKey(collection, '28'), '2');
    });

    test('list collection: conflicting id at the index refuses index addressing', () {
      // Index 1 holds the PO with id 28. Asking for "1" (as an id) must
      // NOT return index 1, and no node carries id 1, so null.
      final collection = [
        {'id': 11},
        {'id': 28},
      ];
      expect(resolvePoChildKey(collection, '1'), isNull);
    });

    test('list collection: id-less element at the index resolves by index', () {
      final collection = [
        {'id': 11},
        {'vendor_name': 'No id yet'},
      ];
      expect(resolvePoChildKey(collection, '1'), '1');
    });

    test('list collection: out-of-range and non-collection input is null', () {
      expect(resolvePoChildKey([{'id': 11}], '5'), isNull);
      expect(resolvePoChildKey([{'id': 11}], '-1'), isNull);
      expect(resolvePoChildKey([{'id': 11}], 'abc'), isNull);
      expect(resolvePoChildKey(null, '18'), isNull);
      expect(resolvePoChildKey('nope', '18'), isNull);
    });
  });

  group('findPoKeyHoldingRecord', () {
    test('direct node empty, record lives on a same-vendor duplicate node', () {
      // The live v2.7.22 diagnostic: key addressing returned a node with
      // 0 payments while the record (id 1031756) lived on a sibling copy.
      // Vendor rows differ (id 25 vs 34, name with a suffix) — the token
      // containment rule must still see one supplier.
      final collection = {
        '18': {
          'id': 18,
          'vendor_id': 25,
          'vendor_name': 'Coca Cola',
          'payments': [],
        },
        '-push1': {
          'id': 18,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525},
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        '-push1',
      );
    });

    test('vendor matched by id when names differ', () {
      final collection = {
        '18': {'id': 18, 'vendor_id': 25, 'vendor_name': 'Coca Cola', 'payments': []},
        '-push1': {
          'id': 18,
          'vendor_id': 25,
          'vendor_name': 'Totally Different Name',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        '-push1',
      );
    });

    test('unique holder beats a vendor mismatch (id match wins)', () {
      // The vendor identity handed to the scan comes from the
      // directly-addressed copy, which may be an empty duplicate shell
      // whose vendor fields are stale. A single node holding the record
      // is returned even when its vendor does not match that identity:
      // the record id itself is the identity. (Previously this returned
      // null and every edit/delete failed with "record not found"
      // while the row was on screen — the PO #18 case.)
      final collection = {
        '18': {'id': 18, 'vendor_id': 25, 'vendor_name': 'Coca Cola', 'payments': []},
        '-push1': {
          'id': 99,
          'vendor_id': 7,
          'vendor_name': 'Pepsi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        '-push1',
      );
    });

    test('several holders, none of the vendor: ambiguous is null', () {
      // The vendor filter still guards when MULTIPLE nodes hold the
      // record and none matches the requested vendor.
      final collection = {
        '-push1': {
          'id': 28,
          'vendor_id': 7,
          'vendor_name': 'Pepsi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
        '-push2': {
          'id': 29,
          'vendor_id': 8,
          'vendor_name': 'Sprite',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        isNull,
      );
    });

    test('no node holds the record', () {
      final collection = {
        '18': {'id': 18, 'vendor_id': 25, 'vendor_name': 'Coca Cola', 'payments': []},
        '-push1': {
          'id': 18,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1, 'amount': 100}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        isNull,
      );
    });

    test('key match wins when several same-vendor nodes hold the record', () {
      final collection = {
        '18': {
          'id': 28,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
        '-push1': {
          'id': 18,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '34', vendorName: 'Coca Cola Falak Naz Bahi'),
        '18',
      );
    });

    test('id-field match wins when no key matches', () {
      final collection = {
        '-push1': {
          'id': 18,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
        '-push2': {
          'id': 28,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '34', vendorName: 'Coca Cola Falak Naz Bahi'),
        '-push1',
      );
    });

    test('ambiguous holders with no key or id match are null', () {
      final collection = {
        '-push1': {
          'id': 28,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
        '-push2': {
          'id': 29,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '34', vendorName: 'Coca Cola Falak Naz Bahi'),
        isNull,
      );
    });

    test('list collection: record found by index key', () {
      final collection = [
        {'id': 11, 'vendor_id': 18, 'vendor_name': 'Coca Cola', 'payments': []},
        {'id': 18, 'vendor_id': 25, 'vendor_name': 'Coca Cola', 'payments': []},
        {
          'id': 28,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      ];
      expect(
        findPoKeyHoldingRecord(collection, 'payments', 1031756, '18',
            vendorId: '25', vendorName: 'Coca Cola'),
        '2',
      );
    });

    test('unknown vendor identity: unique holder wins, ambiguous is null', () {
      final single = {
        '-push1': {
          'id': 18,
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(single, 'payments', 1031756, '18'),
        '-push1',
      );
      final two = {
        '-push1': {
          'id': 28,
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
        '-push2': {
          'id': 29,
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
        },
      };
      expect(findPoKeyHoldingRecord(two, 'payments', 1031756, '18'), isNull);
    });

    test('id is string-compared and the list field is honored', () {
      final collection = {
        '-push1': {
          'id': 18,
          'vendor_id': 34,
          'vendor_name': 'Coca Cola Falak Naz Bahi',
          'payments': [
            {'id': 1031756, 'amount': 17525}
          ],
          'order_entries': [],
        },
      };
      // String target matches the int id.
      expect(
        findPoKeyHoldingRecord(collection, 'payments', '1031756', '18',
            vendorId: '34', vendorName: 'Coca Cola Falak Naz Bahi'),
        '-push1',
      );
      // Same id is not in order_entries.
      expect(
        findPoKeyHoldingRecord(collection, 'order_entries', 1031756, '18',
            vendorId: '34', vendorName: 'Coca Cola Falak Naz Bahi'),
        isNull,
      );
      // A single shared word can't join two different shops — but
      // that rule only disambiguates MULTIPLE holders. A unique holder
      // is returned on the id match alone.
      final karyana = {
        '-push1': {
          'id': 5,
          'vendor_id': 9,
          'vendor_name': 'City Karyana',
          'payments': [
            {'id': 7, 'amount': 100}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(karyana, 'payments', 7, '5',
            vendorId: '8', vendorName: 'Karyana'),
        '-push1',
      );
      final karyanaTwo = {
        '-push1': {
          'id': 5,
          'vendor_id': 9,
          'vendor_name': 'City Karyana',
          'payments': [
            {'id': 7, 'amount': 100}
          ],
        },
        '-push2': {
          'id': 6,
          'vendor_id': 10,
          'vendor_name': 'New Karyana',
          'payments': [
            {'id': 7, 'amount': 100}
          ],
        },
      };
      expect(
        findPoKeyHoldingRecord(karyanaTwo, 'payments', 7, '5',
            vendorId: '8', vendorName: 'Karyana'),
        isNull,
      );
    });

    test('non-collection and empty input is null', () {
      expect(findPoKeyHoldingRecord(null, 'payments', 1, '18'), isNull);
      expect(findPoKeyHoldingRecord('nope', 'payments', 1, '18'), isNull);
      expect(findPoKeyHoldingRecord({}, 'payments', 1, '18'), isNull);
    });
  });

  group('locate flow: empty direct copy + keyed-map holder (PO #18)', () {
    // Pure-function composition of the exact path _locateVendorRecord
    // takes: the directly-addressed copy is empty, the whole-collection
    // scan must find the sibling holding the record, and the record
    // must resolve on that sibling's rows. No Firebase harness exists
    // in this repo (no mock database package), so the composition is
    // tested at the helper level the service delegates to.
    test('payment delete: empty copy, keyed holder, vendor mismatched', () {
      final collection = {
        '18': {
          'id': 18,
          'vendor_id': 25,
          'vendor_name': 'Coca Cola',
          'payments': <String, dynamic>{},
        },
        '-push9': {
          'id': 18,
          'vendor_id': 99,
          'vendor_name': 'Unrelated Name',
          'payments': {
            '1796483696415': {
              'amount': 8800,
              'timestamp': '2026-12-05T20:14:00'
            },
            '1796483696500': {
              'amount': 3000,
              'timestamp': '2026-12-05T20:15:00'
            },
          },
          'total_cost': 85491.0,
        },
      };
      final directRows =
          poList((collection['18'] as Map<String, dynamic>)['payments']);
      expect(directRows, isEmpty);
      expect(resolveVendorRecordIndex(directRows, 1796483696415), -1);

      final holderKey = findPoKeyHoldingRecord(
          collection, 'payments', 1796483696415, '18',
          vendorId: '25', vendorName: 'Coca Cola');
      expect(holderKey, '-push9');

      final holderRows = poList(
          (collection[holderKey] as Map<String, dynamic>)['payments']);
      final idx = resolveVendorRecordIndex(holderRows, 1796483696415);
      expect(idx, 0);
      holderRows.removeAt(idx);
      var paid = 0.0;
      for (final row in holderRows) {
        paid += poNum((row as Map)['amount']);
      }
      expect(paid, 3000);
      expect(poPaymentStatus(85491, paid), 'Partially Paid');
    });

    test('payment update: keyed-map entry resolves, totals recompute', () {
      final collection = {
        '18': {
          'id': 18,
          'vendor_id': 25,
          'vendor_name': 'Coca Cola',
          'order_entries': <String, dynamic>{},
        },
        '-push9': {
          'id': 18,
          'vendor_id': 99,
          'vendor_name': 'Other',
          'order_entries': {
            '1796483696415': {'amount': 17525},
            '1796483696600': {'amount': 3000},
          },
        },
      };
      final holderKey = findPoKeyHoldingRecord(
          collection, 'order_entries', '1796483696415', '18',
          vendorId: '25', vendorName: 'Coca Cola');
      expect(holderKey, '-push9');
      final rows = poList(
          (collection[holderKey] as Map<String, dynamic>)['order_entries']);
      final idx = resolveVendorRecordIndex(rows, '1796483696415');
      expect(idx, 0);
      (rows[idx] as Map)['amount'] = 14525;
      var total = 0.0;
      for (final row in rows) {
        total += poNum((row as Map)['amount']);
      }
      expect(total, 17525);
    });
  });
}
