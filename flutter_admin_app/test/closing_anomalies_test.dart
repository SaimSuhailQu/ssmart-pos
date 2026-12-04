import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/closing_anomalies.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Closing anomaly checks: below-cost bills, discount spikes, and
/// khata entries with no customer record. Pure function — no I/O, no
/// writes — so these tests pin the rules and the plain-words figures
/// without Firebase.

Sale _sale({
  required String id,
  required double subtotal,
  required double discount,
  required double total,
  String timestamp = '2026-12-04T10:00:00.000',
  List<SaleItem>? items,
}) =>
    Sale(
      id: id,
      subtotal: subtotal,
      tax: 0,
      discount: discount,
      total: total,
      paymentMethod: 'Cash',
      amountTendered: total,
      changeGiven: 0,
      timestamp: timestamp,
      items: items,
    );

KhataCashEntry _entry({
  required String customerId,
  required String type,
  required double amount,
  String timestamp = '2026-12-04T10:00:00.000',
  String quickName = '',
}) =>
    KhataCashEntry(
      customerId: customerId,
      key: 'k-$customerId-$amount',
      type: type,
      amount: amount,
      paymentMethod: 'Cash',
      timestamp: timestamp,
      quickName: quickName,
    );

void main() {
  final day = DateTime(2026, 12, 4);

  List<ClosingAnomaly> run({
    List<Sale> sales = const [],
    Map<int, double> costPrices = const {},
    List<KhataCashEntry> khata = const [],
    Set<String> known = const {},
  }) =>
      closingAnomalies(
        day: day,
        sales: sales,
        costPrices: costPrices,
        khataEntries: khata,
        knownCustomerIds: known,
      );

  group('below-cost bills', () {
    test('flags a bill whose total is under the cost of its goods', () {
      final warnings = run(
        sales: [
          _sale(
            id: '1',
            subtotal: 1000,
            discount: 200,
            total: 800,
            items: [
              SaleItem(
                productId: 1,
                productName: 'Sugar',
                quantity: 2,
                price: 500,
              ),
            ],
          ),
        ],
        costPrices: {1: 600},
      );
      expect(warnings, hasLength(1));
      expect(warnings.single.title, 'A bill sold below cost');
      expect(warnings.single.detail, contains('Bill #1'));
      expect(warnings.single.detail, contains('Rs. 800'));
      expect(warnings.single.detail, contains('Rs. 1,200'));
    });

    test('no warning at or above cost', () {
      final warnings = run(
        sales: [
          _sale(
            id: '1',
            subtotal: 1000,
            discount: 0,
            total: 1000,
            items: [
              SaleItem(
                productId: 1,
                productName: 'Sugar',
                quantity: 2,
                price: 500,
              ),
            ],
          ),
        ],
        costPrices: {1: 500},
      );
      expect(warnings, isEmpty);
    });

    test('general lines and unknown costs are skipped, never flagged', () {
      final warnings = run(
        sales: [
          _sale(
            id: '1',
            subtotal: 100,
            discount: 0,
            total: 100,
            items: [
              SaleItem(
                productId: 0,
                productName: 'General item',
                quantity: 1,
                price: 100,
              ),
              SaleItem(
                productId: 99,
                productName: 'Unpriced',
                quantity: 1,
                price: 100,
              ),
            ],
          ),
        ],
        costPrices: {1: 600},
      );
      expect(warnings, isEmpty);
    });

    test('caps per-bill warnings and summarizes the rest', () {
      final sales = List.generate(
        7,
        (i) => _sale(
          id: '${i + 1}',
          subtotal: 1000,
          discount: 0,
          total: 100,
          items: [
            SaleItem(
              productId: 1,
              productName: 'Sugar',
              quantity: 1,
              price: 1000,
            ),
          ],
        ),
      );
      final warnings = run(sales: sales, costPrices: {1: 600});
      expect(warnings, hasLength(6));
      expect(warnings.last.title, 'More bills below cost');
      expect(warnings.last.detail, contains('2 more'));
    });
  });

  group('discount spikes', () {
    test('flags one bill discounted over 20%, not exactly 20%', () {
      final warnings = run(
        sales: [
          _sale(id: '1', subtotal: 1000, discount: 250, total: 750),
          _sale(id: '2', subtotal: 1000, discount: 200, total: 800),
          _sale(id: '3', subtotal: 1000, discount: 100, total: 900),
        ],
      );
      // Bill 1 trips the bill rule; the day ratio is 550/3000 = 18%,
      // so no day-level warning.
      expect(warnings, hasLength(1));
      expect(warnings.single.detail, contains('Bill #1'));
      expect(warnings.single.detail, contains('25%'));
    });

    test('flags the day when total discounts pass 20% of sales', () {
      final warnings = run(
        sales: [
          _sale(id: '1', subtotal: 1000, discount: 300, total: 700),
          _sale(id: '2', subtotal: 1000, discount: 200, total: 800),
        ],
      );
      expect(
        warnings.map((w) => w.title),
        ['A bill has a big discount', 'Discounts are high today'],
      );
      expect(warnings.last.detail, contains('25%'));
    });
  });

  group('unverified khata entries', () {
    test('flags an entry with no customer record and no name', () {
      final warnings = run(
        khata: [_entry(customerId: '999', type: 'LOAN', amount: 500)],
      );
      expect(warnings, hasLength(1));
      expect(
        warnings.single.title,
        'A khata entry has no customer record',
      );
      expect(warnings.single.detail, contains('Udhaar'));
      expect(warnings.single.detail, contains('Rs. 500'));
    });

    test('a known customer, a quick key, and a quick name all verify', () {
      final warnings = run(
        khata: [
          _entry(customerId: '7', type: 'PAYMENT', amount: 100),
          _entry(customerId: 'quick_abc123', type: 'LOAN', amount: 100),
          _entry(
            customerId: 'xyz',
            type: 'LOAN',
            amount: 100,
            quickName: 'Babu Rao',
          ),
        ],
        known: {'7'},
      );
      expect(warnings, isEmpty);
    });

    test('Wasool labels as Wasool', () {
      final warnings = run(
        khata: [_entry(customerId: '999', type: 'PAYMENT', amount: 700)],
      );
      expect(warnings.single.detail, contains('Wasool'));
    });
  });

  group('day bucketing and purity', () {
    test('records dated another day never warn', () {
      final warnings = run(
        sales: [
          _sale(
            id: '1',
            subtotal: 1000,
            discount: 0,
            total: 100,
            timestamp: '2026-12-03T10:00:00.000',
            items: [
              SaleItem(
                productId: 1,
                productName: 'Sugar',
                quantity: 1,
                price: 1000,
              ),
            ],
          ),
        ],
        costPrices: {1: 600},
        khata: [
          _entry(
            customerId: '999',
            type: 'LOAN',
            amount: 500,
            timestamp: '2026-12-05T10:00:00.000',
          ),
        ],
      );
      expect(warnings, isEmpty);
    });

    test('a clean day warns nothing and inputs are untouched', () {
      final sale = _sale(id: '1', subtotal: 500, discount: 0, total: 500);
      final warnings = run(sales: [sale], known: {'7'});
      expect(warnings, isEmpty);
      expect(sale.total, 500);
      expect(sale.discount, 0);
    });
  });
}
