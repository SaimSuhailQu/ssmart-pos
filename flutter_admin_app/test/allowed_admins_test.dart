import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';

class _FakeStore implements AllowedAdminsStore {
  final Map<String, Map<String, dynamic>> entries = {};
  bool failReads = false;

  @override
  Future<Map<String, dynamic>?> readEntry(String key) async {
    if (failReads) throw Exception('offline');
    return entries[key];
  }

  @override
  Future<Map<String, dynamic>?> readAll() async {
    if (failReads) throw Exception('offline');
    return Map<String, dynamic>.from(entries);
  }

  @override
  Future<void> writeEntry(String key, Map<String, dynamic> value) async {
    entries[key] = Map<String, dynamic>.from(value);
  }

  @override
  Future<void> deleteEntry(String key) async {
    entries.remove(key);
  }

  @override
  Stream<Map<String, dynamic>?> watchAll() async* {
    yield Map<String, dynamic>.from(entries);
  }
}

class _FakeCache implements AllowedAdminsCache {
  Set<String>? emails;

  @override
  Future<Set<String>?> readAllowedEmails() async => emails;

  @override
  Future<void> writeAllowedEmails(Set<String> value) async {
    emails = Set<String>.from(value);
  }
}

AllowedAdminsService _service({
  required _FakeStore store,
  required _FakeCache cache,
  String? currentUserEmail,
}) =>
    AllowedAdminsService(
      store: store,
      cache: cache,
      currentUserEmail: () => currentUserEmail,
    );

void main() {
  group('email normalization', () {
    test('trims and lowercases', () {
      expect(
        OwnerConfig.normalizeAdminEmail('  Test.User@GMail.com '),
        'test.user@gmail.com',
      );
    });

    test('encodes dots as commas for the RTDB key', () {
      expect(
        OwnerConfig.encodeAdminEmailKey('Test.User@GMail.com'),
        'test,user@gmail,com',
      );
    });

    test('looksLikeEmail accepts a plain address and rejects junk', () {
      expect(OwnerConfig.looksLikeEmail('a@b.co'), isTrue);
      expect(OwnerConfig.looksLikeEmail('not-an-email'), isFalse);
      expect(OwnerConfig.looksLikeEmail('a@b'), isFalse);
      expect(OwnerConfig.looksLikeEmail('@b.co'), isFalse);
      expect(OwnerConfig.looksLikeEmail('a @b.co'), isFalse);
    });
  });

  group('isAllowed — the sign-in check', () {
    test('owner is allowed when the list cannot be read (offline)', () async {
      final store = _FakeStore()..failReads = true;
      final service = _service(
        store: store,
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed(OwnerConfig.ownerEmail), isTrue);
      expect(
        await service.isAllowed('  SAIM.SUHAIL.5@GMAIL.COM '),
        isTrue,
      );
    });

    test('non-owner is rejected when the list cannot be read (offline)',
        () async {
      final store = _FakeStore()..failReads = true;
      final service = _service(
        store: store,
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed('friend@gmail.com'), isFalse);
    });

    test('non-owner with an entry is allowed; without one is rejected',
        () async {
      final store = _FakeStore();
      final service = _service(
        store: store,
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed('friend@gmail.com'), isFalse);
      await store.writeEntry(
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
        const {
          'email': 'friend@gmail.com',
          'addedAt': '2026-12-10T00:00:00.000Z',
          'addedBy': 'saim.suhail.5@gmail.com',
        },
      );
      expect(await service.isAllowed('friend@gmail.com'), isTrue);
      expect(await service.isAllowed('Friend@Gmail.com'), isTrue);
    });

    test('cached copy allows a verified account offline; unknown stays out',
        () async {
      final store = _FakeStore()..failReads = true;
      final cache = _FakeCache()
        ..emails = {'friend@gmail.com'};
      final service = _service(
        store: store,
        cache: cache,
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed('friend@gmail.com'), isTrue);
      expect(await service.isAllowed('stranger@gmail.com'), isFalse);
    });

    test('a live "no entry" answer removes the account from the cache',
        () async {
      final store = _FakeStore();
      final cache = _FakeCache()..emails = {'friend@gmail.com'};
      final service = _service(
        store: store,
        cache: cache,
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed('friend@gmail.com'), isFalse);
      expect(cache.emails, isNot(contains('friend@gmail.com')));
    });

    test('null or blank email is rejected', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(await service.isAllowed(null), isFalse);
      expect(await service.isAllowed('   '), isFalse);
    });
  });

  group('list management — owner only', () {
    test('owner can add; adding the same email twice is one entry',
        () async {
      final store = _FakeStore();
      final service = _service(
        store: store,
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.addAdmin('Friend@Gmail.com');
      await service.addAdmin('  friend@gmail.com ');
      expect(store.entries.length, 1);
      expect(
        store.entries.keys.single,
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
      );
      final listed = await service.listAll();
      expect(listed.map((a) => a.email), contains('friend@gmail.com'));
      // Owner row is always listed first, even from data alone.
      expect(listed.first.email, OwnerConfig.ownerEmail);
      expect(listed.first.isOwner, isTrue);
    });

    test('adding the owner email is refused', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(
        () => service.addAdmin(OwnerConfig.ownerEmail),
        throwsA(isA<AllowedAdminsException>()),
      );
    });

    test('adding a malformed email is refused', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(
        () => service.addAdmin('not-an-email'),
        throwsA(isA<AllowedAdminsException>()),
      );
    });

    test('owner can remove; the account is then rejected', () async {
      final store = _FakeStore();
      final service = _service(
        store: store,
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.addAdmin('friend@gmail.com');
      expect(await service.isAllowed('friend@gmail.com'), isTrue);
      await service.removeAdmin('friend@gmail.com');
      expect(store.entries, isEmpty);
      expect(await service.isAllowed('friend@gmail.com'), isFalse);
    });

    test('removing the owner is refused', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(
        () => service.removeAdmin(OwnerConfig.ownerEmail),
        throwsA(isA<AllowedAdminsException>()),
      );
      expect(
        () => service.removeAdmin(' SAIM.SUHAIL.5@GMAIL.COM '),
        throwsA(isA<AllowedAdminsException>()),
      );
    });

    test('a non-owner cannot add, remove, or list', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: 'friend@gmail.com',
      );
      expect(
        () => service.addAdmin('other@gmail.com'),
        throwsA(isA<AllowedAdminsException>()),
      );
      expect(
        () => service.removeAdmin('other@gmail.com'),
        throwsA(isA<AllowedAdminsException>()),
      );
      expect(
        () => service.listAll(),
        throwsA(isA<AllowedAdminsException>()),
      );
    });

    test('listAll shows the owner even when the node is empty', () async {
      final service = _service(
        store: _FakeStore(),
        cache: _FakeCache(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      final listed = await service.listAll();
      expect(listed.length, 1);
      expect(listed.single.email, OwnerConfig.ownerEmail);
      expect(listed.single.isOwner, isTrue);
    });
  });
}
