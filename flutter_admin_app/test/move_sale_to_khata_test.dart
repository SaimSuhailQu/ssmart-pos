import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// "Move to Khata" (v2.7.73): a cash sale the payment-sheet retry bug
/// saved as Cash must move to Khata without changing the day total or
/// the stock — the record is re-bucketed and the linked ledger entry
/// is created, exactly as a fresh Khata checkout would have.

Sale _cashSale({
  required String id,
  double total = 300,
  String customerId = '42',
  String customerName = 'Test Customer',
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: 'Cash',
    amountTendered: total,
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
        price: total,
      ),
    ],
    payments: [PaymentDetail(method: 'Cash', amount: total)],
  );
}

KhataCashEntry _linkedEntry({
  required String saleId,
  String customerId = '42',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: 'khata_sale_${saleId}_1796450000000',
    type: 'LOAN',
    amount: 300,
    paymentMethod: 'Khata Bill #$saleId',
    timestamp: '2026-12-05T12:00:00',
  );
}

void main() {
  group('Sale.withKhataMethod', () {
    test('re-buckets method and first leg, preserves everything else', () {
      final sale = _cashSale(id: 's1');
      final moved = sale.withKhataMethod();

      expect(moved.paymentMethod, 'Khata (Udhaar)');
      expect(moved.payments, hasLength(1));
      expect(moved.payments!.first.method, 'Khata (Udhaar)');
      expect(moved.payments!.first.amount, 300);
      expect(moved.id, 's1');
      expect(moved.total, 300);
      expect(moved.timestamp, '2026-12-05T12:00:00');
      expect(moved.customerId, '42');
      expect(moved.customerName, 'Test Customer');
      expect(moved.items, hasLength(1));
      expect(moved.items!.first.productName, 'National Mixed Picle 400g');
      // The original is untouched: the correction never rewrites history.
      expect(sale.paymentMethod, 'Cash');
      expect(sale.payments!.first.method, 'Cash');
    });

    test('a sale with no payment legs gains exactly one khata leg', () {
      final sale = Sale(
        id: 's2',
        subtotal: 300,
        tax: 0,
        discount: 0,
        total: 300,
        paymentMethod: 'Cash',
        amountTendered: 300,
        changeGiven: 0,
        timestamp: '2026-12-05T12:00:00',
      );
      final moved = sale.withKhataMethod();
      expect(moved.payments, hasLength(1));
      expect(moved.payments!.first.method, 'Khata (Udhaar)');
      expect(moved.payments!.first.amount, 300);
    });

    test('later legs of a split payment are left exactly as recorded', () {
      final sale = _cashSale(id: 's3').copyWithPaymentsForTest([
        PaymentDetail(method: 'Cash', amount: 200),
        PaymentDetail(method: 'Bank Transfer', amount: 100),
      ]);
      final moved = sale.withKhataMethod();
      expect(moved.payments, hasLength(2));
      expect(moved.payments![0].method, 'Khata (Udhaar)');
      expect(moved.payments![0].amount, 200);
      expect(moved.payments![1].method, 'Bank Transfer');
      expect(moved.payments![1].amount, 100);
    });
  });

  group('bucketing effect', () {
    test('cash drops to zero and udhaar picks the entry up; total unchanged', () {
      final sale = _cashSale(id: 's4');
      final day = DateTime(2026, 12, 5);

      expect(cashFromSale(sale), 300);
      expect(
        saleLinkedUdhaarForDay(day: day, sales: [sale], khata: const []),
        0,
      );

      final moved = sale.withKhataMethod();
      final entry = _linkedEntry(saleId: 's4');
      expect(cashFromSale(moved), 0);
      expect(onlineFromSale(moved), 0);
      expect(
        saleLinkedUdhaarForDay(day: day, sales: [moved], khata: [entry]),
        300,
      );
      // Day total before (300 cash) == day total after (300 udhaar).
      expect(
        cashFromSale(sale) +
            saleLinkedUdhaarForDay(day: day, sales: [sale], khata: const []),
        cashFromSale(moved) +
            saleLinkedUdhaarForDay(day: day, sales: [moved], khata: [entry]),
      );
    });

    test('two different sales with their own entries count once each', () {
      final first = _cashSale(id: 's5').withKhataMethod();
      final second = _cashSale(id: 's6').withKhataMethod();
      final day = DateTime(2026, 12, 5);
      expect(
        saleLinkedUdhaarForDay(
          day: day,
          sales: [first, second],
          khata: [
            _linkedEntry(saleId: 's5'),
            _linkedEntry(saleId: 's6'),
          ],
        ),
        600,
      );
    });

    test('a wasool entry with a sale key is never udhaar', () {
      final moved = _cashSale(id: 's5').withKhataMethod();
      final wasool = KhataCashEntry(
        customerId: '42',
        key: 'khata_sale_s5_1796450000000',
        type: 'PAYMENT',
        amount: 300,
        paymentMethod: 'Khata Bill #s5',
        timestamp: '2026-12-05T12:00:00',
      );
      expect(
        saleLinkedUdhaarForDay(
          day: DateTime(2026, 12, 5),
          sales: [moved],
          khata: [wasool],
        ),
        // The 300 counts exactly once: the wasool row is not itself
        // udhaar, and the matcher pairs it with the sale instead of
        // adding a second leg for the same goods.
        300,
      );
    });
  });

  group('khataSaleEntryJson', () {
    test('matches the processMobileSale step-3 shape exactly', () {
      final json = FirebaseService.khataSaleEntryJson(
        entryKey: 'khata_sale_s6_1796450000000',
        saleId: 's6',
        customerId: '42',
        amount: 300,
        notes: 'Mobile POS Checkout: 1x National Mixed Picle 400g',
        timestamp: '2026-12-05T12:00:00',
        createdAt: '2026-12-05T13:00:00.000',
        customerName: 'Test Customer',
      );
      expect(json['id'], 'khata_sale_s6_1796450000000');
      expect(json['sync_id'], 'khata_sale_s6_1796450000000');
      expect(json['customer_id'], 42);
      expect(json['type'], 'LOAN');
      expect(json['amount'], 300);
      expect(json['payment_method'], 'Khata Bill #s6');
      expect(
        json['notes'],
        'Mobile POS Checkout: 1x National Mixed Picle 400g',
      );
      expect(json['timestamp'], '2026-12-05T12:00:00');
      expect(json['created_at'], '2026-12-05T13:00:00.000');
      expect(json.containsKey('quick'), isFalse);
      expect(json.containsKey('quick_name'), isFalse);
    });

    test('quick ledgers carry the typed name; string customer ids pass through', () {
      final quickKey = 'quick_abcdef0123456789';
      final json = FirebaseService.khataSaleEntryJson(
        entryKey: 'khata_sale_s7_1',
        saleId: 's7',
        customerId: quickKey,
        amount: 150,
        notes: 'Mobile POS Checkout',
        timestamp: '2026-12-05T12:00:00',
        createdAt: '2026-12-05T13:00:00.000',
        customerName: 'Babu Rao',
      );
      expect(json['quick'], isTrue);
      expect(json['quick_name'], 'Babu Rao');
      expect(json['customer_id'], quickKey);
    });

    test('entry timestamp is the sale timestamp, so it counts on the sale day', () {
      final sale = _cashSale(id: 's8');
      final json = FirebaseService.khataSaleEntryJson(
        entryKey: 'khata_sale_s8_1',
        saleId: 's8',
        customerId: '42',
        amount: sale.total,
        notes: 'Mobile POS Checkout',
        timestamp: sale.timestamp,
        createdAt: '2026-12-05T13:00:00.000',
      );
      expect(json['timestamp'], sale.timestamp);
    });
  });

  group('hasLinkedKhataEntry', () {
    test('matches the khata_sale_ key prefix', () {
      expect(
        FirebaseService.hasLinkedKhataEntry({
          'khata_sale_s9_1796450000000': {'amount': 300},
        }, 's9'),
        isTrue,
      );
      expect(
        FirebaseService.hasLinkedKhataEntry({
          'khata_sale_s10_1796450000000': {'amount': 300},
        }, 's9'),
        isFalse,
      );
    });

    test('matches the Khata Bill marker even under a plain key', () {
      expect(
        FirebaseService.hasLinkedKhataEntry({
          'plainkey': {'payment_method': 'Khata Bill #s9', 'amount': 300},
        }, 's9'),
        isTrue,
      );
      expect(
        FirebaseService.hasLinkedKhataEntry({
          'plainkey': {'payment_method': 'Khata Bill #other', 'amount': 300},
        }, 's9'),
        isFalse,
      );
    });

    test('ignores wasool, empty and non-map snapshots', () {
      expect(FirebaseService.hasLinkedKhataEntry({}, 's9'), isFalse);
      expect(FirebaseService.hasLinkedKhataEntry(null, 's9'), isFalse);
      expect(FirebaseService.hasLinkedKhataEntry('nope', 's9'), isFalse);
      expect(
        FirebaseService.hasLinkedKhataEntry({
          'k1': {'payment_method': 'Cash', 'amount': 300},
        }, 's9'),
        isFalse,
      );
    });
  });

  group('linkedKhataEntryKey', () {
    test('returns the khata_sale_ key for the sale', () {
      expect(
        FirebaseService.linkedKhataEntryKey({
          'khata_1': {'type': 'LOAN', 'amount': 100},
          'khata_sale_s9_1796450000000': {'amount': 300},
        }, 's9'),
        'khata_sale_s9_1796450000000',
      );
      expect(
        FirebaseService.linkedKhataEntryKey({
          'khata_sale_s10_1796450000000': {'amount': 300},
        }, 's9'),
        isNull,
      );
    });

    test('returns the plain key carrying the Khata Bill marker', () {
      expect(
        FirebaseService.linkedKhataEntryKey({
          'plainkey': {'payment_method': 'Khata Bill #s9', 'amount': 300},
        }, 's9'),
        'plainkey',
      );
      expect(
        FirebaseService.linkedKhataEntryKey({
          'plainkey': {'payment_method': 'Khata Bill #other', 'amount': 300},
        }, 's9'),
        isNull,
      );
    });

    test('returns null for empty and non-map snapshots', () {
      expect(FirebaseService.linkedKhataEntryKey({}, 's9'), isNull);
      expect(FirebaseService.linkedKhataEntryKey(null, 's9'), isNull);
      expect(FirebaseService.linkedKhataEntryKey('nope', 's9'), isNull);
    });
  });
}

extension on Sale {
  /// Test-only leg replacement: rebuilds the sale with the given legs.
  Sale copyWithPaymentsForTest(List<PaymentDetail> legs) {
    return Sale(
      id: id,
      subtotal: subtotal,
      tax: tax,
      discount: discount,
      total: total,
      paymentMethod: paymentMethod,
      amountTendered: amountTendered,
      changeGiven: changeGiven,
      timestamp: timestamp,
      storeBranch: storeBranch,
      userId: userId,
      userName: userName,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      items: items,
      payments: legs,
      clientTxId: clientTxId,
    );
  }
}
