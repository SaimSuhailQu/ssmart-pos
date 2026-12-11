import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';

void main() {
  group('extractDriveErrorDetail', () {
    test('pulls the message out of a Google error body', () {
      const body =
          '{"error": {"code": 403, "message": "Google Drive API has not been used in project 123 before or it is disabled.", "status": "PERMISSION_DENIED"}}';
      expect(
        extractDriveErrorDetail(body),
        'Google Drive API has not been used in project 123 before or it is disabled.',
      );
    });

    test('returns empty for a body with no message', () {
      expect(extractDriveErrorDetail('{}'), '');
      expect(extractDriveErrorDetail(''), '');
      expect(extractDriveErrorDetail('not json at all'), '');
      expect(extractDriveErrorDetail('{"error": {}}'), '');
    });

    test('truncates a very long message', () {
      final long = 'x' * 500;
      final detail = extractDriveErrorDetail('{"error": {"message": "$long"}}');
      expect(detail.length, 200);
    });
  });
}
