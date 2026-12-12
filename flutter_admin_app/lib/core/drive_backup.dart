import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import 'package:ssmart_pos_admin/core/backup_history.dart';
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
/// Two ways to run: one tap ("Back up now"), and automatic — a
/// debounced run after every sale, a run after a Daily Closing is
/// saved (one-hour debounce), plus one run a day when the app is
/// opened. Automatic runs NEVER prompt: they use only a Drive
/// permission granted earlier, silently skipping when there is none,
/// so the first manual backup is what switches auto-backup on. Manual
/// runs reuse the saved sign-in the same way, prompting only when the
/// saved session or Drive grant is gone. The
/// Google session is deliberately left signed in after a backup for
/// exactly that silent reuse; signing out of the app stays driven by
/// FirebaseAuth, and every attempt re-checks the owner account.
///
/// Never runs in test/demo mode: demo data must never land in the
/// owner's Drive folder, mirroring the laptop's test-profile rule.
///
/// Every successful upload is recorded in a local history log with
/// what changed since the previous snapshot, Git-style.
///
/// Restoring a snapshot from Drive is supported too: see
/// [DriveBackupService.listDriveSnapshots] and
/// [DriveBackupService.downloadDriveSnapshot]. (The [DriveBackupException]
/// type lives in backup_history.dart, so the snapshot parser there can
/// throw it without a circular import.)
class DriveBackupResult {
  final String fileName;
  final int recordCount;

  /// Sections the snapshot never read, with the raw read error each
  /// reported. Empty on a complete backup. The backup screen shows
  /// these in plain words; the payload carries them as the manifest
  /// flag so a restore leaves them untouched.
  final Map<String, String> skippedSections;

  const DriveBackupResult({
    required this.fileName,
    required this.recordCount,
    this.skippedSections = const {},
  });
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
/// crash the screen or block a backup. The last failure is recorded
/// too, so the dashboard strip can say the backup failed instead of
/// silently showing an old success.
///
/// [statusChanged] bumps on every recorded outcome (success or
/// failure): the dashboard header listens to it and reloads the
/// stored status, so the header backup time updates when a silent
/// automatic backup completes instead of waiting for the next
/// rebuild. The value itself carries no meaning — only changes do.
class DriveBackupStatus {
  static const String _lastOkKey = 'sspos_drive_backup_last_ok';
  static const String _lastFileKey = 'sspos_drive_backup_last_file';
  static const String _lastFailKey = 'sspos_drive_backup_last_fail';
  static const String _lastFailMsgKey = 'sspos_drive_backup_last_fail_msg';
  static const String _lastSkippedKey = 'sspos_drive_backup_last_skipped';
  static final _storage = FlutterSecureStorage();

  /// Bumped after every [saveSuccess] / [recordFailure], even when
  /// the storage write itself fails: the header must refresh to
  /// whatever state the store actually holds.
  static final ValueNotifier<int> statusChanged = ValueNotifier<int>(0);

  final DateTime? lastSuccess;
  final String? lastFileName;
  final DateTime? lastFailure;
  final String? lastFailureMessage;

  /// Sections the last successful backup could not read, with the
  /// raw read error each reported. Empty on a complete backup — a
  /// clean run clears the note left by an earlier partial one.
  final Map<String, String> lastSkippedSections;

  const DriveBackupStatus({
    this.lastSuccess,
    this.lastFileName,
    this.lastFailure,
    this.lastFailureMessage,
    this.lastSkippedSections = const {},
  });

