import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Phone-side backup of the shop data to the owner's Google Drive.
///
/// The phone has no local database file to snapshot, so the backup is
/// the same whole-dataset JSON the share-sheet export produces (sales,
/// products, customers, khata, expenses, vendors, purchase orders,
/// daily closings, items to bring, drawer corrections, delete
/// markers), uploaded to Drive's `appDataFolder` — the hidden,
/// app-only folder only this app can see, shared with the laptop's
/// daily backup. Live Firebase sync already saves every entry to the
/// cloud the moment it is entered; this is the versioned snapshot
/// that survives a bad sync or a bad cloud write.
///
/// Deliberately manual (one tap): getting a Drive access token
/// requires a Google sign-in prompt, which must never pop up
/// uninvited. The laptop's backup is the automatic daily one.
///
/// Never runs in test/demo mode: demo data must never land in the
/// owner's Drive folder, mirroring the laptop's test-profile rule.
class DriveBackupException implements Exception {
  final String message;
  final String code;

  const DriveBackupException(this.message, {required this.code});

  @override
  String toString() => message;
}

class DriveBackupResult {
  final String fileName;
  final int recordCount;

  const DriveBackupResult({required this.fileName, required this.recordCount});
}

/// One file in the Drive backup folder, newest first as returned by
/// the Drive list call (`orderBy=createdTime desc`).
class DriveBackupFile {
  final String id;
  final String name;
  final String createdTime;

  const DriveBackupFile({
    required this.id,
    required this.name,
    required this.createdTime,
  });
}

/// Pure prune rule, shared with the laptop's backup logic in spirit:
/// keep the newest [keepNewest] snapshots, delete the rest. The input
/// must already be newest-first; the Drive list call guarantees that
/// order. Unit-tested in test/drive_backup_test.dart.
List<DriveBackupFile> selectDriveFilesToDelete(
  List<DriveBackupFile> filesNewestFirst, {
  int keepNewest = 30,
}) {
  if (filesNewestFirst.length <= keepNewest) return const [];
  return filesNewestFirst.sublist(keepNewest);
}

/// Last successful phone backup, persisted in secure storage. Any
/// storage failure settles to "never backed up" — status must never
/// crash the screen or block a backup.
class DriveBackupStatus {
  static const String _lastOkKey = 'sspos_drive_backup_last_ok';
  static const String _lastFileKey = 'sspos_drive_backup_last_file';
  static final _storage = FlutterSecureStorage();

  final DateTime? lastSuccess;
  final String? lastFileName;

  const DriveBackupStatus({this.lastSuccess, this.lastFileName});

  static Future<DriveBackupStatus> load() async {
    try {
      final raw = await _storage.read(key: _lastOkKey);
      final parsed = raw == null ? null : DateTime.tryParse(raw);
      final file = await _storage.read(key: _lastFileKey);
      return DriveBackupStatus(lastSuccess: parsed, lastFileName: file);
    } catch (_) {
      return const DriveBackupStatus();
    }
  }

  static Future<void> saveSuccess(String fileName) async {
    try {
      await _storage.write(
        key: _lastOkKey,
        value: DateTime.now().toIso8601String(),
      );
      await _storage.write(key: _lastFileKey, value: fileName);
    } catch (_) {
      // Best-effort only; the upload already succeeded.
    }
  }
}

class DriveBackupService {
  /// The only Drive scope used: the hidden app-only folder. It cannot
  /// read or change any other file in the account's Drive.
  static const String driveAppdataScope =
      'https://www.googleapis.com/auth/drive.appdata';

  static const int _keepNewest = 30;

