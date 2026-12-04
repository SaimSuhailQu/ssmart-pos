import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/backup_history.dart';

/// Backup integrity gate: the exact bytes that will be uploaded must
/// pass the same validator restore uses, BEFORE any upload. The gate
/// function is [validatedBackupJson]; `_run` in `drive_backup.dart`
/// calls it instead of encoding inline, so a snapshot that fails its
/// own check throws before `_upload` is reached (the manual path
/// surfaces the plain-words error, the automatic path records the
/// failure and returns null, and the history baseline does not
/// advance).

const _defaultData = Object();

Map<String, dynamic> _payload({Object? data = _defaultData}) => {
      'app': 'SSmart POS',
      'format': 1,
      'source': 'phone',
      'trigger': 'manual',
      'exported_at': '2026-12-04T10:00:00.000',
      'data': identical(data, _defaultData)
          ? {'sales': {}, 'customers': {}}
          : data,
    };

void main() {
  group('validatedBackupJson', () {
    test('a well-formed payload encodes to bytes restore accepts', () {
      final json = validatedBackupJson(_payload());
      final parsed = parseBackupSnapshot(json);
      expect(parsed.data, isA<Map<String, dynamic>>());
      expect(jsonDecode(json), isA<Map<String, dynamic>>());
    });

    test('a payload with no shop data is refused before upload', () {
      expect(
        () => validatedBackupJson(_payload(data: null)),
        throwsA(
          isA<DriveBackupException>().having(
            (e) => e.code,
            'code',
            'invalid-snapshot',
          ),
        ),
      );
    });

    test('a payload with a non-map data node is refused', () {
      expect(
        () => validatedBackupJson(_payload(data: ['not', 'a', 'map'])),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('a payload for another app is refused', () {
      final payload = _payload()..['app'] = 'Something Else';
      expect(
        () => validatedBackupJson(payload),
        throwsA(isA<DriveBackupException>()),
      );
    });

    test('a payload in an unsupported format is refused', () {
      final payload = _payload()..['format'] = 2;
      expect(
        () => validatedBackupJson(payload),
        throwsA(
          isA<DriveBackupException>().having(
            (e) => e.code,
            'code',
            'unsupported-format',
          ),
        ),
      );
    });

    test('the returned bytes are the payload, unchanged', () {
      final payload = _payload();
      final json = validatedBackupJson(payload);
      final decoded = jsonDecode(json) as Map<String, dynamic>;
      expect(decoded['app'], 'SSmart POS');
      expect(decoded['format'], 1);
      expect(decoded['data'], payload['data']);
    });
  });
}
