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
}
