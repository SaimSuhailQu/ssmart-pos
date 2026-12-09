import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_self_check.dart';
import 'package:ssmart_pos_admin/core/brain/brain_shop.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec7 = DateTime(2026, 12, 7);
final _dec8 = DateTime(2026, 12, 8);
final _dec9 = DateTime(2026, 12, 9);
final _dec1 = DateTime(2026, 12, 1);

Sale _sale({
  required double total,
  required String paymentMethod,
  String timestamp = '2026-12-07T10:00:00',
}) {
  return Sale(
    id: '1765000000000',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
  );
}

PurchaseOrderModel _po({
  required List<Map<String, dynamic>> payments,
}) {
  return PurchaseOrderModel(
    id: 18,
    vendorId: 34,
    vendorName: 'Test Vendor',
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'open',
    totalCost: 10000,
    paidAmount: 0,
    paymentStatus: 'unpaid',
    timestamp: '2026-12-07T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

KhataCashEntry _khata({
  required String customerId,
  required String type,
  required double amount,
  String key = 'k1',
  String timestamp = '2026-12-07T12:00:00',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: 'Cash',
    timestamp: timestamp,
    quickName: '',
  );
}

DailyClosingModel _closing({
  required String date,
  required double total,
  required double cashAmount,
  required double onlineAmount,
  String timestamp = '2026-12-07T21:00:00',
}) {
  return DailyClosingModel(
    id: 'c1',
    date: date,
    total: total,
    cashAmount: cashAmount,
    onlineAmount: onlineAmount,
    timestamp: timestamp,
  );
}

/// The Dec 7 raw nodes — the same live figures the v2.7.99/115
/// tests pin (cash bills 300, udhaar bills 4,250, wasool 9,820 =
/// same-day 6,000 + older 3,820, vendor payments 4,450 today +
/// 2,000 saved, the 6,000 loan in today's cash, closing count
/// 12,320 cash / 2,130 online, the 3,000 today's-cash deposit with
/// the 6,390 deposit correction-paired and excluded, adjustments
/// +6,390 / −4, movements −9,590).
BrainSelfCheckInput _dec7Input({
  double displayedClosingCash = 16810,
  double displayedSale = 28330,
}) {
  final totals = dashboardDayTotals(
    day: _dec7,
    sales: [
      _sale(total: 300, paymentMethod: 'Cash'),
      _sale(total: 4250, paymentMethod: 'Khata (Udhaar)'),
    ],
    expenses: const [],
    orders: [
      _po(payments: [
        {
          'amount': 4450,
          'payment_method': 'Cash',
          'timestamp': '2026-12-07T11:00:00',
        },
        {
          'amount': 2000,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-07T19:55:00',
        },
      ]),
    ],
    khata: [
      _khata(customerId: '1', type: 'PAYMENT', amount: 6000, key: 'w1'),
      _khata(customerId: '1', type: 'PAYMENT', amount: 3820, key: 'w2'),
      _khata(customerId: '1', type: 'LOAN', amount: 6000, key: 'l1'),
    ],
    closings: [
      _closing(
        date: '2026-12-07',
        total: 14450,
        cashAmount: 12320,
        onlineAmount: 2130,
      ),
    ],
    movements: [
      CashMovement(
        id: 'm1',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 3000,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'today',
      ),
      CashMovement(
        id: 'm2',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 6390,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'today',
      ),
      CashMovement(
        id: 'm3',
        kind: CashMovementKind.ownerDraw,
        sourcePool: 'cash',
        amount: 200,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'saved',
      ),
    ],
    adjustments: [
      DailyCashAdjustment(
        id: 'a1',
        amount: 6390,
        reason: 'Re-baseline',
        timestamp: '2026-12-07T15:00:00',
      ),
      DailyCashAdjustment(
        id: 'a2',
        amount: -4,
        reason: 'Correction',
        timestamp: '2026-12-07T16:00:00',
      ),
    ],
  );
  // The model itself must read the locked Dec 7 figures first —
  // the check agreeing with a moved model would prove nothing.
  expect(totals.totalSale, 28330);
  expect(totals.accounting.effectiveCashIn, 21950);
  expect(totals.accounting.cashOut, 15450);
  return BrainSelfCheckInput(
    day: _dec7,
    sales: [
      _sale(total: 300, paymentMethod: 'Cash'),
      _sale(total: 4250, paymentMethod: 'Khata (Udhaar)'),
    ],
    expenses: const [],
    orders: [
      _po(payments: [
        {
          'amount': 4450,
          'payment_method': 'Cash',
          'timestamp': '2026-12-07T11:00:00',
        },
        {
          'amount': 2000,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-07T19:55:00',
        },
      ]),
    ],
    khata: [
      _khata(customerId: '1', type: 'PAYMENT', amount: 6000, key: 'w1'),
      _khata(customerId: '1', type: 'PAYMENT', amount: 3820, key: 'w2'),
      _khata(customerId: '1', type: 'LOAN', amount: 6000, key: 'l1'),
    ],
    closings: [
      _closing(
        date: '2026-12-07',
        total: 14450,
        cashAmount: 12320,
        onlineAmount: 2130,
      ),
    ],
    movements: [
      CashMovement(
        id: 'm1',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 3000,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'today',
      ),
      CashMovement(
        id: 'm2',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 6390,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'today',
      ),
      CashMovement(
        id: 'm3',
        kind: CashMovementKind.ownerDraw,
        sourcePool: 'cash',
        amount: 200,
        note: 'test',
        timestamp: '2026-12-07T12:00:00',
        cashSource: 'saved',
      ),
    ],
    adjustments: [
      DailyCashAdjustment(
        id: 'a1',
        amount: 6390,
        reason: 'Re-baseline',
        timestamp: '2026-12-07T15:00:00',
      ),
      DailyCashAdjustment(
        id: 'a2',
        amount: -4,
        reason: 'Correction',
        timestamp: '2026-12-07T16:00:00',
      ),
    ],
    // The locked Dec 7 figures: opening 9,694 (Dec 6's closing),
    // closing 16,810 = drawer 12,320 + pile 4,490.
    openingCash: 9694,
    displayedSale: displayedSale,
    displayedCashIn: totals.accounting.effectiveCashIn,
    displayedCashOut: totals.accounting.cashOut,
    displayedClosingCash: displayedClosingCash,
    displayedDrawer: 12320,
    displayedPile: 4490,
    yesterdayClosingCash: 9694,
    yesterdayCashShortage: 0,
  );
}

/// The Dec 8 raw nodes — live Dec 8 after the 23:33 count: drawer
/// counted 19,980, all-udhaar bills 7,790, older Wasool 6,100
/// (500 + 4,500 + 1,060 Babu Rao + 40 Sahib Khan) straight to the
/// pile, saved-cash payouts 17,570, two saved-cash deposits 500 +
/// 2,500 (Cash → Online, pool transfers −3,000), opening 16,810
/// (the corrected Dec 7 closing).
BrainSelfCheckInput _dec8Input({
  double displayedSale = 27770,
  double displayedClosingCash = 22320,
  double displayedCashIn = 19980,
  double displayedCashOut = 17570,
  double? displayedDrawer = 19980,
  double? displayedPile = 2340,
}) {
  final totals = dashboardDayTotals(
    day: _dec8,
    sales: [
      _sale(
        total: 7790,
        paymentMethod: 'Khata (Udhaar)',
        timestamp: '2026-12-08T10:00:00',
      ),
    ],
    expenses: const [],
    orders: [
      _po(payments: [
        {
          'amount': 17570,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-08T13:00:00',
        },
      ]),
    ],
    khata: [
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 500,
          key: 'w1',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 4500,
          key: 'w2',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 1060,
          key: 'w3',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 40,
          key: 'w4',
          timestamp: '2026-12-08T17:26:00'),
    ],
    closings: [
      _closing(
        date: '2026-12-08',
        total: 19980,
        cashAmount: 19980,
        onlineAmount: 0,
        timestamp: '2026-12-08T23:33:00',
      ),
    ],
    movements: [
      CashMovement(
        id: 'm-dep-500',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 500,
        note: 'Deposit',
        timestamp: '2026-12-08T12:00:00',
        cashSource: 'saved',
      ),
      CashMovement(
        id: 'm-dep-2500',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 2500,
        note: 'Deposit',
        timestamp: '2026-12-08T12:00:00',
        cashSource: 'saved',
      ),
    ],
  );
  // The model itself must read the restated Dec 8 figures first.
  expect(totals.totalSale, 27770);
  expect(totals.accounting.effectiveCashIn, 19980);
  expect(totals.accounting.cashOut, 17570);
  return BrainSelfCheckInput(
    day: _dec8,
    sales: [
      _sale(
        total: 7790,
        paymentMethod: 'Khata (Udhaar)',
        timestamp: '2026-12-08T10:00:00',
      ),
    ],
    expenses: const [],
    orders: [
      _po(payments: [
        {
          'amount': 17570,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-08T13:00:00',
        },
      ]),
    ],
    khata: [
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 500,
          key: 'w1',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 4500,
          key: 'w2',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 1060,
          key: 'w3',
          timestamp: '2026-12-08T12:00:00'),
      _khata(
          customerId: '1',
          type: 'PAYMENT',
          amount: 40,
          key: 'w4',
          timestamp: '2026-12-08T17:26:00'),
    ],
    closings: [
      _closing(
        date: '2026-12-08',
        total: 19980,
        cashAmount: 19980,
        onlineAmount: 0,
        timestamp: '2026-12-08T23:33:00',
      ),
    ],
    movements: [
      CashMovement(
        id: 'm-dep-500',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 500,
        note: 'Deposit',
        timestamp: '2026-12-08T12:00:00',
        cashSource: 'saved',
      ),
      CashMovement(
        id: 'm-dep-2500',
        kind: CashMovementKind.deposit,
        sourcePool: 'cash',
        amount: 2500,
        note: 'Deposit',
        timestamp: '2026-12-08T12:00:00',
        cashSource: 'saved',
      ),
    ],
    openingCash: 16810,
    displayedSale: displayedSale,
    displayedCashIn: displayedCashIn,
    displayedCashOut: displayedCashOut,
    displayedClosingCash: displayedClosingCash,
    displayedDrawer: displayedDrawer,
    displayedPile: displayedPile,
    yesterdayClosingCash: 16810,
    yesterdayCashShortage: 0,
  );
}