  /// Snapshot the real shop data, upload it to Drive, prune old
  /// snapshots. Throws [DriveBackupException] with a plain-words
  /// message on every expected failure; the caller shows it as-is.
  static Future<DriveBackupResult> backupNow(
    FirebaseService service,
  ) async {
    if (DemoMode.isDemo) {
      throw const DriveBackupException(
        'Test mode is on. Drive backup is off while test mode is on, '
        'so demo data never lands in your Drive.',
        code: 'demo-mode',
      );
    }

    // Snapshot BEFORE any sign-in UI: a read failure must fail
    // before the user is asked for anything.
    final payload = await _buildPayload(service);
    final recordCount = _countRecords(payload['data'] as Map<String, dynamic>);

    final token = await _driveAccessToken();
    try {
      final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
      final fileName = 'ssmart-pos-backup-$stamp-phone.json';
      await _upload(token, fileName, jsonEncode(payload));
      // Prune is best-effort: a prune failure must not report the
      // backup itself as failed.
      await _prune(token);
      await DriveBackupStatus.saveSuccess(fileName);
      return DriveBackupResult(fileName: fileName, recordCount: recordCount);
    } finally {
      // Same hygiene as AuthService: sign-out is driven by
      // FirebaseAuth, so detach the Google session after the upload.
      try {
        await GoogleSignIn.instance.disconnect();
      } catch (_) {
        // Non-fatal.
      }
    }
  }

  /// Whole-dataset snapshot. A node that cannot be read FAILS the
  /// backup instead of being snapshotted as an `_error` marker the
  /// way the share-sheet export degrades — a backup containing an
  /// error marker as data would be worse than no backup.
  static Future<Map<String, dynamic>> _buildPayload(
    FirebaseService service,
  ) async {
    final Map<String, dynamic> data;
    try {
      data = await service.fetchBusinessDataForExport();
    } catch (e) {
      throw DriveBackupException(
        'Could not read the shop data for backup: $e',
        code: 'snapshot-failed',
      );
    }
    final failed = data.entries
        .where((e) => e.value is Map && (e.value as Map).containsKey('_error'))
        .map((e) => e.key)
        .toList();
    if (failed.isNotEmpty) {
      throw DriveBackupException(
        'Could not read these sections for backup: ${failed.join(', ')}. '
        'Check the connection, then try again.',
        code: 'snapshot-failed',
      );
    }
    return <String, dynamic>{
      'app': 'SSmart POS',
      'format': 1,
      'source': 'phone',
      'exported_at': DateTime.now().toIso8601String(),
      'data': _toJsonable(data),
    };
  }

