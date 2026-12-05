import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/backup_history.dart';

void main() {
  group('stableHash', () {
    test('is deterministic', () {
      expect(stableHash('{"a":1}'), stableHash('{"a":1}'));
    });

    test('differs for different content', () {
      expect(stableHash('{"a":1}'), isNot(stableHash('{"a":2}')));
      expect(stableHash(''), isNot(stableHash('x')));
    });
  });

  group('buildManifest', () {
    test('maps records to hashes and counts scalars', () {
      final manifest = buildManifest({
        'sales': {
          's1': {'total': 100},
          's2': {'total': 200},
        },
        'products': [
          {'name': 'rice'},
        ],
        'flag': true,
        'empty': null,
      });
      expect(manifest['sales']!.keys.toSet(), {'s1', 's2'});
      expect(manifest['sales']!['s1'], stableHash('{"total":100}'));
      expect(manifest['products']!.keys.toSet(), {'0'});
      expect(manifest['flag']!.keys.toSet(), {''});
      expect(manifest['empty'], isEmpty);
    });
  });

  group('diffManifests', () {
    test('reports added, changed, removed and skips unchanged', () {
      final prev = buildManifest({
        'sales': {
          's1': {'total': 100},
          's2': {'total': 200},
          's3': {'total': 300},
        },
        'customers': {
          'c1': {'name': 'A'},
        },
      });
      final curr = buildManifest({
        'sales': {
          's1': {'total': 100},
          's2': {'total': 250},
          's4': {'total': 400},
        },
        'customers': {
          'c1': {'name': 'A'},
        },
      });
      final changes = diffManifests(prev, curr);
      expect(changes.length, 1);
      expect(changes.first.node, 'sales');
      expect(changes.first.added, 1);
      expect(changes.first.changed, 1);
      expect(changes.first.removed, 1);
    });

    test('empty diff for identical manifests', () {
      final manifest = buildManifest({
        'sales': {
          's1': {'total': 100},
        },
      });
      expect(diffManifests(manifest, manifest), isEmpty);
      expect(diffManifests({}, {}), isEmpty);
    });

    test('a brand-new node counts all its records as added', () {
      final changes = diffManifests({}, buildManifest({
        'sales': {
          's1': {'total': 100},
          's2': {'total': 200},
        },
      }));
      expect(changes.length, 1);
      expect(changes.first.added, 2);
      expect(changes.first.changed, 0);
      expect(changes.first.removed, 0);
    });
  });

  group('BackupHistoryEntry', () {
    test('JSON round-trip preserves trigger, counts and changes', () {
      final entry = BackupHistoryEntry(
        occurredAt: DateTime.utc(2026, 11, 30, 21, 14),
        trigger: 'sale',
        fileName: 'ssmart-pos-backup-20261130-2114-phone.json',
        recordCount: 42,
        isFirst: false,
        changes: const [
          BackupChange(node: 'sales', added: 2, changed: 0, removed: 0),
        ],
      );
      final restored = BackupHistoryEntry.fromJson(entry.toJson());
      expect(restored.trigger, 'sale');
      expect(restored.fileName, entry.fileName);
      expect(restored.recordCount, 42);
      expect(restored.isFirst, isFalse);
      expect(restored.changes.length, 1);
      expect(restored.changes.first.added, 2);
    });
  });

  group('partitionSnapshotSections', () {
    test('error markers become skips carrying the raw error string', () {
      final parts = partitionSnapshotSections({
        'sales': {
          's1': {'total': 1},
        },
        'cash_movements': {
          '_error':
              '[firebase_database/permission-denied] Permission denied',
        },
      });
      expect(parts.data.keys, ['sales']);
      expect(parts.data.containsKey('cash_movements'), isFalse);
      expect(
        parts.skipped['cash_movements'],
        contains('permission-denied'),
      );
      // The marker itself must never reach a payload.
      expect(jsonEncode(parts.data), isNot(contains('_error')));
    });

    test('null sections snapshot as empty maps', () {
      final parts = partitionSnapshotSections({
        'cash_movements': null,
        'sales': <String, dynamic>{},
      });
      expect(parts.data['cash_movements'], <String, dynamic>{});
      expect(parts.skipped, isEmpty);
    });

    test('readable sections pass through untouched', () {
      final parts = partitionSnapshotSections({
        'sales': {
          's1': {'total': 1},
        },
      });
      expect(parts.data['sales'], {
        's1': {'total': 1},
      });
      expect(parts.skipped, isEmpty);
    });

    test('core sections are exactly the fail-closed set', () {
      expect(
        backupCoreSections,
        {'sales', 'products', 'customers', 'customer_khata',
          'daily_closings'},
      );
    });
  });

  group('skippedSectionMessage', () {
    test('permission denial names the server rules', () {
      final message = skippedSectionMessage(
        'cash_movements',
        '[firebase_database/permission-denied] Permission denied',
      );
      expect(message, contains('cash_movements'));
      expect(message, contains('server rules do not list'));
      expect(message, contains('left out of this backup'));
    });

    test('other errors quote the cause instead of guessing', () {
      final message = skippedSectionMessage(
        'vendors',
        'SocketException: Failed host lookup',
      );
      expect(message, contains('SocketException'));
      expect(message, contains('left out of this backup'));
    });
  });

  group('carryForwardSkippedManifest', () {
    test('skipped sections keep the baseline, others diff normally', () {
      final previous = {
        'sales': {'s1': 'h1'},
        'cash_movements': {'m1': 'h9'},
      };
      final current = {
        'sales': {'s1': 'h1', 's2': 'h2'},
      };
      final merged = carryForwardSkippedManifest(
        current: current,
        previous: previous,
        skipped: {'cash_movements'},
      );
      expect(merged['cash_movements'], {'m1': 'h9'});
      final changes = diffManifests(previous, merged);
      // No spurious "removed" for the unreadable section: only the
      // added sale is reported.
      expect(changes.map((c) => c.node), ['sales']);
      expect(changes.first.added, 1);
      expect(changes.first.removed, 0);
    });
  });

  group('restorePlan', () {
    test('flagged sections are never written, even with data present',
        () {
      final plan = restorePlan(
        {
          'sales': {
            's1': {},
          },
          'cash_movements': {
            'm1': {},
          },
          'licensing': {'x': 1},
        },
        {'sales', 'cash_movements'},
        {'cash_movements': 'denied'},
      );
      expect(
        plan.map((e) => e.key).toList(),
        ['sales'],
      );
    });

    test('preserves snapshot order for writable sections', () {
      final plan = restorePlan(
        {
          'vendors': {},
          'sales': {},
          'expenses': {},
        },
        {'sales', 'vendors', 'expenses'},
        {},
      );
      expect(
        plan.map((e) => e.key).toList(),
        ['vendors', 'sales', 'expenses'],
      );
    });
  });

  group('parseBackupSnapshot skipped_sections', () {
    String flaggedJson() => jsonEncode({
          'app': 'SSmart POS',
          'format': 1,
          'data': {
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
          'skipped_sections': {
            'cash_movements':
                '[firebase_database/permission-denied] Permission denied',
          },
        });

    test('flag round-trips through the parser', () {
      final parsed = parseBackupSnapshot(flaggedJson());
      expect(
        parsed.skippedSections['cash_movements'],
        contains('permission-denied'),
      );
      expect(parsed.data.containsKey('cash_movements'), isFalse);
    });

    test('absent flag settles to empty, malformed flag settles to empty',
        () {
      final noFlag = parseBackupSnapshot(jsonEncode({
        'app': 'SSmart POS',
        'format': 1,
        'data': {
          'sales': {},
        },
      }));
      expect(noFlag.skippedSections, isEmpty);
      final badFlag = parseBackupSnapshot(jsonEncode({
        'app': 'SSmart POS',
        'format': 1,
        'data': {
          'sales': {},
        },
        'skipped_sections': 'not-a-map',
      }));
      expect(badFlag.skippedSections, isEmpty);
    });

    test('partial payload passes the integrity gate and restore gate',
        () {
      // validatedBackupJson is the exact gate the uploader runs
      // over the bytes it uploads: a partial payload must pass it,
      // and the restore gate must accept it (core records present).
      final json = validatedBackupJson(jsonDecode(flaggedJson()));
      final parsed = parseBackupSnapshot(json);
      expect(parsed.skippedSections.keys, ['cash_movements']);
      expect(() => validateRestoreSnapshot(parsed), returnsNormally);
    });
  });
}
