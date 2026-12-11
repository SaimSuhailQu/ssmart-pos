import 'dart:async';
import 'dart:convert';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';

/// One allowed admin: a Google account the owner let into the shop.
///
/// The owner's own row is the hardcoded owner email (see [OwnerConfig]);
/// every other row is an account the owner added from Settings >
/// Allowed accounts. Added accounts get full access to the admin app
/// and see the same shop data — the only thing they cannot do is
/// manage this list.
class AllowedAdmin {
  const AllowedAdmin({
    required this.email,
    required this.addedAt,
    required this.addedBy,
  });

  factory AllowedAdmin.fromJson(String email, Map<String, dynamic> json) {
    DateTime addedAt;
    final raw = json['addedAt'] ?? json['added_at'];
    if (raw is String) {
      addedAt = DateTime.tryParse(raw) ?? DateTime.fromMillisecondsSinceEpoch(0);
    } else if (raw is num) {
      addedAt = DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    } else {
      addedAt = DateTime.fromMillisecondsSinceEpoch(0);
    }
    return AllowedAdmin(
      email: OwnerConfig.normalizeAdminEmail(
        (json['email'] as String?) ?? email,
      ),
      addedAt: addedAt,
      addedBy: (json['addedBy'] as String?) ??
          (json['added_by'] as String?) ??
          OwnerConfig.ownerEmail,
    );
  }

  final String email;
  final DateTime addedAt;
  final String addedBy;

  /// True for the hardcoded owner row.
  bool get isOwner => OwnerConfig.isMasterEmail(email);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'email': email,
        'addedAt': addedAt.toIso8601String(),
        'addedBy': addedBy,
      };
}

/// Thrown when a list operation is refused (not the owner, removing the
/// owner, a malformed email). The message is user-facing.
class AllowedAdminsException implements Exception {
  const AllowedAdminsException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Minimal RTDB surface the allowlist needs. The production
/// implementation wraps [FirebaseDatabase]; tests inject a fake.
abstract class AllowedAdminsStore {
  Future<Map<String, dynamic>?> readEntry(String key);
  Future<Map<String, dynamic>?> readAll();
  Future<void> writeEntry(String key, Map<String, dynamic> value);
  Future<void> deleteEntry(String key);
  Stream<Map<String, dynamic>?> watchAll();
}

/// Production [AllowedAdminsStore] over [FirebaseDatabase].
class FirebaseAllowedAdminsStore implements AllowedAdminsStore {
  FirebaseAllowedAdminsStore(this._db);

  final FirebaseDatabase _db;

  DatabaseReference get _ref =>
      _db.ref(OwnerConfig.allowedAdminsNode);

  @override
  Future<Map<String, dynamic>?> readEntry(String key) async {
    // Bounded (v2.7.158): the sign-in check already applies its own
    // 8s timeout, but no caller should ever be able to hang on this
    // read; the store bounds it too.
    final snap =
        await _ref.child(key).get().timeout(const Duration(seconds: 10));
    if (!snap.exists || snap.value == null) return null;
    return Map<String, dynamic>.from(snap.value as Map);
  }

  @override
  Future<Map<String, dynamic>?> readAll() async {
    // Bounded (v2.7.158): the management screen's list read had no
    // timeout anywhere — a stalled read hung the screen.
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
}

/// Last-known allowlist, for offline sign-in. The production
/// implementation keeps it in secure storage; tests inject a fake.
abstract class AllowedAdminsCache {
  Future<Set<String>?> readAllowedEmails();
  Future<void> writeAllowedEmails(Set<String> emails);
}

/// Production [AllowedAdminsCache] over [FlutterSecureStorage].
class SecureAllowedAdminsCache implements AllowedAdminsCache {
  SecureAllowedAdminsCache({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'allowed_admins_cache_v1';

  final FlutterSecureStorage _storage;

  @override
  Future<Set<String>?> readAllowedEmails() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<String>()
          .map(OwnerConfig.normalizeAdminEmail)
          .toSet();
    } catch (_) {
      // Tampered / unreadable — treated as absent (fail closed below).
      return null;
    }
  }

  @override
  Future<void> writeAllowedEmails(Set<String> emails) async {
    await _storage.write(key: _key, value: jsonEncode(emails.toList()));
  }
}

/// The owner-managed allowlist of Google accounts that may sign in to
/// the admin app.
///
/// Decision order in [isAllowed] (the sign-in check):
///   1. The hardcoded owner email always passes — even offline, even
///      when the list cannot be read. The owner can never be locked
///      out of his own shop by this list.
///   2. A live read of the entry (bounded by [readTimeout]).
///   3. The cached last-known list (offline sign-in for an account the
///      device has already verified).
///   4. Nothing at all → fail closed: a non-owner does not get in.
///
/// Removal takes effect on the next ONLINE sign-in / app start (the
/// startup gate re-checks live): a removed account whose device still
/// holds a cached copy can keep using already-synced offline data
/// until then, but cannot sign in fresh once the device is online.
/// The list node itself is owner-write-only in the Firebase rules, so
/// only the owner can add or remove — the service checks the caller
/// too, and the management screen is hidden from non-owners.
class AllowedAdminsService {
  AllowedAdminsService({
    required AllowedAdminsStore store,
    required AllowedAdminsCache cache,
    required String? Function() currentUserEmail,
    this.readTimeout = const Duration(seconds: 8),
  })  : _store = store,
        _cache = cache,
        _currentUserEmail = currentUserEmail;

  final AllowedAdminsStore _store;
  final AllowedAdminsCache _cache;
  final String? Function() _currentUserEmail;
  final Duration readTimeout;

  bool get _callerIsOwner =>
      OwnerConfig.isMasterEmail(_currentUserEmail());

