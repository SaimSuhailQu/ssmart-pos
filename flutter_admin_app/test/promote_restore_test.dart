import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';
import 'package:ssmart_pos_admin/core/utils/promote_restore.dart';

const _ramzan = PromoteVictim(
  newKey: '1797010264433',
  quickKey: 'quick_148fbf0bcf2415a0',
  displayName: 'Ramzan',
);

Map<String, dynamic> _entry({
  required String key,
  required double amount,
  required String type,
  String timestamp = '2026-12-05T12:00:00',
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
  group('extractVictimBackupEntries', () {
    test('pulls only the victim ledger, tombstoned rows excluded', () {
      final data = {
        'customer_khata': {
          'quick_148fbf0bcf2415a0': {
            'khata_1796000000000_1111': _entry(
              key: 'khata_1796000000000_1111',
              amount: 70,
              type: 'LOAN',
              timestamp: '2026-12-03T12:00:00',
            ),
            'khata_1796100000000_2222': _entry(
              key: 'khata_1796100000000_2222',
              amount: 40,
              type: 'LOAN',
              timestamp: '2026-12-05T12:00:00',
            ),
            'khata_1796200000000_3333': _entry(
              key: 'khata_1796200000000_3333',
              amount: 999,
              type: 'LOAN',
              timestamp: '2026-12-06T12:00:00',
            ),
          },
          'quick_34061d6a166e5e94': {
            'khata_1796149293403_5667': _entry(
              key: 'khata_1796149293403_5667',
              amount: 380,
              type: 'LOAN',
            ),
          },
        },
        'deleted_khata_entries': {
          'quick_148fbf0bcf2415a0': {
            'khata_1796200000000_3333': true,
          },
        },
      };
      final rows =
          extractVictimBackupEntries(snapshotData: data, victim: _ramzan);
      expect(rows.map((r) => r.key).toList(), [
        'khata_1796000000000_1111',
        'khata_1796100000000_2222',
      ]);
      expect(rows.map((r) => r.sourceLabel).toSet(), {'Backup Dec 8'});
      expect(rows.every((r) => r.isLoan), isTrue);
    });

    test('a row without id/sync_id takes the map key', () {
      final data = {
        'customer_khata': {
          'quick_148fbf0bcf2415a0': {
            'khata_1796000000000_1111': {
              'amount': 70,
              'type': 'LOAN',
              'timestamp': '2026-12-03T12:00:00',
            },
          },
        },
      };
      final rows =
          extractVictimBackupEntries(snapshotData: data, victim: _ramzan);
      expect(rows.length, 1);
      expect(rows.single.key, 'khata_1796000000000_1111');
      expect(rows.single.entry['id'], 'khata_1796000000000_1111');
      expect(rows.single.entry['sync_id'], 'khata_1796000000000_1111');
    });

    test('non-entry rows and missing sections yield nothing, never invented',
        () {
      expect(
        extractVictimBackupEntries(
          snapshotData: {
            'customer_khata': {
              'quick_148fbf0bcf2415a0': {
                'weird': {'foo': 'bar'},
              },
            },
          },
          victim: _ramzan,
        ),
        isEmpty,
      );
      expect(
        extractVictimBackupEntries(snapshotData: {}, victim: _ramzan),
        isEmpty,
      );
      expect(
        extractVictimBackupEntries(
          snapshotData: {
            'customer_khata': {'quick_other': {}},
          },
          victim: _ramzan,
        ),
        isEmpty,
      );
    });
  });

  group('paperBookEntriesForVictim', () {
    test('Ramzan has exactly the six transcribed paper rows, Rs. 275', () {
      final rows = paperBookEntriesForVictim(_ramzan);
      expect(rows.length, 6);
      expect(
        rows.map((r) => r.amount).toList(),
        [70, 40, 35, 50, 10, 70],
      );
      expect(
        rows.map((r) => r.date).toList(),
        [
          DateTime(2026, 12, 9, 12),
          DateTime(2026, 12, 9, 12),
          DateTime(2026, 12, 10, 12),
          DateTime(2026, 12, 10, 12),
          DateTime(2026, 12, 10, 12),
          DateTime(2026, 12, 11, 12),
        ],
      );
      expect(rows.every((r) => r.isLoan), isTrue);
      expect(
        rows.map((r) => r.sourceLabel).toList(),
        [
          'Paper book Dec 9',
          'Paper book Dec 9',
          'Paper book Dec 10',
          'Paper book Dec 10',
          'Paper book Dec 10',
          'Paper book Dec 11',
        ],
      );
      // One fresh key per row, all distinct, all khata_-prefixed.
      final keys = rows.map((r) => r.key).toList();
      expect(keys.toSet().length, 6);
      expect(keys.every((k) => k.startsWith('khata_')), isTrue);
      expect(
        rows.fold<double>(0, (n, r) => n + r.amount),
        275,
      );
    });

    test('other victims have no paper rows in this release', () {
      const waleed = PromoteVictim(
        newKey: '1797010244990',
        quickKey: 'quick_704a6fc80be18f0b',
        displayName: 'Waleed',
      );
      expect(paperBookEntriesForVictim(waleed), isEmpty);
    });
  });

  group('buildRestorePreview', () {
    test('merges backup and paper rows oldest first', () {
      final backup = [
        RestorePreviewRow(
          entry: _entry(
            key: 'khata_1796000000000_1111',
            amount: 70,
            type: 'LOAN',
            timestamp: '2026-12-03T12:00:00',
          ),
          sourceLabel: 'Backup Dec 8',
        ),
      ];
      final paper = paperBookEntriesForVictim(_ramzan);
      final preview =
          buildRestorePreview(backupRows: backup, paperRows: paper);
      expect(preview.length, 7);
      expect(preview.first.key, 'khata_1796000000000_1111');
      expect(preview.last.sourceLabel, 'Paper book Dec 11');
    });
  });
}
