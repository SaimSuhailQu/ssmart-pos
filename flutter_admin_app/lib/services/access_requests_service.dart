import 'dart:async';
import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';

/// An account's standing with the shop: allowed in, waiting on the
/// owner, or not approved (no request on file and not on the list).
enum AccessRequestStatus { allowed, pending, denied }

/// One access request: a Google account that signed in, is not the
/// owner and is not on the allowed list, and asked the owner to let
/// it in. One request per email — the RTDB key is the email, so a
/// re-sign-in can never duplicate it.
class AccessRequest {
  const AccessRequest({
    required this.email,
    required this.requestedAt,
  });

  factory AccessRequest.fromJson(String email, Map<String, dynamic> json) {
    DateTime requestedAt;
    final raw = json['requestedAt'] ?? json['requested_at'];
    if (raw is String) {
      requestedAt =
          DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
    } else if (raw is num) {
      requestedAt = DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    } else {
      requestedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    return AccessRequest(
      email: OwnerConfig.normalizeAdminEmail(
        (json['email'] as String?) ?? email,
      ),
      requestedAt: requestedAt,
    );
  }

  final String email;
  final DateTime requestedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'email': email,
        'requestedAt': requestedAt.toIso8601String(),
      };
}

/// Thrown when an access-request operation is refused (not the owner,
/// a malformed email). The message is user-facing.
class AccessRequestException implements Exception {
  const AccessRequestException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What [AccessRequestsService.requestAccess] did. [sent] is false
/// only when the request could not be written to the server (the
/// Console rules are not in place yet, or the phone is offline): the
/// request is remembered on the phone instead, so the status stays
/// "waiting" and the screen can offer a retry — the account is never
/// flipped to "not approved" by a write that never reached the owner.
class AccessRequestOutcome {
  const AccessRequestOutcome({required this.status, required this.sent});

  final AccessRequestStatus status;
  final bool sent;
}

/// Minimal RTDB surface the access requests need. The production
/// implementation wraps [FirebaseDatabase]; tests inject a fake.
abstract class AccessRequestsStore {
  Future<Map<String, dynamic>?> readEntry(String key);
  Future<Map<String, dynamic>?> readAll();
  Future<void> writeEntry(String key, Map<String, dynamic> value);
  Future<void> deleteEntry(String key);
  Stream<Map<String, dynamic>?> watchAll();
  Stream<Map<String, dynamic>?> watchEntry(String key);
}

/// Production [AccessRequestsStore] over [FirebaseDatabase].
class FirebaseAccessRequestsStore implements AccessRequestsStore {
  FirebaseAccessRequestsStore(this._db);

  final FirebaseDatabase _db;

  DatabaseReference get _ref => _db.ref(OwnerConfig.accessRequestsNode);

  @override
  Future<Map<String, dynamic>?> readEntry(String key) async {
    final snap =
        await _ref.child(key).get().timeout(const Duration(seconds: 10));
    if (!snap.exists || snap.value == null) return null;
    return Map<String, dynamic>.from(snap.value as Map);
  }

  @override
  Future<Map<String, dynamic>?> readAll() async {
    final snap = await _ref.get().timeout(const Duration(seconds: 10));
    if (!snap.exists || snap.value == null) return null;
    return Map<String, dynamic>.from(snap.value as Map);
  }

  @override
  Future<void> writeEntry(String key, Map<String, dynamic> value) =>
      _ref.child(key).set(value).timeout(const Duration(seconds: 10));

  @override
  Future<void> deleteEntry(String key) =>
      _ref.child(key).remove().timeout(const Duration(seconds: 10));

  @override
  Stream<Map<String, dynamic>?> watchAll() {
    return _ref.onValue.map((event) {
      final value = event.snapshot.value;
      if (value == null) return null;
      return Map<String, dynamic>.from(value as Map);
    });
  }

