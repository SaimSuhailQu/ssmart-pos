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
    });
  });
}
