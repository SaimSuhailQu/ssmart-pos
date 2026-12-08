import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

void main() {
  group('khataEntryRecordedAt', () {
    test('created_at wins over a backdated timestamp', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'created_at': '2026-12-03T10:00:00',
        'sync_id': 'khata_1764842400000_12',
      });
      expect(at, DateTime(2026, 12, 3, 10));
    });

    test('falls back to the epoch in a Money entry key', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'sync_id': 'khata_1764842400000_12',
      });
      expect(at, DateTime.fromMillisecondsSinceEpoch(1764842400000));
    });

    test('falls back to the trailing epoch in a sale-linked key', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'id': 'khata_sale_1764842400000_1764842405000',
      });
      expect(at, DateTime.fromMillisecondsSinceEpoch(1764842405000));
    });

    test('falls back to timestamp for legacy and desktop keys', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'sync_id': 'khata_42',
      });
      expect(at, DateTime(2026, 12, 1, 12));
    });

    test('malformed created_at falls through to the key', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'created_at': 'not-a-date',
        'sync_id': 'khata_1764842400000_12',
      });
      expect(at, DateTime.fromMillisecondsSinceEpoch(1764842400000));
    });

    test('implausible key epoch falls through to timestamp', () {
      final at = khataEntryRecordedAt({
        'timestamp': '2026-12-01T12:00:00',
        'sync_id': 'khata_123_45',
      });
      expect(at, DateTime(2026, 12, 1, 12));
    });

    test('returns null when nothing parses', () {
      expect(khataEntryRecordedAt({'sync_id': 'khata_42'}), isNull);
    });

    test('entryKey parameter is used when the map carries no key', () {
      final at = khataEntryRecordedAt(
        {'timestamp': '2026-12-01T12:00:00'},
        entryKey: 'khata_1764842400000_7',
      );
      expect(at, DateTime.fromMillisecondsSinceEpoch(1764842400000));
    });
  });

  group('validateGeneralKhataLine', () {
    test('valid line passes', () {
      expect(
        validateGeneralKhataLine(name: 'Atta', quantity: 2, rate: 150),
        isNull,
      );
    });

    test('zero rate is allowed (free item)', () {
      expect(
        validateGeneralKhataLine(name: 'Bag', quantity: 1, rate: 0),
        isNull,
      );
    });

    test('blank name is refused', () {
      expect(
        validateGeneralKhataLine(name: '   ', quantity: 1, rate: 100),
        isNotNull,
      );
    });

    test('zero quantity is refused', () {
      expect(
        validateGeneralKhataLine(name: 'Atta', quantity: 0, rate: 100),
        isNotNull,
      );
    });

    test('negative quantity is refused', () {
      expect(
        validateGeneralKhataLine(name: 'Atta', quantity: -1, rate: 100),
        isNotNull,
      );
    });

    test('negative rate is refused', () {
      expect(
        validateGeneralKhataLine(name: 'Atta', quantity: 1, rate: -5),
        isNotNull,
      );
    });
  });

  group('backdated entries count on the chosen day', () {
    List<CashFlowEvent> eventsFor({
      required Sale sale,
      required KhataCashEntry khata,
    }) {
      return buildCashFlowEvents(
        sales: [sale],
        expenses: const [],
        orders: const [],
        khata: [khata],
        customerNames: const {'7': 'Test Customer'},
        adjustments: const [],
      );
    }

    test('backdated sale and khata entry land on the picked day', () {
      final sale = Sale(
        id: '1764842400000',
        subtotal: 500,
        discount: 0,
        tax: 0,
        total: 500,
        paymentMethod: 'Cash',
        amountTendered: 500,
        changeGiven: 0,
        timestamp: '2026-12-02T12:00:00',
      );
      final khata = KhataCashEntry(
        customerId: '7',
        key: 'khata_1764842400000_1',
        type: 'PAYMENT',
        amount: 300,
        paymentMethod: 'Cash',
        timestamp: '2026-12-02T12:00:00',
      );
      final events = eventsFor(sale: sale, khata: khata);
      expect(events.map((e) => e.day), everyElement(DateTime(2026, 12, 2)));

      final dec2 = summarizeDailyCash(DateTime(2026, 12, 2), events);
      expect(dec2.cashSales, 500);
      // The entry is older Wasool (no same-day flag): it still lands
      // on its timestamp day — in the previous-cash leg (v2.7.113).
      expect(dec2.khataReceived, 0);
      expect(dec2.khataReceivedOlder, 300);

      // The same events contribute nothing to Dec 3.
      final dec3 = summarizeDailyCash(DateTime(2026, 12, 3), events);
      expect(dec3.cashSales, 0);
      expect(dec3.khataReceived, 0);
    });

    test('backdated khata loan counts on the picked day', () {
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: [
          KhataCashEntry(
            customerId: '7',
            key: 'khata_1764842400000_1',
            type: 'LOAN',
            amount: 1000,
            paymentMethod: 'Cash',
            timestamp: '2026-12-01T12:00:00',
          ),
        ],
        customerNames: const {'7': 'Test Customer'},
        adjustments: const [],
      );
      final dec1 = summarizeDailyCash(DateTime(2026, 12, 1), events);
      expect(dec1.khataLoans, 1000);
    });
  });

  group('general sale lines', () {
    test('productId 0 line survives a sync round-trip', () {
      final item = SaleItem(
        productId: 0,
        productName: 'Loose Atta',
        productBarcode: null,
        productCategory: 'General',
        quantity: 2,
        price: 150,
      );
      final restored = SaleItem.fromJson(item.toJson());
      expect(restored.productId, 0);
      expect(restored.productName, 'Loose Atta');
      expect(restored.quantity, 2);
      expect(restored.price, 150);
      expect(restored.total, 300);
    });

    test('mixed catalog + general lines total correctly', () {
      final items = [
        SaleItem(
          productId: 5,
          productName: 'Sugar 1kg',
          productBarcode: '123',
          productCategory: 'Grocery',
          quantity: 1,
          price: 200,
        ),
        SaleItem(
          productId: 0,
          productName: 'Loose Atta',
          productBarcode: null,
          productCategory: 'General',
          quantity: 2,
          price: 150,
        ),
      ];
      final total = items.fold(0.0, (s, i) => s + i.total);
      expect(total, 500);
    });
  });
}
