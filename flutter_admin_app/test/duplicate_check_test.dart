import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';

void main() {
  final day = DateTime(2026, 12, 2);
  final otherDay = DateTime(2026, 12, 1);

  group('sale duplicates', () {
    test('describe names the items, method and day', () {
      final hit = DuplicateHit(
        kind: 'sale',
        amount: 500,
        date: day,
        method: 'Cash',
        itemSummary: '2 × Atta',
      );
      expect(hit.describe(), contains('2 × Atta'));
      expect(hit.describe(), contains('via Cash'));
      expect(hit.describe(), contains('2 Dec 2026'));
    });

    test('describe names the khata customer for a credit sale', () {
      final hit = DuplicateHit(
        kind: 'sale',
        amount: 500,
        date: day,
        method: 'Khata (Udhaar)',
        itemSummary: '2 × Atta',
        party: 'Jamshad Mamu',
      );
      expect(hit.describe(), contains('for Jamshad Mamu'));
    });
  });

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

  group('rolling 2-minute fingerprint (Phase 5)', () {
    EntryFingerprint khata(String party, double amount, String dir) =>
        EntryFingerprint(party: party, type: 'khata:$dir', amount: amount);

    test('same party/type/amount within 2 min prompts', () {
      var now = DateTime(2026, 12, 5, 12, 0);
      final reg = RecentEntryFingerprints(now: () => now);
      final fp = khata('Jamshad Mamu', 700, 'LOAN');
      expect(reg.seenRecently(fp), false);
      reg.record(fp);
      expect(reg.seenRecently(khata('Jamshad Mamu', 700, 'LOAN')), true);
      now = now.add(const Duration(minutes: 1, seconds: 59));
      expect(reg.seenRecently(khata('Jamshad Mamu', 700, 'LOAN')), true);
    });

    test('different amount does not prompt', () {
      final reg = RecentEntryFingerprints();
      reg.record(khata('Jamshad Mamu', 700, 'LOAN'));
      expect(reg.seenRecently(khata('Jamshad Mamu', 701, 'LOAN')), false);
    });

    test('different direction does not prompt (loan vs wasool)', () {
      final reg = RecentEntryFingerprints();
      reg.record(khata('Jamshad Mamu', 700, 'LOAN'));
      expect(reg.seenRecently(khata('Jamshad Mamu', 700, 'PAYMENT')), false);
    });

    test('different party does not prompt', () {
      final reg = RecentEntryFingerprints();
      reg.record(khata('Jamshad Mamu', 700, 'LOAN'));
      expect(reg.seenRecently(khata('Zia ur Rehman', 700, 'LOAN')), false);
    });

    test('after 2 min no prompt (window expires)', () {
      var now = DateTime(2026, 12, 5, 12, 0);
      final reg = RecentEntryFingerprints(now: () => now);
      final fp = khata('Jamshad Mamu', 700, 'LOAN');
      reg.record(fp);
      now = now.add(const Duration(minutes: 2));
      expect(reg.seenRecently(fp), false);
      now = now.add(const Duration(minutes: 30));
      expect(reg.seenRecently(fp), false);
    });

    test('normalization: case/spacing/punctuation variants match', () {
      final reg = RecentEntryFingerprints();
      reg.record(khata('Jamshad  Mamu', 700, 'LOAN'));
      expect(reg.seenRecently(khata('jamshad mamu', 700, 'LOAN')), true);
      expect(reg.seenRecently(khata('Jamshad-Mamu!', 700, 'LOAN')), true);
      expect(
        normalizeFingerprintParty('  Electricity   Bill '),
        'electricity bill',
      );
    });

    test('expense fingerprints use label + amount', () {
      final reg = RecentEntryFingerprints();
      final fp = EntryFingerprint(
        party: 'Electricity Bill',
        type: 'expense',
        amount: 2500,
      );
      reg.record(fp);
      expect(
        reg.seenRecently(EntryFingerprint(
          party: 'electricity bill',
          type: 'expense',
          amount: 2500,
        )),
        true,
      );
      expect(
        reg.seenRecently(EntryFingerprint(
          party: 'Electricity Bill',
          type: 'expense',
          amount: 2501,
        )),
        false,
      );
    });
  });
}
