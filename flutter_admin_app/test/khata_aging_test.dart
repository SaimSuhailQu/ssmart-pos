import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

void main() {
  final now = DateTime(2026, 12, 5, 12);

  DateTime daysAgo(int d) => now.subtract(Duration(days: d));

  group('khataAgingBand', () {
    test('no payment date shows no badge, even with a balance', () {
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: null, now: now),
        KhataAgingBand.none,
      );
      expect(khataAgingBadgeLabel(KhataAgingBand.none), isNull);
    });

    test('zero or credit balance never ages', () {
      expect(
        khataAgingBand(balance: 0, lastPaymentDate: daysAgo(60), now: now),
        KhataAgingBand.none,
      );
      expect(
        khataAgingBand(balance: -100, lastPaymentDate: daysAgo(60), now: now),
        KhataAgingBand.none,
      );
    });

    test('under 7 days is fresh (no badge)', () {
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(6), now: now),
        KhataAgingBand.none,
      );
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(0), now: now),
        KhataAgingBand.none,
      );
    });

    test('7-14 days is the 7d band', () {
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(7), now: now),
        KhataAgingBand.sevenDays,
      );
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(14), now: now),
        KhataAgingBand.sevenDays,
      );
      expect(khataAgingBadgeLabel(KhataAgingBand.sevenDays), '7d+');
    });

    test('15-29 days is the 15d band', () {
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(15), now: now),
        KhataAgingBand.fifteenDays,
      );
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(29), now: now),
        KhataAgingBand.fifteenDays,
      );
      expect(khataAgingBadgeLabel(KhataAgingBand.fifteenDays), '15d+');
    });

    test('30+ days is the 30d band and overdue', () {
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(30), now: now),
        KhataAgingBand.thirtyDays,
      );
      expect(
        khataAgingBand(balance: 5000, lastPaymentDate: daysAgo(90), now: now),
        KhataAgingBand.thirtyDays,
      );
      expect(khataAgingBadgeLabel(KhataAgingBand.thirtyDays), '30d+');
      expect(
        isKhataOverdue(balance: 5000, lastPaymentDate: daysAgo(30), now: now),
        true,
      );
      expect(
        isKhataOverdue(balance: 5000, lastPaymentDate: daysAgo(29), now: now),
        false,
      );
      expect(
        isKhataOverdue(balance: 5000, lastPaymentDate: null, now: now),
        false,
      );
    });

    test('future payment date clamps to fresh, never negative', () {
      expect(
        daysSinceLastKhataPayment(
          lastPaymentDate: now.add(const Duration(days: 3)),
          now: now,
        ),
        0,
      );
    });
  });

  group('lastKhataPaymentDate', () {
    test('latest PAYMENT wins; LOAN entries never move the clock', () {
      final entries = [
        {'type': 'LOAN', 'amount': 1000, 'timestamp': '2026-12-04T10:00:00'},
        {'type': 'PAYMENT', 'amount': 400, 'timestamp': '2026-11-20T10:00:00'},
        {'type': 'PAYMENT', 'amount': 200, 'timestamp': '2026-11-25 10:00:00'},
      ];
      final last = lastKhataPaymentDate(entries);
      expect(last, isNotNull);
      expect(last!.year, 2026);
      expect(last.month, 11);
      expect(last.day, 25);
    });

    test('no PAYMENT entry returns null (no badge, not a loan date)', () {
      final entries = [
        {'type': 'LOAN', 'amount': 1000, 'timestamp': '2026-12-04T10:00:00'},
      ];
      expect(lastKhataPaymentDate(entries), isNull);
    });

    test('unparseable timestamps are skipped', () {
      final entries = [
        {'type': 'PAYMENT', 'amount': 100, 'timestamp': 'not a date'},
        {'type': 'PAYMENT', 'amount': 100, 'timestamp': '2026-11-01T10:00:00'},
      ];
      expect(lastKhataPaymentDate(entries)!.day, 1);
    });
  });

  group('khataLedgerTotals', () {
    test('LOAN and PAYMENT sums split correctly', () {
      final totals = khataLedgerTotals([
        {'type': 'LOAN', 'amount': 1000},
        {'type': 'PAYMENT', 'amount': 400},
        {'type': 'LOAN', 'amount': '250'},
        {'amount': 100}, // missing type reads as LOAN
      ]);
      expect(totals.totalUdhaar, 1350);
      expect(totals.totalWasool, 400);
    });
  });

  group('overdueKhataRowsFirst', () {
    test('overdue only, longest-waiting first', () {
      final rows = [
        ('a', 'Ali', 1000.0),
        ('b', 'Bilal', 5000.0),
        ('c', 'Chacha', 2000.0),
        ('d', 'Daud', 9000.0),
      ];
      final lastPay = <String, DateTime?>{
        'a': daysAgo(45),
        'b': daysAgo(31),
        'c': daysAgo(10),
        'd': null,
      };
      final out = overdueKhataRowsFirst(
        rows: rows,
        lastPaymentByKey: lastPay,
        keyOf: (r) => r.$1,
        balanceOf: (r) => r.$3,
        nameOf: (r) => r.$2,
        now: now,
      );
      expect(out.map((r) => r.$1).toList(), ['a', 'b']);
    });

    test('ties break by larger balance, then name', () {
      final rows = [
        ('a', 'Zed', 1000.0),
        ('b', 'Ali', 5000.0),
        ('c', 'Mid', 3000.0),
      ];
      final lastPay = <String, DateTime?>{
        'a': daysAgo(40),
        'b': daysAgo(40),
        'c': daysAgo(40),
      };
      final out = overdueKhataRowsFirst(
        rows: rows,
        lastPaymentByKey: lastPay,
        keyOf: (r) => r.$1,
        balanceOf: (r) => r.$3,
        nameOf: (r) => r.$2,
        now: now,
      );
      expect(out.map((r) => r.$1).toList(), ['b', 'c', 'a']);
    });
  });
}