  void _requireOwner() {
    if (!_callerIsOwner) {
      throw const AllowedAdminsException(
        'Only the owner can manage allowed accounts.',
      );
    }
  }

  /// True when [email] may sign in. See the decision order above.
  Future<bool> isAllowed(String? email) async {
    if (email == null || email.trim().isEmpty) return false;
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    // 1. The hardcoded owner always passes.
    if (OwnerConfig.isMasterEmail(normalized)) return true;
    final key = OwnerConfig.encodeAdminEmailKey(normalized);
    try {
      // 2. Live read, bounded — a stalled read must not hang sign-in.
      final entry = await _store.readEntry(key).timeout(readTimeout);
      if (entry != null) {
        await _rememberAllowed(normalized);
        return true;
      }
      await _forgetAllowed(normalized);
      return false;
    } on TimeoutException {
      // 3. Stalled read: fall through to the cached copy.
    } catch (_) {
      // 3. Any read failure: fall through to the cached copy.
    }
    final cached = await _cache.readAllowedEmails();
    return cached != null && cached.contains(normalized);
  }

  Future<void> _rememberAllowed(String normalized) async {
    try {
      final cached = await _cache.readAllowedEmails() ?? <String>{};
      if (cached.add(normalized)) {
        await _cache.writeAllowedEmails(cached);
      }
    } catch (_) {
      // Cache failure never blocks sign-in.
    }
  }

  Future<void> _forgetAllowed(String normalized) async {
    try {
      final cached = await _cache.readAllowedEmails();
      if (cached != null && cached.remove(normalized)) {
        await _cache.writeAllowedEmails(cached);
      }
    } catch (_) {
      // Cache failure never blocks sign-in.
    }
  }

  /// The full list, live, owner first, then by email. Owner only.
  Future<List<AllowedAdmin>> listAll() async {
    _requireOwner();
    final raw = await _store.readAll();
    final admins = _parseAll(raw);
    admins.sort((a, b) {
      if (a.isOwner != b.isOwner) return a.isOwner ? -1 : 1;
      return a.email.compareTo(b.email);
    });
    return admins;
  }

  /// Live stream of the list for the management screen. Owner only at
  /// the UI layer; the rules also refuse non-owner reads of the node.
  Stream<List<AllowedAdmin>> watchAll() {
    return _store.watchAll().map((raw) {
      final admins = _parseAll(raw);
      admins.sort((a, b) {
        if (a.isOwner != b.isOwner) return a.isOwner ? -1 : 1;
        return a.email.compareTo(b.email);
      });
      return admins;
    });
  }

  List<AllowedAdmin> _parseAll(Map<String, dynamic>? raw) {
    final admins = <AllowedAdmin>[];
    // The owner row is always present in the list, even before the
    // owner entry has been written to the node (bootstrap).
    admins.add(AllowedAdmin(
      email: OwnerConfig.ownerEmail,
      addedAt: DateTime.fromMillisecondsSinceEpoch(0),
      addedBy: OwnerConfig.ownerEmail,
    ));
    if (raw != null) {
      raw.forEach((key, value) {
        if (value is Map) {
          final admin = AllowedAdmin.fromJson(
            key,
            Map<String, dynamic>.from(value),
          );
          if (!admin.isOwner) admins.add(admin);
        }
      });
    }
    return admins;
  }

  /// Add [email] to the list. Owner only. Adding the same email twice
  /// is one entry (the RTDB key is the email, so the second write is
  /// an overwrite of the same row). Adding the owner email is refused
  /// — the owner is already allowed by construction.
  Future<void> addAdmin(String email) async {
    _requireOwner();
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (!OwnerConfig.looksLikeEmail(normalized)) {
      throw AllowedAdminsException(
        '"$normalized" does not look like an email address.',
      );
    }
    if (OwnerConfig.isMasterEmail(normalized)) {
      throw const AllowedAdminsException(
        'That is the owner account — it is already allowed.',
      );
    }
    final admin = AllowedAdmin(
      email: normalized,
      addedAt: DateTime.now().toUtc(),
      addedBy: OwnerConfig.ownerEmail,
    );
    await _store.writeEntry(
      OwnerConfig.encodeAdminEmailKey(normalized),
      admin.toJson(),
    );
  }

  /// Remove [email] from the list. Owner only. Removing the owner is
  /// refused — the owner row cannot be taken off the list.
  Future<void> removeAdmin(String email) async {
    _requireOwner();
    final normalized = OwnerConfig.normalizeAdminEmail(email);
    if (OwnerConfig.isMasterEmail(normalized)) {
      throw const AllowedAdminsException(
        'The owner account cannot be removed from the list.',
      );
    }
    await _store.deleteEntry(OwnerConfig.encodeAdminEmailKey(normalized));
    await _forgetAllowed(normalized);
  }

  /// Best-effort: make sure the owner's own row exists in the node, so
  /// the management screen lists the owner from data. Never throws and
  /// never blocks sign-in; called once per owner sign-in.
  Future<void> ensureOwnerEntry() async {
    try {
      final key =
          OwnerConfig.encodeAdminEmailKey(OwnerConfig.ownerEmail);
      final existing = await _store.readEntry(key).timeout(readTimeout);
      if (existing == null) {
        await _store.writeEntry(
          key,
          AllowedAdmin(
            email: OwnerConfig.ownerEmail,
            addedAt: DateTime.now().toUtc(),
            addedBy: OwnerConfig.ownerEmail,
          ).toJson(),
        );
      }
    } catch (_) {
      // Offline / rules / any failure: the owner is allowed by the
      // hardcoded email either way; the row appears next time.
    }
  }
}
