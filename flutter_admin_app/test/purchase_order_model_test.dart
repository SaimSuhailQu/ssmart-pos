import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

void main() {
  group('PurchaseOrderModel.fromJson keyed-map rows', () {
    test('payments stored as a keyed map take the key as id', () {
      final po = PurchaseOrderModel.fromJson('18', {
        'id': 18,
        'vendor_id': 25,
        'vendor_name': 'Coca Cola',
        'total_cost': 85491,
        'paid_amount': 11800,
        'payments': {
          '1796483696415': {'amount': 8800},
          '1796483696500': {'amount': 3000},
        },
        'order_entries': {
          '1796483696415': {'amount': 17525},
        },
      });
      expect(po.payments.length, 2);
      expect(po.payments[0]['id'], '1796483696415');
      expect(po.payments[1]['id'], '1796483696500');
      // The sheet's row-identification rule now passes the key.
      expect(po.payments[0]['id'] ?? 0, '1796483696415');
      expect(po.orderEntries.length, 1);
      expect(po.orderEntries[0]['id'], '1796483696415');
    });

    test('list rows and inner ids are untouched', () {
      final po = PurchaseOrderModel.fromJson('18', {
        'id': 18,
        'vendor_id': 25,
        'vendor_name': 'Coca Cola',
        'payments': [
          {'id': 7, 'amount': 100},
          {'amount': 200},
        ],
      });
      expect(po.payments[0]['id'], 7);
      expect(po.payments[1]['id'], isNull);
    });
  });
}
