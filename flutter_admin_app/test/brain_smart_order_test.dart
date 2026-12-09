import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_smart_order.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec9 = DateTime(2026, 12, 9);

Product _product({
  required int id,
  required String name,
  required int stock,
}) {
  return Product(
    id: id,
    name: name,
    barcode: '',
    price: 100,
    stock: stock,
    category: 'General',
    costPrice: 80,
  );
}

SaleItem _item({
  required int productId,
  required String name,
  required int qty,
}) {
  return SaleItem(
    productId: productId,
    productName: name,
    quantity: qty,
    price: 100,
  );
}

Sale _sale({
  required String day,
  required List<SaleItem> items,
  String id = 's1',
}) {
  return Sale(
    id: id,
    subtotal: 0,
    tax: 0,
    discount: 0,
    total: 0,
    paymentMethod: 'Cash',
    amountTendered: 0,
    changeGiven: 0,
    timestamp: '${day}T10:00:00',
    items: items,
  );
}

PurchaseOrderModel _po({
  required String vendorName,
  required String day,
  required List<Map<String, dynamic>> items,
  int id = 18,
}) {
  return PurchaseOrderModel(
    id: id,
    vendorId: 34,
    vendorName: vendorName,
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'received',
    totalCost: 10000,
    paidAmount: 10000,
    paymentStatus: 'paid',
    timestamp: '${day}T09:00:00',
    items: items,
    payments: const [],
    orderEntries: const [],
  );
}

BrainSmartOrderInput _input({
  List<Sale> sales = const [],
  List<Product> products = const [],
  bool stockLoaded = true,
  List<PurchaseOrderModel> orders = const [],
}) {
  return BrainSmartOrderInput(
    day: _dec9,
    sales: sales,
    products: products,
    stockLoaded: stockLoaded,
    orders: orders,
  );
}

