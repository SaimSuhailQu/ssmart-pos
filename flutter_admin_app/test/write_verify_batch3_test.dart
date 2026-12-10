import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/write_verify.dart';

/// Pure tests for the batch-3 row-match checks (v2.7.157,
/// production-readiness batch 3): after a bounded write, the verify
/// re-reads the node from the server and these decide whether the read
/// holds what was written. An edit can only be proven by its fields —
/// the pre-edit row would satisfy an existence check too — so these
/// predicates are the difference between a verified edit and a false
/// success.
void main() {
  group('productRowMatches', () {
    Map<String, dynamic> row({
      Object? name = 'Atta',
      Object? barcode = '123',
      Object? price = 500.0,
      Object? costPrice = 450.0,
      Object? stock = 10,
      Object? category = 'Grocery',
    }) {
      return {
        'id': 1796879202008,
        'name': name,
        'barcode': barcode,
        'price': price,
        'cost_price': costPrice,
        'stock': stock,
        'category': category,
      };
    }

    bool matches(Map<String, dynamic> r) => productRowMatches(
          r,
          name: 'Atta',
          barcode: '123',
          price: 500.0,
          costPrice: 450.0,
          stock: 10,
          category: 'Grocery',
        );

    test('exact row matches', () {
      expect(matches(row()), isTrue);
    });

    test('integer price and stock in the row match double/int expectations', () {
      expect(matches(row(price: 500, stock: 10)), isTrue);
    });

    test('wrong price does not match (the edit did not land)', () {
      expect(matches(row(price: 480.0)), isFalse);
    });

    test('wrong stock does not match', () {
      expect(matches(row(stock: 9)), isFalse);
    });

    test('wrong name does not match', () {
      expect(matches(row(name: 'Atta 10kg')), isFalse);
    });

    test('malformed row does not match', () {
      expect(matches({}), isFalse);
      expect(matches({'name': 'Atta'}), isFalse);
      expect(productRowMatches(
            'not a map',
            name: 'Atta',
            barcode: '123',
            price: 500.0,
            costPrice: 450.0,
            stock: 10,
            category: 'Grocery',
          ), isFalse);
    });
  });

  group('customerRowMatches', () {
    Map<String, dynamic> row({
      Object? name = 'Jamshad Mamu',
      Object? phone = '03001234567',
      Object? email = '',
      Object? balance = 27020.0,
      Object? points = 5,
    }) {
      return {
        'id': 7,
        'name': name,
        'phone': phone,
        'email': email,
        'balance': balance,
        'points': points,
        'updated_at': 1796879202008,
      };
    }

    bool matches(Map<String, dynamic> r) => customerRowMatches(
          r,
          name: 'Jamshad Mamu',
          phone: '03001234567',
          email: '',
          balance: 27020.0,
          points: 5,
        );

    test('exact row matches (updated_at is never compared)', () {
      expect(matches(row()), isTrue);
      // A different server timestamp still matches: it proves
      // nothing about the write and cannot be predicted.
      expect(matches(row()..['updated_at'] = 1796879300000), isTrue);
    });

    test('integer balance in the row matches a double expectation', () {
      expect(matches(row(balance: 27020)), isTrue);
    });

    test('wrong balance does not match (the edit did not land)', () {
      expect(matches(row(balance: 26770.0)), isFalse);
    });

    test('wrong phone does not match', () {
      expect(matches(row(phone: '03009999999')), isFalse);
    });

    test('malformed row does not match', () {
      expect(matches({}), isFalse);
      expect(customerRowMatches(
            'not a map',
            name: 'Jamshad Mamu',
            phone: '03001234567',
            email: '',
            balance: 27020.0,
            points: 5,
          ), isFalse);
    });
  });

  group('vendorRowMatches', () {
    Map<String, dynamic> row({
      Object? name = 'Falak Naz',
      Object? contact = '03001234567',
      Object? category = 'Beverages',
    }) {
      return {
        'id': 18,
        'name': name,
        'contact': contact,
        'category': category,
      };
    }

    bool matches(Map<String, dynamic> r) => vendorRowMatches(
          r,
          name: 'Falak Naz',
          contact: '03001234567',
          category: 'Beverages',
        );

    test('exact row matches', () {
      expect(matches(row()), isTrue);
    });

    test('wrong contact does not match', () {
      expect(matches(row(contact: '03009999999')), isFalse);
    });

    test('wrong category does not match', () {
      expect(matches(row(category: 'General')), isFalse);
    });

    test('malformed row does not match', () {
      expect(matches({}), isFalse);
      expect(vendorRowMatches(
            'not a map',
            name: 'Falak Naz',
            contact: '03001234567',
            category: 'Beverages',
          ), isFalse);
    });
  });

  group('khataEntryRowMatches', () {
    Map<String, dynamic> row({
      Object? amount = 5000.0,
      Object? notes = 'atta',
      Object? paymentMethod = 'Cash',
    }) {
      return {
        'amount': amount,
        'notes': notes,
        'payment_method': paymentMethod,
        'type': 'LOAN',
        'timestamp': '2026-12-11T12:00:00.000',
      };
    }

    test('exact row matches', () {
      expect(
        khataEntryRowMatches(
          row(),
          amount: 5000.0,
          notes: 'atta',
          paymentMethod: 'Cash',
        ),
        isTrue,
      );
    });

    test('integer amount in the row matches a double expectation', () {
      expect(
        khataEntryRowMatches(row(amount: 5000), amount: 5000.0),
        isTrue,
      );
    });

    test('wrong amount does not match (the edit did not land)', () {
      expect(
        khataEntryRowMatches(row(amount: 4500.0), amount: 5000.0),
        isFalse,
      );
    });

    test('notes and method are only checked when passed', () {
      // An edit that did not touch the method must not fail its
      // verify on a row that never had one.
      expect(
        khataEntryRowMatches(
          {'amount': 5000.0, 'notes': 'atta'},
          amount: 5000.0,
        ),
        isTrue,
      );
      expect(
        khataEntryRowMatches(
          row(),
          amount: 5000.0,
          notes: 'cheeni',
        ),
        isFalse,
      );
      expect(
        khataEntryRowMatches(
          row(),
          amount: 5000.0,
          paymentMethod: 'JazzCash',
        ),
        isFalse,
      );
    });

    test('malformed row does not match', () {
      expect(khataEntryRowMatches({}, amount: 5000.0), isFalse);
      expect(
        khataEntryRowMatches('not a map', amount: 5000.0),
        isFalse,
      );
    });
  });

  group('poRowMatches', () {
    Map<String, dynamic> row({
      Object? totalCost = 21020.0,
      Object? paidAmount = 15220.0,
      Object? vendorName = 'Falak Naz',
    }) {
      return {
        'id': 1796484625697,
        'vendor_id': 18,
        'vendor_name': vendorName,
        'total_cost': totalCost,
        'total_amount': totalCost,
        'paid_amount': paidAmount,
        'payment_status': 'Partially Paid',
      };
    }

    bool matches(Map<String, dynamic> r) => poRowMatches(
          r,
          totalCost: 21020.0,
          paidAmount: 15220.0,
          vendorName: 'Falak Naz',
        );

    test('exact row matches', () {
      expect(matches(row()), isTrue);
    });

    test('integer totals in the row match double expectations', () {
      expect(matches(row(totalCost: 21020, paidAmount: 15220)), isTrue);
    });

    test('total_amount falls back when total_cost is absent', () {
      final r = row()..remove('total_cost');
      expect(matches(r), isTrue);
    });

    test('wrong totals do not match (the write did not land)', () {
      expect(matches(row(totalCost: 20000.0)), isFalse);
      expect(matches(row(paidAmount: 15000.0)), isFalse);
    });

    test('wrong vendor does not match', () {
      expect(matches(row(vendorName: 'Shani')), isFalse);
    });

    test('malformed row does not match', () {
      expect(matches({}), isFalse);
      expect(
        poRowMatches(
          'not a map',
          totalCost: 21020.0,
          paidAmount: 15220.0,
          vendorName: 'Falak Naz',
        ),
        isFalse,
      );
    });
  });
}