  static Future<DriveBackupStatus> load() async {
    try {
      final raw = await _storage.read(key: _lastOkKey);
      final parsed = raw == null ? null : DateTime.tryParse(raw);
      final file = await _storage.read(key: _lastFileKey);
      final rawFail = await _storage.read(key: _lastFailKey);
      final failParsed =
          rawFail == null ? null : DateTime.tryParse(rawFail);
      final failMsg = await _storage.read(key: _lastFailMsgKey);
      final skippedSections = <String, String>{};
      final rawSkipped = await _storage.read(key: _lastSkippedKey);
      if (rawSkipped != null) {
        try {
          final decoded = jsonDecode(rawSkipped);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              skippedSections[entry.key.toString()] =
                  entry.value.toString();
            }
          }
        } catch (_) {
          // A corrupt note settles to "no skips", never a crash.
        }
      }
      return DriveBackupStatus(
        lastSuccess: parsed,
        lastFileName: file,
        lastFailure: failParsed,
        lastFailureMessage: failMsg,
        lastSkippedSections: skippedSections,
      );
    } catch (_) {
      return const DriveBackupStatus();
    }
  }

  static Future<void> saveSuccess(
    String fileName, {
    Map<String, String> skippedSections = const {},
  }) async {
    try {
      await _storage.write(
        key: _lastOkKey,
        value: DateTime.now().toIso8601String(),
      );
      await _storage.write(key: _lastFileKey, value: fileName);
      await _storage.write(
        key: _lastSkippedKey,
        value: jsonEncode(skippedSections),
      );
    } catch (_) {
      // Best-effort only; the upload already succeeded.
    } finally {
      statusChanged.value++;
    }
  }

  static Future<void> recordFailure(String message) async {
    try {
      await _storage.write(
        key: _lastFailKey,
        value: DateTime.now().toIso8601String(),
      );
      await _storage.write(key: _lastFailMsgKey, value: message);
    } catch (_) {
      // Best-effort only.
    } finally {
      statusChanged.value++;
    }
  }
}

/// Plain-words reason from a Google Drive error body (v2.7.168):
/// Drive answers failures with `{"error": {"message": "..."}}`. The
/// list/download paths used to show only the HTTP status, so a 403 hid
/// whether the Drive API is disabled, the grant expired, or storage is
/// full. Returns '' when the body carries no usable message (callers
/// then fall back to the status-only wording). Pure, so it is
/// unit-testable without the Drive client. The message is truncated —
/// provider bodies can be long — and never contains credentials.
String extractDriveErrorDetail(String body, {int maxLength = 200}) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map) return '';
    final error = decoded['error'];
    if (error is! Map) return '';
    final message = error['message']?.toString().trim() ?? '';
    if (message.isEmpty) return '';
    return message.length > maxLength
        ? message.substring(0, maxLength)
        : message;
  } catch (_) {
    return '';
  }
}

/// True when a Drive HTTP failure is a scope/permission 403 that a
/// fresh sign-in could fix, so a read may retry once with a prompting
/// token. Conservative by design: any 403 counts except
/// `accessNotConfigured`, which is a Cloud-project config problem
/// (the Drive API is disabled) that no sign-in can fix — retrying it
/// would only show the user a pointless sign-in prompt. A
/// storage-full or rate-limit 403 also retries once; the retry is
/// harmless there (one prompt at most, on a user-initiated read) and
/// the final error still names the real reason. Pure, so it is
/// unit-testable without the Drive client.
bool isDriveScopeError(int statusCode, String body) {
  if (statusCode != 403) return false;
  if (body.contains('accessNotConfigured')) return false;
  return true;
}

/// True when a Drive error body carries the scope wording Google
/// returns when the token lacks the requested space ("The granted
/// scopes do not give access to all of the requested spaces.").
/// Used for the final plain-words error, so a storage or rate-limit
/// 403 still reports its own reason instead. Pure.
bool isDriveScopeWording(String body) =>
    body.toLowerCase().contains('granted scopes do not give access');

class DriveBackupService {
  /// The only Drive scope used: the hidden app-only folder. It cannot
  /// read or change any other file in the account's Drive.
  static const String driveAppdataScope =
      'https://www.googleapis.com/auth/drive.appdata';

  static const int _keepNewest = 30;

  /// Bound for every Drive HTTP call (v2.7.199, API audit): none of
  /// the Drive calls had a timeout, so a stalled network could hold
  /// a backup, a list, a download or a prune forever with no error
  /// at all. 30s covers a snapshot upload on a slow connection;
  /// the prune uses a shorter bound (it is best-effort and runs
  /// after a successful upload).
  static const Duration _driveTimeout = Duration(seconds: 30);
  static const Duration _pruneTimeout = Duration(seconds: 15);

