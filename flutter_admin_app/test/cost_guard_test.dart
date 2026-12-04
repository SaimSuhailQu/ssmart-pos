import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/cost_guard.dart';
import 'package:ssmart_pos_admin/models/product.dart';

Product _product({
  int id = 1,
  String name = 'Coca Cola',
  double price = 200,
  int stock = 40,
  double cost = 120,
  String barcode = '111',
}) =>
    Product(
      id: id,
      stringId: id.toString(),
      name: name,
      barcode: barcode,
      price: price,
      stock: stock,
      category: 'General',
      costPrice: cost,
    );

void main() {
  group('weightedAverageCost', () {
    test('normal case blends old and new stock', () {
      // (40 x 120 + 10 x 150) / 50 = 6300 / 50 = 126
      expect(
        weightedAverageCost(
          oldStock: 40,
          oldCost: 120,
          receivedQty: 10,
          newUnitCost: 150,
        ),
        closeTo(126, 0.0001),
      );
    });

    test('zero old stock returns the new unit cost (no divide by zero)', () {
      expect(
        weightedAverageCost(
          oldStock: 0,
          oldCost: 120,
          receivedQty: 10,
          newUnitCost: 150,
        ),
        150,
      );
    });

    test('zero received qty returns the old cost', () {
      expect(
        weightedAverageCost(
          oldStock: 40,
          oldCost: 120,
          receivedQty: 0,
          newUnitCost: 150,
        ),
        120,
      );
    });

    test('zero stock and zero qty returns the old cost, no crash', () {
      expect(
        weightedAverageCost(
          oldStock: 0,
          oldCost: 120,
          receivedQty: 0,
          newUnitCost: 150,
        ),
        120,
      );
    });

    test('unchanged cost stays unchanged', () {
      expect(
        weightedAverageCost(
          oldStock: 40,
          oldCost: 120,
          receivedQty: 10,
          newUnitCost: 120,
        ),
        120,
      );
    });

    test('negative stock/qty treated as zero', () {
      expect(
        weightedAverageCost(
          oldStock: -5,
          oldCost: 120,
          receivedQty: 10,
          newUnitCost: 150,
        ),
        150,
      );
      expect(
        weightedAverageCost(
          oldStock: 40,
          oldCost: 120,
          receivedQty: -3,
          newUnitCost: 150,
        ),
        120,
      );
    });
  });

  group('costChanged', () {
    test('identical costs do not offer', () {
      expect(costChanged(120, 120), false);
    });

    test('float dust does not offer', () {
      expect(costChanged(120, 120.004), false);
    });

    test('real change offers', () {
      expect(costChanged(120, 121), true);
      expect(costChanged(120, 119), true);
    });
  });

  group('isMarginEroded', () {
    test('price equal to cost is eroded', () {
      expect(isMarginEroded(sellingPrice: 150, unitCost: 150), true);
    });

    test('price below cost is eroded', () {
      expect(isMarginEroded(sellingPrice: 140, unitCost: 150), true);
    });

    test('price above cost is not eroded', () {
      expect(isMarginEroded(sellingPrice: 151, unitCost: 150), false);
    });
  });

  group('costGuardOffers', () {
    final products = [_product()];

    test('unchanged cost produces no offer', () {
      final offers = costGuardOffers(
        items: [
          {'product_id': 1, 'qty': 10, 'cost_price': 120},
        ],
        products: products,
      );
      expect(offers, isEmpty);
    });

    test('changed cost produces a weighted-average offer', () {
      final offers = costGuardOffers(
        items: [
          {'product_id': 1, 'qty': 10, 'cost_price': 150},
        ],
        products: products,
      );
      expect(offers, hasLength(1));
      expect(offers.first.weightedCost, closeTo(126, 0.0001));
      expect(offers.first.newUnitCost, 150);
      expect(offers.first.eroded, false);
    });

    test('eroded offer flagged when selling price <= weighted cost', () {
      final cheap = [_product(price: 120)];
      final offers = costGuardOffers(
        items: [
          {'product_id': 1, 'qty': 10, 'cost_price': 150},
        ],
        products: cheap,
      );
      expect(offers, hasLength(1));
      expect(offers.first.eroded, true);
    });

    test('zero-qty item produces no offer', () {
      final offers = costGuardOffers(
        items: [
          {'product_id': 1, 'qty': 0, 'cost_price': 150},
        ],
        products: products,
      );
      expect(offers, isEmpty);
    });

    test('same SKU listed twice produces one offer', () {
      final offers = costGuardOffers(
        items: [
          {'product_id': 1, 'qty': 10, 'cost_price': 150},
          {'product_id': 1, 'qty': 5, 'cost_price': 150},
        ],
        products: products,
      );
      expect(offers, hasLength(1));
    });

    test('unmatched item produces no offer (never guesses)', () {
      final offers = costGuardOffers(
        items: [
          {'product_id': 999, 'qty': 10, 'cost_price': 150},
        ],
        products: products,
      );
      expect(offers, isEmpty);
    });

    test('name fallback matches when no id is carried', () {
      final offers = costGuardOffers(
        items: [
          {'product_name': 'coca cola', 'qty': 10, 'cost_price': 150},
        ],
        products: products,
      );
      expect(offers, hasLength(1));
    });

    test('id match wins over a same-name different product', () {
      final two = [
        _product(id: 1, name: 'Coca Cola', cost: 120),
        _product(id: 2, name: 'Coca Cola', cost: 90, barcode: '222'),
      ];
      final offers = costGuardOffers(
        items: [
          {'product_id': 2, 'qty': 10, 'cost_price': 150},
        ],
        products: two,
      );
      expect(offers, hasLength(1));
      expect(offers.first.product.id, 2);
      // (40 x 90 + 10 x 150) / 50 = 102
      expect(offers.first.weightedCost, closeTo(102, 0.0001));
    });
  });
}
