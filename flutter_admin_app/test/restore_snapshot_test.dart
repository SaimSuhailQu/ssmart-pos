import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/backup_history.dart';

/// A well-formed snapshot file, as the backup uploader writes it.
String _validJson({Map<String, dynamic>? dataOverrides}) {
  final data = <String, dynamic>{
    'sales': {
      's1': {'total': 100},
      's2': {'total': 200},
    },
    'customers': {
      'c1': {'name': 'Nayar'},
    },
    'customer_khata': {
      'c1': {
        'e1': {'amount': 640},
      },
    },
    ...?dataOverrides,
  };
  return jsonEncode({
    'app': 'SSmart POS',
    'format': 1,
    'source': 'phone',
    'trigger': 'manual',
    'exported_at': '2026-11-30T12:00:00.000Z',
    'data': data,
  });
}

void main() {
  group('parseBackupSnapshot', () {
    test('valid snapshot round-trips with counts', () {
      final parsed = parseBackupSnapshot(_validJson());
      expect(parsed.recordCount, 4);
      expect(parsed.trigger, 'manual');
      expect(parsed.exportedAt, DateTime.parse('2026-11-30T12:00:00.000Z'));
      expect(parsed.data['sales'], isA<Map<String, dynamic>>());
      expect(
        (parsed.data['sales'] as Map<String, dynamic>).keys.toSet(),
        {'s1', 's2'},
      );
    });

    test('wrong app marker throws DriveBackupException', () {
      final json = jsonEncode({
        'app': 'Some Other App',
        'format': 1,
        'data': {'sales': {}},
      });
      expect(
        () => parseBackupSnapshot(json),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('wrong format throws DriveBackupException', () {
      final json = jsonEncode({
        'app': 'SSmart POS',
        'format': 2,
        'data': {'sales': {}},
      });
      expect(
        () => parseBackupSnapshot(json),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('missing data throws DriveBackupException', () {
      final json = jsonEncode({
        'app': 'SSmart POS',
        'format': 1,
      });
      expect(
        () => parseBackupSnapshot(json),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('non-map data throws DriveBackupException', () {
      final json = jsonEncode({
        'app': 'SSmart POS',
        'format': 1,
        'data': ['not', 'a', 'map'],
      });
      expect(
        () => parseBackupSnapshot(json),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('malformed JSON throws DriveBackupException, never FormatException',
        () {
      expect(
        () => parseBackupSnapshot('{this is not json'),
        throwsA(isA<DriveBackupException>()),
      );
      expect(
        () => parseBackupSnapshot(''),
        throwsA(isA<DriveBackupException>()),
      );
      expect(
        () => parseBackupSnapshot('null'),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('nodes outside the allowlist are preserved in the parsed data',
        () {
      final parsed = parseBackupSnapshot(_validJson(dataOverrides: {
        'licenses': {
          'fp1': {'plan': 'pro'},
        },
        'tenants': {
          't1': {'name': 'Other shop'},
        },
      }));
      // The parser does not drop anything: filtering is the restore
      // screen's job, so these nodes must still be present here.
      expect(parsed.data['licenses'], isA<Map<String, dynamic>>());
      expect(parsed.data['tenants'], isA<Map<String, dynamic>>());
      // ...and they count toward the record total, so the dialog
      // never understates what the file holds.
      expect(parsed.recordCount, 6);
    });

    test('missing trigger and exported_at settle to null', () {
      final json = jsonEncode({
        'app': 'SSmart POS',
        'format': 1,
        'data': {'sales': {}},
      });
      final parsed = parseBackupSnapshot(json);
      expect(parsed.trigger, isNull);
      expect(parsed.exportedAt, isNull);
      expect(parsed.recordCount, 0);
      expect(parsed.format, 1);
    });
  });

  group('validateRestoreSnapshot (Phase 4 pre-restore gate)', () {
    ParsedBackupSnapshot snapshot({
      required Map<String, dynamic> data,
      int format = 1,
    }) =>
        ParsedBackupSnapshot(
          data: data,
          exportedAt: null,
          trigger: 'manual',
          recordCount: countBackupRecords(data),
          format: format,
        );

    test('valid snapshot with core records passes', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'sales': {
            's1': {'total': 100},
          },
          'customers': <String, dynamic>{},
        })),
        returnsNormally,
      );
    });

    test('sales alone are enough: other core nodes may be empty', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'sales': {
            's1': {'total': 100},
          },
          'products': <String, dynamic>{},
          'customers': <String, dynamic>{},
          'customer_khata': <String, dynamic>{},
        })),
        returnsNormally,
      );
    });

    test('unsupported schema version is refused', () {
      expect(
        () => validateRestoreSnapshot(
          snapshot(data: {'sales': {'s1': {}}}, format: 2),
        ),
        throwsA(
          isA<DriveBackupException>().having(
            (e) => e.code,
            'code',
            'unsupported-format',
          ),
        ),
      );
    });

    test('empty core tables are refused, even with other nodes filled', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'sales': <String, dynamic>{},
          'products': <String, dynamic>{},
          'customers': <String, dynamic>{},
          'expenses': {
            'e1': {'amount': 500},
          },
        })),
        throwsA(
          isA<DriveBackupException>().having(
            (e) => e.code,
            'code',
            'empty-backup',
          ),
        ),
      );
    });

    test('missing core nodes entirely are refused', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'expenses': {
            'e1': {'amount': 500},
          },
        })),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('list-shaped core nodes count their items', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'sales': [
            {'total': 100},
            null,
          ],
        })),
        returnsNormally,
      );
      expect(countRestoreCoreRecords({'sales': [null, null]}), 0);
    });

    test('scalar core node is refused as damaged', () {
      expect(
        () => validateRestoreSnapshot(snapshot(data: {
          'sales': 'not a record map',
        })),
        throwsA(
          isA<DriveBackupException>().having(
            (e) => e.code,
            'code',
            'invalid-snapshot',
          ),
        ),
      );
    });

    test('countRestoreCoreRecords ignores non-core nodes', () {
      expect(
        countRestoreCoreRecords({
          'sales': {'s1': {}, 's2': {}},
          'expenses': {'e1': {}, 'e2': {}, 'e3': {}},
        }),
        2,
      );
    });
  });

  group('buildSafetySnapshotPayload', () {
    test('same shape as a Drive snapshot, marked pre-restore', () {
      final payload = buildSafetySnapshotPayload({
        'sales': {
          's1': {'total': 100},
        },
      });
      expect(payload['app'], 'SSmart POS');
      expect(payload['format'], 1);
      expect(payload['source'], 'phone');
      expect(payload['trigger'], 'pre-restore');
      expect(payload['exported_at'], isA<String>());
      expect(
        (payload['data'] as Map<String, dynamic>)['sales'],
        {'s1': {'total': 100}},
      );
      // The safety file must pass the same parser a Drive snapshot
      // does, and the same pre-restore gate.
      final parsed = parseBackupSnapshot(jsonEncode(payload));
      expect(() => validateRestoreSnapshot(parsed), returnsNormally);
    });

    test('skipped sections travel with the safety payload', () {
      final payload = buildSafetySnapshotPayload(
        {
          'sales': {
            's1': {'total': 100},
          },
          'products': {
            'p1': {'name': 'Atta'},
          },
          'customers': {
            'c1': {'name': 'Nayar'},
          },
          'customer_khata': {
            'c1': {
              'e1': {'amount': 640},
            },
          },
        },
        skippedSections: {
          'cash_movements': 'denied',
        },
      );
      final parsed = parseBackupSnapshot(jsonEncode(payload));
      expect(parsed.skippedSections, {'cash_movements': 'denied'});
      // A restore from the safety copy still leaves the flagged
      // section untouched.
      final plan = restorePlan(
        parsed.data,
        {'sales', 'cash_movements'},
        parsed.skippedSections,
      );
      expect(plan.map((e) => e.key).toList(), ['sales']);
      expect(() => validateRestoreSnapshot(parsed), returnsNormally);
    });

    test('no flag key when nothing was skipped', () {
      final payload = buildSafetySnapshotPayload({
        'sales': {
          's1': {'total': 100},
        },
      });
      expect(payload.containsKey('skipped_sections'), isFalse);
    });
  });
}
