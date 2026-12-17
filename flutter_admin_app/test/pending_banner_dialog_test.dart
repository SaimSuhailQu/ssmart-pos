/// Pending banner decision path (v2.7.205): the stuck Laal Traders
/// bill — duplicate-held, counted in totals, banner tap only
/// retried the flush that always skips a held item, so Send anyway
/// / Discard were unreachable ("Cant do anythung", "Nothing works",
/// 2026-12-17). Banner tap now opens the decision dialog (one
/// item) or a chooser (several), and both decisions work.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

class _FakeFirebaseService implements FirebaseService {
  final List<PendingWrite> outbox = [];
  final List<String> discarded = [];
  final List<String> sentAnyway = [];
  int flushCalls = 0;

  @override
  List<PendingWrite> get pendingOutbox =>
      List<PendingWrite>.unmodifiable(outbox);

  @override
  void discardPending(String key) {
    discarded.add(key);
    outbox.removeWhere((p) => p.key == key);
  }

  @override
  Future<({int sent, int stillPending})> sendPendingAnyway(
      String key) async {
    sentAnyway.add(key);
    outbox.removeWhere((p) => p.key == key);
    return (sent: 1, stillPending: outbox.length);
  }

  @override
  Future<({int sent, int stillPending})> retryPending(String key) async {
    outbox.removeWhere((p) => p.key == key);
    return (sent: 1, stillPending: outbox.length);
  }

  @override
  Future<({int sent, int stillPending})> flushOutbox(
      {String? onlyKey}) async {
    flushCalls++;
    return (sent: 0, stillPending: outbox.length);
  }

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PendingWrite _heldBill({
  String key = 'vendor_bill_1797491000000',
  double amount = 3010,
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.vendorBill,
      customerId: '',
      customerName: 'Laal Traders',
      amount: amount,
      type: 'BILL',
      timestampIso: '2026-12-16T12:00:00.000',
      createdAtMs: 1000,
      duplicateSuspected: true,
      duplicateDetail: 'Rs 3010 bill already recorded on PO #14 '
          '(16 Dec 2026).',
      payload: {'poId': '14', 'entryId': 1797491000000, 'poLabel': 'PO #14'},
    );

Future<void> _pumpBanner(
  WidgetTester tester,
  _FakeFirebaseService svc,
  List<PendingWrite> items,
) async {
  await tester.pumpWidget(
    Provider<FirebaseService>.value(
      value: svc,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showPendingBannerAction(context, items),
              child: const Text('pending banner'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('pending banner'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'single duplicate-held vendor bill: banner tap opens the '
      'decision dialog, Discard removes it', (tester) async {
    final svc = _FakeFirebaseService();
    final item = _heldBill();
    svc.outbox.add(item);

    await _pumpBanner(tester, svc, [item]);

    expect(find.text('Possible duplicate'), findsOneWidget);
    expect(find.text('Send anyway'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();

    expect(svc.discarded, [item.key]);
    expect(svc.outbox, isEmpty);
    expect(find.textContaining('discarded'), findsOneWidget);
  });

  testWidgets(
      'single duplicate-held vendor bill: Send anyway sends with '
      'the original key and confirms', (tester) async {
    final svc = _FakeFirebaseService();
    final item = _heldBill();
    svc.outbox.add(item);

    await _pumpBanner(tester, svc, [item]);
    await tester.tap(find.text('Send anyway'));
    await tester.pumpAndSettle();

    expect(svc.sentAnyway, [item.key]);
    expect(svc.outbox, isEmpty);
    expect(find.textContaining('confirmed on the server'),
        findsOneWidget);
  });

  testWidgets('several pending items: banner tap opens a chooser, '
      'picking one opens its dialog', (tester) async {
    final svc = _FakeFirebaseService();
    final bill = _heldBill();
    final payment = PendingWrite(
      key: 'vendor_payment_9',
      kind: PendingWriteKind.vendorPayment,
      customerId: '',
      customerName: 'Laal Traders',
      amount: 3010,
      type: 'PAYMENT',
      timestampIso: '2026-12-16T12:00:00.000',
      createdAtMs: 1001,
      payload: {'poId': '14', 'paymentId': 9, 'poLabel': 'PO #14'},
    );
    svc.outbox.addAll([bill, payment]);

    await _pumpBanner(tester, svc, [bill, payment]);

    expect(find.text('Pending entries'), findsOneWidget);
    expect(find.textContaining('vendor bill'), findsOneWidget);
    expect(find.textContaining('vendor payment'), findsOneWidget);
    expect(find.text('Possible duplicate'), findsOneWidget);

    await tester.tap(find.textContaining('vendor bill'));
    await tester.pumpAndSettle();

    expect(find.text('Send anyway'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
  });

  testWidgets('chooser Retry all flushes without a decision',
      (tester) async {
    final svc = _FakeFirebaseService();
    final a = _heldBill();
    final b = _heldBill(key: 'vendor_bill_2', amount: 500);
    svc.outbox.addAll([a, b]);

    await _pumpBanner(tester, svc, [a, b]);
    await tester.tap(find.text('Retry all now'));
    await tester.pumpAndSettle();

    expect(svc.flushCalls, 1);
    // Held items remain, and the snackbar says why — not the
    // connection.
    expect(find.textContaining('possible duplicate'), findsOneWidget);
    expect(find.textContaining('back online'), findsNothing);
  });
}
