import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';

void main() {
  final day = DateTime(2026, 12, 2);
  final otherDay = DateTime(2026, 12, 1);

  group('vendor payment duplicates', () {
    final payments = [
      {
        'amount': 3000,
        'payment_method': 'Cash',
        'timestamp': '2026-12-02T12:00:00.000',
      },
      {
        'amount': 5000,
        'payment_method': 'Bank Transfer',
        'timestamp': '2026-12-02 12:00:00.000',
      },
    ];

    test('exact match hits', () {
      final hit = findVendorPaymentDuplicate(
        payments: payments,
        amount: 3000,
        date: day,
        method: 'Cash',
        poLabel: 'PO #18',
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'payment');
      expect(hit.describe(), contains('PO #18'));
      expect(hit.describe(), contains('already recorded'));
    });

    test('different method does not hit', () {
      expect(
        findVendorPaymentDuplicate(
          payments: payments,
          amount: 3000,
          date: day,
          method: 'JazzCash',
        ),
        isNull,
      );
    });

    test('different date does not hit', () {
      expect(
        findVendorPaymentDuplicate(
          payments: payments,
          amount: 3000,
          date: otherDay,
          method: 'Cash',
        ),
        isNull,
      );
    });

    test('different amount does not hit', () {
      expect(
        findVendorPaymentDuplicate(
          payments: payments,
          amount: 3001,
          date: day,
          method: 'Cash',
        ),
        isNull,
      );
    });

    test('string amount and space-separated timestamp still hit', () {
      final hit = findVendorPaymentDuplicate(
        payments: [
          {
            'amount': '5000',
            'payment_method': 'Bank Transfer',
            'timestamp': '2026-12-02 12:00:00.000',
          }
        ],
        amount: 5000,
        date: day,
        method: 'Bank Transfer',
      );
      expect(hit, isNotNull);
    });

    test('unparseable timestamp never hits', () {
      expect(
        findVendorPaymentDuplicate(
          payments: [
            {'amount': 3000, 'payment_method': 'Cash', 'timestamp': 'soon'}
          ],
          amount: 3000,
          date: day,
          method: 'Cash',
        ),
        isNull,
      );
    });

    test('non-map rows are skipped', () {
      expect(
        findVendorPaymentDuplicate(
          payments: ['junk', 42],
          amount: 3000,
          date: day,
          method: 'Cash',
        ),
        isNull,
      );
    });
  });

  group('vendor bill duplicates', () {
    final entries = [
      {'amount': 8520, 'timestamp': '2026-12-02T12:00:00.000'},
    ];

    test('exact match hits', () {
      final hit = findVendorBillDuplicate(
        entries: entries,
        amount: 8520,
        date: day,
        poLabel: 'PO #18',
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'bill');
    });

    test('different amount does not hit', () {
      expect(
        findVendorBillDuplicate(entries: entries, amount: 8000, date: day),
        isNull,
      );
    });
  });

  group('khata duplicates', () {
    final entries = [
      {
        'type': 'LOAN',
        'amount': 700,
        'timestamp': '2026-12-02T09:00:00.000',
      },
    ];

    test('same direction hits', () {
      final hit = findKhataDuplicate(
        entries: entries,
        amount: 700,
        date: day,
        type: 'LOAN',
      );
      expect(hit, isNotNull);
      expect(hit!.describe(), contains('loan'));
    });

    test('opposite direction does not hit', () {
      expect(
        findKhataDuplicate(
          entries: entries,
          amount: 700,
          date: day,
          type: 'PAYMENT',
        ),
        isNull,
      );
    });

    test('different day does not hit', () {
      expect(
        findKhataDuplicate(
          entries: entries,
          amount: 700,
          date: otherDay,
          type: 'LOAN',
        ),
        isNull,
      );
    });
  });

  group('expense duplicates', () {
    final expenses = [
      {
        'amount': 2500,
        'description': 'Electricity Bill',
        'timestamp': '2026-12-02T10:00:00.000',
      },
    ];

    test('normalised label hits', () {
      final hit = findExpenseDuplicate(
        expenses: expenses,
        amount: 2500,
        date: day,
        label: 'electricity  bill!',
      );
      expect(hit, isNotNull);
      expect(hit!.kind, 'expense');
    });

    test('different label does not hit', () {
      expect(
        findExpenseDuplicate(
          expenses: expenses,
          amount: 2500,
          date: day,
          label: 'gas bill',
        ),
        isNull,
      );
    });

    test('different amount does not hit', () {
      expect(
        findExpenseDuplicate(
          expenses: expenses,
          amount: 2600,
          date: day,
          label: 'electricity bill',
        ),
        isNull,
      );
    });
  });
}
