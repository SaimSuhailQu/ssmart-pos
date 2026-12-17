import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_record_locate.dart';

/// v2.7.207: vendor bill/payment edit-delete locate reads server
/// truth via REST. The 2026-12-17 Laal screenshot: Undo on a payment
/// the server held answered "that entry is no longer on this
/// purchase order" because the SDK `get()` locate read an
/// empty/stale copy. These tests pin the REST contract with a fake
/// reader: present-on-server is found, genuine absence is proven,
/// unreadable is unknown, and a refused write after a present
/// locate never reads as absence.
void main() {
  const path = 'purchase_orders';
  const paymentId = 1797491421424;

  Map<String, dynamic> laalPo() => {
        'id': 14,
        'vendor_name': 'Laal Traders',
        'total_cost': 23800,
        'paid_amount': 26810,
        'order_entries': [
          {'id': 1797437249315, 'amount': 3010},
          {'id': 1797359829184, 'amount': 20790},
        ],
        'payments': [
          {'id': 1797437269182, 'amount': 3010},
          {'id': paymentId, 'amount': 3010},
          {'id': 1797359844834, 'amount': 20790},
        ],
      };

  RestJsonReader reader(Map<String, dynamic> nodes) {
    return (String p, {Duration timeout = const Duration(seconds: 3)}) async {
      if (!nodes.containsKey(p)) return (ok: true, value: null);
      final value = nodes[p];
      if (value == 'UNREADABLE') return (ok: false, value: null);
      return (ok: true, value: value);
    };
  }

  group('locateVendorRecordOnServer', () {
    test('finds the payment on the direct node (Laal PO 14)', () async {
      final located = await locateVendorRecordOnServer(
        readJson: reader({'$path/14': laalPo()}),
        purchaseOrdersPath: path,
        poId: '14',
        listField: 'payments',
        recordId: paymentId,
        notFoundKind: 'Payment record',
      );
      expect(located.poKey, '14');
      expect(located.record['amount'], 3010);
    });

    test(
        'empty direct copy does not declare absence — collection scan '
        'finds the holding node', () async {
      // The SDK-cache failure shape: addressed node reads as an
      // empty shell while the collection scan holds the record.
      // The direct re-read in this fixture still serves the shell,
      // so the honest outcome is disagreement — never absence.
      await expectLater(
        locateVendorRecordOnServer(
          readJson: reader({
            '$path/14': {
              'id': 14,
              'vendor_name': 'Laal Traders',
              'payments': [],
            },
            path: {'14': laalPo()},
          }),
          purchaseOrdersPath: path,
          poId: '14',
          listField: 'payments',
          recordId: paymentId,
          notFoundKind: 'Payment record',
        ),
        throwsA(isA<VendorRecordTransactionRefusedException>()),
      );
    });

    test('poId as id field resolves to the real child key via scan',
        () async {
      final po = laalPo();
      final located = await locateVendorRecordOnServer(
        readJson: reader({
          path: {'pushKeyAbc': po},
          '$path/pushKeyAbc': po,
        }),
        purchaseOrdersPath: path,
        poId: '14',
        listField: 'payments',
        recordId: paymentId,
        notFoundKind: 'Payment record',
      );
      expect(located.poKey, 'pushKeyAbc');
    });

    test('genuinely absent on REST: not-found with counts', () async {
      final po = laalPo();
      (po['payments'] as List).removeWhere((r) => r['id'] == paymentId);
      await expectLater(
        locateVendorRecordOnServer(
          readJson: reader({'$path/14': po, path: {'14': po}}),
          purchaseOrdersPath: path,
          poId: '14',
          listField: 'payments',
          recordId: paymentId,
          notFoundKind: 'Payment record',
        ),
        throwsA(
          isA<VendorRecordNotFoundException>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('server-confirmed absent'),
              contains('looked for $paymentId among 2 records, 2 with IDs'),
            ),
          ),
        ),
      );
    });

    test('unreadable server is presence-unknown, never absent', () async {
      await expectLater(
        locateVendorRecordOnServer(
          readJson: reader({'$path/14': 'UNREADABLE', path: 'UNREADABLE'}),
          purchaseOrdersPath: path,
          poId: '14',
          listField: 'payments',
          recordId: paymentId,
          notFoundKind: 'Payment record',
        ),
        throwsA(isA<VendorRecordLocateUnreadableException>()),
      );
    });

    test('bill locate uses order_entries', () async {
      final located = await locateVendorRecordOnServer(
        readJson: reader({'$path/14': laalPo()}),
        purchaseOrdersPath: path,
        poId: '14',
        listField: 'order_entries',
        recordId: 1797437249315,
        notFoundKind: 'Order entry record',
      );
      expect(located.record['amount'], 3010);
    });
  });

  group('verifyVendorRecordDeletedOnServer', () {
    test('payment gone and paid recomputed: landed', () async {
      final po = laalPo();
      (po['payments'] as List).removeWhere((r) => r['id'] == paymentId);
      po['paid_amount'] = 23800;
      final result = await verifyVendorRecordDeletedOnServer(
        readJson: reader({'$path/14': po}),
        purchaseOrdersPath: path,
        poKey: '14',
        listField: 'payments',
        recordId: paymentId,
        expectedPaid: 23800,
      );
      expect(result.outcome, VendorDeleteVerifyOutcome.landed);
    });

    test('payment still present: notLanded', () async {
      final result = await verifyVendorRecordDeletedOnServer(
        readJson: reader({'$path/14': laalPo()}),
        purchaseOrdersPath: path,
        poKey: '14',
        listField: 'payments',
        recordId: paymentId,
        expectedPaid: 23800,
      );
      expect(result.outcome, VendorDeleteVerifyOutcome.notLanded);
    });

    test('payment gone but paid_amount stale: notLanded', () async {
      final po = laalPo();
      (po['payments'] as List).removeWhere((r) => r['id'] == paymentId);
      // paid_amount left at 26810 — half-applied write.
      final result = await verifyVendorRecordDeletedOnServer(
        readJson: reader({'$path/14': po}),
        purchaseOrdersPath: path,
        poKey: '14',
        listField: 'payments',
        recordId: paymentId,
        expectedPaid: 23800,
      );
      expect(result.outcome, VendorDeleteVerifyOutcome.notLanded);
    });

    test('bill gone and billed recomputed: landed', () async {
      final po = laalPo();
      (po['order_entries'] as List)
          .removeWhere((r) => r['id'] == 1797437249315);
      po['total_cost'] = 20790;
      final result = await verifyVendorRecordDeletedOnServer(
        readJson: reader({'$path/14': po}),
        purchaseOrdersPath: path,
        poKey: '14',
        listField: 'order_entries',
        recordId: 1797437249315,
        expectedBilled: 20790,
      );
      expect(result.outcome, VendorDeleteVerifyOutcome.landed);
    });

    test('unreadable verify is unknown, never landed', () async {
      final result = await verifyVendorRecordDeletedOnServer(
        readJson: reader({'$path/14': 'UNREADABLE'}),
        purchaseOrdersPath: path,
        poKey: '14',
        listField: 'payments',
        recordId: paymentId,
      );
      expect(result.outcome, VendorDeleteVerifyOutcome.unknown);
    });
  });

  group('failure wording', () {
    test('transaction abort after REST-present is not absence, counts kept',
        () {
      final message = vendorRecordActionFailureMessage(
        action: 'delete this payment',
        error: VendorRecordTransactionRefusedException(
          kind: 'Payment record',
          poId: '14',
          detail: '(looked for $paymentId among 8 records, 8 with IDs)',
        ),
      );
      expect(message, contains('server still holds that entry'));
      expect(message, contains('looked for $paymentId among 8 records'));
      expect(message, isNot(contains('no longer on this purchase order')));
    });

    test('genuine absence keeps counts in the dialog', () {
      final message = vendorRecordActionFailureMessage(
        action: 'delete this payment',
        error: VendorRecordNotFoundException(
          kind: 'Payment record',
          poId: '14',
          detail: '(looked for $paymentId among 8 records, 8 with IDs)',
        ),
      );
      expect(message, contains('no longer on this purchase order'));
      expect(message, contains('looked for $paymentId among 8 records'));
    });

    test('presence unknown says nothing was changed', () {
      final message = vendorRecordActionFailureMessage(
        action: 'delete this bill',
        error: VendorRecordLocateUnreadableException(poId: '14'),
      );
      expect(message, contains('nothing was changed'));
      expect(message, isNot(contains('no longer')));
    });
  });
}
