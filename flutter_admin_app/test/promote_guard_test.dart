import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';

Map<String, dynamic> _entry({
  required String key,
  required double amount,
  required String type,
  String timestamp = '2026-12-11T10:00:00',
}) =>
    {
      'id': key,
      'sync_id': key,
      'amount': amount,
      'type': type,
      'timestamp': timestamp,
      'customer_id': 'quick_148fbf0bcf2415a0',
      'payment_method': 'Cash',
    };

void main() {
  group('isEntryShaped', () {
    test('a real entry passes', () {
      expect(
        isEntryShaped(_entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        )),
        isTrue,
      );
    });

    test('a string amount passes when type and timestamp are present', () {
      expect(
        isEntryShaped({
          'amount': '250',
          'type': 'PAYMENT',
          'timestamp': '2026-12-11T10:00:00',
        }),
        isTrue,
      );
    });

    test('a ledger map fails: no amount or type at top level', () {
      expect(
        isEntryShaped({
          'customer_id': 1797010264433,
          'khata_1796149293403_5667': _entry(
            key: 'khata_1796149293403_5667',
            amount: 380,
            type: 'LOAN',
          ),
        }),
        isFalse,
      );
    });

    test('an amount with no kind or date fails', () {
      expect(isEntryShaped({'amount': 100}), isFalse);
    });

    test('a legacy row with a khata_ id passes without a type', () {
      expect(
        isEntryShaped({
          'amount': 60,
          'id': 'khata_1788531592266_5782',
          'timestamp': '2026-09-04T19:19:52',
        }),
        isTrue,
      );
    });
  });

  group('isLedgerShapedChild', () {
    test('a nested whole ledger is ledger-shaped', () {
      expect(
        isLedgerShapedChild('quick_34061d6a166e5e94', {
          'khata_1796149293403_5667': _entry(
            key: 'khata_1796149293403_5667',
            amount: 380,
            type: 'LOAN',
          ),
        }),
        isTrue,
      );
    });

    test('a real entry is not ledger-shaped', () {
      expect(
        isLedgerShapedChild(
          'khata_1796149293403_5667',
          _entry(key: 'khata_1796149293403_5667', amount: 380, type: 'LOAN'),
        ),
        isFalse,
      );
    });

    test('an empty map is not ledger-shaped', () {
      expect(isLedgerShapedChild('khata_x', {}), isFalse);
    });
  });

  group('validateLedgerSnapshotForPromote', () {
    test('a normal ledger validates and yields its entries', () {
      final snapshot = {
        'khata_1796149293403_5667': _entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        ),
        'khata_1797008838099_4879': _entry(
          key: 'khata_1797008838099_4879',
          amount: 330,
          type: 'PAYMENT',
        ),
      };
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isTrue);
      expect(validation.entries.length, 2);
    });

    test('the 2026-12-11 whole-book snapshot is refused', () {
      // Exactly what the bad promote read: children are other
      // customers' whole ledgers, not entries.
      final snapshot = {
        'quick_34061d6a166e5e94': {
          'khata_1796149293403_5667': _entry(
            key: 'khata_1796149293403_5667',
            amount: 380,
            type: 'LOAN',
          ),
        },
        '1788531578929': {
          'khata_1788531592266_5782': _entry(
            key: 'khata_1788531592266_5782',
            amount: 60,
            type: 'LOAN',
          ),
        },
      };
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isFalse);
      expect(validation.reason, contains('whole khata book'));
      expect(validation.entries, isEmpty);
    });

    test('one ledger-shaped child among real entries refuses all of it', () {
      final snapshot = {
        'khata_1796149293403_5667': _entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        ),
        'quick_34061d6a166e5e94': {
          'khata_1797008838099_4879': _entry(
            key: 'khata_1797008838099_4879',
            amount: 330,
            type: 'PAYMENT',
          ),
        },
      };
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isFalse);
      expect(validation.entries, isEmpty);
    });

    test('a non-entry row refuses the promote', () {
      final snapshot = {
        'khata_1796149293403_5667': _entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        ),
        'weird_row': {'foo': 'bar'},
      };
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isFalse);
      expect(validation.reason, contains('weird_row'));
    });

    test('an empty ledger validates with zero entries', () {
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: null,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isTrue);
      expect(validation.entries, isEmpty);
    });

    test('a null snapshot with a nonzero expected count is refused', () {
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: null,
        deletedKeys: <String>{},
        expectedEntryCount: 3,
      );
      expect(validation.valid, isFalse);
    });

    test('an entry-count mismatch is refused', () {
      final snapshot = {
        'khata_1796149293403_5667': _entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        ),
      };
      expect(
        validateLedgerSnapshotForPromote(
          snapshotValue: snapshot,
          deletedKeys: <String>{},
          expectedEntryCount: 2,
        ).valid,
        isFalse,
      );
      expect(
        validateLedgerSnapshotForPromote(
          snapshotValue: snapshot,
          deletedKeys: <String>{},
          expectedEntryCount: 1,
        ).valid,
        isTrue,
      );
    });

    test('tombstoned entries are excluded before the count check', () {
      final snapshot = {
        'khata_1796149293403_5667': _entry(
          key: 'khata_1796149293403_5667',
          amount: 380,
          type: 'LOAN',
        ),
        'khata_1797008838099_4879': _entry(
          key: 'khata_1797008838099_4879',
          amount: 330,
          type: 'PAYMENT',
        ),
      };
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: {'khata_1797008838099_4879'},
        expectedEntryCount: 1,
      );
      expect(validation.valid, isTrue);
      expect(validation.entries.length, 1);
      expect(
        validation.entries.containsKey('khata_1796149293403_5667'),
        isTrue,
      );
    });

    test('a list-shaped snapshot of entries validates', () {
      final snapshot = [
        _entry(key: 'khata_a', amount: 100, type: 'LOAN'),
        _entry(key: 'khata_b', amount: 40, type: 'PAYMENT'),
      ];
      final validation = validateLedgerSnapshotForPromote(
        snapshotValue: snapshot,
        deletedKeys: <String>{},
      );
      expect(validation.valid, isTrue);
      expect(validation.entries.length, 2);
    });
  });
}
