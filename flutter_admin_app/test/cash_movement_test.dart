import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';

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

/// Day 1: cash bills 5000 + Wasool 1000 − loan 500 − vendor 2000 −
/// expense 300 = net 3200. No closing record unless a test adds one.
List<CashFlowEvent> _day1Events() => [
      _event(CashFlowKind.cashSale, _day1, 5000),
      _event(CashFlowKind.khataReceived, _day1, 1000),
      _event(CashFlowKind.khataLoan, _day1, 500),
      _event(CashFlowKind.vendorPayment, _day1, 2000),
      _event(CashFlowKind.expense, _day1, 300),
    ];

CashMovement _movement(
  CashMovementKind kind,
  DateTime day,
  double amount, {
  String sourcePool = 'cash',
  String? cashSource,
}) {
  return CashMovement(
    id: 'm-${kind.name}-${day.day}',
    kind: kind,
    sourcePool: sourcePool,
    amount: amount,
    note: 'test',
    timestamp: DateTime(day.year, day.month, day.day, 12).toIso8601String(),
    cashSource: cashSource,
  );
}

DailyClosingModel _closing(DateTime day, double cash, double online) {
  final key =
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  return DailyClosingModel(
    id: 'c-$key',
    date: key,
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '${key}T23:00:00',
  );
}