void main() {
  group('brain self-check — agreement (v2.7.117)', () {
    test('Dec 7 locked figures: the screen agrees with the entries', () {
      final result = brainSelfCheck(_dec7Input());
      expect(result.agrees, isTrue);
      expect(result.mismatches, isEmpty);
    });

    test('Dec 8 restated figures: the screen agrees with the entries',
        () {
      final result = brainSelfCheck(_dec8Input());
      expect(result.agrees, isTrue);
      expect(result.mismatches, isEmpty);
    });

    test('an empty unclosed day agrees when opening equals closing',
        () {
      // Dec 9, nothing sold, no count yet: the day opens at Dec 8's
      // closing 22,320 and closes at the same figure.
      final result = brainSelfCheck(BrainSelfCheckInput(
        day: _dec9,
        sales: const [],
        openingCash: 22320,
        displayedSale: 0,
        displayedCashIn: 0,
        displayedCashOut: 0,
        displayedClosingCash: 22320,
        displayedDrawer: null,
        displayedPile: 22320,
        yesterdayClosingCash: 22320,
        yesterdayCashShortage: 0,
      ));
      expect(result.agrees, isTrue);
    });
  });

  group('brain self-check — seeded disagreements', () {
    test('a wrong closing is flagged with both figures named', () {
      // 16,220 is what the pool chain opened Dec 9 at before the
      // v2.7.117 chain fix — the screen value the check must catch.
      final result = brainSelfCheck(_dec8Input(displayedClosingCash: 16220));
      expect(result.agrees, isFalse);
      expect(result.mismatches.length, 1);
      final mismatch = result.mismatches.single;
      expect(mismatch.figure, 'closing');
      expect(mismatch.displayed, 16220);
      expect(mismatch.recomputed, 22320);
      final detail = result.detail((v) => v.toStringAsFixed(0));
      expect(detail, contains('closing'));
      expect(detail, contains('16220'));
      expect(detail, contains('22320'));
    });

    test('a wrong sale is flagged with both figures named', () {
      // 21,670 is the pre-v2.7.115 Dec 8 sale (older Wasool
      // subtracted from the unbilled inference).
      final result = brainSelfCheck(_dec8Input(displayedSale: 21670));
      expect(result.agrees, isFalse);
      expect(result.mismatches.length, 1);
      expect(result.mismatches.single.figure, 'sale');
      expect(result.mismatches.single.displayed, 21670);
      expect(result.mismatches.single.recomputed, 27770);
    });

    test('a wrong opening is flagged against yesterday\'s closing',
        () {
      // Dec 9 opens at 16,220 while Dec 8 closed at 22,320: the
      // chain dropped the older Wasool before the v2.7.117 fix.
      // The day itself is empty, so only the opening disagrees.
      final result = brainSelfCheck(BrainSelfCheckInput(
        day: _dec9,
        sales: const [],
        openingCash: 16220,
        displayedSale: 0,
        displayedCashIn: 0,
        displayedCashOut: 0,
        displayedClosingCash: 16220,
        displayedDrawer: null,
        displayedPile: 16220,
        yesterdayClosingCash: 22320,
        yesterdayCashShortage: 0,
      ));
      expect(result.agrees, isFalse);
      expect(result.mismatches.length, 1);
      expect(result.mismatches.single.figure, 'opening');
      expect(result.mismatches.single.displayed, 16220);
      expect(result.mismatches.single.recomputed, 22320);
    });

    test('the opening check is skipped on the 1st of a month', () {
      // Each month opens at Rs. 0 — last month's closing is not
      // this month's opening, so no comparison is made.
      final result = brainSelfCheck(BrainSelfCheckInput(
        day: _dec1,
        sales: const [],
        openingCash: 0,
        displayedSale: 0,
        displayedCashIn: 0,
        displayedCashOut: 0,
        displayedClosingCash: 0,
        displayedDrawer: null,
        displayedPile: 0,
        yesterdayClosingCash: 22320,
        yesterdayCashShortage: 0,
      ));
      expect(result.agrees, isTrue);
    });

    test('a shortage lowers the next opening by exactly that much',
        () {
      // Yesterday closed 10,000 with 400 short: today must open at
      // 9,600, not 10,000. An opening of 10,000 would be flagged;
      // 9,600 agrees.
      final base = BrainSelfCheckInput(
        day: _dec9,
        sales: const [],
        openingCash: 9600,
        displayedSale: 0,
        displayedCashIn: 0,
        displayedCashOut: 0,
        displayedClosingCash: 9600,
        displayedDrawer: null,
        displayedPile: 9600,
        yesterdayClosingCash: 10000,
        yesterdayCashShortage: 400,
      );
      expect(brainSelfCheck(base).agrees, isTrue);
      final wrong = brainSelfCheck(BrainSelfCheckInput(
        day: _dec9,
        sales: const [],
        openingCash: 10000,
        displayedSale: 0,
        displayedCashIn: 0,
        displayedCashOut: 0,
        displayedClosingCash: 10000,
        displayedDrawer: null,
        displayedPile: 10000,
        yesterdayClosingCash: 10000,
        yesterdayCashShortage: 400,
      ));
      expect(wrong.agrees, isFalse);
      expect(wrong.mismatches.single.figure, 'opening');
      expect(wrong.mismatches.single.displayed, 10000);
      expect(wrong.mismatches.single.recomputed, 9600);
    });
  });

  group('brain self-check — the flag', () {
    test('a disagreement becomes the first red flag', () {
      final totals = dashboardDayTotals(
        day: _dec8,
        sales: [
          _sale(
            total: 7790,
            paymentMethod: 'Khata (Udhaar)',
            timestamp: '2026-12-08T10:00:00',
          ),
        ],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: [
          _closing(
            date: '2026-12-08',
            total: 19980,
            cashAmount: 19980,
            onlineAmount: 0,
            timestamp: '2026-12-08T23:33:00',
          ),
        ],
      );
      final brain = BrainDayData(
        day: _dec8,
        totals: totals,
        closingCashBalance: 16220,
        khata: const [],
        selfCheck: const BrainSelfCheckResult([
          BrainSelfCheckMismatch(
            figure: 'closing',
            displayed: 16220,
            recomputed: 22320,
          ),
        ]),
      );
      final flags = brainFlags(brain);
      expect(flags, isNotEmpty);
      final first = flags.first;
      expect(first.severity, BrainFlagSeverity.red);
      expect(first.question, 'Is the cash right?');
      expect(first.detail, contains('16,220'));
      expect(first.detail, contains('22,320'));
      // The watch banner reads the same flags first.
      final watch = brainWatchItems(brain);
      expect(watch, isNotEmpty);
      expect(watch.first.question, 'Is the cash right?');
      expect(watch.first.detail, contains('22,320'));
    });

    test('agreement raises no self-check flag', () {
      final result = brainSelfCheck(_dec8Input());
      expect(result.agrees, isTrue);
      final totals = dashboardDayTotals(
        day: _dec8,
        sales: [
          _sale(
            total: 7790,
            paymentMethod: 'Khata (Udhaar)',
            timestamp: '2026-12-08T10:00:00',
          ),
        ],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: [
          _closing(
            date: '2026-12-08',
            total: 19980,
            cashAmount: 19980,
            onlineAmount: 0,
            timestamp: '2026-12-08T23:33:00',
          ),
        ],
      );
      final brain = BrainDayData(
        day: _dec8,
        totals: totals,
        closingCashBalance: 22320,
        khata: const [],
        selfCheck: result,
      );
      // Dec 8 has no shortage, no negative pile and no counted
      // pile — so no flag at all when the check agrees.
      expect(brainFlags(brain), isEmpty);
      expect(brainWatchItems(brain), isEmpty);
    });

    test('the check never moves a figure', () {
      final input = _dec8Input();
      final before = (
        sale: input.displayedSale,
        cashIn: input.displayedCashIn,
        cashOut: input.displayedCashOut,
        closing: input.displayedClosingCash,
      );
      brainSelfCheck(input);
      expect(input.displayedSale, before.sale);
      expect(input.displayedCashIn, before.cashIn);
      expect(input.displayedCashOut, before.cashOut);
      expect(input.displayedClosingCash, before.closing);
    });
  });
}
