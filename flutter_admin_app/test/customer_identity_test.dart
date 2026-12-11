import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

CustomerModel _customer({
  required String key,
  String name = 'Someone',
  String phone = '',
  double balance = 0,
}) {
  return CustomerModel(
    id: key,
    key: key,
    name: name,
    phone: phone,
    email: '',
    points: 0,
    balance: balance,
  );
}

void main() {
  group('CustomerModel.fromJson nameless records (v2.7.168)', () {
    test('a record with no name renders as Unnamed, never Customer', () {
      final model = CustomerModel.fromJson('k1', {});
      expect(model.name, 'Unnamed');
      expect(model.name, isNot('Customer'));
    });

    test('a named record keeps its name', () {
      final model = CustomerModel.fromJson('k1', {'name': 'Waleed'});
      expect(model.name, 'Waleed');
    });
  });

  group('isUsableQuickName', () {
    test('the legacy Customer fallback is not a usable name', () {
      expect(QuickKhata.isUsableQuickName('Customer'), isFalse);
    });

    test('the Unnamed label is not a usable name either', () {
      expect(QuickKhata.isUsableQuickName('Unnamed'), isFalse);
    });

    test('a real name is usable', () {
      expect(QuickKhata.isUsableQuickName('Ramzan'), isTrue);
    });

    test('empty and null are not usable', () {
      expect(QuickKhata.isUsableQuickName(''), isFalse);
      expect(QuickKhata.isUsableQuickName(null), isFalse);
    });
  });

  group('phoneless customers are first-class (v2.7.168)', () {
    test('two phoneless customers with different names stay distinct', () {
      final rows = QuickKhata.mergeRows(
        customers: [
          _customer(key: 'c1', name: 'Waleed', phone: ''),
          _customer(key: 'c2', name: 'Naji', phone: ''),
        ],
        ledgers: [],
      );
      expect(rows.length, 2);
      expect(rows.map((r) => r.customer.name).toSet(), {'Waleed', 'Naji'});
    });

    test('two phoneless customers with the same name stay distinct', () {
      // Identity is (record key + name), never phone: two different
      // records with the same name and no number are still two people
      // on the screen, never merged into one.
      final rows = QuickKhata.mergeRows(
        customers: [
          _customer(key: 'c1', name: 'Ramzan', phone: ''),
          _customer(key: 'c2', name: 'Ramzan', phone: ''),
        ],
        ledgers: [],
      );
      expect(rows.length, 2);
    });

    test('a phoneless customer is never matched to another by empty phone',
        () {
      expect(isRealCustomerPhone(''), isFalse);
      expect(isRealCustomerPhone('0'), isFalse);
      expect(isRealCustomerPhone('00000000000'), isFalse);
    });

    test('a real phone is still recognised as real', () {
      expect(isRealCustomerPhone('03018144002'), isTrue);
      expect(isRealCustomerPhone('+923018144002'), isTrue);
    });
  });
}
