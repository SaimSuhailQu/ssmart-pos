import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

CustomerModel _customer({
  required String key,
  String name = 'Someone',
  double balance = 0,
}) {
  return CustomerModel(
    id: key,
    key: key,
    name: name,
    phone: '',
    email: '',
    points: 0,
    balance: balance,
  );
}

QuickKhataLedger _ledger({
  required String key,
  required String displayName,
  double balance = 0,
  int entryCount = 1,
}) {
  return QuickKhataLedger(
    key: key,
    displayName: displayName,
    balance: balance,
    entryCount: entryCount,
    lastTimestamp: '2026-12-03T10:00:00',
  );
}

double _positiveTotal(List<CustomerModel> rows) =>
    rows.fold<double>(0, (sum, c) => sum + (c.balance > 0 ? c.balance : 0));

void main() {
  group('QuickKhata.mergeRows', () {
    test('same quick key in both streams renders exactly once, named from the ledger', () {
      const key = 'quick_0123456789abcdef';
      final stray = _customer(key: key, name: 'Customer', balance: 999);
      final ledger = _ledger(key: key, displayName: 'Sahib Khan', balance: 380);

      final rows = QuickKhata.mergeRows(
        customers: [stray],
        ledgers: [ledger],
      );

      expect(rows, hasLength(1));
      expect(rows.single.dbKey, key);
      expect(rows.single.name, 'Sahib Khan');
      expect(rows.single.balance, 380);
    });

    test('stray stored balance never leaks into the surviving row', () {
      const key = 'quick_0123456789abcdef';
      final stray = _customer(key: key, name: 'Customer', balance: 130);
      final ledger = _ledger(key: key, displayName: 'Ramzan', balance: 0);

      final rows = QuickKhata.mergeRows(
        customers: [stray],
        ledgers: [ledger],
      );

      expect(rows, hasLength(1));
      expect(rows.single.name, 'Ramzan');
      expect(rows.single.balance, 0);
    });

    test('two distinct keys render two rows, order preserved', () {
      final real = _customer(key: '1793330841759', name: 'Nayar', balance: 640);
      final ledger = _ledger(
        key: 'quick_abcdef0123456789',
        displayName: 'Sahib Khan',
        balance: 380,
      );

      final rows = QuickKhata.mergeRows(
        customers: [real],
        ledgers: [ledger],
      );

      expect(rows.map((r) => r.dbKey).toList(), [
        '1793330841759',
        'quick_abcdef0123456789',
      ]);
      expect(rows[0].name, 'Nayar');
      expect(rows[1].name, 'Sahib Khan');
    });

    test('headline total counts a duplicated person once', () {
      const key = 'quick_0123456789abcdef';
      final stray = _customer(key: key, name: 'Customer', balance: 380);
      final ledger = _ledger(key: key, displayName: 'Sahib Khan', balance: 380);

      final rows = QuickKhata.mergeRows(
        customers: [stray],
        ledgers: [ledger],
      );

      expect(_positiveTotal(rows), 380);
    });

    test('real customer sharing no key with any ledger is unaffected', () {
      final real = _customer(key: '42', name: 'Zia ur Rehman', balance: 50151);
      final ledger = _ledger(
        key: 'quick_abcdef0123456789',
        displayName: 'Sahib Khan',
        balance: 380,
      );

      final rows = QuickKhata.mergeRows(
        customers: [real],
        ledgers: [ledger],
      );

      expect(rows, hasLength(2));
      expect(rows.first, same(real));
      expect(rows.first.balance, 50151);
    });

    test('quick-keyed row with no ledger keeps rendering once (stray removal is separate)', () {
      final stray = _customer(
        key: 'quick_0123456789abcdef',
        name: 'Customer',
        balance: 130,
      );

      final rows = QuickKhata.mergeRows(customers: [stray], ledgers: []);

      expect(rows, hasLength(1));
      expect(rows.single.dbKey, 'quick_0123456789abcdef');
    });

    test('empty inputs render nothing', () {
      expect(QuickKhata.mergeRows(customers: [], ledgers: []), isEmpty);
    });
  });

  group('QuickKhata.keyForName', () {
    test('same name up to case and spacing yields the same key', () {
      expect(
        QuickKhata.keyForName('  Sahib   Khan '),
        QuickKhata.keyForName('sahib khan'),
      );
      expect(QuickKhata.keyForName('Sahib Khan'), startsWith('quick_'));
    });
  });
}