void main() {
  group('movement deltas', () {
    test('deposit leaves cash and credits online', () {
      final m = _movement(CashMovementKind.deposit, _day1, 1000);
      expect(movementCashDelta(m), -1000);
      expect(movementOnlineDelta(m), 1000);
      expect(cashMovementDescription(m), 'Cash → Online deposit');
    });

    test('withdrawal credits cash and leaves online', () {
      final m = _movement(CashMovementKind.withdrawal, _day1, 1000);
      expect(movementCashDelta(m), 1000);
      expect(movementOnlineDelta(m), -1000);
      expect(cashMovementDescription(m), 'Online → Cash withdrawal');
    });

    test('owner draw deducts only its source pool', () {
      final cash = _movement(
        CashMovementKind.ownerDraw,
        _day1,
        800,
        sourcePool: 'cash',
      );
      expect(movementCashDelta(cash), -800);
      expect(movementOnlineDelta(cash), 0);
      final online = _movement(
        CashMovementKind.ownerDraw,
        _day1,
        800,
        sourcePool: 'online',
      );
      expect(movementCashDelta(online), 0);
      expect(movementOnlineDelta(online), -800);
    });
  });

  group('CashMovement.tryFromMap', () {
    test('parses stored kinds and pools', () {
      final m = CashMovement.tryFromMap('k1', {
        'kind': 'owner_draw',
        'source_pool': 'online',
        'amount': 500,
        'note': 'draw',
        'timestamp': '2026-11-28T12:00:00',
      });
      expect(m, isNotNull);
      expect(m!.kind, CashMovementKind.ownerDraw);
      expect(m.sourcePool, 'online');
      expect(m.amount, 500);
    });

    test('rejects unknown kinds, non-positive amounts, bad timestamps', () {
      expect(
        CashMovement.tryFromMap('k', {
          'kind': 'teleport',
          'amount': 500,
          'timestamp': '2026-11-28T12:00:00',
        }),
        isNull,
      );
      expect(
        CashMovement.tryFromMap('k', {
          'kind': 'deposit',
          'amount': 0,
          'timestamp': '2026-11-28T12:00:00',
        }),
        isNull,
      );
      expect(
        CashMovement.tryFromMap('k', {
          'kind': 'deposit',
          'amount': 500,
          'timestamp': 'not a date',
        }),
        isNull,
      );
    });
  });

  group('summarizeDailyCash with movements', () {
    test('a today\'s-cash deposit is operating out: it enters the till check, not the balance twice', () {
      final base = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
      );
      final moved = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [_movement(CashMovementKind.deposit, _day2, 1000)],
      );
      expect(base.openingCash, 3200);
      expect(moved.movementCashNet, -1000);
      expect(moved.movementOnlineNet, 1000);
      // The deposit left the drawer today, so it is today's cash
      // out and the till check expects 1,000 less — but with no
      // closing there is no inference, so the sale figures do not
      // move, and the balance drops by exactly the deposit (never
      // twice: the unclosed-day add-back in fromParts cancels the
      // operating-out leg, the movement delta carries the real
      // −1,000).
      expect(moved.todayDepositOut, 1000);
      expect(moved.todayCashOut, 1000);
      expect(moved.expectedTillCash, base.expectedTillCash - 1000);
      expect(moved.closingCashBalance, 2200);
      expect(moved.closingOnlineBalance, 1000);
      expect(moved.extraCashSales, base.extraCashSales);
      expect(moved.extraOnlineSales, base.extraOnlineSales);
      expect(moved.effectiveCashSales, base.effectiveCashSales);
      expect(moved.effectiveOnlineSales, base.effectiveOnlineSales);
      // The summarize path carries no udhaar term, so the sale is
      // the effective cash + effective online sales.
      expect(
        moved.effectiveCashSales + moved.effectiveOnlineSales,
        base.effectiveCashSales + base.effectiveOnlineSales,
      );
      expect(moved.cashSales, base.cashSales);
      // The same deposit from saved cash enters neither the till
      // check nor today's out — only the pool balances move.
      final saved = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [
          _movement(
            CashMovementKind.deposit,
            _day2,
            1000,
            cashSource: 'saved',
          ),
        ],
      );
      expect(saved.todayDepositOut, 0);
      expect(saved.todayCashOut, 0);
      expect(saved.expectedTillCash, base.expectedTillCash);
      expect(saved.closingCashBalance, 2200);
      expect(saved.closingOnlineBalance, 1000);
    });

    test('withdrawal and owner draws move only their pools', () {
      final withdrawn = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [_movement(CashMovementKind.withdrawal, _day2, 1500)],
      );
      expect(withdrawn.closingCashBalance, 4700);
      expect(withdrawn.closingOnlineBalance, -1500);

      final drawn = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [
          _movement(CashMovementKind.ownerDraw, _day2, 800),
          _movement(
            CashMovementKind.ownerDraw,
            _day2,
            800,
            sourcePool: 'online',
          ),
        ],
      );
      expect(drawn.closingCashBalance, 2400);
      expect(drawn.closingOnlineBalance, -800);
      expect(drawn.movementCount, 2);
    });

    test('a today\'s-cash deposit plus a closing raises the sale by the deposit', () {
      final records = {_day2: _closing(_day2, 4000, 0)};
      final events = [
        ..._day1Events(),
        _event(CashFlowKind.cashSale, _day2, 2000),
      ];
      // Without the movement the count recovers 2000 unbilled cash.
      final base = summarizeDailyCash(
        _day2,
        events,
        onlineEvents: const [],
        closingRecordsByDay: records,
      );
      expect(base.extraCashSales, 2000);
      // The deposit left the drawer today: the till check recovers
      // it as unbilled sales, so the sale rises by exactly the
      // deposit — while the closing balance still drops by exactly
      // the deposit (the inferred sale and the operating-out leg
      // cancel there).
      final moved = summarizeDailyCash(
        _day2,
        events,
        onlineEvents: const [],
        closingRecordsByDay: records,
        movements: [_movement(CashMovementKind.deposit, _day2, 1000)],
      );
      expect(moved.todayDepositOut, 1000);
      expect(moved.extraCashSales, 3000);
      expect(moved.effectiveCashSales, 5000);
      expect(moved.effectiveOnlineSales, 0);
      expect(
        moved.effectiveCashSales + moved.effectiveOnlineSales,
        base.effectiveCashSales + base.effectiveOnlineSales + 1000,
      );
      expect(moved.closingCashBalance, base.closingCashBalance - 1000);
      expect(moved.closingOnlineBalance, 1000);
      // The same deposit from saved cash never touches the sale: the
      // till check and the sale stand, only the pools move.
      final saved = summarizeDailyCash(
        _day2,
        events,
        onlineEvents: const [],
        closingRecordsByDay: records,
        movements: [
          _movement(
            CashMovementKind.deposit,
            _day2,
            1000,
            cashSource: 'saved',
          ),
        ],
      );
      expect(saved.extraCashSales, 2000);
      expect(saved.effectiveCashSales, 4000);
      expect(
        saved.effectiveCashSales + saved.effectiveOnlineSales,
        base.effectiveCashSales + base.effectiveOnlineSales,
      );
      expect(saved.closingCashBalance, base.closingCashBalance - 1000);
      expect(saved.closingOnlineBalance, 1000);
    });

    test('an earlier-day movement rolls into the next opening', () {
      final s = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [_movement(CashMovementKind.deposit, _day1, 1000)],
      );
      expect(s.openingCash, 2200);
      expect(s.openingOnline, 1000);
    });

    test('a movement on a closed earlier day is not lost to the take', () {
      final records = {_day1: _closing(_day1, 3500, 0)};
      final s = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        closingRecordsByDay: records,
        movements: [_movement(CashMovementKind.deposit, _day1, 1000)],
      );
      // Take 3500, then the deposit moves 1000 out of cash.
      expect(s.openingCash, 2500);
      expect(s.openingOnline, 1000);
    });

    test('a prior-month movement never enters this month opening', () {
      final s = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        movements: [
          _movement(
            CashMovementKind.deposit,
            DateTime(2026, 10, 31),
            1000,
          ),
        ],
      );
      expect(s.openingCash, 3200);
      expect(s.openingOnline, 0);
    });
  });

  group('closed-day refunds', () {
    test('decision helper: only a closed prior day posts to today', () {
      final closed = {_day1};
      expect(
        closedDayRefundPostsToToday(
          saleDay: _day1,
          today: _day2,
          closedDays: closed,
        ),
        isTrue,
      );
      expect(
        closedDayRefundPostsToToday(
          saleDay: _day2,
          today: _day2,
          closedDays: closed,
        ),
        isFalse,
      );
      expect(
        closedDayRefundPostsToToday(
          saleDay: _day1,
          today: _day2,
          closedDays: {},
        ),
        isFalse,
      );
      expect(
        closedDayRefundPostsToToday(
          saleDay: _day2,
          today: _day1,
          closedDays: closed,
        ),
        isFalse,
      );
    });

    test('cash refund hits today and leaves yesterday untouched', () {
      final records = {_day1: _closing(_day1, 5000, 0)};
      final yesterday = summarizeDailyCash(
        _day1,
        _day1Events(),
        onlineEvents: const [],
        closingRecordsByDay: records,
      );
      expect(yesterday.closingCashTake, 5000);
      expect(yesterday.countedClosing, 5000);

      final refund = SaleRefundOutflow(
        saleId: '5',
        amount: 1200,
        paymentMethod: 'Cash',
        timestamp: DateTime(2026, 11, 29, 12).toIso8601String(),
      );
      final today = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        closingRecordsByDay: records,
        refunds: [refund],
      );
      expect(today.openingCash, 5000);
      expect(today.refundCashOut, 1200);
      expect(today.refundCashCount, 1);
      expect(today.closingCashBalance, 3800);
      expect(today.totalOut, 1200);
      // Yesterday, recomputed with the same inputs, is identical:
      // the refund was never written onto its day.
      final yesterdayAgain = summarizeDailyCash(
        _day1,
        _day1Events(),
        onlineEvents: const [],
        closingRecordsByDay: records,
      );
      expect(yesterdayAgain.closingCashTake, 5000);
      expect(yesterdayAgain.extraCashSales, yesterday.extraCashSales);
      expect(yesterdayAgain.closingCashBalance,
          yesterday.closingCashBalance);
    });

    test('online refund moves only the online balance', () {
      final today = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        refunds: [
          SaleRefundOutflow(
            saleId: '6',
            amount: 700,
            paymentMethod: 'Bank Transfer',
            timestamp: DateTime(2026, 11, 29, 12).toIso8601String(),
          ),
        ],
      );
      expect(today.refundOnlineOut, 700);
      expect(today.refundCashOut, 0);
      expect(today.closingOnlineBalance, -700);
      expect(today.closingCashBalance, 3200);
    });

    test('a khata-leg refund moves no pool money', () {
      final today = summarizeDailyCash(
        _day2,
        _day1Events(),
        onlineEvents: const [],
        refunds: [
          SaleRefundOutflow(
            saleId: '7',
            amount: 700,
            paymentMethod: 'Khata (Udhaar)',
            timestamp: DateTime(2026, 11, 29, 12).toIso8601String(),
          ),
        ],
      );
      expect(today.refundsToday, hasLength(1));
      expect(today.refundCashOut, 0);
      expect(today.refundOnlineOut, 0);
      expect(today.closingCashBalance, 3200);
    });

    test('refund bucket predicates are disjoint', () {
      expect(refundMovesCash('Cash'), isTrue);
      expect(refundMovesOnline('Cash'), isFalse);
      expect(refundMovesCash('Bank Transfer'), isFalse);
      expect(refundMovesOnline('Bank Transfer'), isTrue);
      expect(refundMovesCash('Khata (Udhaar)'), isFalse);
      expect(refundMovesOnline('Khata (Udhaar)'), isFalse);
    });
  });

  group('summarizeMonthCash with movements', () {
    test('a deposit is cash out of the month drawer', () {
      final base = summarizeMonthCash(_day1, _day1Events(), []);
      expect(base.cashIn, 6000);
      expect(base.cashOut, 2800);
      final moved = summarizeMonthCash(
        _day1,
        _day1Events(),
        [],
        movements: [_movement(CashMovementKind.deposit, _day1, 1000)],
      );
      expect(moved.cashOut, 3800);
      expect(moved.net, 2200);
    });

    test('a cash refund is cash out of the month drawer', () {
      final s = summarizeMonthCash(
        _day1,
        _day1Events(),
        [],
        refunds: [
          SaleRefundOutflow(
            saleId: '5',
            amount: 1200,
            paymentMethod: 'Cash',
            timestamp: DateTime(2026, 11, 28, 15).toIso8601String(),
          ),
        ],
      );
      expect(s.cashOut, 4000);
    });
  });
}
