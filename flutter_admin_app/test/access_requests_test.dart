import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/dashboard_screen.dart';
import 'package:ssmart_pos_admin/features/settings/screens/allowed_accounts_screen.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';
import 'package:ssmart_pos_admin/widgets/access_request_screens.dart';

/// In-memory request node with controllable streams, so the gate's
/// live status transitions (approve / deny while waiting) can be
/// tested without Firebase.
class _FakeRequestsStore implements AccessRequestsStore {
  final Map<String, Map<String, dynamic>> entries = {};
  int writeCount = 0;
  bool failWrites = false;
  bool failReads = false;

  final _allController = StreamController<Map<String, dynamic>?>.broadcast();
  final Map<String, StreamController<Map<String, dynamic>?>>
      _entryControllers = {};

  StreamController<Map<String, dynamic>?> _entryController(String key) =>
      _entryControllers.putIfAbsent(
        key,
        () => StreamController<Map<String, dynamic>?>.broadcast(),
      );

  void _emit(String key) {
    _allController.add(
      entries.isEmpty ? null : Map<String, dynamic>.from(entries),
    );
    _entryController(key).add(entries[key]);
  }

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
    if (failWrites) throw Exception('permission-denied');
    writeCount++;
    entries[key] = Map<String, dynamic>.from(value);
    _emit(key);
  }

  @override
  Future<void> deleteEntry(String key) async {
    entries.remove(key);
    _emit(key);
  }

  @override
  Stream<Map<String, dynamic>?> watchAll() async* {
    yield entries.isEmpty ? null : Map<String, dynamic>.from(entries);
    yield* _allController.stream;
  }

  @override
  Stream<Map<String, dynamic>?> watchEntry(String key) async* {
    yield entries[key];
    yield* _entryController(key).stream;
  }
}

class _FakeLocal implements AccessRequestLocalState {
  final Set<String> denied = {};
  final Set<String> unsent = {};

  @override
  Future<bool> wasDenied(String email) async => denied.contains(
        OwnerConfig.normalizeAdminEmail(email),
      );

  @override
  Future<void> markDenied(String email) async {
    denied.add(OwnerConfig.normalizeAdminEmail(email));
  }

  @override
  Future<void> clearDenied(String email) async {
    denied.remove(OwnerConfig.normalizeAdminEmail(email));
  }

  @override
  Future<bool> hasUnsentRequest(String email) async => unsent.contains(
        OwnerConfig.normalizeAdminEmail(email),
      );

  @override
  Future<void> markUnsent(String email) async {
    unsent.add(OwnerConfig.normalizeAdminEmail(email));
  }

  @override
  Future<void> clearUnsent(String email) async {
    unsent.remove(OwnerConfig.normalizeAdminEmail(email));
  }
}

/// Minimal allowlist store/cache so the service under test can be
/// built with the real [AllowedAdminsService].
class _FakeAdminsStore implements AllowedAdminsStore {
  final Map<String, Map<String, dynamic>> entries = {};

  @override
  Future<Map<String, dynamic>?> readEntry(String key) async => entries[key];

  @override
  Future<Map<String, dynamic>?> readAll() async =>
      Map<String, dynamic>.from(entries);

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

class _FakeAdminsCache implements AllowedAdminsCache {
  Set<String>? emails;

  @override
  Future<Set<String>?> readAllowedEmails() async => emails;

