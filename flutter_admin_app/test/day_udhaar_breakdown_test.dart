import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

Sale _sale({
  required String id,
  required double total,
  required String timestamp,
  String? customerId,
  String? customerName,
  String paymentMethod = 'Khata (Udhaar)',
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerId: customerId,
    customerName: customerName,
  );
}

KhataCashEntry _entry({
  required String key,
  required double amount,
  required String timestamp,
  String customerId = 'c1',
  String type = 'LOAN',
  String paymentMethod = 'Cash',
  dynamic saleId,
  String quickName = '',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
    saleId: saleId,
    quickName: quickName,
  );
}

void main() {
  group('dayUdhaarBreakdown', () {
    test('Dec 4 regression: 13 credit sales itemise to exactly 14,750', () {
      final sales = <Sale>[];
      final khata = <KhataCashEntry>[];
      // 5 sales with stored sale ids (desktop / POS-bill marker).
      for (var i = 0; i < 5; i++) {
        final id = 's-pos-$i';
        sales.add(
          _sale(
            id: id,
            total: 1000,
            timestamp: '2026-12-04T1${i}:00:00',
            customerId: 'c1',
            customerName: 'Jamshed Mamu',
          ),
        );
        khata.add(
          _entry(
            key: 'k-pos-$i',
            amount: 1000,
            timestamp: '2026-12-04T1${i}:05:00',
            saleId: id,
          ),
        );
      }
      // 4 sales via the phone Items-mode key prefix (no sale id).
      for (var i = 0; i < 4; i++) {
        final id = 's-items-$i';
        sales.add(
          _sale(
            id: id,
            total: 1500,
            timestamp: '2026-12-04T0${i + 1}:00:00',
            customerId: 'c2',
            customerName: 'Falak Naz',
          ),
        );
        khata.add(
          _entry(
            key: 'khata_sale_${id}_176488000000$i',
            amount: 1500,
            timestamp: '2026-12-04T0${i + 1}:05:00',
            customerId: 'c2',
          ),
        );
      }
      // 3 sales marked by the 'Khata Bill #…' method.
      for (var i = 0; i < 3; i++) {
        final id = 's-bill-$i';
        sales.add(
          _sale(
            id: id,
            total: 1000,
            timestamp: '2026-12-04T1${i + 5}:30:00',
            customerId: 'c3',
            customerName: 'Hashir',
          ),
        );
        khata.add(
          _entry(
            key: 'k-bill-$i',
            amount: 1000,
            timestamp: '2026-12-04T1${i + 5}:35:00',
            customerId: 'c3',
            paymentMethod: 'Khata Bill #$id',
          ),
        );
      }
      // 1 credit sale with NO khata entry at all: unmatched leg.
      sales.add(
        _sale(
          id: 's-leg',
          total: 750,
          timestamp: '2026-12-04T20:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        ),
      );
      // Excluded by construction: a direct money loan and a wasool.
      khata.add(
        _entry(
          key: 'loan-direct',
          amount: 500,
          timestamp: '2026-12-04T12:00:00',
          paymentMethod: 'Credit / Loan',
        ),
      );
      khata.add(
        _entry(
          key: 'wasool-1',
          amount: 12900,
          timestamp: '2026-12-04T13:00:00',
          type: 'PAYMENT',
        ),
      );

      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 4),
        sales: sales,
        khata: khata,
      );

      expect(breakdown.total, 14750);
      expect(
        saleLinkedUdhaarForDay(
          day: DateTime(2026, 12, 4),
          sales: sales,
          khata: khata,
        ),
        14750,
      );
      // Rows sum EXACTLY to the header total: the list and the
      // figure are one computation, not two.
      expect(breakdown.entries.length, 13);
      expect(
        breakdown.entries.fold<double>(0, (sum, e) => sum + e.amount),
        breakdown.total,
      );
      expect(
        breakdown.entries
            .where((e) => e.source == 'POS bill')
            .length,
        5,
      );
      expect(
        breakdown.entries
            .where((e) => e.source == 'Items-mode entry')
            .length,
        4,
      );
      expect(
        breakdown.entries.where((e) => e.source == 'Khata bill').length,
        3,
      );
      expect(
        breakdown.entries
            .where((e) => e.source == 'Bill, no khata entry')
            .length,
        1,
      );
      expect(
        breakdown.entries.any((e) => e.entryKey == 'loan-direct'),
        isFalse,
      );
      expect(
        breakdown.entries.any((e) => e.entryKey == 'wasool-1'),
        isFalse,
      );
      // Chronological order regardless of input order.
      final times = breakdown.entries.map((e) => e.timestamp).toList();
      final sorted = [...times]..sort();
      expect(times, orderedEquals(sorted));
    });

    test('mixed day: linked + smart-matched + unmatched leg, loan out', () {
      final sales = [
        _sale(
          id: 'a',
          total: 5000,
          timestamp: '2026-12-03T10:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        ),
        _sale(
          id: 'b',
          total: 3000,
          timestamp: '2026-12-03T11:00:00',
          customerId: 'c2',
          customerName: 'Falak Naz',
        ),
        _sale(
          id: 'c',
          total: 1750,
          timestamp: '2026-12-03T12:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        ),
      ];
      final khata = [
        // Directly linked by sale id.
        _entry(
          key: 'k-a',
          amount: 5000,
          timestamp: '2026-12-03T10:05:00',
          saleId: 'a',
        ),
        // Invisible class: no link, moves no cash/online — matched
        // to sale B by customer + day + amount (smart dedup).
        _entry(
          key: 'plain-key',
          amount: 3000,
          timestamp: '2026-12-03T11:05:00',
          customerId: 'c2',
          paymentMethod: 'Khata (Udhaar)',
        ),
        // Direct money loan, same amount as sale C on purpose: must
        // NEVER be reclassified, and must not appear.
        _entry(
          key: 'loan-c',
          amount: 1750,
          timestamp: '2026-12-03T12:05:00',
          paymentMethod: 'Credit / Loan',
        ),
      ];

      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 3),
        sales: sales,
        khata: khata,
      );

      // 5000 + 3000 + the 1750 unmatched leg. The loan is absent,
      // and sale C's leg counts once even though the loan matches
      // its amount: the loan never consumes the sale.
      expect(breakdown.total, 9750);
      expect(breakdown.entries.length, 3);
      expect(
        breakdown.entries
            .where(
              (e) => e.kind == UdhaarBreakdownKind.unmatchedSaleLeg,
            )
            .single
            .amount,
        1750,
      );
      expect(
        breakdown.entries.any((e) => e.entryKey == 'loan-c'),
        isFalse,
      );
    });

    test('empty day has no entries and a zero total', () {
      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 4),
        sales: const [],
        khata: const [],
      );
      expect(breakdown.total, 0);
      expect(breakdown.isEmpty, isTrue);
    });

    test('entries from other days are excluded', () {
      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 4),
        sales: [
          _sale(
            id: 'y',
            total: 2000,
            timestamp: '2026-12-03T10:00:00',
            customerId: 'c1',
          ),
        ],
        khata: [
          _entry(
            key: 'k-y',
            amount: 2000,
            timestamp: '2026-12-03T10:05:00',
            saleId: 'y',
          ),
        ],
      );
      expect(breakdown.total, 0);
      expect(breakdown.entries, isEmpty);
    });
  });
}
