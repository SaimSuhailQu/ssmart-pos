import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/features/settings/widgets/admin_password_dialogs.dart';
import 'package:ssmart_pos_admin/services/admin_password_service.dart';

/// v2.7.206: a secure-storage failure must never make Undo/Edit a
/// dead tap ("Undo doesnt do anything", 2026-12-17). hasPassword()
/// read the Keychain with no try/catch, so a platform throw escaped
/// the tap handler uncaught — no prompt, no error, nothing written.
AdminPasswordService _throwingReadService() => AdminPasswordService(
      readValue: (_) async => throw Exception('keychain refused'),
      writeValue: (_, __) async {},
      deleteValue: (_) async {},
    );

AdminPasswordService _memoryService(Map<String, String> store) =>
    AdminPasswordService(
      readValue: (key) async => store[key],
      writeValue: (key, value) async => store[key] = value,
      deleteValue: (key) async => store.remove(key),
    );

void main() {
  group('admin password storage failures (v2.7.206)', () {
    test('read throw: hasPassword throws typed, never reports unset',
        () async {
      expect(
        _throwingReadService().hasPassword(),
        throwsA(isA<AdminPasswordStorageException>()),
      );
    });

    test('read throw: verify throws typed, never reports wrong password',
        () async {
      expect(
        _throwingReadService().verify('shop1234'),
        throwsA(isA<AdminPasswordStorageException>()),
      );
    });

    test('write throw: setPassword throws typed', () async {
      final service = AdminPasswordService(
        readValue: (_) async => null,
        writeValue: (_, __) async => throw Exception('keychain refused'),
        deleteValue: (_) async {},
      );
      expect(
        service.setPassword('shop1234'),
        throwsA(isA<AdminPasswordStorageException>()),
      );
    });

    test('delete throw: clearPassword throws typed', () async {
      final service = AdminPasswordService(
        readValue: (_) async => null,
        writeValue: (_, __) async {},
        deleteValue: (_) async => throw Exception('keychain refused'),
      );
      expect(
        service.clearPassword(),
        throwsA(isA<AdminPasswordStorageException>()),
      );
    });

    test('normal storage: set, has, verify, clear round-trip', () async {
      final store = <String, String>{};
      final service = _memoryService(store);
      expect(await service.hasPassword(), isFalse);
      await service.setPassword('shop1234');
      expect(await service.hasPassword(), isTrue);
      expect(await service.verify('shop1234'), isTrue);
      expect(await service.verify('shop1235'), isFalse);
      // Only hash + salt are stored, never the password itself.
      expect(store.values, isNot(contains('shop1234')));
      await service.clearPassword();
      expect(await service.hasPassword(), isFalse);
    });
  });

  group('admin password gate widget (v2.7.206)', () {
    Future<bool?> pumpGate(
      WidgetTester tester,
      AdminPasswordService service, {
      required bool isOldRecord,
    }) async {
      bool? result;
      await tester.pumpWidget(
        Provider<AdminPasswordService>.value(
          value: service,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await AdminPasswordGate.requireAdminPassword(
                      context,
                      isOldRecord: isOldRecord,
                      actionLabel: 'Delete this payment.',
                    );
                  },
                  child: const Text('Undo'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets(
        'storage read throws: visible error dialog, action refused, '
        'no uncaught throw', (tester) async {
      bool? result;
      await tester.pumpWidget(
        Provider<AdminPasswordService>.value(
          value: _throwingReadService(),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await AdminPasswordGate.requireAdminPassword(
                      context,
                      isOldRecord: true,
                      actionLabel: 'Delete this payment.',
                    );
                  },
                  child: const Text('Undo'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      // The tap is NOT dead: a plain-words dialog is on screen with a
      // working next step, and the setup sheet did NOT open (a read
      // failure must never let anyone replace the password).
      expect(find.text('Admin password unavailable'), findsOneWidget);
      expect(
        find.textContaining('nothing was changed'),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Set admin password'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('young record: gate passes with no prompt at all',
        (tester) async {
      final result = await pumpGate(
        tester,
        _throwingReadService(),
        isOldRecord: false,
      );
      expect(result, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no password set: setup sheet saves and gate passes',
        (tester) async {
      final store = <String, String>{};
      final service = _memoryService(store);
      bool? result;
      await tester.pumpWidget(
        Provider<AdminPasswordService>.value(
          value: service,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await AdminPasswordGate.requireAdminPassword(
                      context,
                      isOldRecord: true,
                      actionLabel: 'Delete this payment.',
                    );
                  },
                  child: const Text('Undo'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Set admin password'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'shop1234');
      await tester.enterText(find.byType(TextField).at(1), 'shop1234');
      await tester.tap(find.text('Save password'));
      await tester.pumpAndSettle();

      expect(result, isTrue);
      expect(await service.hasPassword(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'password set: wrong password refuses in-sheet, correct passes',
        (tester) async {
      final store = <String, String>{};
      final service = _memoryService(store);
      await service.setPassword('shop1234');
      bool? result;
      await tester.pumpWidget(
        Provider<AdminPasswordService>.value(
          value: service,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await AdminPasswordGate.requireAdminPassword(
                      context,
                      isOldRecord: true,
                      actionLabel: 'Delete this payment.',
                    );
                  },
                  child: const Text('Undo'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Admin password needed'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'wrong123');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Wrong password'), findsOneWidget);
      expect(result, isNull);

      await tester.enterText(find.byType(TextField).first, 'shop1234');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
