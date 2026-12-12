import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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

  group('isDriveScopeError', () {
    test('a scope-wording 403 retries', () {
      expect(
        isDriveScopeError(
          403,
          '{"error": {"message": "The granted scopes do not give access to all of the requested spaces."}}',
        ),
        isTrue,
      );
    });

    test('any other 403 retries, conservatively', () {
      expect(isDriveScopeError(403, '{"error": {"message": "Forbidden"}}'),
          isTrue);
      expect(
        isDriveScopeError(
          403,
          '{"error": {"message": "The user has exceeded their storage quota."}}',
        ),
        isTrue,
      );
    });

    test('accessNotConfigured never retries — no sign-in can fix it', () {
      // Google's real body carries the camelCase reason field; the
      // human-readable message alone says "Access Not Configured"
      // with spaces and does not match.
      expect(
        isDriveScopeError(
          403,
          '{"error": {"errors": [{"domain": "usageLimits", "reason": "accessNotConfigured", "message": "Access Not Configured. Drive API has not been used in project 123 before or it is disabled."}], "code": 403, "message": "Access Not Configured. Drive API has not been used in project 123 before or it is disabled."}}',
        ),
        isFalse,
      );
    });

    test('non-403 statuses never retry', () {
      expect(isDriveScopeError(500, 'boom'), isFalse);
      expect(isDriveScopeError(200, ''), isFalse);
      expect(isDriveScopeError(401, 'unauthorized'), isFalse);
    });
  });

  group('isDriveScopeWording', () {
    test('matches the scope wording case-insensitively', () {
      expect(
        isDriveScopeWording(
          'The granted scopes do not give access to all of the requested spaces.',
        ),
        isTrue,
      );
      expect(
        isDriveScopeWording('THE GRANTED SCOPES DO NOT GIVE ACCESS.'),
        isTrue,
      );
    });

    test('does not match other reasons', () {
      expect(isDriveScopeWording('The user has exceeded their storage quota.'),
          isFalse);
      expect(isDriveScopeWording(''), isFalse);
    });
  });

  group('driveGetWithScopeRetry', () {
    late List<String> tokensUsed;
    late int promptCalls;

    Future<http.Response> Function(Uri uri, {Map<String, String>? headers})
        getFor(Map<String, http.Response> byToken) {
      return (Uri uri, {Map<String, String>? headers}) async {
        final auth = headers?['Authorization'] ?? '';
        final token = auth.replaceFirst('Bearer ', '');
        tokensUsed.add(token);
        return byToken[token] ?? http.Response('unexpected token', 500);
      };
    }

    http.Response scope403() => http.Response(
          jsonEncode({
            'error': {
              'code': 403,
              'message':
                  'The granted scopes do not give access to all of the requested spaces.',
            }
          }),
          403,
        );

    setUp(() {
      tokensUsed = <String>[];
      promptCalls = 0;
    });

    Future<String> promptToken() async {
      promptCalls++;
      return 'prompt-token';
    }

    test('silent token succeeds — never prompts', () async {
      final response = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => 'silent-token',
        promptToken: promptToken,
        get: getFor({'silent-token': http.Response('ok', 200)}),
      );
      expect(response.statusCode, 200);
      expect(promptCalls, 0);
      expect(tokensUsed, ['silent-token']);
    });

    test('silent token scope-403s — prompts once and retries', () async {
      final response = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => 'silent-token',
        promptToken: promptToken,
        get: getFor({
          'silent-token': scope403(),
          'prompt-token': http.Response('ok', 200),
        }),
      );
      expect(response.statusCode, 200);
      expect(promptCalls, 1);
      expect(tokensUsed, ['silent-token', 'prompt-token']);
    });

    test('prompted token also scope-403s — exactly one prompt, failure returned',
        () async {
      final response = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => 'silent-token',
        promptToken: promptToken,
        get: getFor({
          'silent-token': scope403(),
          'prompt-token': scope403(),
        }),
      );
      expect(response.statusCode, 403);
      expect(promptCalls, 1);
      expect(tokensUsed, ['silent-token', 'prompt-token']);
    });

    test('no silent token — prompts once; a scope failure after prompting is not prompted again',
        () async {
      final response = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => null,
        promptToken: promptToken,
        get: getFor({'prompt-token': scope403()}),
      );
      expect(response.statusCode, 403);
      expect(promptCalls, 1);
      expect(tokensUsed, ['prompt-token']);
    });

    test('a silent-token failure falls back to prompting', () async {
      final response = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => throw StateError('no session'),
        promptToken: promptToken,
        get: getFor({'prompt-token': http.Response('ok', 200)}),
      );
      expect(response.statusCode, 200);
      expect(promptCalls, 1);
      expect(tokensUsed, ['prompt-token']);
    });

    test('a non-scope failure is NOT retried through prompting', () async {
      final serverError = await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => 'silent-token',
        promptToken: promptToken,
        get: getFor({'silent-token': http.Response('boom', 500)}),
      );
      expect(serverError.statusCode, 500);
      expect(promptCalls, 0);
      expect(tokensUsed, ['silent-token']);

      tokensUsed.clear();
      final notConfigured =
          await DriveBackupService.driveGetWithScopeRetry(
        uri: Uri.parse('https://example.test/files'),
        silentToken: () async => 'silent-token',
        promptToken: promptToken,
        get: getFor({
          'silent-token': http.Response(
            '{"error": {"errors": [{"reason": "accessNotConfigured", "message": "Access Not Configured."}], "message": "Access Not Configured."}}',
            403,
          ),
        }),
      );
      expect(notConfigured.statusCode, 403);
      expect(promptCalls, 0);
      expect(tokensUsed, ['silent-token']);
    });

    test('a network failure is NOT retried through prompting', () async {
      await expectLater(
        DriveBackupService.driveGetWithScopeRetry(
          uri: Uri.parse('https://example.test/files'),
          silentToken: () async => 'silent-token',
          promptToken: promptToken,
          get: (Uri uri, {Map<String, String>? headers}) async =>
              throw StateError('offline'),
        ),
        throwsA(isA<StateError>()),
      );
      expect(promptCalls, 0);
    });

    test('a hung GET times out instead of hanging forever (v2.7.199)', () async {
      // Before the fix no Drive call had a timeout at all — a stalled
      // network held the backup/list/download with no error. The
      // timeout surfaces as a TimeoutException for the caller to
      // report as unreachable in plain words.
      await expectLater(
        DriveBackupService.driveGetWithScopeRetry(
          uri: Uri.parse('https://example.test/files'),
          silentToken: () async => 'silent-token',
          promptToken: promptToken,
          get: (Uri uri, {Map<String, String>? headers}) =>
              Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(promptCalls, 0);
    });

    test('a prompting failure propagates unchanged', () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.driveGetWithScopeRetry(
          uri: Uri.parse('https://example.test/files'),
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            throw const DriveBackupException(
              'Drive permission was declined.',
              code: 'canceled',
            );
          },
          get: getFor({'silent-token': scope403()}),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'canceled'),
        ),
      );
      expect(promptCalls, 1);
    });
  });

  group('listDriveSnapshotsWith', () {
    http.Response scope403() => http.Response(
          jsonEncode({
            'error': {
              'code': 403,
              'message':
                  'The granted scopes do not give access to all of the requested spaces.',
            }
          }),
          403,
        );

    http.Response files200() => http.Response(
          jsonEncode({
            'files': [
              {
                'id': 'f1',
                'name': 'ssmart-pos-backup-20261208-1229-phone.json',
                'createdTime': '2026-12-08T12:29:00.000Z',
              },
            ],
          }),
          200,
        );

    test('list request targets the appDataFolder space', () async {
      Uri? requestedUri;
      final files = await DriveBackupService.listDriveSnapshotsWith(
        silentToken: () async => 'silent-token',
        promptToken: () async => 'prompt-token',
        get: (Uri uri, {Map<String, String>? headers}) async {
          requestedUri = uri;
          return files200();
        },
      );
      expect(files.map((f) => f.id).toList(), ['f1']);
      // v2.7.175: without spaces=appDataFolder the request defaults
      // to the drive space, which a drive.appdata-only token cannot
      // query — Google answers 403 "The granted scopes do not give
      // access to all of the requested spaces." That was the whole
      // bug: the token was never the problem.
      expect(requestedUri?.queryParameters['spaces'], 'appDataFolder');
      expect(requestedUri?.queryParameters['q'], contains('appDataFolder'));
    });

    test('silent scope-403 retries once with the prompt and lists', () async {
      var promptCalls = 0;
      final files = await DriveBackupService.listDriveSnapshotsWith(
        silentToken: () async => 'silent-token',
        promptToken: () async {
          promptCalls++;
          return 'prompt-token';
        },
        get: (Uri uri, {Map<String, String>? headers}) async {
          final token =
              (headers?['Authorization'] ?? '').replaceFirst('Bearer ', '');
          return token == 'silent-token' ? scope403() : files200();
        },
      );
      expect(files.map((f) => f.id).toList(), ['f1']);
      expect(promptCalls, 1);
    });

    test('prompted token also scope-403s — plain-words error, exactly one prompt',
        () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.listDriveSnapshotsWith(
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            return 'prompt-token';
          },
          get: (Uri uri, {Map<String, String>? headers}) async => scope403(),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'drive-scope-denied')
              .having(
                (e) => e.message,
                'message',
                contains('still did not give this app permission'),
              ),
        ),
      );
      expect(promptCalls, 1);
    });

    test('accessNotConfigured is not retried and names the API', () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.listDriveSnapshotsWith(
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            return 'prompt-token';
          },
          get: (Uri uri, {Map<String, String>? headers}) async =>
              http.Response(
            '{"error": {"errors": [{"reason": "accessNotConfigured", "message": "Access Not Configured. Drive API has not been used before."}], "message": "Access Not Configured. Drive API has not been used before."}}',
            403,
          ),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'drive-api-disabled'),
        ),
      );
      expect(promptCalls, 0);
    });

    test('a server error is not retried through prompting', () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.listDriveSnapshotsWith(
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            return 'prompt-token';
          },
          get: (Uri uri, {Map<String, String>? headers}) async =>
              http.Response('boom', 500),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'drive-list-failed'),
        ),
      );
      expect(promptCalls, 0);
    });

    test('unreachable stays unreachable and is not retried', () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.listDriveSnapshotsWith(
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            return 'prompt-token';
          },
          get: (Uri uri, {Map<String, String>? headers}) async =>
              throw StateError('offline'),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'drive-unreachable'),
        ),
      );
      expect(promptCalls, 0);
    });
  });

  group('downloadDriveSnapshotWith', () {
    http.Response scope403() => http.Response(
          jsonEncode({
            'error': {
              'code': 403,
              'message':
                  'The granted scopes do not give access to all of the requested spaces.',
            }
          }),
          403,
        );

    String validSnapshotJson() => jsonEncode({
          'app': 'SSmart POS',
          'format': 1,
          'source': 'phone',
          'trigger': 'manual',
          'exported_at': '2026-12-08T12:29:00.000Z',
          'data': {
            'sales': {
              's1': {'total': 100},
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
        });

    test('silent scope-403 retries once with the prompt and downloads',
        () async {
      var promptCalls = 0;
      final parsed = await DriveBackupService.downloadDriveSnapshotWith(
        fileId: 'f1',
        silentToken: () async => 'silent-token',
        promptToken: () async {
          promptCalls++;
          return 'prompt-token';
        },
        get: (Uri uri, {Map<String, String>? headers}) async {
          final token =
              (headers?['Authorization'] ?? '').replaceFirst('Bearer ', '');
          return token == 'silent-token'
              ? scope403()
              : http.Response(validSnapshotJson(), 200);
        },
      );
      expect(parsed.recordCount, 3);
      expect(promptCalls, 1);
    });

    test('prompted token also scope-403s — plain-words error, exactly one prompt',
        () async {
      var promptCalls = 0;
      await expectLater(
        DriveBackupService.downloadDriveSnapshotWith(
          fileId: 'f1',
          silentToken: () async => 'silent-token',
          promptToken: () async {
            promptCalls++;
            return 'prompt-token';
          },
          get: (Uri uri, {Map<String, String>? headers}) async => scope403(),
        ),
        throwsA(
          isA<DriveBackupException>()
              .having((e) => e.code, 'code', 'drive-scope-denied')
              .having(
                (e) => e.message,
                'message',
                contains('still did not give this app permission'),
              ),
        ),
      );
      expect(promptCalls, 1);
    });
  });
}
