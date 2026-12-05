import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// "Move to Khata" sheet flow (v2.7.73): the details sheet offers
/// the action only for cash sales; picking a customer and confirming
/// calls the service once with the sale id and the picked customer,
/// and the sheet closes with a confirmation message.
class _FakeFirebaseService implements FirebaseService {
  _FakeFirebaseService({required this.customers});

  final List<CustomerModel> customers;
  final List<({String saleId, String customerId})> moves = [];

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<CustomerModel>> getCustomersStream() =>
      Stream.value(customers);

  @override
  List<CustomerModel>? get cachedCustomers => customers;

  @override
  Future<String> moveSaleToKhata({
    required String saleId,
    required String customerId,
    String? customerName,
    String? customerPhone,
  }) async {
    moves.add((saleId: saleId, customerId: customerId));
    return 'khata_sale_${saleId}_1';
  }
}

Sale _sale({String method = 'Cash', String? customerId, String? customerName}) {
  return Sale(
    id: 's1',
    subtotal: 300,
    tax: 0,
    discount: 0,
    total: 300,
    paymentMethod: method,
    amountTendered: 300,
    changeGiven: 0,
    timestamp: '2026-12-05T12:00:00',
    customerId: customerId,
    customerName: customerName,
    items: [
      SaleItem(
        productId: 7,
        productName: 'National Mixed Picle 400g',
        productBarcode: null,
        quantity: 1,
        price: 300,
      ),
    ],
    payments: [PaymentDetail(method: method, amount: 300)],
  );
}

CustomerModel _customer() => CustomerModel(
      id: '42',
      name: 'Test Customer',
      phone: '03001234567',
      email: '',
      points: 0,
      balance: 0,
    );

Future<void> _pumpDetails(
  WidgetTester tester,
  _FakeFirebaseService service,
  Sale sale,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Provider<FirebaseService>.value(
        value: service,
        child: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () => TransactionsScreen.showDetails(ctx, sale),
              child: const Text('open details'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open details'));
  await tester.pumpAndSettle();
  expect(find.text('Transaction Details'), findsOneWidget);
}

void main() {
  testWidgets('Move to Khata picks the sale customer and confirms once',
      (tester) async {
    final service = _FakeFirebaseService(customers: [_customer()]);
    await _pumpDetails(
      tester,
      service,
      _sale(customerId: '42', customerName: 'Test Customer'),
    );

    // The sale's own customer is preselected in the picker.
    await tester.tap(find.text('Move to Khata'));
    await tester.pumpAndSettle();
    expect(find.text('Pick customer for Khata'), findsOneWidget);
    expect(find.text('Use Test Customer'), findsOneWidget);

    await tester.tap(find.text('Use Test Customer'));
    await tester.pumpAndSettle();
    expect(find.text('Move this sale to Khata?'), findsOneWidget);
    expect(
      find.textContaining('To: Khata (Udhaar) for Test Customer'),
      findsOneWidget,
    );

    await tester
        .tap(find.widgetWithText(ElevatedButton, 'Move to Khata'));
    await tester.pumpAndSettle();

    expect(service.moves, hasLength(1));
    expect(service.moves.single.saleId, 's1');
    expect(service.moves.single.customerId, '42');
    expect(find.text('Transaction Details'), findsNothing);
    expect(
      find.textContaining('moved to Khata for Test Customer'),
      findsOneWidget,
    );
  });

  testWidgets('a second customer can be picked instead of the recorded one',
      (tester) async {
    final other = CustomerModel(
      id: '77',
      name: 'Other Customer',
      phone: '',
      email: '',
      points: 0,
      balance: 0,
    );
    final service =
        _FakeFirebaseService(customers: [_customer(), other]);
    await _pumpDetails(tester, service, _sale());

    await tester.tap(find.text('Move to Khata'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other Customer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Other Customer'));
    await tester.pumpAndSettle();
    await tester
        .tap(find.widgetWithText(ElevatedButton, 'Move to Khata'));
    await tester.pumpAndSettle();

    expect(service.moves, hasLength(1));
    expect(service.moves.single.customerId, '77');
  });

  testWidgets('no Move to Khata button on a sale already on Khata',
      (tester) async {
    final service = _FakeFirebaseService(customers: [_customer()]);
    await _pumpDetails(
      tester,
      service,
      _sale(method: 'Khata (Udhaar)'),
    );
    expect(find.text('Move to Khata'), findsNothing);
    expect(find.text('Delete This Transaction'), findsOneWidget);
  });
}
