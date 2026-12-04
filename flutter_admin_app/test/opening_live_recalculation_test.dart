import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Phase 2 item 3b — backdate protection, VERIFIED as computed-live.
///
/// There is no stored/cached opening snapshot anywhere in the app:
/// `summarizeDailyCash` (lib/models/daily_cash.dart) walks the full
/// event history on every call and derives openingCash/openingOnline
/// from the events + closing takes it is handed, and the desktop
/// mirror (`src/utils/dailyCash.ts:summarizeDailyCash`) does the
/// same from the rows `getDailyCashRows` reads live from SQLite on
/// every load. No cache exists to invalidate, so no invalidation
/// machinery was built. These tests pin the consequence: a
/// backdated edit changes the next opening on the very next
/// computation, with no cache to clear and no stale figure possible.
///
/// If a cached opening snapshot is ever introduced, these tests
/// must be extended with an invalidation test for it.
final _day1 = DateTime(2026, 11, 28);
final _day2 = DateTime(2026, 11, 29);

CashFlowEvent _event(CashFlowKind kind, DateTime day, double amount) {
  return CashFlowEvent(
    kind: kind,
    day: day,
    amount: amount,
    label: kind.name,
    timestamp: DateTime(day.year, day.month, day.day, 10),
  );
}

void main() {
  group('openings are computed live from events', () {
    test('a backdated cash sale raises the next opening immediately', () {
      final before = summarizeDailyCash(_day2, [
        _event(CashFlowKind.cashSale, _day1, 5000),
      ]);
      expect(before.openingCash, 5000);

      // The same computation, now including a sale backdated onto
      // day 1 (e.g. an entry edited to an earlier date): the opening
      // recalculates from the new event list, nothing cached.
      final after = summarizeDailyCash(_day2, [
        _event(CashFlowKind.cashSale, _day1, 5000),
        _event(CashFlowKind.cashSale, _day1, 1000),
      ]);
      expect(after.openingCash, 6000);
    });

    test('a backdated outflow lowers the next opening immediately', () {
      final before = summarizeDailyCash(_day2, [
        _event(CashFlowKind.cashSale, _day1, 5000),
      ]);
      final after = summarizeDailyCash(_day2, [
        _event(CashFlowKind.cashSale, _day1, 5000),
        _event(CashFlowKind.vendorPayment, _day1, 2000),
      ]);
      expect(before.openingCash, 5000);
      expect(after.openingCash, 3000);
    });

    test('a backdated online sale raises the next opening online', () {
      final online = [
        CashFlowEvent(
          kind: CashFlowKind.onlineSale,
          day: _day1,
          amount: 2000,
          label: 'onlineSale',
          timestamp: DateTime(2026, 11, 28, 10),
        ),
      ];
      final before = summarizeDailyCash(
        _day2,
        const [],
        onlineEvents: const [],
      );
      final after = summarizeDailyCash(
        _day2,
        const [],
        onlineEvents: online,
      );
      expect(before.openingOnline, 0);
      expect(after.openingOnline, 2000);
    });

    test('the computation is pure: same inputs, same opening, twice', () {
      final events = [_event(CashFlowKind.cashSale, _day1, 5000)];
      final first = summarizeDailyCash(_day2, events);
      final second = summarizeDailyCash(_day2, events);
      expect(second.openingCash, first.openingCash);
      expect(second.closingCashBalance, first.closingCashBalance);
    });
  });
}