  @override
  Future<void> writeAllowedEmails(Set<String> value) async {
    emails = Set<String>.from(value);
  }
}

AccessRequestsService _service({
  required _FakeRequestsStore store,
  required _FakeLocal local,
  required _FakeAdminsStore adminsStore,
  String? currentUserEmail,
}) {
  final allowedAdmins = AllowedAdminsService(
    store: adminsStore,
    cache: _FakeAdminsCache(),
    currentUserEmail: () => currentUserEmail,
  );
  return AccessRequestsService(
    store: store,
    local: local,
    allowedAdmins: allowedAdmins,
    currentUserEmail: () => currentUserEmail,
  );
}

void main() {
  group('requestAccess — one request per email', () {
    test('records exactly once; a re-sign-in is a no-op', () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      final first = await service.requestAccess('Friend@Gmail.com');
      expect(first.status, AccessRequestStatus.pending);
      expect(first.sent, isTrue);
      final second = await service.requestAccess('friend@gmail.com');
      expect(second.status, AccessRequestStatus.pending);
      expect(store.writeCount, 1);
      expect(store.entries.length, 1);
      expect(
        store.entries.keys.single,
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
      );
      final stored = store.entries.values.single;
      expect(stored['email'], 'friend@gmail.com');
      expect(stored['requestedAt'], isA<String>());
    });

    test('owner and allowed accounts never write a request', () async {
      final store = _FakeRequestsStore();
      final adminsStore = _FakeAdminsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: adminsStore,
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      final owner = await service.requestAccess(OwnerConfig.ownerEmail);
      expect(owner.status, AccessRequestStatus.allowed);
      expect(store.writeCount, 0);
      await adminsStore.writeEntry(
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
        const {
          'email': 'friend@gmail.com',
          'addedAt': '2026-12-10T00:00:00.000Z',
          'addedBy': 'saim.suhail.5@gmail.com',
        },
      );
      final allowed = await service.requestAccess('friend@gmail.com');
      expect(allowed.status, AccessRequestStatus.allowed);
      expect(store.writeCount, 0);
    });

    test('a failed write stays pending (unsent) and retries once', () async {
      final store = _FakeRequestsStore()..failWrites = true;
      final local = _FakeLocal();
      final service = _service(
        store: store,
        local: local,
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      final outcome = await service.requestAccess('friend@gmail.com');
      expect(outcome.status, AccessRequestStatus.pending);
      expect(outcome.sent, isFalse);
      // The status stays waiting — the account is NOT flipped to
      // "not approved" by a request the owner never saw.
      expect(
        await service.checkStatus('friend@gmail.com'),
        AccessRequestStatus.pending,
      );
      expect(await service.hasUnsentRequest('friend@gmail.com'), isTrue);
      store.failWrites = false;
      final retry = await service.requestAccess('friend@gmail.com');
      expect(retry.status, AccessRequestStatus.pending);
      expect(retry.sent, isTrue);
      expect(store.writeCount, 1);
      expect(await service.hasUnsentRequest('friend@gmail.com'), isFalse);
    });
  });

  group('approve / deny', () {
    test('approve moves the email to allowed_admins and clears the request',
        () async {
      final store = _FakeRequestsStore();
      final adminsStore = _FakeAdminsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: adminsStore,
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      expect(store.entries.length, 1);
      await service.approve('friend@gmail.com');
      expect(store.entries, isEmpty);
      expect(
        adminsStore.entries.keys.single,
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
      );
      expect(
        await service.checkStatus('friend@gmail.com'),
        AccessRequestStatus.allowed,
      );
    });

    test('deny clears the request; the account is then not approved',
        () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await service.deny('friend@gmail.com');
      expect(store.entries, isEmpty);
      expect(
        await service.checkStatus('friend@gmail.com'),
        AccessRequestStatus.denied,
      );
    });

    test('deny never touches the allowlist', () async {
      final store = _FakeRequestsStore();
      final adminsStore = _FakeAdminsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: adminsStore,
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      // Owner added the account by hand while a request was pending.
      await adminsStore.writeEntry(
        OwnerConfig.encodeAdminEmailKey('friend@gmail.com'),
        const {
          'email': 'friend@gmail.com',
          'addedAt': '2026-12-10T00:00:00.000Z',
          'addedBy': 'saim.suhail.5@gmail.com',
        },
      );
      await service.requestAccess('friend@gmail.com');
      await service.deny('friend@gmail.com');
      expect(store.entries, isEmpty);
      expect(adminsStore.entries.length, 1);
      expect(
        await service.checkStatus('friend@gmail.com'),
        AccessRequestStatus.allowed,
      );
    });

    test('listPending returns oldest first', () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await store.writeEntry(
        OwnerConfig.encodeAdminEmailKey('late@gmail.com'),
        const {
          'email': 'late@gmail.com',
          'requestedAt': '2026-12-12T10:00:00.000Z',
        },
      );
      await store.writeEntry(
        OwnerConfig.encodeAdminEmailKey('early@gmail.com'),
        const {
          'email': 'early@gmail.com',
          'requestedAt': '2026-12-12T09:00:00.000Z',
        },
      );
      final listed = await service.listPending();
      expect(
        listed.map((r) => r.email),
        ['early@gmail.com', 'late@gmail.com'],
      );
    });

    test('a non-owner cannot list, watch, approve, or deny', () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: 'friend@gmail.com',
      );
      expect(
        () => service.listPending(),
        throwsA(isA<AccessRequestException>()),
      );
      expect(
        () => service.watchPending(),
        throwsA(isA<AccessRequestException>()),
      );
      expect(
        () => service.approve('other@gmail.com'),
        throwsA(isA<AccessRequestException>()),
      );
      expect(
        () => service.deny('other@gmail.com'),
        throwsA(isA<AccessRequestException>()),
      );
    });
  });

  group('status — checkStatus / watchStatus', () {
    test('denied after a denial; signing in again does not re-request',
        () async {
      final store = _FakeRequestsStore();
      final local = _FakeLocal();
      final service = _service(
        store: store,
        local: local,
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await service.deny('friend@gmail.com');
      // The gate's re-check observes the denial and remembers it.
      expect(
        await service.checkStatus('friend@gmail.com'),
        AccessRequestStatus.denied,
      );
      final again = await service.requestAccess('friend@gmail.com');
      expect(again.status, AccessRequestStatus.denied);
      expect(store.writeCount, 1);
      // "Request access again" is the only way back in.
      final forced =
          await service.requestAccess('friend@gmail.com', force: true);
      expect(forced.status, AccessRequestStatus.pending);
      expect(forced.sent, isTrue);
      expect(store.writeCount, 2);
    });

    test('watchStatus flips pending -> allowed when the owner approves',
        () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      // Collect events and wait for the initial pending emission
      // BEFORE the owner acts: approving in the same microtask as
      // subscribing would let the approval land first, and the stream
      // would (correctly) never emit pending.
      final events = <AccessRequestStatus>[];
      final pendingSeen = Completer<void>();
      final allowedSeen = Completer<void>();
      final sub = service.watchStatus('friend@gmail.com').listen((status) {
        events.add(status);
        if (status == AccessRequestStatus.pending &&
            !pendingSeen.isCompleted) {
          pendingSeen.complete();
        }
        if (status == AccessRequestStatus.allowed &&
            !allowedSeen.isCompleted) {
          allowedSeen.complete();
        }
      });
      await pendingSeen.future;
      await service.approve('friend@gmail.com');
      await allowedSeen.future.timeout(const Duration(seconds: 5));
      expect(events, [
        AccessRequestStatus.pending,
        AccessRequestStatus.allowed,
      ]);
      await sub.cancel();
    });

    test('watchStatus flips pending -> denied when the owner denies',
        () async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      final events = <AccessRequestStatus>[];
      final pendingSeen = Completer<void>();
      final deniedSeen = Completer<void>();
      final sub = service.watchStatus('friend@gmail.com').listen((status) {
        events.add(status);
        if (status == AccessRequestStatus.pending &&
            !pendingSeen.isCompleted) {
          pendingSeen.complete();
        }
        if (status == AccessRequestStatus.denied &&
            !deniedSeen.isCompleted) {
          deniedSeen.complete();
        }
      });
      await pendingSeen.future;
      await service.deny('friend@gmail.com');
      await deniedSeen.future.timeout(const Duration(seconds: 5));
      expect(events, [
        AccessRequestStatus.pending,
        AccessRequestStatus.denied,
      ]);
      await sub.cancel();
    });

    test('owner is allowed; null or blank email is denied', () async {
      final service = _service(
        store: _FakeRequestsStore(),
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      expect(
        await service.checkStatus(OwnerConfig.ownerEmail),
        AccessRequestStatus.allowed,
      );
      expect(
        await service.checkStatus(null),
        AccessRequestStatus.denied,
      );
      expect(
        await service.checkStatus('   '),
        AccessRequestStatus.denied,
      );
    });
  });

  group('requester screens — waiting, no shop data', () {
    testWidgets('waiting screen shows the request and no shop data',
        (tester) async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      var signedOut = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WaitingForApprovalScreen(
              email: 'friend@gmail.com',
              requests: service,
              onSignOut: () async {
                signedOut = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(find.textContaining('friend@gmail.com'), findsOneWidget);
      expect(find.text('Check again'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      // No shop UI mounts for a requester.
      expect(find.byType(DashboardScreen), findsNothing);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(signedOut, isTrue);
    });

    testWidgets('waiting screen offers a retry when the request never sent',
        (tester) async {
      final store = _FakeRequestsStore()..failWrites = true;
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WaitingForApprovalScreen(
              email: 'friend@gmail.com',
              requests: service,
              onSignOut: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be sent yet'), findsOneWidget);
      store.failWrites = false;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(store.writeCount, 1);
      expect(find.textContaining('could not be sent yet'), findsNothing);
    });

    testWidgets('not-approved screen offers asking again and signing out',
        (tester) async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      var signedOut = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotApprovedScreen(
              email: 'friend@gmail.com',
              requests: service,
              onSignOut: () async {
                signedOut = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Not approved'), findsOneWidget);
      expect(find.textContaining('friend@gmail.com'), findsOneWidget);
      expect(find.text('Request access again'), findsOneWidget);
      expect(find.byType(DashboardScreen), findsNothing);
      await tester.tap(find.text('Request access again'));
      await tester.pumpAndSettle();
      expect(store.entries.length, 1);
      expect(find.textContaining('Request sent'), findsOneWidget);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(signedOut, isTrue);
    });
  });

  group('pending section — owner only', () {
    testWidgets('hidden from non-owners', (tester) async {
      final service = _service(
        store: _FakeRequestsStore(),
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingAccessRequestsSection(
              requests: service,
              isOwner: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for approval'), findsNothing);
      expect(find.text('friend@gmail.com'), findsNothing);
    });

    testWidgets('owner sees the request with Approve and Deny',
        (tester) async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingAccessRequestsSection(
              requests: service,
              isOwner: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(find.text('friend@gmail.com'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Deny'), findsOneWidget);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(store.entries, isEmpty);
      expect(find.text('friend@gmail.com'), findsNothing);
      expect(find.textContaining('can now sign in'), findsOneWidget);
    });

    testWidgets('owner can deny from the section', (tester) async {
      final store = _FakeRequestsStore();
      final service = _service(
        store: store,
        local: _FakeLocal(),
        adminsStore: _FakeAdminsStore(),
        currentUserEmail: OwnerConfig.ownerEmail,
      );
      await service.requestAccess('friend@gmail.com');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingAccessRequestsSection(
              requests: service,
              isOwner: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Deny'));
      await tester.pumpAndSettle();
      expect(find.text('Deny this request?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Deny'));
      await tester.pumpAndSettle();
      expect(store.entries, isEmpty);
      expect(find.text('friend@gmail.com'), findsNothing);
    });
  });
}
