import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/stock_decrements.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Stock-decrement grouping (v2.7.199): the checkout loop ran one
/// sequential RTDB transaction per LINE item. Grouping sums quantities
/// per product so the parallel loop runs one transaction per product.
/// The grouping must be result-identical to the sequential decrements.
void main() {
  SaleItem item(int productId, int quantity) => SaleItem(
        productId: productId,
        productName: 'item $productId',
        quantity: quantity,
        price: 10,
      );

  group('groupStockDecrements', () {
    test('distinct products stay separate', () {
      expect(
        groupStockDecrements([item(1, 2), item(2, 3), item(3, 1)]),
        {1: 2, 2: 3, 3: 1},
      );
    });

    test('the same product on two lines sums — identical to two decrements', () {
      expect(
        groupStockDecrements([item(7, 2), item(9, 1), item(7, 3)]),
        {7: 5, 9: 1},
      );
    });

    test('custom / daily-closing items (productId <= 0) carry no stock', () {
      expect(
        groupStockDecrements([item(0, 5), item(-1, 2), item(4, 1)]),
        {4: 1},
      );
    });

    test('empty cart groups to nothing', () {
      expect(groupStockDecrements(const []), isEmpty);
    });

    test('a 20-line cart with repeats collapses to distinct products', () {
      final items = <SaleItem>[
        for (var i = 0; i < 20; i++) item(i % 4 + 1, 1),
      ];
      expect(groupStockDecrements(items), {1: 5, 2: 5, 3: 5, 4: 5});
    });
  });
}
