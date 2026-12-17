import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/features/settings/screens/settings_screen.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/admin_password_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Settings → All Transactions (v2.7.73): the Transactions screen
/// existed with no navigation reaching it. The Settings "Data"
/// entry must open it.
///
/// The Settings screen is a long ListView: children below the fold
/// are not materialised until scrolled into view, so the entry must
/// be scrolled to before it can be tapped.
class _FakeFirebaseService implements FirebaseService {
  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  List<Sale>? get cachedSales => const [];

  // Setup checklist (v2.7.210) reads the cached lists in build.
  @override
  List<Product>? get cachedProducts => const [];

  @override
  List<CustomerModel>? get cachedCustomers => const [];

  @override
  List<VendorModel>? get cachedVendors => const [];

  @override
  Stream<List<Sale>> getSalesStream() => Stream.value(const []);
}

class _FakeAdminPasswordService implements AdminPasswordService {
  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<bool> hasPassword() async => false;

  @override
  Future<void> setPassword(String password) async {}

  @override
  Future<bool> verify(String password) async => false;

  @override
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {}

  @override
  Future<void> clearPassword() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Secure storage has no platform implementation in tests; the
    // settings load path (backup flags, backup status, password
    // check) must read "nothing stored" instead of throwing.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (MethodCall call) async => null,
    );
  });

  testWidgets('Settings Data entry opens All Transactions', (tester) async {
    // Providers must wrap MaterialApp, not sit inside `home:`: a
    // pushed route is built by the Navigator above `home`, so a
    // provider below it is invisible to the pushed screen.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<FirebaseService>.value(value: _FakeFirebaseService()),
          Provider<AdminPasswordService>.value(
            value: _FakeAdminPasswordService(),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('All Transactions'),
      200,
    );
    await tester.tap(find.text('All Transactions'));
    await tester.pumpAndSettle();

    expect(find.byType(TransactionsScreen), findsOneWidget);
    expect(find.text('All Transactions'), findsOneWidget);
  });
}
