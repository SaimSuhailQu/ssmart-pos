import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/backup_history.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';

DriveBackupFile _file(String id, String createdTime) => DriveBackupFile(
      id: id,
      name: 'ssmart-pos-backup-$id.json',
      createdTime: createdTime,
    );

/// Newest-first lists, as the Drive list call returns them
/// (`orderBy=createdTime desc`). The prune rule uses list position
/// only; createdTime values here are ordinal labels, not real dates.
List<DriveBackupFile> _newestFirst(int count) => List.generate(
      count,
      (i) => _file('f$i', 'newest-first-$i'),
    );

void main() {
  group('selectDriveFilesToDelete', () {
    test('deletes nothing when at or under the limit', () {
      expect(selectDriveFilesToDelete(_newestFirst(30)), isEmpty);
      expect(selectDriveFilesToDelete(_newestFirst(5)), isEmpty);
      expect(selectDriveFilesToDelete(const []), isEmpty);
    });

    test('deletes only the oldest beyond the newest 30', () {
      final doomed = selectDriveFilesToDelete(_newestFirst(35));
      expect(doomed.map((f) => f.id).toList(),
          ['f30', 'f31', 'f32', 'f33', 'f34']);
    });

    test('respects a smaller keep limit', () {
      final doomed =
          selectDriveFilesToDelete(_newestFirst(5), keepNewest: 2);
      expect(doomed.map((f) => f.id).toList(), ['f2', 'f3', 'f4']);
    });
  });

  group('resolveManualAccessToken', () {
    test('uses the silent token and never prompts when it exists', () async {
      var prompted = false;
      final token = await DriveBackupService.resolveManualAccessToken(
        silentToken: () async => 'silent-token',
        interactiveToken: () async {
          prompted = true;
          return 'prompted-token';
        },
      );
      expect(token, 'silent-token');
      expect(prompted, isFalse);
    });

    test('falls back to prompting when the silent token is null', () async {
      var prompted = false;
      final token = await DriveBackupService.resolveManualAccessToken(
        silentToken: () async => null,
        interactiveToken: () async {
          prompted = true;
          return 'prompted-token';
        },
      );
      expect(token, 'prompted-token');
      expect(prompted, isTrue);
    });

    test('falls back to prompting when the silent token is empty', () async {
      final token = await DriveBackupService.resolveManualAccessToken(
        silentToken: () async => '',
        interactiveToken: () async => 'prompted-token',
      );
      expect(token, 'prompted-token');
    });

    test('a silent failure falls back quietly to prompting', () async {
      final token = await DriveBackupService.resolveManualAccessToken(
        silentToken: () async => throw StateError('no session'),
        interactiveToken: () async => 'prompted-token',
      );
      expect(token, 'prompted-token');
    });

    test('a prompting failure propagates', () async {
      await expectLater(
        DriveBackupService.resolveManualAccessToken(
          silentToken: () async => null,
          interactiveToken: () async =>
              throw const DriveBackupException('nope', code: 'x'),
        ),
        throwsA(isA<DriveBackupException>()),
      );
    });
  });
}