  /// Firebase snapshot values use `Map<dynamic, dynamic>`; JSON
  /// encoding needs string keys. Converts recursively, dropping
  /// nothing else. (Same conversion as the share-sheet export.)
  static dynamic _toJsonable(dynamic value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final e in value.entries) e.key.toString(): _toJsonable(e.value),
      };
    }
    if (value is List) {
      return value.map(_toJsonable).toList();
    }
    return value;
  }

  static int _countRecords(Map<String, dynamic> data) {
    var total = 0;
    for (final v in data.values) {
      if (v is Map) {
        total += v.length;
      } else if (v is List) {
        total += v.where((x) => x != null).length;
      }
    }
    return total;
  }

  /// Web OAuth client ID for Google sign-in on Android, mirroring
  /// AuthService: Android has no google-services.json bundled, iOS
  /// reads it from Info.plist (null here).
  static String? _androidServerClientId() {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    final fromEnv =
        dotenv.isInitialized ? dotenv.maybeGet(FirebaseEnvKeys.serverClientId) : null;
    final clientId = (fromEnv != null && fromEnv.isNotEmpty)
        ? fromEnv
        : FirebaseDefaultConfig.serverClientId;
    if (clientId.isEmpty) {
      throw const DriveBackupException(
        'Google sign-in is not configured: set GOOGLE_SERVER_CLIENT_ID '
        'in .env to your Web OAuth client ID.',
        code: 'not-configured',
      );
    }
    return clientId;
  }

  /// Sign in with the owner account and authorize the Drive app-data
  /// scope. Returns a short-lived access token; the caller disconnects
  /// the Google session once the upload is done.
  static Future<String> _driveAccessToken() async {
    final signIn = GoogleSignIn.instance;
    await signIn.initialize(serverClientId: _androidServerClientId());

    final GoogleSignInAccount account;
    try {
      account = await signIn.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const DriveBackupException(
          'Sign-in was cancelled.',
          code: 'canceled',
        );
      }
      throw DriveBackupException(
        'Google sign-in failed: ${e.description ?? e.code.name}',
        code: 'sign-in-failed',
      );
    }

    // The backup must land in the owner's Drive, not whichever
    // account happens to be picked.
    if (!OwnerConfig.isMasterEmail(account.email)) {
      try {
        await signIn.disconnect();
      } catch (_) {
        // Non-fatal.
      }
      throw DriveBackupException(
        'Pick the owner account (${OwnerConfig.ownerEmail}). The backup '
        'goes to that account\'s Google Drive.',
        code: 'wrong-account',
      );
    }

    try {
      final authorization = await signIn.authorizationClient
          .authorizeScopes(<String>[driveAppdataScope]);
      final token = authorization.accessToken;
      if (token.isEmpty) {
        throw const DriveBackupException(
          'Google did not return a Drive access token. Sign in again.',
          code: 'no-token',
        );
      }
      return token;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const DriveBackupException(
          'Drive permission was declined. Back up again and allow it '
          'when Google asks.',
          code: 'canceled',
        );
      }
      throw DriveBackupException(
        'Could not get Drive permission: ${e.description ?? e.code.name}',
        code: 'sign-in-failed',
      );
    }
  }

  /// Multipart upload to appDataFolder. Built by hand: the Drive
  /// multipart endpoint needs exactly two parts (JSON metadata, then
  /// the file) with their own content types.
  static Future<void> _upload(
    String token,
    String fileName,
    String json,
  ) async {
    final boundary =
        'ssmartpos-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(1 << 32)}';
    final metadata = jsonEncode({
      'name': fileName,
      'mimeType': 'application/json',
      'parents': ['appDataFolder'],
    });
    final body = StringBuffer()
      ..write('--$boundary\r\n')
      ..write('Content-Type: application/json; charset=UTF-8\r\n\r\n')
      ..write(metadata)
      ..write('\r\n--$boundary\r\n')
      ..write('Content-Type: application/json\r\n\r\n')
      ..write(json)
      ..write('\r\n--$boundary--\r\n');

    final response = await http.post(
      Uri.parse(
        'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
      ),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'multipart/related; boundary=$boundary',
      },
      body: body.toString(),
    );
    if (response.statusCode == 200) return;
    if (response.statusCode == 403 &&
        response.body.contains('accessNotConfigured')) {
      throw const DriveBackupException(
        'Google Drive API is not enabled in the Cloud project. Enable it '
        'in Google Cloud Console (APIs & Services > Library > Google '
        'Drive API), then back up again.',
        code: 'drive-api-disabled',
      );
    }
    throw DriveBackupException(
      'Drive upload failed (${response.statusCode}). Check the connection '
      'and try again.',
      code: 'upload-failed',
    );
  }

  /// Delete snapshots older than the newest [_keepNewest] in the same
  /// folder (phone and laptop snapshots share it). Best-effort: never
  /// throws, so a prune failure can never fail a backup.
  static Future<void> _prune(String token) async {
    try {
      final query = Uri.encodeQueryComponent(
        "'appDataFolder' in parents and "
        "name contains 'ssmart-pos-backup-' and trashed = false",
      );
      final listResponse = await http.get(
        Uri.parse(
          'https://www.googleapis.com/drive/v3/files?q=$query'
          '&orderBy=createdTime desc'
          '&fields=files(id,name,createdTime)&pageSize=35',
        ),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (listResponse.statusCode != 200) return;
      final decoded = jsonDecode(listResponse.body) as Map<String, dynamic>;
      final files = (decoded['files'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(
            (f) => DriveBackupFile(
              id: f['id'] as String? ?? '',
              name: f['name'] as String? ?? '',
              createdTime: f['createdTime'] as String? ?? '',
            ),
          )
          .where((f) => f.id.isNotEmpty)
          .toList();
      for (final file in selectDriveFilesToDelete(files, keepNewest: _keepNewest)) {
        try {
          await http.delete(
            Uri.parse('https://www.googleapis.com/drive/v3/files/${file.id}'),
            headers: {'Authorization': 'Bearer $token'},
          );
        } catch (_) {
          // One failed delete must not stop the rest.
        }
      }
    } catch (_) {
      // Prune is best-effort by design.
    }
  }
}
