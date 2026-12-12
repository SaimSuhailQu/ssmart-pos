/// Word-based sales entry (v2.7.122, step 4 of the deep-AI
/// program): a spoken sale writes through the existing
/// [processMobileSale] path — idempotency, stock, khata ledger —
/// exactly as a manual checkout writes. The executor's guards
/// (ambiguous item, no method, no items) refuse before any write,
/// and a ledger failure is reported, never swallowed.
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/commands/command_execution.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

class _FakeFirebaseService implements FirebaseService {
  // ignore: no_such_method_forbidden
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  ({
    Sale sale,
    String? khataError,
    bool khataPending,
    PendingWrite? khataPendingItem,
  })? nextResult;
  String? nextKhataError;
  Map<String, dynamic>? lastSaleCall;
  int saleCalls = 0;

  @override
  Future<
      ({
        Sale sale,
        String? khataError,
        bool khataPending,
        PendingWrite? khataPendingItem,
      })> processMobileSale({
    required List<SaleItem> items,
    required double subtotal,
    required double discount,
    required double tax,
    required double total,
    required String paymentMethod,
    required double amountTendered,
    required double changeGiven,
    String? cashierName,
    String? customerId,
    String? customerName,
    String? customerPhone,
    String? khataNotes,
    DateTime? entryDate,
    String? clientTxId,
  }) async {
    saleCalls++;
    lastSaleCall = {
      'items': items,
      'subtotal': subtotal,
      'discount': discount,
      'tax': tax,
      'total': total,
      'paymentMethod': paymentMethod,
      'amountTendered': amountTendered,
      'changeGiven': changeGiven,
      'customerId': customerId,
      'customerName': customerName,
      'entryDate': entryDate,
      'clientTxId': clientTxId,
    };
    final sale = Sale(
      id: 's1',
      subtotal: subtotal,
      discount: discount,
      tax: tax,
      total: total,
      paymentMethod: paymentMethod,
      amountTendered: amountTendered,
      changeGiven: changeGiven,
      timestamp: DateTime.now().toIso8601String(),
      customerId: customerId,
      customerName: customerName,
      items: items,
      clientTxId: clientTxId,
    );
    return (
      sale: sale,
      khataError: nextKhataError,
      khataPending: false,
      khataPendingItem: null,
    );
  }
}

Future<bool> _execute(
  _FakeFirebaseService svc,
  ParsedCommand parsed,
) {
  final now = DateTime.now();
  return executeParsedCommand(
    svc: svc,
    parsed: parsed,
    cashSource: CashSource.today,
    paymentMethod: parsed.method ?? 'Cash',
    vendorMethod: parsed.method ?? 'Cash',
    expenseMethod: parsed.method ?? 'Cash',
    entryDate: DateTime(now.year, now.month, now.day),
    rawText: 'sold 2 atta for 500 cash',
    confirmPile: ({required double amount, required double pile}) async =>
        true,
  );
}

void main() {
  const products = [
    ProductEntry(1, 'Atta', 600, 20),
    ProductEntry(2, 'Atta 5kg', 650, 15),
    ProductEntry(3, 'Lays Classic', 50, 100),
    ProductEntry(4, 'Lays Masala', 50, 80),
  ];
  const customers = [NameEntry('c1', 'Jamshad Mamu')];
  final parser = CommandParser();

  test('a clear spoken sale writes exactly that sale, with stock lines',
      () async {
    final svc = _FakeFirebaseService();
    final parsed = parser.parse(
      'sold 2 atta for 500 cash',
      customers: customers,
      products: products,
    );
    expect(parsed.confident, true);
    final ok = await _execute(svc, parsed);
    expect(ok, true);
    expect(svc.saleCalls, 1);
    final call = svc.lastSaleCall!;
    expect(call['total'], 500);
    expect(call['paymentMethod'], 'Cash');
    expect(call['amountTendered'], 500);
    expect(call['changeGiven'], 0);
    expect(call['discount'], 0);
    expect(call['tax'], 0);
    final items = call['items'] as List<SaleItem>;
    expect(items, hasLength(1));
    expect(items.first.productId, 1);
    expect(items.first.productName, 'Atta');
    expect(items.first.quantity, 2);
    expect(items.first.price, 250);
  });

  test('a khata sale passes the customer and tenders nothing', () async {
    final svc = _FakeFirebaseService();
    final parsed = parser.parse(
      'sold 2 atta udhaar to jamshad 500',
      customers: customers,
      products: products,
    );
    expect(parsed.method, 'Khata (Udhaar)');
    final ok = await _execute(svc, parsed);
    expect(ok, true);
    expect(svc.saleCalls, 1);
    final call = svc.lastSaleCall!;
    expect(call['customerId'], 'c1');
    expect(call['customerName'], 'Jamshad Mamu');
    expect(call['amountTendered'], 0);
  });

  test('the checkout-attempt id is carried through', () async {
    final svc = _FakeFirebaseService();
    final parsed = parser.parse(
      'sold 2 atta for 500 cash',
      customers: customers,
      products: products,
    );
    final withId = parsed.copyWith(clientTxId: 'tx-123');
    final ok = await _execute(svc, withId);
    expect(ok, true);
    expect(svc.lastSaleCall!['clientTxId'], 'tx-123');
  });

  test('an ambiguous item is refused before any write', () async {
    final svc = _FakeFirebaseService();
    final parsed = parser.parse(
      'sold 3 lays 150',
      customers: customers,
      products: products,
    );
    expect(parsed.saleItems.first.ambiguous, true);
    await expectLater(
      () => _execute(svc, parsed),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'message',
        contains('Pick which item you mean'),
      )),
    );
    expect(svc.saleCalls, 0);
  });

  test('a sale with no method is refused before any write', () async {
    final svc = _FakeFirebaseService();
    final parsed = parser.parse(
      'sold 2 atta 500',
      customers: customers,
      products: products,
    );
    expect(parsed.method, isNull);
    await expectLater(
      () => _execute(svc, parsed),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'message',
        contains('Pick Cash or Online'),
      )),
    );
    expect(svc.saleCalls, 0);
  });

  test('a sale with no items is refused before any write', () async {
    final svc = _FakeFirebaseService();
    const parsed = ParsedCommand(
      action: CommandAction.sale,
      amount: 500,
      preview: 'Sell 2 × Atta for Rs 500',
      confident: true,
      method: 'Cash',
    );
    await expectLater(
      () => _execute(svc, parsed),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'message',
        contains('Nothing to sell'),
      )),
    );
    expect(svc.saleCalls, 0);
  });

  test('a ledger failure is reported, never swallowed', () async {
    final svc = _FakeFirebaseService()
      ..nextKhataError = 'No customer was picked';
    final parsed = parser.parse(
      'sold 2 atta udhaar to jamshad 500',
      customers: customers,
      products: products,
    );
    await expectLater(
      () => _execute(svc, parsed),
      throwsA(isA<Exception>().having(
        (e) => e.toString(),
        'message',
        contains('Sale recorded, but the Khata entry failed'),
      )),
    );
    // The sale itself landed — only the ledger entry failed.
    expect(svc.saleCalls, 1);
  });
}