  @override
  Stream<Map<String, dynamic>?> watchEntry(String key) {
    return _ref.child(key).onValue.map((event) {
      final value = event.snapshot.value;
      if (value == null) return null;
      return Map<String, dynamic>.from(value as Map);
    });
  }
}

/// Per-device memory about access requests, for the states the server
/// cannot tell apart. The production implementation keeps it in
/// secure storage; tests inject a fake.
///
/// Two flags, both keyed by normalized email:
/// - denied: this device has SEEN this email not-approved (a pending
///   request of theirs was denied, or the gate found no request and
///   no allowlist entry). A denied email is never silently re-requested
///   on sign-in — it must ask again explicitly ("Request access
///   again"), so a denial is not undone by signing in twice.
/// - unsent: the request was recorded on this phone but the write
///   never reached the server (Console rules not in place yet, or
///   offline). The status stays "waiting" until the write lands.
abstract class AccessRequestLocalState {
  Future<bool> wasDenied(String email);
  Future<void> markDenied(String email);
  Future<void> clearDenied(String email);
  Future<bool> hasUnsentRequest(String email);
  Future<void> markUnsent(String email);
  Future<void> clearUnsent(String email);
}

/// Production [AccessRequestLocalState] over [FlutterSecureStorage].
class SecureAccessRequestLocalState implements AccessRequestLocalState {
  SecureAccessRequestLocalState({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _deniedKey = 'access_request_denied_v1';
  static const _unsentKey = 'access_request_unsent_v1';

  final FlutterSecureStorage _storage;

  Future<Set<String>> _readSet(String key) async {
    try {
      final raw = await _storage.read(key: key);
      if (raw == null || raw.isEmpty) return <String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return decoded
          .whereType<String>()
          .map(OwnerConfig.normalizeAdminEmail)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _writeSet(String key, Set<String> value) async {
    try {
      await _storage.write(key: key, value: jsonEncode(value.toList()));
    } catch (_) {
      // Local-state failure never blocks sign-in or the gate.
    }
  }

  Future<void> _update(String key, String email, bool add) async {
    final set = await _readSet(key);
    if (add ? set.add(email) : set.remove(email)) {
      await _writeSet(key, set);
    }
  }

  @override
  Future<bool> wasDenied(String email) async =>
      (await _readSet(_deniedKey))
          .contains(OwnerConfig.normalizeAdminEmail(email));

  @override
  Future<void> markDenied(String email) =>
      _update(_deniedKey, OwnerConfig.normalizeAdminEmail(email), true);

  @override
  Future<void> clearDenied(String email) =>
      _update(_deniedKey, OwnerConfig.normalizeAdminEmail(email), false);

  @override
  Future<bool> hasUnsentRequest(String email) async =>
      (await _readSet(_unsentKey))
          .contains(OwnerConfig.normalizeAdminEmail(email));

  @override
  Future<void> markUnsent(String email) =>
      _update(_unsentKey, OwnerConfig.normalizeAdminEmail(email), true);

  @override
  Future<void> clearUnsent(String email) =>
      _update(_unsentKey, OwnerConfig.normalizeAdminEmail(email), false);
}

/// Access requests: accounts that signed in but are not allowed yet.
///
/// Flow:
/// - A non-owner, non-allowed account signs in: [requestAccess]
///   records exactly one request (keyed by email — a re-sign-in is a
///   no-op) and the session goes to the gate, which shows "Waiting
///   for approval" instead of the shop. No shop data is ever shown to
///   a requester: the dashboard never mounts, and the database rules
///   refuse their reads.
/// - The owner sees the requests in Settings > Allowed accounts
///   ("Waiting for approval") and taps Approve (adds the email to
///   [AllowedAdminsService] and clears the request) or Deny (clears
///   the request only).
/// - Status on next app start / sign-in, via [checkStatus] /
///   [watchStatus]: allowed -> full access; a request on file ->
///   waiting; no request and not allowed -> "not approved" (with a
///   "Request access again" button — a denied email is never silently
///   re-requested by signing in).
///
/// A requester sees only their own status: the rules let an account
/// read and write ONLY its own request key; the whole node is
/// owner-only. The service enforces the same at the call site, and
/// the management screen is hidden from non-owners.
///
/// The feature needs two small Firebase Console node-rule additions
/// (Console > Realtime Database > Rules) — the repo rules file is
/// NOT deployed and this feature must never depend on it:
///   allowed_admins: owner-only read/write at the node, with an
///     $entry read for the entry's own account (its sign-in check).
///   access_requests: owner-only read/write at the node, with an
///     $entry read/write for the entry's own account only.
/// Owner check is `auth.token.email === 'saim.suhail.5@gmail.com'`
/// (the established pattern; tenantOwners/master does not exist
/// live). Until those two rules are pasted, the list screen keeps
/// showing permission-denied and requests cannot reach the owner —
/// the waiting screen says the request could not be sent yet and
/// offers a retry.
class AccessRequestsService {
  AccessRequestsService({
    required AccessRequestsStore store,
    required AccessRequestLocalState local,
    required AllowedAdminsService allowedAdmins,
    required String? Function() currentUserEmail,
    this.readTimeout = const Duration(seconds: 8),
  })  : _store = store,
        _local = local,
        _allowedAdmins = allowedAdmins,
        _currentUserEmail = currentUserEmail;

  final AccessRequestsStore _store;
  final AccessRequestLocalState _local;
  final AllowedAdminsService _allowedAdmins;
  final String? Function() _currentUserEmail;
  final Duration readTimeout;

  bool get _callerIsOwner =>
      OwnerConfig.isMasterEmail(_currentUserEmail());

  void _requireOwner() {
    if (!_callerIsOwner) {
      throw const AccessRequestException(
        'Only the owner can manage access requests.',
      );
    }
  }

  /// One-shot status for [email]: allowed, pending, or denied.
  /// Never throws — an unreadable server is "denied" (fail closed),
  /// except when this phone holds an unsent request for the email,
  /// which stays pending so the waiting screen can offer a retry.
  Future<AccessRequestStatus> checkStatus(String? email) async {
    if (email == null || email.trim().isEmpty) {
      return AccessRequestStatus.denied;
    }
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (OwnerConfig.isMasterEmail(normalized)) {
      return AccessRequestStatus.allowed;
    }
    try {
      if (await _allowedAdmins.isAllowed(normalized)) {
        await _local.clearDenied(normalized);
        await _local.clearUnsent(normalized);
        return AccessRequestStatus.allowed;
      }
    } catch (_) {
      // Unreadable allowlist: fall through to the request state.
    }
    final key = OwnerConfig.encodeAdminEmailKey(normalized);
    try {
      final entry = await _store.readEntry(key).timeout(readTimeout);
      if (entry != null) {
        await _local.clearDenied(normalized);
        return AccessRequestStatus.pending;
      }
    } on TimeoutException {
      // Stalled read: fall through to the local markers.
    } catch (_) {
      // Any read failure: fall through to the local markers.
    }
    if (await _local.hasUnsentRequest(normalized)) {
      return AccessRequestStatus.pending;
    }
    // No request on file and not allowed: denied — and remembered on
    // this phone, so signing in again does not silently re-request.
    await _local.markDenied(normalized);
    return AccessRequestStatus.denied;
  }

  /// Live status for [email]: the one-shot [checkStatus] first, then
  /// a re-check whenever the account's own request entry changes —
  /// so the waiting screen flips to the shop the moment the owner
  /// approves, or to "not approved" the moment the owner denies.
  /// A stream error (rules / offline) leaves the last known status
  /// standing; the next app start re-checks.
  Stream<AccessRequestStatus> watchStatus(String? email) async* {
    var current = await checkStatus(email);
    yield current;
    if (email == null || email.trim().isEmpty) return;
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (OwnerConfig.isMasterEmail(normalized)) return;
    final key = OwnerConfig.encodeAdminEmailKey(normalized);
    try {
      await for (final _ in _store.watchEntry(key)) {
        final next = await checkStatus(email);
        if (next != current) {
          current = next;
          yield current;
        }
      }
    } catch (_) {
      // Stream error: keep the last known status.
    }
  }

  /// Record an access request for [email]. Exactly one request per
  /// email: a second call is a no-op when one is already on file, and
  /// the write is keyed by email so even a racing second write lands
  /// on the same row. A previously denied email is NOT re-requested
  /// unless [force] is true (the "Request access again" button).
  /// The owner and allowed accounts return allowed without writing.
  /// Never throws: when the write itself fails, the outcome is
  /// pending with [AccessRequestOutcome.sent] false and the request
  /// is remembered on this phone for a retry.
  Future<AccessRequestOutcome> requestAccess(
    String email, {
    bool force = false,
  }) async {
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (OwnerConfig.isMasterEmail(normalized)) {
      return const AccessRequestOutcome(
        status: AccessRequestStatus.allowed,
        sent: true,
      );
    }
    try {
      if (await _allowedAdmins.isAllowed(normalized)) {
        await _local.clearDenied(normalized);
        await _local.clearUnsent(normalized);
        return const AccessRequestOutcome(
          status: AccessRequestStatus.allowed,
          sent: true,
        );
      }
    } catch (_) {
      // Unreadable allowlist: fall through and try the request.
    }
    final key = OwnerConfig.encodeAdminEmailKey(normalized);
    try {
      final existing = await _store.readEntry(key).timeout(readTimeout);
      if (existing != null) {
        await _local.clearDenied(normalized);
        await _local.clearUnsent(normalized);
        return const AccessRequestOutcome(
          status: AccessRequestStatus.pending,
          sent: true,
        );
      }
    } catch (_) {
      // Read failure: fall through and try the write — it is
      // idempotent by key, so a duplicate cannot be created.
    }
    if (!force && await _local.wasDenied(normalized)) {
      return const AccessRequestOutcome(
        status: AccessRequestStatus.denied,
        sent: false,
      );
    }
    try {
      await _store.writeEntry(
        key,
        AccessRequest(
          email: normalized,
          requestedAt: DateTime.now().toUtc(),
        ).toJson(),
      );
      await _local.clearDenied(normalized);
      await _local.clearUnsent(normalized);
      return const AccessRequestOutcome(
        status: AccessRequestStatus.pending,
        sent: true,
      );
    } catch (_) {
      // The request never reached the server (Console rules not in
      // place yet, or offline). Remember it on this phone so the
      // status stays "waiting" and the screen offers a retry, instead
      // of flipping the account to "not approved" for a request the
      // owner never saw.
      await _local.markUnsent(normalized);
      return const AccessRequestOutcome(
        status: AccessRequestStatus.pending,
        sent: false,
      );
    }
  }

  /// True when this phone holds a request for [email] that never
  /// reached the server. The waiting screen uses it for its
  /// "could not be sent yet" note and retry button.
  Future<bool> hasUnsentRequest(String email) =>
      _local.hasUnsentRequest(OwnerConfig.normalizeAdminEmail(email));

  /// Pending requests, oldest first. Owner only.
  Future<List<AccessRequest>> listPending() async {
    _requireOwner();
    final raw = await _store.readAll();
    return _parseAll(raw);
  }

  /// Live stream of pending requests, oldest first. Owner only at
  /// the call site (the management screen is owner-only, and the
  /// rules refuse non-owner reads of the node).
  Stream<List<AccessRequest>> watchPending() {
    _requireOwner();
    return _store.watchAll().map(_parseAll);
  }

  List<AccessRequest> _parseAll(Map<String, dynamic>? raw) {
    final requests = <AccessRequest>[];
    if (raw != null) {
      raw.forEach((key, value) {
        if (value is Map) {
          requests.add(AccessRequest.fromJson(
            key,
            Map<String, dynamic>.from(value),
          ));
        }
      });
    }
    requests.sort((a, b) => a.requestedAt.compareTo(b.requestedAt));
    return requests;
  }

  /// Approve [email]: add it to the allowlist, then clear the
  /// request. Owner only. If the allowlist write fails (rules /
  /// offline) the request stays put and the error reaches the
  /// screen — an approval is never reported when it did not land.
  /// If the request is already gone, approving still adds the
  /// account (the delete is a no-op).
  Future<void> approve(String email) async {
    _requireOwner();
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (!OwnerConfig.looksLikeEmail(normalized)) {
      throw AccessRequestException(
        '"$normalized" does not look like an email address.',
      );
    }
    if (OwnerConfig.isMasterEmail(normalized)) {
      throw const AccessRequestException(
        'That is the owner account — it is already allowed.',
      );
    }
    await _allowedAdmins.addAdmin(normalized);
    try {
      await _store.deleteEntry(OwnerConfig.encodeAdminEmailKey(normalized));
    } catch (e) {
      throw AccessRequestException(
        '$normalized can now sign in, but the request could not be '
        'cleared: $e',
      );
    }
    await _local.clearDenied(normalized);
  }

  /// Deny [email]: remove the request only. The account stays off
  /// the allowlist, so its next status check reads denied and it
  /// sees "not approved" — it can ask again from that screen. Owner
  /// only. Denying never touches the allowlist: an account that is
  /// already allowed stays allowed even if a stale request of
  /// theirs is denied.
  Future<void> deny(String email) async {
    _requireOwner();
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    await _store.deleteEntry(OwnerConfig.encodeAdminEmailKey(normalized));
  }
}
