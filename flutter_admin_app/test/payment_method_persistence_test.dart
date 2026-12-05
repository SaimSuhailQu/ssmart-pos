import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Payment-sheet method persistence (v2.7.73): the method picked in
/// the payment sheet must survive the sheet being closed and
/// reopened for the same cart. Regression for the 2026-12-05 retry
/// bug: the method was a local of [_openPaymentModal], so a reopened
/// sheet silently reset to Cash while the picked Khata customer
/// survived — a Rs. 300 Khata sale saved as Cash with no ledger entry.
class _FakeFirebaseService implements FirebaseService {
  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<Product>> getProductsStream() => Stream.value([
        Product(
          id: 7,
          name: 'National Mixed Picle 400g',
          barcode: '111',
          price: 300,
          stock: 5,
          category: 'General',
          costPrice: 200,
        ),
      ]);

  @override
  Stream<List<CustomerModel>> getCustomersStream() => Stream.value(const []);

  @override
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() =>
      Stream.value(const []);

  @override
  List<Product>? get cachedProducts => null;

  @override
  List<CustomerModel>? get cachedCustomers => null;

  @override
  Stream<ConnectionStatus> get connectionStatusStream =>
      Stream.value(ConnectionStatus.online);

  @override
  DateTime? get lastOnlineAt => null;
}

Future<void> _pumpCheckout(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Provider<FirebaseService>.value(
        value: _FakeFirebaseService(),
        child: const MobileCheckoutScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _methodChip(String label) {
  return find.byWidgetPredicate(
    (w) =>
        w is ChoiceChip &&
        w.label is Text &&
        (w.label as Text).data == label,
  );
}

Future<void> _openPaymentSheet(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ElevatedButton, 'Checkout'));
  await tester.pumpAndSettle();
  expect(find.text('Complete Payment & Checkout'), findsOneWidget);
}

Future<void> _closePaymentSheet(WidgetTester tester) async {
  // The sheet's own X button: the barrier-tap coordinates depend on
  // the sheet height, which fills the small default test surface.
  await tester.tap(find.byIcon(CupertinoIcons.xmark_circle));
  await tester.pumpAndSettle();
  expect(find.text('Complete Payment & Checkout'), findsNothing);
}

/// The sheet header Row ('Complete Payment & Checkout' + X)
/// overflows the narrow default test surface — a pre-existing
/// layout squeeze, not the behaviour under test. A tall surface
/// keeps the header inside the viewport.
void _setTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('picked Khata method survives closing and reopening the sheet',
      (tester) async {
    _setTallSurface(tester);
    await _pumpCheckout(tester);

    // Add the product, then open the payment sheet.
    await tester.tap(find.text('National Mixed Picle 400g'));
    await tester.pumpAndSettle();
    await _openPaymentSheet(tester);

    // Default is Cash; pick Khata.
    expect(
      tester.widget<ChoiceChip>(_methodChip('Cash')).selected,
      isTrue,
    );
    await tester.tap(_methodChip('Khata (Udhaar)'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(_methodChip('Khata (Udhaar)')).selected,
      isTrue,
    );

    // Close without saving (the failed-save path) and reopen: the
    // method must still be Khata, not silently reset to Cash.
    await _closePaymentSheet(tester);
    await _openPaymentSheet(tester);
    expect(
      tester.widget<ChoiceChip>(_methodChip('Khata (Udhaar)')).selected,
      isTrue,
    );
    expect(
      tester.widget<ChoiceChip>(_methodChip('Cash')).selected,
      isFalse,
    );
  });

  testWidgets('a fresh sheet defaults to Cash', (tester) async {
    _setTallSurface(tester);
    await _pumpCheckout(tester);
    await tester.tap(find.text('National Mixed Picle 400g'));
    await tester.pumpAndSettle();
    await _openPaymentSheet(tester);
    expect(
      tester.widget<ChoiceChip>(_methodChip('Cash')).selected,
      isTrue,
    );
  });
}
