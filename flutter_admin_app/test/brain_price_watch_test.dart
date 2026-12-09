import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_price_watch.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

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

Map<String, dynamic> _line({
  required String name,
  required double cost,
  int productId = 0,
  double qty = 10,
}) {
  return {
    'product_name': name,
    'cost_price': cost,
    'qty': qty,
    if (productId > 0) 'product_id': productId,
  };
}

void main() {
  group('brainPriceWatch', () {
    test('a vendor charging Rs. 100 then Rs. 120 is flagged, '
        'with vendor, item, old and new price named', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 120)],
          id: 19,
        ),
      ]));
      expect(result.raises, hasLength(1));
      final raise = result.raises.single;
      expect(raise.vendorName, 'Falak Naz');
      expect(raise.itemName, 'Atta');
      expect(raise.oldPrice, 100);
      expect(raise.newPrice, 120);
      expect(raise.risePct, closeTo(20, 0.001));
      expect(raise.steep, isFalse);
      expect(raise.title, contains('Falak Naz'));
      expect(raise.title, contains('Atta'));
      expect(raise.title, contains('100'));
      expect(raise.title, contains('120'));
      expect(raise.detail, contains('20%'));
      expect(raise.question, 'Did any vendor raise prices?');
      expect(raise.answerLine, contains('Falak Naz'));
      expect(raise.answerLine, contains('Atta'));
      expect(raise.billDay, DateTime(2026, 12, 8));
    });

    test('the same price stays silent', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 100)],
          id: 19,
        ),
      ]));
      expect(result.raises, isEmpty);
    });

    test('a small rise below the threshold stays silent', () {
      // +3% and +Rs. 3: below both the 5% and the Rs. 5 bar.
      final small = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 103)],
          id: 19,
        ),
      ]));
      expect(small.raises, isEmpty);
      // +6% but only +Rs. 3 on a cheap item: the Rs. 5 floor holds.
      final cheap = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Candy', cost: 50)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Candy', cost: 53)],
          id: 19,
        ),
      ]));
      expect(cheap.raises, isEmpty);
    });

    test('a first price for an item stays silent', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 120)],
        ),
      ]));
      expect(result.raises, isEmpty);
    });

    test('a different vendor charging more is not blamed on the '
        'first vendor', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Laal Traders',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 150)],
          id: 19,
        ),
      ]));
      expect(result.raises, isEmpty);
    });

    test('a price drop clears an earlier raise', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-05',
          items: [_line(name: 'Atta', cost: 120)],
          id: 19,
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 100)],
          id: 20,
        ),
      ]));
      expect(result.raises, isEmpty);
    });

    test('a steep hike of 25% or more is red', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 130)],
          id: 19,
        ),
      ]));
      expect(result.raises, hasLength(1));
      expect(result.raises.single.steep, isTrue);
      expect(result.raises.single.risePct, closeTo(30, 0.001));
    });

    test('items match by product id, so a renamed line is still '
        'the same item', () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta 5kg', cost: 100, productId: 7)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [_line(name: 'Atta', cost: 120, productId: 7)],
          id: 19,
        ),
      ]));
      expect(result.raises, hasLength(1));
      expect(result.raises.single.oldPrice, 100);
      expect(result.raises.single.newPrice, 120);
    });

    test('lines with no unit cost, or zero quantity, carry no price',
        () {
      final result = brainPriceWatch(BrainPriceWatchInput(orders: [
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [_line(name: 'Atta', cost: 100)],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [
            _line(name: 'Atta', cost: 0),
            _line(name: 'Ghee', cost: 500, qty: 0),
          ],
          id: 19,
        ),
      ]));
      expect(result.raises, isEmpty);
    });

    test('no orders means no raises, never an invented one', () {
      final result = brainPriceWatch(const BrainPriceWatchInput(orders: []));
      expect(result.raises, isEmpty);
      expect(result.isEmpty, isTrue);
    });

    test('raises sort biggest rise first and cap at five', () {
      final orders = <PurchaseOrderModel>[
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-01',
          items: [
            _line(name: 'A', cost: 100),
            _line(name: 'B', cost: 100),
            _line(name: 'C', cost: 100),
            _line(name: 'D', cost: 100),
            _line(name: 'E', cost: 100),
            _line(name: 'F', cost: 100),
          ],
        ),
        _po(
          vendorName: 'Falak Naz',
          day: '2026-12-08',
          items: [
            _line(name: 'A', cost: 110),
            _line(name: 'B', cost: 112),
            _line(name: 'C', cost: 115),
            _line(name: 'D', cost: 120),
            _line(name: 'E', cost: 125),
            _line(name: 'F', cost: 130),
          ],
          id: 19,
        ),
      ];
      final result = brainPriceWatch(BrainPriceWatchInput(orders: orders));
      expect(result.raises, hasLength(5));
      expect(result.raises.first.itemName, 'F');
      expect(result.raises.last.itemName, 'B');
    });
  });

  group('brainPriceWatchAnswerText', () {
    test('no raises says so plainly, never a zero as a fact', () {
      expect(
        brainPriceWatchAnswerText(const BrainPriceWatchResult()),
        contains('No vendor has raised a price'),
      );
      expect(
        brainPriceWatchAnswerText(null),
        contains('No vendor has raised a price'),
      );
    });

    test('raises list vendor, item, old and new price', () {
      const result = BrainPriceWatchResult(raises: [
        BrainPriceRaise(
          vendorName: 'Falak Naz',
          itemName: 'Atta',
          oldPrice: 100,
          newPrice: 120,
        ),
      ]);
      final text = brainPriceWatchAnswerText(result);
      expect(text, contains('Falak Naz'));
      expect(text, contains('Atta'));
      expect(text, contains('100'));
      expect(text, contains('120'));
      expect(text, contains('20%'));
    });
  });
}
