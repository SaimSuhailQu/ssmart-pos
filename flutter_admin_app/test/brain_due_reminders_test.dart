import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec9 = DateTime(2026, 12, 9);

KhataCashEntry _khata({
  required String customerId,
  required String type,
  required double amount,
  required String day,
  String quickName = '',
  String key = 'k1',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: 'Cash',
    timestamp: '${day}T10:00:00',
    quickName: quickName,
  );
}

PurchaseOrderModel _po({
  required String vendorName,
  required double totalCost,
  required double paidAmount,
  required String day,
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
    status: 'open',
    totalCost: totalCost,
    paidAmount: paidAmount,
    paymentStatus: 'unpaid',
    timestamp: '${day}T09:00:00',
    items: const [],
    payments: const [],
    orderEntries: const [],
  );
}

BrainDueRemindersInput _input({
  List<KhataCashEntry> khata = const [],
  Map<String, String> customerNames = const {},
  List<PurchaseOrderModel> orders = const [],
}) {
  return BrainDueRemindersInput(
    day: _dec9,
    khata: khata,
    customerNames: customerNames,
    orders: orders,
  );
}

void main() {
  group('khata reminders', () {
    test('a balance 8 days old is reminded with person, amount and age named',
        () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-12-01',
            quickName: 'Shoaib Ries',
          ),
        ],
        customerNames: {'7': 'Shoaib Ries'},
      ));
      expect(found, hasLength(1));
      final r = found.single;
      expect(r.kind, BrainDueReminderKind.khata);
      expect(r.severity, BrainDueReminderSeverity.amber);
      expect(r.name, 'Shoaib Ries');
      expect(r.balance, 5000);
      expect(r.ageDays, 8);
      expect(r.title, contains('Shoaib Ries'));
      expect(r.title, contains('5,000'));
      expect(r.title, contains('8 days old'));
      expect(r.question, 'Who owes me?');
    });

    test('a balance 2 days old stays silent', () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-12-07',
            quickName: 'Shoaib Ries',
          ),
        ],
      ));
      expect(found, isEmpty);
    });

    test('a balance 7 days old stays silent — the band starts past 7 days',
        () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-12-02',
            quickName: 'Shoaib Ries',
          ),
        ],
      ));
      expect(found, isEmpty);
    });

    test('a balance past 30 days is red', () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-11-01',
            quickName: 'Shoaib Ries',
          ),
        ],
      ));
      expect(found, hasLength(1));
      expect(found.single.severity, BrainDueReminderSeverity.red);
      expect(found.single.ageDays, 38);
      expect(found.single.title, contains('38 days old'));
    });

    test('a Rs. 40 balance never nags, however old', () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 40,
            day: '2026-11-01',
            quickName: 'Shoaib Ries',
          ),
        ],
      ));
      expect(found, isEmpty);
    });

    test('a settled khata stays silent', () {
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-11-01',
            quickName: 'Shoaib Ries',
            key: 'k1',
          ),
          _khata(
            customerId: '7',
            type: 'PAYMENT',
            amount: 5000,
            day: '2026-11-05',
            quickName: 'Shoaib Ries',
            key: 'k2',
          ),
        ],
      ));
      expect(found, isEmpty);
    });

    test('a part-payment does not hide the age of the oldest unpaid credit',
        () {
      // Rs. 5,000 from Nov 1, Rs. 3,000 paid Nov 20 — Rs. 2,000
      // still owed, and it is still 38 days old, not 19.
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 5000,
            day: '2026-11-01',
            quickName: 'Shoaib Ries',
            key: 'k1',
          ),
          _khata(
            customerId: '7',
            type: 'PAYMENT',
            amount: 3000,
            day: '2026-11-20',
            quickName: 'Shoaib Ries',
            key: 'k2',
          ),
        ],
      ));
      expect(found, hasLength(1));
      expect(found.single.balance, 2000);
      expect(found.single.ageDays, 38);
      expect(found.single.severity, BrainDueReminderSeverity.red);
    });

    test('a payment repays the oldest loan first, so a newer loan ages on its own day',
        () {
      // Rs. 1,000 from Nov 1 and Rs. 4,000 from Dec 1; a Rs. 1,000
      // payment on Dec 5 clears the old loan, so the remaining
      // Rs. 4,000 is 8 days old, not 38.
      final found = brainDueReminders(_input(
        khata: [
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 1000,
            day: '2026-11-01',
            quickName: 'Shoaib Ries',
            key: 'k1',
          ),
          _khata(
            customerId: '7',
            type: 'LOAN',
            amount: 4000,
            day: '2026-12-01',
            quickName: 'Shoaib Ries',
            key: 'k2',
          ),
          _khata(
            customerId: '7',
            type: 'PAYMENT',
            amount: 1000,
            day: '2026-12-05',
            quickName: 'Shoaib Ries',
            key: 'k3',
          ),
        ],
      ));
      expect(found, hasLength(1));
      expect(found.single.balance, 4000);
      expect(found.single.ageDays, 8);
      expect(found.single.severity, BrainDueReminderSeverity.amber);
    });
  });

  group('vendor reminders', () {
    test('a vendor due 8 days old is reminded', () {
      final found = brainDueReminders(_input(
        orders: [
          _po(
            vendorName: 'Falak Naz',
            totalCost: 10000,
            paidAmount: 4000,
            day: '2026-12-01',
          ),
        ],
      ));
      expect(found, hasLength(1));
      final r = found.single;
      expect(r.kind, BrainDueReminderKind.vendor);
      expect(r.severity, BrainDueReminderSeverity.amber);
      expect(r.name, 'Falak Naz');
      expect(r.balance, 6000);
      expect(r.ageDays, 8);
      expect(r.title, contains('Falak Naz'));
      expect(r.title, contains('6,000'));
      expect(r.question, 'What do we owe vendors?');
    });

    test('a settled vendor order stays silent', () {
      final found = brainDueReminders(_input(
        orders: [
          _po(
            vendorName: 'Falak Naz',
            totalCost: 10000,
            paidAmount: 10000,
            day: '2026-11-01',
          ),
        ],
      ));
      expect(found, isEmpty);
    });

    test('a vendor due 2 days old stays silent', () {
      final found = brainDueReminders(_input(
        orders: [
          _po(
            vendorName: 'Falak Naz',
            totalCost: 10000,
            paidAmount: 4000,
            day: '2026-12-07',
          ),
        ],
      ));
      expect(found, isEmpty);
    });
  });

  group('caps and purity', () {
    test('at most 5 flags, worst first — red, then oldest, then biggest',
        () {
      final found = brainDueReminders(_input(
        khata: [
          for (var i = 0; i < 7; i++)
            _khata(
              customerId: '$i',
              type: 'LOAN',
              amount: 1000.0 + i,
              day: '2026-11-0${i + 1}',
              quickName: 'Customer $i',
              key: 'k$i',
            ),
        ],
      ));
      expect(found, hasLength(5));
      // All red (all older than 30 days); oldest first.
      expect(found.first.ageDays, 38);
      expect(found.every(
          (r) => r.severity == BrainDueReminderSeverity.red), isTrue);
    });

    test('the check never moves a figure: same input, same output, inputs untouched',
        () {
      final khata = [
        _khata(
          customerId: '7',
          type: 'LOAN',
          amount: 5000,
          day: '2026-12-01',
          quickName: 'Shoaib Ries',
        ),
      ];
      final orders = [
        _po(
          vendorName: 'Falak Naz',
          totalCost: 10000,
          paidAmount: 4000,
          day: '2026-12-01',
        ),
      ];
      final first = brainDueReminders(_input(khata: khata, orders: orders));
      final second = brainDueReminders(_input(khata: khata, orders: orders));
      expect(first.length, second.length);
      expect(first.first.title, second.first.title);
      expect(khata.single.amount, 5000);
      expect(orders.single.paidAmount, 4000);
    });
  });
}