  /// Manual backup (the "Back up now" button). Prompts for Google
  /// sign-in + Drive permission as needed. Throws [DriveBackupException]
  /// with a plain-words message on every expected failure; the caller
  /// shows it as-is. The failure is also recorded in the status, so
  /// the dashboard strip can report it.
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
    try {
      // The manual path never silently skips: a null result here
      // would mean the prompting auth returned no token, which
      // _driveAccessToken already reports as an exception.
      return (await _run(service, 'manual', silent: false))!;
    } on DriveBackupException catch (e) {
      await DriveBackupStatus.recordFailure(e.message);
      rethrow;
    }
  }

  /// Automatic backup (after a sale, or the daily run). Never throws
  /// and never prompts: without a previously granted Drive permission
  /// it silently skips and returns null. A failed upload is recorded
  /// in the status and also returns null.
  static Future<DriveBackupResult?> runAutoBackup(
    FirebaseService service,
    String trigger,
  ) async {
    if (DemoMode.isDemo) return null;
    try {
      return await _run(service, trigger, silent: true);
    } on DriveBackupException catch (e) {
      await DriveBackupStatus.recordFailure(e.message);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Local pre-restore safety snapshot (Phase 4): saves the
  /// current shop data to a file on this phone, in the same payload
  /// shape as a Drive snapshot, before a restore overwrites anything.
  /// Returns the file path. Throws [DriveBackupException] when the
  /// data cannot be read or the file cannot be written — the restore
  /// caller must refuse the restore then, leaving live data
  /// untouched. This is in addition to the Drive safety backup the
  /// restore screen already takes: the local copy is the way back
  /// when Drive is unreachable or its sign-in fails.
  static Future<String> savePreRestoreSafetySnapshot(
    FirebaseService service,
  ) async {
    final snapshot = await _snapshotData(service);
    final payload = buildSafetySnapshotPayload(
      snapshot.data,
      skippedSections: snapshot.skipped,
    );
    try {
      final file = await writePreRestoreSafetySnapshot(jsonEncode(payload));
      return file.path;
    } catch (e) {
      throw DriveBackupException(
        'Could not save a safety copy of the current data: $e',
        code: 'safety-snapshot-failed',
      );
    }
  }

  /// Prompting Drive token for restore flows: Google sign-in plus the
  /// drive.appdata scope plus the owner-account check, exactly as the
  /// manual backup authorizes. Delegates to [_driveAccessToken].
  static Future<String> driveAccessTokenInteractive() =>
      _driveAccessToken();

  /// Lists the backup snapshots in appDataFolder, newest first
  /// (Drive's `createdTime desc` order, newest 30). Tries the silent
  /// grant first so listing can start without a prompt; on a
  /// scope/permission 403 it asks Google again once through the
  /// prompting token instead of trusting the saved login. Throws
  /// [DriveBackupException] with a plain-words message on failure.
  static Future<List<DriveBackupFile>> listDriveSnapshots() async {
    return listDriveSnapshotsWith(
      silentToken: _silentAccessToken,
      promptToken: _driveAccessToken,
      get: http.get,
    );
  }

  /// Injectable form of [listDriveSnapshots]: the token providers
  /// and the HTTP fetch are parameters, so the scope-403 retry is
  /// unit-testable without Google sign-in or the network. The
  /// production call passes the real providers and `http.get`.
  @visibleForTesting
  static Future<List<DriveBackupFile>> listDriveSnapshotsWith({
    required Future<String?> Function() silentToken,
    required Future<String> Function() promptToken,
    required Future<http.Response> Function(Uri uri,
            {Map<String, String>? headers})
        get,
  }) async {
    final query = Uri.encodeQueryComponent(
      "'appDataFolder' in parents and "
      "name contains 'ssmart-pos-backup-' and trashed = false",
    );
    final uri = Uri.parse(
      'https://www.googleapis.com/drive/v3/files?q=$query'
      '&orderBy=createdTime desc'
      '&fields=files(id,name,createdTime)&pageSize=30'
      // spaces is required: without it the request defaults to the
      // drive space, which a drive.appdata-only token cannot query —
      // Google answers 403 "The granted scopes do not give access to
      // all of the requested spaces." The upload works without it
      // because creating a file never queries a space.
      '&spaces=appDataFolder',
    );
    late final http.Response response;
    try {
      response = await driveGetWithScopeRetry(
        uri: uri,
        silentToken: silentToken,
        promptToken: promptToken,
        get: get,
      );
    } on DriveBackupException {
      // A token failure (cancelled sign-in, declined permission,
      // wrong account) is already plain-words — never reword it as
      // "unreachable".
      rethrow;
    } catch (_) {
      throw const DriveBackupException(
        'Could not reach Google Drive. Check the connection and try again.',
        code: 'drive-unreachable',
      );
    }
    if (response.statusCode != 200) {
      // v2.7.168: surface the reason Google Drive gave, not just the
      // status code — a bare 403 hides whether the Drive API is
      // disabled, the grant is gone, or storage is full, and the Dec 11
      // promote-disaster recovery needs the Dec 8 backup from this very
      // list. Same treatment as the upload path's accessNotConfigured
      // branch below.
      final detail = extractDriveErrorDetail(response.body);
      if (response.statusCode == 403 &&
          response.body.contains('accessNotConfigured')) {
        throw const DriveBackupException(
          'Google Drive API is not enabled in the Cloud project. Enable '
          'it in Google Cloud Console (APIs & Services > Library > '
          'Google Drive API), then try again.',
          code: 'drive-api-disabled',
        );
      }
      if (response.statusCode == 403 &&
          isDriveScopeWording(response.body)) {
        throw _driveScopeDeniedException();
      }
      throw DriveBackupException(
        'Could not list the Drive backups (${response.statusCode})'
        '${detail.isEmpty ? '' : '. Google Drive says: $detail'}. '
        'Check the connection and try again.',
        code: 'drive-list-failed',
      );
    }
    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return (decoded['files'] as List? ?? [])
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
    } catch (_) {
      throw const DriveBackupException(
        'Google Drive gave an answer this app cannot read. Try again.',
        code: 'drive-list-failed',
      );
    }
  }

  /// Downloads one snapshot file and validates it. Same token
  /// strategy as [listDriveSnapshots] (silent first, one prompting
  /// retry on a scope/permission 403). Returns the parsed snapshot;
  /// throws [DriveBackupException] with a plain-words message when
  /// the download fails, the file is not a valid SSmart POS backup,
  /// or the pre-restore gate refuses it (unsupported format, or no
  /// shop records in its core tables). Refusal happens here, before
  /// any confirmation dialog or write: a refused file never reaches
  /// the restore step.
  static Future<ParsedBackupSnapshot> downloadDriveSnapshot(
    String fileId,
  ) async {
    return downloadDriveSnapshotWith(
      fileId: fileId,
      silentToken: _silentAccessToken,
      promptToken: _driveAccessToken,
      get: http.get,
    );
  }

  /// Injectable form of [downloadDriveSnapshot] — see
  /// [listDriveSnapshotsWith].
  @visibleForTesting
  static Future<ParsedBackupSnapshot> downloadDriveSnapshotWith({
    required String fileId,
    required Future<String?> Function() silentToken,
    required Future<String> Function() promptToken,
    required Future<http.Response> Function(Uri uri,
            {Map<String, String>? headers})
        get,
  }) async {
    final uri = Uri.parse(
      'https://www.googleapis.com/drive/v3/files/$fileId?alt=media',
    );
    late final http.Response response;
    try {
      response = await driveGetWithScopeRetry(
        uri: uri,
        silentToken: silentToken,
        promptToken: promptToken,
        get: get,
      );
    } on DriveBackupException {
      // A token failure is already plain-words — never reword it as
      // "unreachable".
      rethrow;
    } catch (_) {
      throw const DriveBackupException(
        'Could not reach Google Drive. Check the connection and try again.',
        code: 'drive-unreachable',
      );
    }
    if (response.statusCode != 200) {
      // v2.7.168: surface the reason Google Drive gave (see
      // listDriveSnapshots) — a bare status code hides whether the file
      // is gone, the grant expired, or the API is disabled.
      final detail = extractDriveErrorDetail(response.body);
      if (response.statusCode == 403 &&
          response.body.contains('accessNotConfigured')) {
        throw const DriveBackupException(
          'Google Drive API is not enabled in the Cloud project. Enable '
          'it in Google Cloud Console (APIs & Services > Library > '
          'Google Drive API), then try again.',
          code: 'drive-api-disabled',
        );
      }
      if (response.statusCode == 403 &&
          isDriveScopeWording(response.body)) {
        throw _driveScopeDeniedException();
      }
      throw DriveBackupException(
        'Could not download that backup (${response.statusCode})'
        '${detail.isEmpty ? '' : '. Google Drive says: $detail'}. It may '
        'have been deleted — try another one.',
        code: 'drive-download-failed',
      );
    }
    final parsed = parseBackupSnapshot(response.body);
    validateRestoreSnapshot(parsed);
    return parsed;
  }

  /// Performs one Drive GET for the read flows (list/download),
  /// retrying ONCE with a freshly prompted token when the first
  /// attempt fails with a scope/permission 403. One retry only,
  /// never a loop.
  ///
  /// Why this exists (2026-12-12, user device): "Back up now"
  /// succeeded — its token carried the `drive.appdata` scope — yet
  /// the list kept failing with "The granted scopes do not give
  /// access to all of the requested spaces", even after the user
  /// removed the app from the Google account's third-party access.
  /// The read path trusted a saved login that lacked the scope and
  /// never reached the prompting path that would re-grant it, so a
  /// scope 403 now asks Google again once instead of failing on the
  /// stale token.
  ///
  /// The first attempt uses the silent grant when there is one (no
  /// prompt) and the prompting token otherwise; when the first
  /// attempt already prompted, a scope failure is returned as-is —
  /// prompting again cannot grant a scope the user just granted.
  /// A token failure (cancelled sign-in, declined permission, wrong
  /// account) propagates unchanged, and a network failure
  /// propagates for the caller to report as unreachable — neither
  /// is retried. Injectable providers + fetcher so the retry is
  /// unit-testable without Google sign-in or the network. No token
  /// value is ever logged or exposed.
  @visibleForTesting
  static Future<http.Response> driveGetWithScopeRetry({
    required Uri uri,
    required Future<String?> Function() silentToken,
    required Future<String> Function() promptToken,
    required Future<http.Response> Function(Uri uri,
            {Map<String, String>? headers})
        get,
    Duration timeout = _driveTimeout,
  }) async {
    String? silent;
    try {
      silent = await silentToken();
    } catch (_) {
      // A silent failure just means "prompt" — never surface it.
      silent = null;
    }
    var prompted = false;
    String token;
    if (silent != null && silent.isNotEmpty) {
      token = silent;
    } else {
      token = await promptToken();
      prompted = true;
    }
    var response = await get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(timeout);
    if (!isDriveScopeError(response.statusCode, response.body)) {
      return response;
    }
    if (prompted) return response;
    token = await promptToken();
    return get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(timeout);
  }

  /// Plain-words error when Drive still refuses the backup folder
  /// after the app asked Google again: the permission was not
  /// granted, and the next step is on the Google account, not in
  /// the app. Shared by the list and download paths.
  static DriveBackupException _driveScopeDeniedException() =>
      DriveBackupException(
        'Google Drive still did not give this app permission to open '
        'its backup folder, even after signing in again. Make sure the '
        'owner account (${OwnerConfig.ownerEmail}) is the one signed '
        'in, and that Drive permission is allowed for this app in the '
        'Google account, then try again.',
        code: 'drive-scope-denied',
      );

  /// Token for manual backups: prefer the saved sign-in from an
  /// earlier backup (no prompt); fall back to prompting sign-in only
  /// when the saved session or Drive grant is gone. A silent failure
  /// never surfaces an error — it just means "prompt". The owner
  /// check still applies on both paths: the silent path returns null
  /// for a non-owner account, and the prompting path throws.
  static Future<String> _manualAccessToken() =>
      resolveManualAccessToken(
        silentToken: _silentAccessToken,
        interactiveToken: _driveAccessToken,
      );

  /// Resolves the manual-backup token: silent first, prompting
  /// fallback. Injectable providers so the order is unit-testable
  /// without the GoogleSignIn singleton.
  @visibleForTesting
  static Future<String> resolveManualAccessToken({
    required Future<String?> Function() silentToken,
    required Future<String> Function() interactiveToken,
  }) async {
    try {
      final token = await silentToken();
      if (token != null && token.isNotEmpty) return token;
    } catch (_) {
      // A silent failure just means "prompt" — never surface it.
    }
    return interactiveToken();
  }

  /// Shared run: snapshot, authorize, upload, prune, record history.
  /// Returns null only when the silent path has no usable grant.
  static Future<DriveBackupResult?> _run(
    FirebaseService service,
    String trigger, {
    required bool silent,
  }) async {
    // Snapshot BEFORE any sign-in UI: a read failure must fail
    // before the user is asked for anything.
    final snapshot = await _snapshotData(service);
    final data = snapshot.data;
    final recordCount = _countRecords(data);

    final previous = await BackupHistoryStore.load();
    // Skipped sections keep their last known manifest, so the
    // history diff never reports their records as removed for one
    // unreadable run; the baseline recovers the first run the
    // section reads again.
    final manifest = carryForwardSkippedManifest(
      current: buildManifest(data),
      previous: previous.manifest,
      skipped: snapshot.skipped.keys.toSet(),
    );
    final isFirst = previous.manifest.isEmpty && previous.entries.isEmpty;
    final changes = isFirst
        ? const <BackupChange>[]
        : diffManifests(previous.manifest, manifest);

    final token = silent
        ? await _silentAccessToken()
        : await _manualAccessToken();
    if (token == null) return null;

    final payload = <String, dynamic>{
      'app': 'SSmart POS',
      'format': 1,
      'source': 'phone',
      'trigger': trigger,
      'exported_at': DateTime.now().toIso8601String(),
      'changes_since_last':
          isFirst ? 'initial' : changes.map((c) => c.toJson()).toList(),
      if (snapshot.skipped.isNotEmpty)
        'skipped_sections': snapshot.skipped,
      'data': data,
    };

    final stamp = DateFormat('yyyyMMdd-HHmm').format(DateTime.now());
    final fileName = 'ssmart-pos-backup-$stamp-phone.json';
    // Integrity gate: validate the exact bytes that will be uploaded,
    // through the same parser restore uses. A snapshot that fails its
    // own check throws here, before any upload: the manual path
    // surfaces the plain-words error and the automatic path records
    // the failure and returns null, and the history baseline below
    // does not advance, so the changes are retried on the next run.
    final json = validatedBackupJson(payload);
    await _upload(token, fileName, json);
    // Prune is best-effort: a prune failure must not report the
    // backup itself as failed.
    await _prune(token);
    await DriveBackupStatus.saveSuccess(
      fileName,
      skippedSections: snapshot.skipped,
    );
    // The baseline advances only now: a failed upload must not eat
    // the changes it never delivered.
    await BackupHistoryStore.record(
      manifest,
      BackupHistoryEntry(
        occurredAt: DateTime.now(),
        trigger: trigger,
        fileName: fileName,
        recordCount: recordCount,
        isFirst: isFirst,
        changes: changes,
      ),
    );
    return DriveBackupResult(
      fileName: fileName,
      recordCount: recordCount,
      skippedSections: snapshot.skipped,
    );
  }

  /// Whole-dataset snapshot. A node that cannot be read FAILS the
  /// backup only when it is a core section (sales, products,
  /// customers, khata, closings) — a snapshot missing those is not a
  /// backup of the shop. Any other unreadable section is skipped and
  /// recorded in the manifest flag ([SnapshotSections.skipped]) with
  /// its raw read error, so one unreadable new node can never again
  /// block the whole backup the way `cash_movements` did: its server
  /// rules predate it, so the read is denied until the rules list
  /// the node, and the rest of the shop still gets backed up. The
  /// skipped section is omitted from the payload entirely — never
  /// snapshotted as an `_error` marker that a restore could mistake
  /// for data.
  static Future<SnapshotSections> _snapshotData(
    FirebaseService service,
  ) async {
    final Map<String, dynamic> fetched;
    try {
      fetched = await service.fetchBusinessDataForExport();
    } catch (e) {
      throw DriveBackupException(
        'Could not read the shop data for backup: $e',
        code: 'snapshot-failed',
      );
    }
    final sections = partitionSnapshotSections(fetched);
    if (sections.skipped.isNotEmpty) {
      // Diagnostics: the exact read error, unclassified, for the
      // log — the screen shows the plain-words version.
      for (final entry in sections.skipped.entries) {
        debugPrint(
          'Drive backup: section ${entry.key} unreadable: ${entry.value}',
        );
      }
    }
    final coreFailed = sections.skipped.keys
        .where(backupCoreSections.contains)
        .toList();
    if (coreFailed.isNotEmpty) {
      throw DriveBackupException(
        'Could not read these sections for backup: ${coreFailed.join(', ')}. '
        'Check the connection, then try again.',
        code: 'snapshot-failed',
      );
    }
    return SnapshotSections(
      data: _toJsonable(sections.data) as Map<String, dynamic>,
      skipped: sections.skipped,
    );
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

  static int _countRecords(Map<String, dynamic> data) =>
      countBackupRecords(data);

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

  /// Silent Drive token for automatic backups: reuse the Google
  /// session and the Drive grant from an earlier manual backup, with
  /// no prompt of any kind. Returns null when there is no signed-in
  /// session, the account is not the owner's, the grant was never
  /// given, or anything at all goes wrong — the caller treats null
  /// as "skip quietly". Never throws.
  static Future<String?> _silentAccessToken() async {
    try {
      final signIn = GoogleSignIn.instance;
      await signIn.initialize(serverClientId: _androidServerClientId());
      final account = await signIn.attemptLightweightAuthentication();
      if (account == null || !OwnerConfig.isMasterEmail(account.email)) {
        return null;
      }
      final authorization = await signIn.authorizationClient
          .authorizationForScopes(<String>[driveAppdataScope]);
      final token = authorization?.accessToken;
      return (token == null || token.isEmpty) ? null : token;
    } catch (_) {
      return null;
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

    // v2.7.199: the upload had no timeout — a stalled POST held the
    // backup run forever. A timeout is a plain-words failure, never
    // a raw exception: the manual path shows it as-is and the
    // automatic path records it and retries on the next run.
    final http.Response response;
    try {
      response = await http
          .post(
            Uri.parse(
              'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
            ),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'multipart/related; boundary=$boundary',
            },
            body: body.toString(),
          )
          .timeout(_driveTimeout);
    } on TimeoutException {
      throw const DriveBackupException(
        'Google Drive took too long to answer the upload. Check the '
        'connection and try again.',
        code: 'drive-upload-timeout',
      );
    }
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
      final listResponse = await http
          .get(
            Uri.parse(
              'https://www.googleapis.com/drive/v3/files?q=$query'
              '&orderBy=createdTime desc'
              '&fields=files(id,name,createdTime)&pageSize=35'
              // Same spaces requirement as the list above: without it the
              // request defaults to the drive space and a
              // drive.appdata-only token gets a scope 403.
              '&spaces=appDataFolder',
            ),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(_pruneTimeout);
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
          await http
              .delete(
                Uri.parse(
                    'https://www.googleapis.com/drive/v3/files/${file.id}'),
                headers: {'Authorization': 'Bearer $token'},
              )
              .timeout(_pruneTimeout);
        } catch (_) {
          // One failed delete must not stop the rest.
        }
      }
    } catch (_) {
      // Prune is best-effort by design.
    }
  }
}
