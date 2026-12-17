import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/batch_sale_repair.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Batch udhaar counting in sale (v2.7.208): the shopkeeper's
/// 17 Dec batch udhaar (Rs. 3,130) never entered the sale figure
/// (Today Rs. 910 screenshot). Toggle-on lines create a khata
/// bill + sale-linked leg; the one-time repair creates the bill
/// only for already-pasted entries. These pure tests pin the
/// candidate scan, the deterministic idempotency id, the day
/// model counting each amount exactly once on its entry date,
/// and the flush duplicate exclusion for repair bills.
void main() {
  KhataCashEntry batchEntry({
    String key = 'khata_1797500000000_1234',
    String customerId = 'c1',
    double amount = 330,
    String timestamp = '2026-12-17T22:50:00',
    String type = 'LOAN',
    String paymentMethod = 'Khata (Udhaar)',
    String notes = 'Batch khata paste',
    dynamic saleId,
    String quickName = '',
  }) =>
      KhataCashEntry(
        customerId: customerId,
        key: key,
        type: type,
        amount: amount,
        paymentMethod: paymentMethod,
        timestamp: timestamp,
        saleId: saleId,
        quickName: quickName,
        notes: notes,
      );

  Sale batchBill({
    required String entryKey,
    String customerId = 'c1',
    double amount = 330,
    String timestamp = '2026-12-17T22:50:00',
  }) =>
      Sale(
        id: '1797500001000',
        subtotal: amount,
        tax: 0,
        discount: 0,
        total: amount,
        paymentMethod: 'Khata (Udhaar)',
        amountTendered: 0,
        changeGiven: 0,
        timestamp: timestamp,
        customerId: customerId,
        customerName: 'Baba',
        items: [
          SaleItem(
            productId: 0,
            productName: 'General items',
            productCategory: 'General',
            quantity: 1,
            price: amount,
          ),
        ],
        payments: [PaymentDetail(method: 'Khata (Udhaar)', amount: amount)],
        clientTxId: batchSaleClientTxId(entryKey),
      );

  group('candidate scan', () {
    test('finds unbilled batch udhaar, names resolved', () {
      final found = findBatchSaleRepairCandidates(
        entries: [
          batchEntry(),
          batchEntry(
            key: 'khata_1797500001000_55',
            customerId: 'quick_abc',
            amount: 850,
            notes: 'Batch khata paste: 200+20+500+130 eggs unpriced',
            quickName: 'Mamu',
          ),
        ],
        sales: const [],
        namesByCustomerId: const {'c1': 'Baba'},
      );
      expect(found.length, 2);
      expect(found[0].customerName, 'Baba');
      expect(found[1].customerName, 'Mamu');
      expect(found[1].amount, 850);
    });

    test('already-billed entry is done, never listed again', () {
      final entry = batchEntry();
      final found = findBatchSaleRepairCandidates(
        entries: [entry],
        sales: [batchBill(entryKey: entry.key)],
      );
      expect(found, isEmpty);
    });

    test('wasool, cash loans, photo and checkout legs never match', () {
      final found = findBatchSaleRepairCandidates(
        entries: [
          batchEntry(key: 'k1', type: 'PAYMENT', paymentMethod: 'Cash'),
          batchEntry(key: 'k2', paymentMethod: 'Cash'),
          batchEntry(key: 'k3', notes: 'Khata photo entry'),
          batchEntry(key: 'khata_sale_1797_1'),
          batchEntry(key: 'k5', saleId: '1797'),
          batchEntry(key: 'k6', paymentMethod: 'Khata Bill #1797'),
          batchEntry(key: 'k7', amount: 0),
        ],
        sales: const [],
      );
      expect(found, isEmpty);
    });

    test('totals group by entry day, backdated included', () {
      final candidates = findBatchSaleRepairCandidates(
        entries: [
          batchEntry(amount: 330),
          batchEntry(
            key: 'khata_1797400000000_9',
            amount: 4020,
            timestamp: '2026-12-16T12:00:00',
          ),
          batchEntry(
            key: 'khata_1797500002000_9',
            amount: 2800,
            timestamp: '2026-12-17T22:51:00',
          ),
        ],
        sales: const [],
      );
      final totals = batchSaleRepairTotalsByDay(candidates);
      expect(totals['2026-12-17'], 3130);
      expect(totals['2026-12-16'], 4020);
    });
  });

  group('day model counting', () {
    test('toggle-off ledger entry alone counts nothing in sale', () {
      final total = saleLinkedUdhaarForDay(
        day: DateTime(2026, 12, 17),
        sales: const [],
        khata: [batchEntry()],
      );
      expect(total, 0);
    });

    test('repair bill + existing entry counts exactly once', () {
      final entry = batchEntry();
      final total = saleLinkedUdhaarForDay(
        day: DateTime(2026, 12, 17),
        sales: [batchBill(entryKey: entry.key)],
        khata: [entry],
      );
      expect(total, 330);
    });

    test('backdated repair counts on its entry date only', () {
      final entry = batchEntry(
        amount: 4020,
        timestamp: '2026-12-16T12:00:00',
      );
      final bill = batchBill(
        entryKey: entry.key,
        amount: 4020,
        timestamp: '2026-12-16T12:00:00',
      );
      expect(
        saleLinkedUdhaarForDay(
          day: DateTime(2026, 12, 16),
          sales: [bill],
          khata: [entry],
        ),
        4020,
      );
      expect(
        saleLinkedUdhaarForDay(
          day: DateTime(2026, 12, 17),
          sales: [bill],
          khata: [entry],
        ),
        0,
      );
    });

    test('fresh toggle-on bill + sale-linked leg counts once', () {
      final leg = KhataCashEntry(
        customerId: 'c1',
        key: 'khata_sale_1797500001000_1797500002000',
        type: 'LOAN',
        amount: 330,
        paymentMethod: 'Khata Bill #1797500001000',
        timestamp: '2026-12-17T22:50:00',
        notes: 'Mobile POS Checkout: 1x General items — '
            'Batch khata paste',
      );
      final total = saleLinkedUdhaarForDay(
        day: DateTime(2026, 12, 17),
        sales: [batchBill(entryKey: 'khata_1797500000000_1234')],
        khata: [leg],
      );
      expect(total, 330);
    });
  });

  group('pending flush duplicate check', () {
    PendingWrite pendingBill({required bool createLedgerEntry}) =>
        PendingWrite(
          key: batchSaleClientTxId('khata_1797500000000_1234'),
          kind: PendingWriteKind.sale,
          customerId: 'c1',
          customerName: 'Baba',
          amount: 330,
          type: 'LOAN',
          timestampIso: '2026-12-17T22:50:00',
          createdAtMs: 1797500000000,
          payload: {
            'saleId': '1797500001000',
            'paymentMethod': 'Khata (Udhaar)',
            'batchEntryKey': 'khata_1797500000000_1234',
            'createLedgerEntry': createLedgerEntry,
          },
        );

    final serverRows = <Map<String, dynamic>>[
      {
        'key': 'khata_1797500000000_1234',
        'type': 'LOAN',
        'amount': 330,
        'timestamp': '2026-12-17T22:50:00',
        'payment_method': 'Khata (Udhaar)',
        'notes': 'Batch khata paste',
      },
    ];

    test('repair bill is not held as duplicate of its own entry', () {
      expect(
        findPendingFlushDuplicate(
          pendingBill(createLedgerEntry: false),
          serverRows,
        ),
        isNull,
      );
    });

    test('fresh bill still duplicate-checks against the ledger', () {
      expect(
        findPendingFlushDuplicate(
          pendingBill(createLedgerEntry: true),
          serverRows,
        ),
        isNotNull,
      );
    });
  });
}