void main() {
  group('the order list', () {
    test('an item selling 2 a day with 6 in stock is flagged with about 3 days left and its last vendor named',
        () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-03',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
            id: 's2',
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
        orders: [
          _po(
            vendorName: 'Falak Naz',
            day: '2026-12-05',
            items: [
              {'product_id': 1, 'product_name': 'Atta'},
            ],
          ),
        ],
      ));
      expect(found.order, hasLength(1));
      final item = found.order.single;
      expect(item.name, 'Atta');
      expect(item.stock, 6);
      expect(item.unitsPerDay, 2.0);
      expect(item.unitsSold, 14);
      expect(item.daysLeft, closeTo(3.0, 0.001));
      // 2 a day × 14 days − 6 in stock = 22 to order.
      expect(item.suggestedQty, 22);
      expect(item.vendorName, 'Falak Naz');
      expect(item.lastSuppliedDay, DateTime(2026, 12, 5));
      expect(item.outOfStock, isFalse);
      expect(item.title, contains('Atta'));
      expect(item.title, contains('about 3 days'));
      expect(item.title, contains('Falak Naz'));
      expect(item.detail, contains('6 left'));
      expect(item.detail, contains('2 a day'));
      expect(item.detail, contains('Order about 22'));
      expect(item.detail, contains('last supplied 5 Dec'));
      expect(item.question, 'What should I order?');
      expect(found.unknownSpeedLow, isEmpty);
    });

    test('an item with 30 days of stock stays silent', () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 30)],
      ));
      expect(found.order, isEmpty);
      expect(found.unknownSpeedLow, isEmpty);
    });

    test('an item with exactly 7 days of stock stays silent — the point is fewer than 7',
        () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 7)],
      ));
      expect(found.order, isEmpty);
    });

    test('an out-of-stock item with sales is the most urgent, 0 days left',
        () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 0)],
        orders: [
          _po(
            vendorName: 'Falak Naz',
            day: '2026-12-05',
            items: [
              {'product_id': 1, 'product_name': 'Atta'},
            ],
          ),
        ],
      ));
      expect(found.order, hasLength(1));
      expect(found.order.single.outOfStock, isTrue);
      expect(found.order.single.daysLeft, 0.0);
      expect(found.order.single.title, contains('out of stock'));
      // 1 a day × 14 days − 0 in stock = 14 to order.
      expect(found.order.single.suggestedQty, 14);
    });

    test('no supplier on the books is said plainly, never invented', () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
      ));
      expect(found.order, hasLength(1));
      expect(found.order.single.vendorName, isNull);
      expect(found.order.single.title, contains('no supplier on the books'));
      expect(found.order.single.detail, contains('no supplier on the books'));
    });

    test('the vendor is the most recent order carrying the item', () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
        orders: [
          _po(
            vendorName: 'Laal Traders',
            day: '2026-11-20',
            items: [
              {'product_id': 1, 'product_name': 'Atta'},
            ],
            id: 14,
          ),
          _po(
            vendorName: 'Falak Naz',
            day: '2026-12-05',
            items: [
              {'product_id': 1, 'product_name': 'Atta'},
            ],
            id: 18,
          ),
        ],
      ));
      expect(found.order.single.vendorName, 'Falak Naz');
      expect(found.order.single.lastSuppliedDay, DateTime(2026, 12, 5));
    });

    test('a sale item matches by name when it carries no product id', () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 0, name: 'Atta', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
      ));
      expect(found.order, hasLength(1));
      expect(found.order.single.unitsSold, 14);
    });

    test('sales outside the 7-day window do not count towards the speed',
        () {
      // 14 units on Dec 1 — 8 days before Dec 9 — and nothing since:
      // no speed to measure, and the low item is named as unknown.
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-01',
            items: [_item(productId: 1, name: 'Atta', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
      ));
      expect(found.order, isEmpty);
      expect(found.unknownSpeedLow, hasLength(1));
      expect(found.unknownSpeedLow.single.name, 'Atta');
      expect(found.unknownSpeedLow.single.stock, 6);
    });

    test('a sale item matching no catalog product is skipped, never guessed',
        () {
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 99, name: 'Mystery Item', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
      ));
      expect(found.order, isEmpty);
      // Atta sold nothing in the window and is low: unknown speed.
      expect(found.unknownSpeedLow, hasLength(1));
    });

    test('at most 5 flags, fewest days left first', () {
      final products = [
        for (var i = 0; i < 7; i++)
          _product(id: i + 1, name: 'Item $i', stock: i),
      ];
      final found = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [
              for (var i = 0; i < 7; i++)
                _item(productId: i + 1, name: 'Item $i', qty: 14),
            ],
          ),
        ],
        products: products,
      ));
      // 2 a day each; stocks 0..6 give 0..3 days left — all under 7.
      expect(found.order, hasLength(5));
      expect(found.order.first.stock, 0);
      expect(found.order.last.stock, 4);
    });
  });

  group('speed unknown', () {
    test('a low item with no recent sales is named as unknown, never flagged with a guessed speed',
        () {
      final found = brainSmartOrder(_input(
        products: [_product(id: 1, name: 'Atta', stock: 4)],
      ));
      expect(found.order, isEmpty);
      expect(found.unknownSpeedLow, hasLength(1));
      expect(found.unknownSpeedLow.single, (name: 'Atta', stock: 4));
    });

    test('a well-stocked item with no recent sales stays silent entirely',
        () {
      final found = brainSmartOrder(_input(
        products: [_product(id: 1, name: 'Atta', stock: 40)],
      ));
      expect(found.order, isEmpty);
      expect(found.unknownSpeedLow, isEmpty);
    });

    test('the catalog not loaded yet returns empty — the caller says so, never a zero',
        () {
      final found = brainSmartOrder(_input(stockLoaded: false));
      expect(found.order, isEmpty);
      expect(found.unknownSpeedLow, isEmpty);
      expect(
        brainSmartOrderAnswerText(null),
        contains('have not read the stock list yet'),
      );
    });
  });

  group('the answer text', () {
    test('nothing to order says so plainly', () {
      final result = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 30)],
      ));
      expect(
        brainSmartOrderAnswerText(result),
        contains('Nothing to order right now'),
      );
    });

    test('the answer lists the items with days left, speed, quantity and vendor',
        () {
      final result = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 14)],
          ),
        ],
        products: [_product(id: 1, name: 'Atta', stock: 6)],
        orders: [
          _po(
            vendorName: 'Falak Naz',
            day: '2026-12-05',
            items: [
              {'product_id': 1, 'product_name': 'Atta'},
            ],
          ),
        ],
      ));
      final text = brainSmartOrderAnswerText(result);
      expect(text, contains('Atta'));
      expect(text, contains('6 left'));
      expect(text, contains('about 3 days'));
      expect(text, contains('2 a day'));
      expect(text, contains('order about 22'));
      expect(text, contains('Falak Naz'));
    });

    test('the answer names low items with unknown speed separately', () {
      final result = brainSmartOrder(_input(
        sales: [
          _sale(
            day: '2026-12-08',
            items: [_item(productId: 1, name: 'Atta', qty: 7)],
          ),
        ],
        products: [
          _product(id: 1, name: 'Atta', stock: 30),
          _product(id: 2, name: 'Sugar', stock: 4),
        ],
      ));
      final text = brainSmartOrderAnswerText(result);
      expect(text, contains('Nothing to order right now'));
      expect(text, contains('Sugar (4 left)'));
      expect(text, contains("can't say how fast"));
    });
  });

  group('purity', () {
    test('the check never moves a figure: same input, same output, inputs untouched',
        () {
      final sales = [
        _sale(
          day: '2026-12-08',
          items: [_item(productId: 1, name: 'Atta', qty: 14)],
        ),
      ];
      final products = [_product(id: 1, name: 'Atta', stock: 6)];
      final first = brainSmartOrder(_input(sales: sales, products: products));
      final second =
          brainSmartOrder(_input(sales: sales, products: products));
      expect(first.order.length, second.order.length);
      expect(first.order.single.title, second.order.single.title);
      expect(products.single.stock, 6);
      expect(sales.single.items!.single.quantity, 14);
    });
  });
}
