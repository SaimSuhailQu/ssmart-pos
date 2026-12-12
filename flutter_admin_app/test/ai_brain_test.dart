import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/core/brain/brain_price_watch.dart';
import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/core/brain/brain_search.dart';
import 'package:ssmart_pos_admin/core/brain/brain_shop.dart';
import 'package:ssmart_pos_admin/core/brain/brain_smart_order.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec7 = DateTime(2026, 12, 7);

Sale _sale({
  required double total,
  required String paymentMethod,
  String timestamp = '2026-12-07T10:00:00',
  List<SaleItem>? items,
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
    items: items,
  );
}

PurchaseOrderModel _po({
  required List<Map<String, dynamic>> payments,
  String vendorName = 'Test Vendor',
  List<dynamic> items = const [],
  String timestamp = '2026-12-07T09:00:00',
}) {
  return PurchaseOrderModel(
    id: 18,
    vendorId: 34,
    vendorName: vendorName,
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'open',
    totalCost: 10000,
    paidAmount: 0,
    paymentStatus: 'unpaid',
    timestamp: timestamp,
    items: items,
    payments: payments,
    orderEntries: const [],
  );
}

KhataCashEntry _khata({
  required String customerId,
  required String type,
  required double amount,
  String key = 'k1',
  String quickName = '',
  String timestamp = '2026-12-07T12:00:00',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: 'Cash',
    timestamp: timestamp,
    quickName: quickName,
  );
}

/// The Dec 7 day through the real day model — the same figures the
/// v2.7.97/99 tests pin (cash_source_test.dart): cash bills 300,
/// udhaar bills 4,250, wasool 9,820 = same-day 6,000 (the loan
/// repayment) + older 3,820, vendor payments 4,450 (today) + 2,000
/// (saved), the 6,000 loan in today's cash, closing count 12,320
/// cash / 2,130 online, the 3,000 today's-cash deposit (the 6,390
/// deposit is correction-paired and excluded).
DashboardDayTotals _dec7Totals() {
  return dashboardDayTotals(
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
      DailyClosingModel(
        id: 'c1',
        date: '2026-12-07',
        total: 14450,
        cashAmount: 12320,
        onlineAmount: 2130,
        timestamp: '2026-12-07T21:00:00',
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
}

BrainDayData _dec7Brain({
  double? countedPile,
  List<KhataCashEntry>? khata,
  Map<String, String> customerNames = const {},
  List<BrainDueReminder> dueReminders = const [],
  BrainSmartOrderResult? smartOrder,
  BrainPriceWatchResult? priceWatch,
}) {
  final totals = _dec7Totals();
  // The brain does not move the model: pin the figures it reads.
  expect(totals.totalSale, 28330);
  expect(totals.accounting.effectiveCashIn, 21950);
  expect(totals.accounting.cashOut, 15450);
  return BrainDayData(
    day: _dec7,
    totals: totals,
    // The true carried-forward balance for Dec 7 (the history row's
    // figure): closing 16,810, drawer 12,320, pile 4,490.
    closingCashBalance: 16810,
    khata: khata ??
        [
          _khata(customerId: '1', type: 'PAYMENT', amount: 6000, key: 'w1'),
          _khata(customerId: '1', type: 'PAYMENT', amount: 3820, key: 'w2'),
          _khata(customerId: '1', type: 'LOAN', amount: 6000, key: 'l1'),
        ],
    customerNames: customerNames,
    countedPile: countedPile,
    dueReminders: dueReminders,
    smartOrder: smartOrder,
    priceWatch: priceWatch,
  );
}

/// A Dec 9 brain with a week of history rows and vendor orders —
/// the natural-language reports fixture (v2.7.130). The recent days
/// carry the locked Dec 7 (sale 28,330) and Dec 8 (sale 27,770)
/// figures; the reports read them, they never move them.
BrainDayData _reportsBrain() {
  final day = DateTime(2026, 12, 9);
  final todayTotals = dashboardDayTotals(
    day: day,
    sales: [
      _sale(
        total: 5000,
        paymentMethod: 'Cash',
        timestamp: '2026-12-09T10:00:00',
      ),
    ],
    expenses: const [],
    orders: const [],
    khata: const [],
    closings: const [],
  );
  final yesterdayTotals = dashboardDayTotals(
    day: DateTime(2026, 12, 8),
    sales: [
      _sale(
        total: 19980,
        paymentMethod: 'Cash',
        timestamp: '2026-12-08T10:00:00',
      ),
    ],
    expenses: const [],
    orders: const [],
    khata: const [],
    closings: const [],
  );
  BrainReportDay row(int d, {required double sale, required double cashIn}) =>
      BrainReportDay(
        day: DateTime(2026, 12, d),
        totalSale: sale,
        cashIn: cashIn,
        onlineIn: 0,
        cashOut: 0,
        vendorPayments: 0,
        expenses: 0,
      );
  return BrainDayData(
    day: day,
    totals: todayTotals,
    closingCashBalance: null,
    khata: [
      _khata(customerId: '7', type: 'LOAN', amount: 20100, key: 'd1'),
      _khata(customerId: '8', type: 'LOAN', amount: 15880, key: 'd2'),
    ],
    customerNames: const {'7': 'Jamshad Mamu', '8': 'Shoaib Ries'},
    recentDays: [
      row(9, sale: 20000, cashIn: 15000),
      row(8, sale: 27770, cashIn: 19980),
      row(7, sale: 28330, cashIn: 21950),
      row(6, sale: 16990, cashIn: 15450),
      row(5, sale: 17870, cashIn: 14000),
      row(4, sale: 20350, cashIn: 18000),
      row(3, sale: 12000, cashIn: 10000),
    ],
    historyStart: DateTime(2026, 11, 10),
    orders: [
      _po(vendorName: 'Falak Naz', payments: [
        {
          'amount': 8520,
          'payment_method': 'Cash',
          'timestamp': '2026-12-05T11:00:00',
        },
        {
          'amount': 5000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-08T11:00:00',
        },
      ]),
      _po(vendorName: 'Lays Distribution', payments: [
        {
          'amount': 7060,
          'payment_method': 'Cash',
          'timestamp': '2026-12-06T11:00:00',
        },
      ]),
      _po(vendorName: 'Laal Traders', payments: [
        {
          'amount': 4000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-04T11:00:00',
        },
        {
          'amount': 2000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-09T11:00:00',
        },
      ]),
    ],
    shop: BrainShopContext(yesterdayTotals: yesterdayTotals),
  );
}

void main() {
  group('brain summary — Dec 7 (v2.7.99 model, not the mockup text)', () {
    test('the whole day in one paragraph, from the live model', () {
      expect(
        brainSummaryText(_dec7Brain()),
        'Today you sold Rs. 28,330. Rs. 9,820 of old credit came back — '
        'Rs. 6,000 of it was the loan you gave today and got back the '
        'same day. You paid out Rs. 15,450 and closed with Rs. 16,810 '
        'in cash.',
      );
    });

    test('no wasool, no same-day clause', () {
      final totals = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 1000, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: [
          DailyClosingModel(
            id: 'c1',
            date: '2026-12-07',
            total: 1000,
            cashAmount: 1000,
            onlineAmount: 0,
            timestamp: '2026-12-07T21:00:00',
          ),
        ],
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: totals,
        closingCashBalance: 1000,
        khata: const [],
      );
      expect(
        brainSummaryText(brain),
        'Today you sold Rs. 1,000. You paid out Rs. 0 and closed with '
        'Rs. 1,000 in cash.',
      );
    });

    test('an empty morning says nothing happened yet', () {
      final totals = dashboardDayTotals(
        day: _dec7,
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: totals,
        closingCashBalance: null,
        khata: const [],
      );
      expect(
        brainSummaryText(brain),
        'Nothing yet today — no sales, no payments, and no closing '
        'counted. The day starts when the first bill is rung.',
      );
    });
  });

  group('brain glance figures — Dec 7', () {
    test('every row with its workings', () {
      final figures = brainGlanceFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      expect(byId('sale').value, 28330);
      expect(
        byId('sale').whyBody,
        'Bills 4,550 (cash 300 + online 0 + udhaar 4,250) + unbilled '
        'cash 21,650 + unbilled online 2,130 = 28,330.',
      );
      // The mockup's 22,770 was the pre-v2.7.97 basis; the live
      // model reads 21,950 (the 3,820 older wasool is previous
      // cash, not today's cash in).
      expect(byId('cashIn').value, 21950);
      expect(
        byId('cashIn').whyBody,
        'Bills 300 + unbilled 21,650 = 21,950. '
        'The same-day wasool 6,000 is already inside the unbilled '
        'figure, so it is not listed again. The older wasool 3,820 '
        'went to previous cash (the pile), not today\'s cash in.',
      );
      expect(byId('onlineIn').value, 2130);
      expect(byId('cashOut').value, 15450);
      expect(byId('drawer').value, 12320);
      expect(byId('closing').value, 16810);
      expect(byId('closing').highlight, isTrue);
      expect(
        byId('closing').whyBody,
        'Drawer 12,320 + pile 4,490 = 16,810.',
      );
    });

    test('an uncounted drawer is a dash, never zero', () {
      final totals = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 1000, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: totals,
        closingCashBalance: 1000,
        khata: const [],
      );
      final figures = brainGlanceFigures(brain);
      final drawer =
          figures.firstWhere((f) => f.id == 'drawer');
      expect(drawer.value, isNull);
      expect(drawer.whyBody, contains('Not counted yet'));
    });
  });

  group('brain split figures — Dec 7', () {
    test('today/saved out and the wasool split', () {
      final figures = brainSplitFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      // The mockup's 10,450 was the pre-v2.7.97 basis; the live
      // model reads 13,450 (the 3,000 deposit is operating out).
      expect(byId('todayOut').value, 13450);
      expect(
        byId('todayOut').sublabel,
        'Vendors 4,450 + Loan 6,000 + Deposit 3,000',
      );
      expect(byId('savedOut').value, 2000);
      expect(byId('wasoolToday').value, 6000);
      expect(
        byId('wasoolToday').sublabel,
        'Loan repaid today — counts in the sale',
      );
      expect(byId('wasoolOlder').value, 3820);
      expect(
        byId('wasoolOlder').sublabel,
        'Old credit — not in today\'s sale',
      );
    });
  });

  group('statement sections — Dec 7 adds up line by line (v2.7.102)', () {
    test('sale: billed + unbilled = 28,330', () {
      final figures = brainStatementSaleFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      expect(
        figures.map((f) => f.id).toList(),
        ['billedSales', 'unbilledCash', 'unbilledOnline', 'totalSale'],
      );
      expect(byId('billedSales').value, 4550);
      expect(
        byId('billedSales').sublabel,
        'Cash bills 300 + Credit (udhaar) 4,250',
      );
      expect(byId('unbilledCash').value, 21650);
      expect(
        byId('unbilledCash').whyBody,
        'Counted 12,320 + payouts 13,450 − billed cash 300 − older '
        'wasool 3,820 = 21,650.',
      );
      expect(byId('unbilledOnline').value, 2130);
      expect(byId('totalSale').value, 28330);
      expect(byId('totalSale').highlight, isTrue);
      expect(
        byId('totalSale').whyBody,
        'Bills 4,550 (cash 300 + online 0 + udhaar 4,250) + unbilled '
        'cash 21,650 + unbilled online 2,130 = 28,330.',
      );
    });

    test('cash in: billed + unbilled = 21,950 (older wasool is previous cash)', () {
      final figures = brainStatementCashInFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      expect(byId('billedCash').value, 300);
      expect(byId('unbilledCash').value, 21650);
      expect(byId('wasoolOlder').value, 3820);
      expect(
        byId('wasoolOlder').sublabel,
        'Same-day wasool 6,000 is inside the unbilled figure',
      );
      expect(byId('totalCashIn').value, 21950);
      expect(byId('totalCashIn').highlight, isTrue);
    });

    test('cash out: legs badged by source, legs + saved = 15,450', () {
      final figures = brainStatementCashOutFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      expect(
        figures.map((f) => f.id).toList(),
        [
          'vendorPayments',
          'loanGiven',
          'depositOut',
          'fromTodaysCash',
          'savedCashOut',
          'totalCashOut',
        ],
      );
      expect(byId('vendorPayments').value, 4450);
      expect(byId('vendorPayments').badge, 'TODAY\'S CASH');
      expect(byId('vendorPayments').badgeMuted, isFalse);
      expect(byId('loanGiven').value, 6000);
      expect(byId('loanGiven').badge, 'TODAY\'S CASH');
      expect(byId('depositOut').value, 3000);
      expect(byId('depositOut').badge, 'TODAY\'S CASH');
      expect(byId('fromTodaysCash').value, 13450);
      expect(byId('savedCashOut').value, 2000);
      expect(byId('savedCashOut').badge, 'SAVED CASH');
      expect(byId('savedCashOut').badgeMuted, isTrue);
      expect(byId('totalCashOut').value, 15450);
      expect(byId('totalCashOut').highlight, isTrue);
    });

    test('closing: drawer + pile = 16,810', () {
      final figures = brainStatementClosingFigures(_dec7Brain());
      BrainFigure byId(String id) =>
          figures.firstWhere((f) => f.id == id);

      expect(byId('drawerCounted').value, 12320);
      expect(byId('savedPile').value, 4490);
      expect(byId('closingCash').value, 16810);
      expect(byId('closingCash').highlight, isTrue);
      expect(
        byId('closingCash').whyBody,
        'Drawer 12,320 + pile 4,490 = 16,810.',
      );
    });

    test('statement totals agree with the glance — no new figures', () {
      final brain = _dec7Brain();
      final glance = brainGlanceFigures(brain);
      BrainFigure glanceById(String id) =>
          glance.firstWhere((f) => f.id == id);
      expect(
        brainStatementSaleFigures(brain).last.value,
        glanceById('sale').value,
      );
      expect(
        brainStatementCashInFigures(brain).last.value,
        glanceById('cashIn').value,
      );
      expect(
        brainStatementCashOutFigures(brain).last.value,
        glanceById('cashOut').value,
      );
      expect(
        brainStatementClosingFigures(brain).last.value,
        glanceById('closing').value,
      );
    });
  });

  group('statement summary — S1 compact card (v2.7.104)', () {
    test('four lines, same totals as the sections', () {
      final brain = _dec7Brain();
      final summary = brainStatementSummaryFigures(brain);

      expect(
        summary.map((f) => f.id).toList(),
        ['totalSale', 'totalCashIn', 'totalCashOut', 'closingCash'],
      );
      expect(
        summary.map((f) => f.label).toList(),
        ['Total sale', 'Cash in', 'Cash out', 'Closing cash'],
      );
      expect(summary[0].value, 28330);
      expect(summary[1].value, 21950);
      expect(summary[2].value, 15450);
      expect(summary[3].value, 16810);
      expect(summary[0].highlight, isTrue);
      expect(summary[1].highlight, isFalse);
      expect(summary[2].highlight, isFalse);
      expect(summary[3].highlight, isTrue);
      // The summary copies the section totals, never a second
      // computation — it cannot disagree with the detail it opens.
      expect(
        summary[0].value,
        brainStatementSaleFigures(brain).last.value,
      );
      expect(
        summary[1].value,
        brainStatementCashInFigures(brain).last.value,
      );
      expect(
        summary[2].value,
        brainStatementCashOutFigures(brain).last.value,
      );
      expect(
        summary[3].value,
        brainStatementClosingFigures(brain).last.value,
      );
    });
  });

  group('closing summary — five lines, same style (v2.7.109)', () {
    /// Dec 7's closing record as a DailyCashSummary: opening online
    /// 360 (Dec 6's closing), online in 2,130, no online out, pool
    /// transfers +9,390 (the 3,000 + 6,390 deposits), closing online
    /// balance 11,880. 360 + 2,130 + 9,390 = 11,880.
    DailyCashSummary dec7Summary() {
      return DailyCashSummary(
        day: _dec7,
        openingCash: 9694,
        openingOnline: 360,
        cashSales: 300,
        cashSaleCount: 1,
        khataReceived: 6000,
        khataReceivedCount: 1,
        khataReceivedSameDay: 6000,
        khataReceivedOlder: 3820,
        khataLoans: 6000,
        khataLoanCount: 1,
        vendorPayments: 4450,
        vendorPaymentCount: 1,
        expenses: 0,
        expenseCount: 0,
        adjustmentsIn: 6390,
        adjustmentInCount: 1,
        adjustmentsOut: 4,
        adjustmentOutCount: 1,
        countedClosing: 12320,
        todaysEvents: const [],
        hasHistory: true,
        hasClosingRecord: true,
        closingOnlineTake: 2130,
        extraCashSales: 21650,
        extraOnlineSales: 2130,
        effectiveCashIn: 21950,
        effectiveOnlineIn: 2130,
        todayCashOut: 13450,
        savedCashOut: 2000,
        expectedTillCash: 12320,
        expectedTillOnline: 2130,
        closingCashBalance: 16810,
        closingOnlineBalance: 11880,
        movementOnlineNet: 9390,
      );
    }

    test('five lines, Dec 7 values, only sale and closings highlight',
        () {
      final brain = _dec7Brain();
      final summary = brainClosingSummaryFigures(
        brain,
        headlineSale: 28330,
        closingSummary: dec7Summary(),
      );

      expect(
        summary.map((f) => f.id).toList(),
        [
          'totalSale',
          'totalCashIn',
          'totalCashOut',
          'closingCash',
          'closingOnline',
        ],
      );
      expect(
        summary.map((f) => f.label).toList(),
        [
          'Total sale',
          'Cash in',
          'Cash out',
          'Closing cash',
          'Closing online',
        ],
      );
      expect(summary[0].value, 28330);
      expect(summary[1].value, 21950);
      expect(summary[2].value, 15450);
      expect(summary[3].value, 16810);
      expect(summary[4].value, 11880);
      expect(summary[0].highlight, isTrue);
      expect(summary[1].highlight, isFalse);
      expect(summary[2].highlight, isFalse);
      expect(summary[3].highlight, isTrue);
      expect(summary[4].highlight, isTrue);
      // The first four lines ARE the statement's summary lines.
      final statement = brainStatementSummaryFigures(brain);
      expect(summary[1].value, statement[1].value);
      expect(summary[2].value, statement[2].value);
      expect(summary[3].value, statement[3].value);
      // The online why reconciles exactly.
      expect(
        summary[4].whyBody,
        'Opening online 360 + today net 2,130 + pool transfers 9,390 '
        '= 11,880.',
      );
    });

    test('no closing summary means the online line is unknown', () {
      final brain = _dec7Brain();
      final summary = brainClosingSummaryFigures(
        brain,
        headlineSale: 28330,
        closingSummary: null,
      );

      expect(summary[4].value, isNull);
      expect(summary[4].whyBody, contains('No closing counted yet'));
    });

    test('SALE detail rows, Dec 7, headline as the total', () {
      final brain = _dec7Brain();
      final figures = brainClosingSaleFigures(
        brain.totals.accounting,
        28330,
      );

      expect(
        figures.map((f) => f.label).toList(),
        [
          'Recorded POS bills',
          'Unbilled cash',
          'Unbilled online',
          'of which Udhaar',
          'Total sale',
        ],
      );
      expect(figures[0].value, 4550);
      expect(figures[1].value, 21650);
      expect(figures[2].value, 2130);
      expect(figures[3].value, 4250);
      expect(figures[4].value, 28330);
      expect(figures[4].highlight, isTrue);
      expect(
        figures[4].whyBody,
        'Bills 4,550 (cash 300 + online 0 + udhaar 4,250) + unbilled '
        'cash 21,650 + unbilled online 2,130 = 28,330.',
      );
    });
  });

  group('brain flags and cash check — Dec 7', () {
    test('a clean day has no flags and the check adds up', () {
      final brain = _dec7Brain();
      expect(brainFlags(brain), isEmpty);
      expect(
        brainCashCheckText(brain),
        'Cash check: drawer 12,320 + pile 4,490 = closing 16,810.',
      );
      expect(brainCashCheckOk(brain), isTrue);
      expect(brainPile(brain), 4490);
      expect(brainPileMatchText(brain), isNull);
    });

    test('a counted pile of 6,000 flags the 1,510 gap', () {
      final brain = _dec7Brain(countedPile: 6000);
      final flags = brainFlags(brain);
      expect(flags, hasLength(1));
      expect(flags.first.severity, BrainFlagSeverity.amber);
      expect(flags.first.title, 'The saved pile does not match your count');
      expect(
        flags.first.detail,
        'The app says Rs. 4,490, but you counted Rs. 6,000. That is '
        'Rs. 1,510 extra in hand. It is not in the sale.',
      );
      expect(brainPileMatchText(brain), isNull);
    });

    test('a counted pile that matches confirms instead of flagging', () {
      final brain = _dec7Brain(countedPile: 4490);
      expect(brainFlags(brain), isEmpty);
      expect(
        brainPileMatchText(brain),
        'Pile check: you counted Rs. 4,490, the app says Rs. 4,490 — '
        'they match.',
      );
    });

    test('a counted pile lower than the app flags the shortfall', () {
      final brain = _dec7Brain(countedPile: 4000);
      final flags = brainFlags(brain);
      expect(flags, hasLength(1));
      expect(flags.first.detail, contains('Rs. 490 less in hand'));
    });

    test('a counted take below the recorded inflow is a red shortage', () {
      final accounting = DayAccounting.fromParts(
        day: _dec7,
        cashBills: 5000,
        onlineBills: 0,
        udhaarBills: 0,
        khataWasoolCash: 0,
        khataWasoolOnline: 0,
        todayCashOut: 1000,
        savedCashOut: 0,
        onlineOut: 0,
        closingCash: 3000,
        closingOnline: 0,
        openingCash: 0,
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: DashboardDayTotals(
          accounting: accounting,
          expensesTotal: 0,
          vendorPaymentsTotal: 0,
          usedClosingRecord: true,
        ),
        closingCashBalance: 4000,
        khata: const [],
      );
      expect(accounting.cashShortage, 1000);
      final flags = brainFlags(brain);
      expect(flags, hasLength(1));
      expect(flags.first.severity, BrainFlagSeverity.red);
      expect(flags.first.title, 'Cash is short by Rs. 1,000');
      expect(brainCashCheckOk(brain), isFalse);
    });

    test('a pile driven negative by saved payouts is a red flag', () {
      final accounting = DayAccounting.fromParts(
        day: _dec7,
        cashBills: 1000,
        onlineBills: 0,
        udhaarBills: 0,
        khataWasoolCash: 0,
        khataWasoolOnline: 0,
        todayCashOut: 0,
        savedCashOut: 20000,
        onlineOut: 0,
        closingCash: 1000,
        closingOnline: 0,
        openingCash: 0,
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: DashboardDayTotals(
          accounting: accounting,
          expensesTotal: 0,
          vendorPaymentsTotal: 0,
          usedClosingRecord: true,
        ),
        closingCashBalance: -19000,
        khata: const [],
      );
      expect(brainPile(brain), -20000);
      final flags = brainFlags(brain);
      expect(flags, hasLength(1));
      expect(flags.first.severity, BrainFlagSeverity.red);
      expect(
        flags.first.title,
        'The saved pile is short by Rs. 20,000',
      );
    });
  });

  group('brain Ask — on-device intents', () {
    final debtorsKhata = [
      _khata(customerId: '7', type: 'LOAN', amount: 20100, key: 'd1'),
      _khata(customerId: '8', type: 'LOAN', amount: 20880, key: 'd2'),
      _khata(customerId: '8', type: 'PAYMENT', amount: 5000, key: 'd3'),
      _khata(
          customerId: 'quick_ramzan',
          type: 'LOAN',
          amount: 130,
          key: 'd4',
          quickName: 'Ramzan'),
    ];
    const names = {'7': 'Jamshad Mamu', '8': 'Shoaib Ries'};

    test('how was today → the summary', () {
      final a = brainAnswerQuestion('how was today?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(a.text, brainSummaryText(_dec7Brain()));
    });

    test('who owes me the most → the ranking, biggest first', () {
      final brain = _dec7Brain(
        khata: debtorsKhata,
        customerNames: names,
      );
      final a = brainAnswerQuestion('who owes me the most?', brain);
      expect(a.kind, BrainAnswerKind.debtors);
      expect(
        a.text,
        'The most is Jamshad Mamu — Rs. 20,100 still to pay. Then '
        'Shoaib Ries Rs. 15,880, Ramzan Rs. 130. In total, customers '
        'owe Rs. 36,110.',
      );
    });

    test('a clear ledger says so', () {
      final a = brainAnswerQuestion(
        'who owes me the most?',
        _dec7Brain(khata: const []),
      );
      expect(
        a.text,
        'Nobody owes anything right now — every khata is clear.',
      );
    });

    test('what is due → the overdue reminders, person amount and age', () {
      final khata = [
        _khata(
          customerId: '7',
          type: 'LOAN',
          amount: 20100,
          key: 'd1',
          timestamp: '2026-11-29T12:00:00',
        ),
      ];
      final reminders = brainDueReminders(BrainDueRemindersInput(
        day: _dec7,
        khata: khata,
        customerNames: names,
      ));
      final brain = _dec7Brain(
        khata: khata,
        customerNames: names,
        dueReminders: reminders,
      );
      final a = brainAnswerQuestion('what is due?', brain);
      expect(a.kind, BrainAnswerKind.due);
      expect(
        a.text,
        'Past due: Jamshad Mamu Rs. 20,100, 8 days old.',
      );
    });

    test('what is due with nothing past due says so', () {
      final a = brainAnswerQuestion('what is due?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.due);
      expect(a.text, 'Nothing is past due right now.');
    });

    group('smart ordering', () {
      // Atta: 7 sold Dec 6, 7 sold Dec 7 — 2 a day over the last
      // 7 days — 6 in stock, last supplied by Falak Naz.
      BrainSmartOrderResult _orderResult() {
        return brainSmartOrder(BrainSmartOrderInput(
          day: _dec7,
          sales: [
            _sale(
              total: 700,
              paymentMethod: 'Cash',
              timestamp: '2026-12-06T10:00:00',
              items: [
                SaleItem(
                  productId: 1,
                  productName: 'Atta',
                  quantity: 7,
                  price: 100,
                ),
              ],
            ),
            _sale(
              total: 700,
              paymentMethod: 'Cash',
              timestamp: '2026-12-07T10:00:00',
              items: [
                SaleItem(
                  productId: 1,
                  productName: 'Atta',
                  quantity: 7,
                  price: 100,
                ),
              ],
            ),
          ],
          products: [
            Product(
              id: 1,
              name: 'Atta',
              barcode: '',
              price: 100,
              stock: 6,
              category: 'General',
              costPrice: 80,
            ),
          ],
          stockLoaded: true,
          orders: [
            _po(
              payments: const [],
              vendorName: 'Falak Naz',
              items: [
                {'product_id': 1, 'product_name': 'Atta'},
              ],
              timestamp: '2026-12-05T09:00:00',
            ),
          ],
        ));
      }

      test('what should I order → the items running out, with days left and vendor',
          () {
        final brain = _dec7Brain(smartOrder: _orderResult());
        final a = brainAnswerQuestion('what should I order?', brain);
        expect(a.kind, BrainAnswerKind.order);
        expect(a.text, contains('Atta'));
        expect(a.text, contains('about 3 days'));
        expect(a.text, contains('order about 22'));
        expect(a.text, contains('Falak Naz'));
      });

      test('what is running out is an ordering question too', () {
        final brain = _dec7Brain(smartOrder: _orderResult());
        final a = brainAnswerQuestion('what is running out?', brain);
        expect(a.kind, BrainAnswerKind.order);
        expect(a.text, contains('Atta'));
      });

      test('what should I order with nothing running out says so', () {
        final brain = _dec7Brain(
          smartOrder: const BrainSmartOrderResult(stockLoaded: true),
        );
        final a = brainAnswerQuestion('what should I order?', brain);
        expect(a.kind, BrainAnswerKind.order);
        expect(a.text, contains('Nothing to order right now'));
      });

      test('what should I order with no stock list says the figures are not loaded',
          () {
        final a = brainAnswerQuestion('what should I order?', _dec7Brain());
        expect(a.kind, BrainAnswerKind.order);
        expect(a.text, contains('have not read the stock list yet'));
      });

      test('what is low on stock still answers the low-stock list, not the order list',
          () {
        final brain = _dec7Brain(smartOrder: _orderResult());
        final a = brainAnswerQuestion('what is low on stock?', brain);
        expect(a.kind, BrainAnswerKind.summary);
        expect(a.text, contains('have not read the stock list yet'));
      });

      test('the order flags reach the watch banner after the due reminders',
          () {
        final brain = _dec7Brain(smartOrder: _orderResult());
        final flags = brainFlags(brain);
        expect(flags, hasLength(1));
        expect(flags.single.title, contains('Atta'));
        expect(flags.single.title, contains('about 3 days'));
        expect(flags.single.title, contains('Falak Naz'));
        expect(flags.single.severity, BrainFlagSeverity.amber);
        expect(flags.single.question, 'What should I order?');
      });

      test('an out-of-stock order flag is red', () {
        final result = brainSmartOrder(BrainSmartOrderInput(
          day: _dec7,
          sales: [
            _sale(
              total: 700,
              paymentMethod: 'Cash',
              timestamp: '2026-12-07T10:00:00',
              items: [
                SaleItem(
                  productId: 1,
                  productName: 'Atta',
                  quantity: 7,
                  price: 100,
                ),
              ],
            ),
          ],
          products: [
            Product(
              id: 1,
              name: 'Atta',
              barcode: '',
              price: 100,
              stock: 0,
              category: 'General',
              costPrice: 80,
            ),
          ],
          stockLoaded: true,
        ));
        final flags = brainFlags(_dec7Brain(smartOrder: result));
        expect(flags, hasLength(1));
        expect(flags.single.severity, BrainFlagSeverity.red);
        expect(flags.single.title, contains('out of stock'));
      });
    });

    group('vendor price watch (v2.7.135)', () {
      const raises = BrainPriceWatchResult(raises: [
        BrainPriceRaise(
          vendorName: 'Falak Naz',
          itemName: 'Atta',
          oldPrice: 100,
          newPrice: 120,
          billDay: null,
        ),
      ]);

      test('did any vendor raise prices → the raises, with vendor, '
          'item, old and new price', () {
        final brain = _dec7Brain(priceWatch: raises);
        final a = brainAnswerQuestion(
          'did any vendor raise prices?',
          brain,
        );
        expect(a.kind, BrainAnswerKind.priceWatch);
        expect(a.text, contains('Falak Naz'));
        expect(a.text, contains('Atta'));
        expect(a.text, contains('100'));
        expect(a.text, contains('120'));
        expect(a.text, contains('20%'));
      });

      test('did any vendor raise prices with no raises says so', () {
        final brain = _dec7Brain(
          priceWatch: const BrainPriceWatchResult(),
        );
        final a = brainAnswerQuestion(
          'did any vendor raise prices?',
          brain,
        );
        expect(a.kind, BrainAnswerKind.priceWatch);
        expect(a.text, contains('No vendor has raised a price'));
      });

      test('a price question is not a vendor-dues question', () {
        final brain = _dec7Brain(priceWatch: raises);
        final a = brainAnswerQuestion(
          'did any vendor raise prices?',
          brain,
        );
        expect(a.kind, isNot(BrainAnswerKind.summary));
        expect(a.text, isNot(contains('You owe vendors')));
      });

      test('what do we owe vendors still answers with the vendor '
          'totals', () {
        final brain = _dec7Brain(priceWatch: raises).copyWith(
          shop: const BrainShopContext(
            vendorDues: [
              BrainVendorDue(
                  name: 'Falak Naz', key: 'v1', due: 8800, openOrders: 1),
            ],
          ),
        );
        final a = brainAnswerQuestion('what do we owe vendors?', brain);
        expect(a.kind, BrainAnswerKind.summary);
        expect(a.text, contains('You owe vendors'));
        expect(a.text, contains('Falak Naz'));
      });

      test('the price-raise flags reach the watch banner after the '
          'smart ordering', () {
        final brain = _dec7Brain(priceWatch: raises);
        final flags = brainFlags(brain);
        expect(flags, hasLength(1));
        expect(flags.single.title, contains('Falak Naz'));
        expect(flags.single.title, contains('Atta'));
        expect(flags.single.title, contains('100'));
        expect(flags.single.title, contains('120'));
        expect(flags.single.severity, BrainFlagSeverity.amber);
        expect(flags.single.question, 'Did any vendor raise prices?');
      });

      test('a steep hike flag is red', () {
        const steep = BrainPriceWatchResult(raises: [
          BrainPriceRaise(
            vendorName: 'Falak Naz',
            itemName: 'Atta',
            oldPrice: 100,
            newPrice: 130,
            billDay: null,
          ),
        ]);
        final flags = brainFlags(_dec7Brain(priceWatch: steep));
        expect(flags, hasLength(1));
        expect(flags.single.severity, BrainFlagSeverity.red);
      });

      test('the price watch never moves a figure: Dec 7 stays '
          'locked', () {
        final brain = _dec7Brain(priceWatch: raises);
        expect(brain.totals.totalSale, 28330);
        expect(brain.closingCashBalance, 16810);
      });
    });

    test('is the cash right → yes, with the check', () {
      final a = brainAnswerQuestion('is the cash right?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.cashCheck);
      expect(
        a.text,
        'Yes — the cash adds up. You counted Rs. 12,320 in the '
        'drawer, and drawer 12,320 + pile 4,490 = closing 16,810.',
      );
    });

    test('is the cash right → no, when a flag exists', () {
      final a = brainAnswerQuestion(
        'is the cash right?',
        _dec7Brain(countedPile: 6000),
      );
      expect(a.text, startsWith('No — The saved pile does not match'));
    });

    test('wasool → the split', () {
      final a = brainAnswerQuestion('how much wasool?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.wasool);
      expect(
        a.text,
        'Rs. 9,820 of old credit came back today — Rs. 6,000 for '
        'credit given today, which counts in the sale, and Rs. 3,820 '
        'for older credit, which does not.',
      );
    });

    test('what did we pay → the outflows', () {
      final a = brainAnswerQuestion('what did we pay?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.out);
      expect(
        a.text,
        'You paid out Rs. 15,450 in cash today — Rs. 13,450 from '
        'today\'s cash and Rs. 2,000 from saved cash.',
      );
    });

    test('the pile → drawer and pile', () {
      final a = brainAnswerQuestion('how big is the pile?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.pile);
      expect(
        a.text,
        'The saved pile is Rs. 4,490 — closing Rs. 16,810 minus the '
        'drawer Rs. 12,320.',
      );
    });

    test('Roman Urdu questions route to the same intents', () {
      expect(
        brainAnswerQuestion('aaj kaisa raha?', _dec7Brain()).kind,
        BrainAnswerKind.summary,
      );
      expect(
        brainAnswerQuestion(
          'kis ka udhaar zyada hai?',
          _dec7Brain(khata: debtorsKhata, customerNames: names),
        ).kind,
        BrainAnswerKind.debtors,
      );
    });

    test('an unknown question lists what the brain can answer', () {
      final a = brainAnswerQuestion('what is the weather?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.unknown);
      expect(a.text, brainCapabilitiesText);
    });
  });

  group('morning brief — v2.7.129', () {
    // Yesterday reuses the Dec 7 fixture as its numbers — the
    // brief reads figures, not dates. The closing online is the
    // corrected balance, 14,400 (live-data diagnostic, 2026-12-09):
    // the 11,880 asserted on Dec 8 was never verified.
    final names = {'7': 'Jamshad Mamu'};

    BrainDayData briefBrain({List<BrainDueReminder>? reminders}) {
      final khata = [
        _khata(
          customerId: '7',
          type: 'LOAN',
          amount: 20100,
          key: 'd1',
          timestamp: '2026-11-29T12:00:00',
        ),
      ];
      final due = reminders ??
          brainDueReminders(BrainDueRemindersInput(
            day: _dec7,
            khata: khata,
            customerNames: names,
          ));
      return _dec7Brain(
        khata: khata,
        customerNames: names,
        dueReminders: due,
      ).copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 14400,
          vendorDues: const [
            BrainVendorDue(
                name: 'Falak Naz', key: 'v1', due: 8800, openOrders: 1),
            BrainVendorDue(
                name: 'Zia ur Rehman',
                key: 'v2',
                due: 5000,
                openOrders: 2),
          ],
          lowStock: const [
            BrainLowStock(name: 'Sugar', stock: 3),
            BrainLowStock(name: 'Atta', stock: 8),
          ],
          outOfStockCount: 1,
          stockLoaded: true,
          stockByName: const {'sugar': 3, 'atta': 8, 'rice': 40},
        ),
      );
    }

    test('the adapter reads the same brief the card shows', () {
      final brief = brainMorningBriefForDay(briefBrain());
      expect(brief.hasYesterday, isTrue);
      expect(brief.text, contains("Yesterday's close: Sale Rs. 28,330. "
          'Closed with Rs. 16,810 cash and Rs. 14,400 online. '
          'That cash is drawer Rs. 12,320 + pile Rs. 4,490.'));
      expect(brief.text,
          contains('Who owes: Jamshad Mamu Rs. 20,100, 8 days old.'));
      expect(brief.text, contains("What's low: Low: Sugar (3), Atta (8). "
          '1 item is out of stock.'));
      expect(brief.text, contains("What's due: You owe vendors "
          'Rs. 13,800 in total — most of it Falak Naz Rs. 8,800, '
          'Zia ur Rehman Rs. 5,000.'));
      // The reminder is not repeated in the flags line.
      expect(brief.text, contains('Flags: The figures all check out.'));
      // Dec 7 locked figures: the corrected online, never the old
      // 11,880 and never the double-counted 22,810.
      expect(brief.text, isNot(contains('11,880')));
      expect(brief.text, isNot(contains('22,810')));
    });

    test('morning brief → the brief, not Gemini', () {
      final a = brainAnswerQuestion('morning brief', briefBrain());
      expect(a.kind, BrainAnswerKind.brief);
      expect(a.text, startsWith("Yesterday's close: Sale Rs. 28,330."));
      expect(a.text, contains('Who owes: Jamshad Mamu'));
    });

    test('how was yesterday? → the brief, not just the close', () {
      final a = brainAnswerQuestion('how was yesterday?', briefBrain());
      expect(a.kind, BrainAnswerKind.brief);
      expect(a.text, contains("What's low:"));
      expect(a.text, contains("What's due:"));
    });

    test('yesterday sale? keeps the old short answer', () {
      final a = brainAnswerQuestion('yesterday sale?', briefBrain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(a.text, startsWith("Yesterday's sale was Rs. 28,330"));
    });

    test('morning brief with no yesterday says so, never zero', () {
      final a = brainAnswerQuestion('morning brief', _dec7Brain());
      expect(a.kind, BrainAnswerKind.brief);
      expect(
        a.text,
        'I have not loaded yesterday\'s figures yet — open the '
        'dashboard and ask again.',
      );
    });
  });

  group('brain natural-language reports — v2.7.130', () {
    test('how much did I sell last week → the total and the range',
        () {
      final a = brainAnswerQuestion(
        'how much did I sell last week?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('143,310'));
      expect(a.text, contains('3 Dec'));
      expect(a.text, contains('9 Dec'));
    });

    test('how much did I sell this month → the month to date', () {
      final a = brainAnswerQuestion(
        'how much did I sell this month?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('143,310'));
      expect(a.text, contains('this month'));
    });

    test('what was my best day this month → Dec 7 and its sale', () {
      final a = brainAnswerQuestion(
        'what was my best day this month?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('7 Dec'));
      expect(a.text, contains('28,330'));
    });

    test('who is my biggest debtor → the ranking, biggest first', () {
      final a = brainAnswerQuestion(
        'who is my biggest debtor?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.debtors);
      expect(a.text, contains('Jamshad Mamu'));
      expect(a.text, contains('20,100'));
    });

    test('how much did I pay to Falak → both payments this month',
        () {
      final a = brainAnswerQuestion(
        'how much did I pay to Falak?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('Falak Naz'));
      expect(a.text, contains('13,520'));
      expect(a.text, contains('this month'));
    });

    test('how much did I spend on vendors this week → the orders',
        () {
      final a = brainAnswerQuestion(
        'how much did I spend on vendors this week?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('26,580'));
      expect(a.text, contains('last 7 days'));
    });

    test('how much cash did I take yesterday → the flow, with legs',
        () {
      final a = brainAnswerQuestion(
        'how much cash did I take yesterday?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('Yesterday'));
      expect(a.text, contains('19,980'));
      expect(a.text, contains('bills'));
    });

    test('how much cash did I take today → today\'s cash in', () {
      final a = brainAnswerQuestion(
        'how much cash did I take today?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('Today'));
      expect(a.text, contains('5,000'));
    });

    test('an unknown vendor says so, never a guessed total', () {
      final a = brainAnswerQuestion(
        'how much did I pay to Unknown Vendor?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(a.text, contains('don\'t have a vendor by that name'));
    });

    test('last week with no history says so, never a zero', () {
      final a = brainAnswerQuestion(
        'how much did I sell last week?',
        _dec7Brain(),
      );
      expect(a.kind, BrainAnswerKind.report);
      expect(
        a.text,
        'I haven\'t loaded the past days yet — open the dashboard '
            'and ask again.',
      );
    });

    test('yesterday sale? still keeps the old short answer', () {
      final a = brainAnswerQuestion(
        'yesterday sale?',
        _reportsBrain(),
      );
      expect(a.kind, BrainAnswerKind.summary);
      expect(a.text, startsWith("Yesterday's sale was Rs. 19,980"));
    });
  });

  group('cash on hand — "much cash should i have right now?" (v2.7.119)', () {
    test('the exact screenshot question answers from the figures, on-device',
        () {
      final a = brainAnswerQuestion(
        'much cash should i have right now?',
        _dec7Brain(),
      );
      expect(a.kind, BrainAnswerKind.cashOnHand);
      expect(
        a.text,
        'You should have Rs. 16,810 cash right now — drawer Rs. 12,320 '
        '+ pile Rs. 4,490.',
      );
    });

    test('how much cash should i have asks the same', () {
      final a = brainAnswerQuestion(
        'how much cash should i have?',
        _dec7Brain(),
      );
      expect(a.kind, BrainAnswerKind.cashOnHand);
      expect(a.text, contains('Rs. 16,810'));
    });

    test('an open day splits the balance into expected drawer + pile', () {
      final totals = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 5000, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      final brain = BrainDayData(
        day: _dec7,
        totals: totals,
        closingCashBalance: 20000,
        khata: const [],
      );
      final a = brainAnswerQuestion(
        'much cash should i have right now?',
        brain,
      );
      expect(a.kind, BrainAnswerKind.cashOnHand);
      expect(
        a.text,
        'You should have Rs. 20,000 cash right now — about Rs. 5,000 '
        'in the drawer and Rs. 15,000 saved in the pile.',
      );
    });

    test('an empty morning answers from the opening, never from Gemini', () {
      final totals = dashboardDayTotals(
        day: DateTime(2026, 12, 9),
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
        openingCash: 22320,
      );
      final brain = BrainDayData(
        day: DateTime(2026, 12, 9),
        totals: totals,
        closingCashBalance: null,
        khata: const [],
      );
      final a = brainAnswerQuestion(
        'much cash should i have right now?',
        brain,
      );
      expect(a.kind, BrainAnswerKind.cashOnHand);
      expect(
        a.text,
        'You should have Rs. 22,320 cash right now — the day opened '
        'at Rs. 22,320, Rs. 0 came in and Rs. 0 went out.',
      );
    });

    test('"is the cash right?" still checks, it does not take the balance',
        () {
      final a = brainAnswerQuestion('is the cash right?', _dec7Brain());
      expect(a.kind, BrainAnswerKind.cashCheck);
    });

    test('"kitna cash wasool hua?" is still a wasool question, not a balance',
        () {
      final a = brainAnswerQuestion(
        'kitna cash wasool hua?',
        _dec7Brain(),
      );
      expect(a.kind, BrainAnswerKind.wasool);
      expect(
        a.text,
        'Rs. 9,820 of old credit came back today — Rs. 6,000 for credit '
        'given today, which counts in the sale, and Rs. 3,820 for older '
        'credit, which does not.',
      );
    });
  });

  group('brain snapshot for Gemini', () {
    test('carries the day figures, nothing else', () {
      final snap = brainDaySnapshot(_dec7Brain());
      expect(snap, contains('Total sale 28,330'));
      expect(snap, contains('Cash in 21,950'));
      expect(snap, contains('Wasool cash 9,820 (today 6,000, older 3,820)'));
      expect(snap, contains('Drawer counted 12,320'));
      expect(snap, contains('pile 4,490'));
    });
  });

  group('DailyClosingModel.countedPile', () {
    test('round-trips through JSON and stays out when null', () {
      final withPile = DailyClosingModel.fromJson('c1', {
        'date': '2026-12-07',
        'total': 14450,
        'cash_amount': 12320,
        'online_amount': 2130,
        'timestamp': '2026-12-07T21:00:00',
        'counted_pile': 6000,
      });
      expect(withPile.countedPile, 6000);
      expect(withPile.toJson()['counted_pile'], 6000);

      final withoutPile = DailyClosingModel.fromJson('c1', {
        'date': '2026-12-07',
        'total': 14450,
        'cash_amount': 12320,
        'online_amount': 2130,
        'timestamp': '2026-12-07T21:00:00',
      });
      expect(withoutPile.countedPile, isNull);
      expect(withoutPile.toJson().containsKey('counted_pile'), isFalse);
    });
  });

  group('Gemini fallback', () {
    test('answers nothing without a saved key', () async {
      expect(
        await AiCommandInterpreter.answerQuestion(
          'how was today?',
          'Total sale 28,330',
        ),
        isNull,
      );
    });

    test('model ids are the live ones', () {
      // gemini-2.0-flash was shut down by Google on 2026-06-01 and
      // gemini-2.5-flash was deprecated too; gemini-3.6-flash is the
      // documented replacement. The NVIDIA id is the hello-probed one —
      // never swap in an untested model id.
      expect(AiCommandInterpreter.geminiModel, 'gemini-3.6-flash');
      expect(
        AiCommandInterpreter.nvidiaModel,
        'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning',
      );
    });

    test('400 with API_KEY_INVALID is a rejected key', () {
      const body = '''
{"error": {"code": 400, "message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT", "details": [{"reason": "API_KEY_INVALID", "domain": "googleapis.com"}]}}''';
      final failure = AiCommandInterpreter.failureForResponse(400, body);
      expect(failure, isA<AiAuthException>());
      expect(
        AiCommandInterpreter.askBarMessage(failure),
        contains('key was rejected'),
      );
      expect(
        AiCommandInterpreter.askBarMessage(failure),
        contains('Settings → AI Settings'),
      );
    });

    test('401 and 403 are rejected keys', () {
      for (final status in [401, 403]) {
        final failure = AiCommandInterpreter.failureForResponse(status, '{}');
        expect(failure, isA<AiAuthException>());
      }
    });

    test('429 names the status and Google message, then the on-device list',
        () {
      const body =
          '{"error": {"code": 429, "message": "Quota exceeded for quota metric.", "status": "RESOURCE_EXHAUSTED"}}';
      final failure = AiCommandInterpreter.failureForResponse(429, body);
      expect(failure, isA<GeminiFailure>());
      final message = AiCommandInterpreter.askBarMessage(failure);
      expect(message, contains('(429)'));
      expect(message, contains('Quota exceeded'));
      expect(message, contains('how was today'));
    });

    test('500 names the status even with a non-JSON body', () {
      final failure = AiCommandInterpreter.failureForResponse(500, 'not json');
      expect(failure, isA<GeminiFailure>());
      final message = AiCommandInterpreter.askBarMessage(failure);
      expect(message, contains('(500)'));
      expect(message, contains('how was today'));
    });

    test('timeout, offline and bad reply each name their reason', () {
      expect(
        AiCommandInterpreter
            .askBarMessage(AiCommandInterpreter.failureForError(
                TimeoutException('timed out', const Duration(seconds: 12))))
            .toLowerCase(),
        contains('timed out'),
      );
      expect(
        AiCommandInterpreter.askBarMessage(AiCommandInterpreter
            .failureForError(const SocketException('Failed host lookup'))),
        contains('offline'),
      );
      expect(
        AiCommandInterpreter.askBarMessage(AiCommandInterpreter
            .failureForError(const FormatException('bad json'))),
        contains("couldn't read"),
      );
    });

    test('anything else keeps the old generic line', () {
      final message = AiCommandInterpreter.askBarMessage(StateError('boom'));
      expect(message, contains("couldn't reach Gemini"));
      expect(message, contains('how was today'));
    });

    test('toString names the reason instead of Instance of (v2.7.167)', () {
      // The khata photo error banner interpolates the failure object,
      // so toString must be the plain-words message — never the Dart
      // default `Instance of 'GeminiFailure'`.
      expect(
        const GeminiFailure(reason: 'timeout').toString(),
        'Gemini timed out after 12 seconds — try again.',
      );
      expect(
        const GeminiFailure(reason: 'offline').toString(),
        contains('looks offline'),
      );
      expect(
        const GeminiFailure(reason: 'bad_response').toString(),
        contains("couldn't read"),
      );
      expect(
        const GeminiFailure(reason: 'empty', provider: 'NVIDIA').toString(),
        'NVIDIA answered but said nothing — try again.',
      );
      expect(
        const GeminiFailure(
          reason: 'http',
          statusCode: 429,
          detail: 'Quota exceeded for quota metric.',
        ).toString(),
        'Gemini failed (429): Quota exceeded for quota metric.',
      );
      expect(
        const GeminiFailure(reason: 'http', statusCode: 500).toString(),
        'Gemini failed (500) — try again.',
      );
      expect(
        const GeminiFailure(reason: 'unknown').toString(),
        'Gemini failed — try again.',
      );
      for (final failure in [
        const GeminiFailure(reason: 'timeout'),
        const GeminiFailure(reason: 'http', statusCode: 500),
      ]) {
        expect(failure.toString(), isNot(contains('Instance of')));
      }
    });

    test('AiAuthException toString names the provider and the key screen',
        () {
      expect(
        const AiAuthException().toString(),
        'The Gemini key was rejected — check it in Settings → '
        'AI Settings (Gemini key).',
      );
      expect(
        const AiAuthException('NVIDIA').toString(),
        contains('NVIDIA key was rejected'),
      );
      expect(
        const AiAuthException('NVIDIA').toString(),
        isNot(contains('Instance of')),
      );
    });

    test('Gemini fails → NVIDIA answers', () async {
      final seen = <http.BaseRequest>[];
      final client = MockClient((request) async {
        seen.add(request);
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models/gemini-3.6-flash is not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        return http.Response(
          '{"choices": [{"message": {"role": "assistant", "content": "Today was a good day."}}]}',
          200,
        );
      });
      final answer = await AiCommandInterpreter.answerQuestion(
        'was today good?',
        'Total sale 28,330',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(answer, isNotNull);
      expect(answer!.text, 'Today was a good day.');
      expect(answer.source, AiAnswerSource.nvidia);
      // Gemini was asked first, with the live model id.
      expect(
        seen.first.url.toString(),
        contains('gemini-3.6-flash'),
      );
      // NVIDIA got a Bearer key and the pinned model id.
      final nvidiaCall = seen.firstWhere(
        (r) => r.url.host.contains('nvidia'),
      );
      expect(nvidiaCall.headers['authorization'], 'Bearer nvapi-test-key');
      expect(nvidiaCall, isA<http.Request>());
      expect((nvidiaCall as http.Request).body,
          contains('nemotron-3-nano-omni-30b-a3b-reasoning'));
    });

    test('Gemini answers → NVIDIA is never called', () async {
      var nvidiaCalls = 0;
      final client = MockClient((request) async {
        if (request.url.host.contains('nvidia')) nvidiaCalls++;
        return http.Response(
          '{"candidates": [{"content": {"parts": [{"text": "Gemini says hi."}]}}]}',
          200,
        );
      });
      final answer = await AiCommandInterpreter.answerQuestion(
        'was today good?',
        'Total sale 28,330',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(answer, isNotNull);
      expect(answer!.text, 'Gemini says hi.');
      expect(answer.source, AiAnswerSource.gemini);
      expect(nvidiaCalls, 0);
    });

    test('Gemini key travels in a header, never in the URL (v2.7.199)', () async {
      // A key in the query string lands in logs, proxies and crash
      // reports; the header keeps it out of the URL entirely.
      http.BaseRequest? geminiCall;
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          geminiCall = request;
        }
        return http.Response(
          '{"candidates": [{"content": {"parts": [{"text": "Gemini says hi."}]}}]}',
          200,
        );
      });
      await AiCommandInterpreter.answerQuestion(
        'was today good?',
        'Total sale 28,330',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(geminiCall, isNotNull);
      expect(geminiCall!.headers['x-goog-api-key'], 'gemini-test-key');
      expect(geminiCall!.url.toString(), isNot(contains('key=')));
      expect(geminiCall!.url.toString(), isNot(contains('gemini-test-key')));
    });

    test('both fail → the message names the NVIDIA failure', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        return http.Response(
          '{"error": {"message": "Rate limit exceeded.", "type": "rate_limit"}}',
          429,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'was today good?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
          nvidiaKeyOverride: 'nvapi-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      final failure = thrown as GeminiFailure;
      expect(failure.provider, 'NVIDIA');
      expect(failure.statusCode, 429);
      final message = AiCommandInterpreter.askBarMessage(failure);
      expect(message, contains('(429)'));
      expect(message, contains('Rate limit exceeded'));
      expect(message, contains('how was today'));
    });

    test('both fail with NVIDIA 401 → NVIDIA key rejected', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        return http.Response(
          '{"error": {"message": "Invalid API key.", "type": "invalid_request_error"}}',
          401,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'was today good?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
          nvidiaKeyOverride: 'nvapi-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<AiAuthException>());
      expect((thrown as AiAuthException).provider, 'NVIDIA');
      expect(
        AiCommandInterpreter.askBarMessage(thrown),
        contains('NVIDIA key was rejected'),
      );
    });

    test('Gemini fails and no NVIDIA key → the Gemini error only', () async {
      final client = MockClient((request) async {
        return http.Response(
          '{"error": {"code": 404, "message": "models/gemini-3.6-flash is not found.", "status": "NOT_FOUND"}}',
          404,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'was today good?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      final failure = thrown as GeminiFailure;
      expect(failure.provider, 'Gemini');
      expect(failure.statusCode, 404);
      expect(
        AiCommandInterpreter.askBarMessage(failure),
        contains('(404)'),
      );
    });

    test('NVIDIA empty content counts as a failed call', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        return http.Response(
          '{"choices": [{"message": {"role": "assistant", "content": "", "reasoning_content": "thinking..."}}]}',
          200,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'was today good?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
          nvidiaKeyOverride: 'nvapi-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      expect((thrown as GeminiFailure).reason, 'empty');
      expect(thrown.provider, 'NVIDIA');
    });

    test('a prompt-echo reply counts as an empty reply, never shown', () async {
      // The 2026-12-09 15:09 PKT screenshot: the Ask sheet showed
      // "Evaluate Question against Snapshot:** * Question:" instead of
      // a figure. An echo is unusable — it throws 'empty' so the
      // other provider is tried (or the "said nothing" line shows).
      final client = MockClient((request) async {
        return http.Response(
          '{"candidates": [{"content": {"parts": [{"text": "Evaluate Question against Snapshot:** * Question: how much cash?"}]}}]}',
          200,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'much cash should i have right now?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      expect((thrown as GeminiFailure).reason, 'empty');
      expect(thrown.provider, 'Gemini');
    });

    test('a Gemini prompt-echo falls back to NVIDIA', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"candidates": [{"content": {"parts": [{"text": "Evaluate Question against Snapshot:** * Question: x"}]}}]}',
            200,
          );
        }
        return http.Response(
          '{"choices": [{"message": {"role": "assistant", "content": "You should have Rs. 16,810 cash."}}]}',
          200,
        );
      });
      final answer = await AiCommandInterpreter.answerQuestion(
        'much cash should i have right now?',
        'Total sale 28,330',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(answer, isNotNull);
      expect(answer!.text, 'You should have Rs. 16,810 cash.');
      expect(answer.source, AiAnswerSource.nvidia);
    });

    test('an NVIDIA prompt-echo counts as an empty reply', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 404, "message": "models not found.", "status": "NOT_FOUND"}}',
            404,
          );
        }
        return http.Response(
          '{"choices": [{"message": {"role": "assistant", "content": "Evaluate Question against Snapshot:** * Question: x"}}]}',
          200,
        );
      });
      Object? thrown;
      try {
        await AiCommandInterpreter.answerQuestion(
          'much cash should i have right now?',
          'Total sale 28,330',
          client: client,
          geminiKeyOverride: 'gemini-test-key',
          nvidiaKeyOverride: 'nvapi-test-key',
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GeminiFailure>());
      expect((thrown as GeminiFailure).reason, 'empty');
      expect(thrown.provider, 'NVIDIA');
    });

    test('the question prompt tells the model to answer directly', () async {
      var prompt = '';
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          prompt = (request as http.Request).body;
        }
        return http.Response(
          '{"candidates": [{"content": {"parts": [{"text": "Fine."}]}}]}',
          200,
        );
      });
      await AiCommandInterpreter.answerQuestion(
        'much cash should i have right now?',
        'Total sale 28,330',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
      );
      expect(prompt, contains('Answer directly in plain words.'));
      expect(prompt, contains('Do not restate the question'));
    });

    test('interpret falls back to NVIDIA too', () async {
      final client = MockClient((request) async {
        if (request.url.host.contains('generativelanguage')) {
          return http.Response(
            '{"error": {"code": 500, "message": "Internal error.", "status": "INTERNAL"}}',
            500,
          );
        }
        return http.Response(
          '{"choices": [{"message": {"role": "assistant", "content": "{\\"action\\":\\"wasool\\",\\"name\\":\\"Hafiz Bilal\\",\\"amount\\":5000,\\"method\\":\\"Cash\\",\\"date\\":\\"\\"}"}}]}',
          200,
        );
      });
      final parsed = await AiCommandInterpreter.interpret(
        'Hafiz Bilal se 5000 wasool',
        client: client,
        geminiKeyOverride: 'gemini-test-key',
        nvidiaKeyOverride: 'nvapi-test-key',
      );
      expect(parsed, isNotNull);
      expect(parsed!.action, CommandAction.khataWasool);
      expect(parsed.amount, 5000);
      expect(parsed.rawName, 'Hafiz Bilal');
    });
  });
  group('brain shop context — v2.7.110, the alive brain', () {
    // Yesterday reuses the Dec 7 fixture as its numbers: the intents
    // read figures, not dates, so the day label is irrelevant here.
    BrainDayData shopBrain({double? countedPile}) {
      return _dec7Brain(countedPile: countedPile).copyWith(
        shop: const BrainShopContext(
          yesterdayTotals: null,
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 11880,
          vendorDues: [
            BrainVendorDue(
                name: 'Falak Naz', key: 'v1', due: 8800, openOrders: 1),
            BrainVendorDue(
                name: 'Zia ur Rehman',
                key: 'v2',
                due: 5000,
                openOrders: 2),
          ],
          pendingDeliveries: [
            BrainPendingDelivery(
              vendorName: 'Nestle Distributor',
              label:
                  'Nestle Distributor — PO #12 · Rs. 3,000 still to pay',
            ),
          ],
          lowStock: [
            BrainLowStock(name: 'Sugar', stock: 3),
            BrainLowStock(name: 'Atta', stock: 8),
          ],
          outOfStockCount: 1,
          stockLoaded: true,
          stockByName: {'sugar': 3, 'atta': 8, 'rice': 40},
        ),
      );
    }

    test('yesterday cash? → yesterday closing, never today', () {
      // The fixture's yesterday totals are the Dec 7 numbers.
      // The closing online is the BALANCE (11,880), never the
      // day's 2,130 online take (v2.7.112).
      final brain = shopBrain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 11880,
        ),
      );
      final a = brainAnswerQuestion('yesterday cash?', brain);
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'Yesterday\'s sale was Rs. 28,330. The day closed with '
        'Rs. 16,810 cash and Rs. 11,880 online. That cash is drawer '
        'Rs. 12,320 + pile Rs. 4,490.',
      );
    });

    test('yesterday cash that i still have? → the carried-over cash', () {
      // The user's own words (2026-12-08 14:46 PKT): the answer is
      // the cash carried over — closing 16,810, drawer 12,320 +
      // pile 4,490 — and online 11,880. Never 22,810, never 2,130.
      final brain = shopBrain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 11880,
        ),
      );
      final a = brainAnswerQuestion(
          'Yesterday\'s cash that i still have?', brain);
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'Yesterday\'s sale was Rs. 28,330. The day closed with '
        'Rs. 16,810 cash and Rs. 11,880 online. That cash is drawer '
        'Rs. 12,320 + pile Rs. 4,490.',
      );
      expect(a.text, isNot(contains('22,810')));
      expect(a.text, isNot(contains('2,130 online')));
    });

    test('yesterday cash? with a counted pile states it apart, never added',
        () {
      // The live Dec 7 closing carries counted_pile 6,000. It is
      // stated in words next to the app's 4,490 pile — never added
      // to the 16,810 closing (16,810 + 6,000 = the wrong 22,810).
      final brain = shopBrain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 11880,
          yesterdayCountedPile: 6000,
        ),
      );
      final a = brainAnswerQuestion('yesterday cash?', brain);
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'Yesterday\'s sale was Rs. 28,330. The day closed with '
        'Rs. 16,810 cash and Rs. 11,880 online. That cash is drawer '
        'Rs. 12,320 + pile Rs. 4,490. You counted Rs. 6,000 for the '
        'pile, the app says Rs. 4,490 — Rs. 1,510 more in hand.',
      );
      expect(a.text, isNot(contains('22,810')));
    });

    test('the cloud snapshot quotes yesterday\'s closing balances', () {
      // The snapshot's Yesterday line reads the same two fields,
      // so it must carry the balances too (v2.7.112).
      final brain = shopBrain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          yesterdayClosingOnline: 11880,
        ),
      );
      final snap = brainShopSnapshot(brain);
      expect(
        snap,
        contains(
          'Yesterday: sale 28,330, closing cash 16,810, closing online '
          '11,880.',
        ),
      );
    });

    test('yesterday sale? does not answer with today', () {
      final brain = shopBrain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
        ),
      );
      final a = brainAnswerQuestion('yesterday sale?', brain);
      expect(a.text, startsWith('Yesterday\'s sale was Rs. 28,330'));
    });

    test('how much stock of atta? → the shelf quantity', () {
      final a = brainAnswerQuestion('how much stock of atta?', shopBrain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(a.text, 'Atta: 8 in stock.');
    });

    test('what is low on stock? → the low list and the out count', () {
      final a = brainAnswerQuestion('what is low on stock?', shopBrain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'Running low: Sugar (3), Atta (8). 1 item is out of stock.',
      );
    });

    test('what do we owe vendors? → the total and the biggest dues', () {
      final a =
          brainAnswerQuestion('what do we owe vendors?', shopBrain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'You owe vendors Rs. 13,800 in total — most of it Falak Naz '
        'Rs. 8,800, Zia ur Rehman Rs. 5,000.',
      );
    });

    test('what is still to arrive? → the pending deliveries', () {
      final a =
          brainAnswerQuestion('what is still to arrive?', shopBrain());
      expect(a.kind, BrainAnswerKind.summary);
      expect(
        a.text,
        'Still to arrive: Nestle Distributor — PO #12 · Rs. 3,000 '
        'still to pay.',
      );
    });

    test('no shop context → says so, never invents', () {
      expect(
        brainAnswerQuestion('yesterday cash?', _dec7Brain()).text,
        'I have not loaded yesterday\'s figures yet — open the '
        'dashboard and ask again.',
      );
      expect(
        brainAnswerQuestion('how much stock of atta?', _dec7Brain()).text,
        'I have not read the stock list yet — open the dashboard '
        'and ask again.',
      );
      expect(
        brainAnswerQuestion('what do we owe vendors?', _dec7Brain()).text,
        'I have not loaded the vendor dues yet — open the '
        'dashboard and ask again.',
      );
    });
  });

  group('brain entry sentences — v2.7.110', () {
    test('Falak got 5000 → the due drops 8,800 to 3,800', () {
      const parsed = ParsedCommand(
        action: CommandAction.vendorPayment,
        entityName: 'Falak Naz',
        amount: 5000,
        preview: 'Pay Rs 5000 to Falak Naz (Cash)',
        confident: true,
        method: 'Cash',
      );
      final s = brainEntrySentence(parsed, dueBefore: 8800);
      expect(s.sentence, 'Pay Falak Naz Rs. 5,000 (Cash).');
      expect(
        s.reasoning,
        'You owe them Rs. 8,800. A payment drops what you owe — '
        '8,800 − 5,000 = 3,800.',
      );
      expect(s.dueAfter, 3800);
    });

    test('a loan adds to the khata balance', () {
      const parsed = ParsedCommand(
        action: CommandAction.khataLoan,
        entityName: 'Jamshad Mamu',
        amount: 500,
        preview: 'Add Rs 500 loan to Jamshad Mamu',
        confident: true,
      );
      final s = brainEntrySentence(parsed, dueBefore: 20100);
      expect(s.sentence, 'Give Jamshad Mamu Rs. 500 on udhaar (Cash).');
      expect(
        s.reasoning,
        'They owe Rs. 20,100. Giving on credit adds to it — '
        '20,100 + 500 = 20,600.',
      );
      expect(s.dueAfter, 20600);
    });

    test('a wasool drops the khata balance', () {
      const parsed = ParsedCommand(
        action: CommandAction.khataWasool,
        entityName: 'Shoaib Ries',
        amount: 5000,
        preview: 'Record Rs 5000 received (wasool) from Shoaib Ries',
        confident: true,
      );
      final s = brainEntrySentence(parsed, dueBefore: 15880);
      // v2.7.120: no channel named means the sentence claims no
      // channel — the card asks Cash or Online instead of silently
      // writing Cash.
      expect(s.sentence, 'Shoaib Ries paid back Rs. 5,000.');
      expect(
        s.reasoning,
        'They owe Rs. 15,880. A wasool drops what they owe — '
        '15,880 − 5,000 = 10,880.',
      );
      expect(s.dueAfter, 10880);
    });

    test('a wasool with a named channel shows it', () {
      const parsed = ParsedCommand(
        action: CommandAction.khataWasool,
        entityName: 'Shoaib Ries',
        amount: 5000,
        preview: 'Record Rs 5000 received (wasool) from Shoaib Ries',
        confident: true,
        method: 'JazzCash',
      );
      final s = brainEntrySentence(parsed, dueBefore: 15880);
      expect(s.sentence, 'Shoaib Ries paid back Rs. 5,000 (JazzCash).');
      expect(s.dueAfter, 10880);
    });

    test('paying more than the due says so, plainly', () {
      const parsed = ParsedCommand(
        action: CommandAction.vendorPayment,
        entityName: 'Falak Naz',
        amount: 10000,
        preview: 'Pay Rs 10000 to Falak Naz (Cash)',
        confident: true,
        method: 'Cash',
      );
      final s = brainEntrySentence(parsed, dueBefore: 8800);
      expect(s.sentence, contains('more than you owe them'));
      expect(s.dueAfter, -1200);
    });

    test('no due known → no arithmetic claimed', () {
      const parsed = ParsedCommand(
        action: CommandAction.vendorPayment,
        entityName: 'Falak Naz',
        amount: 5000,
        preview: 'Pay Rs 5000 to Falak Naz (Cash)',
        confident: true,
        method: 'Cash',
      );
      final s = brainEntrySentence(parsed);
      expect(s.sentence, 'Pay Falak Naz Rs. 5,000 (Cash).');
      expect(s.reasoning, isNull);
      expect(s.dueAfter, isNull);
    });

    test('a spoken sale states the price source (v2.7.122)', () {
      const parsed = ParsedCommand(
        action: CommandAction.sale,
        entityName: 'Atta',
        entityId: '1',
        amount: 500,
        preview: 'Sell 2 × Atta for Rs 500 (Cash)',
        confident: true,
        method: 'Cash',
        saleItems: [
          ParsedSaleItem(
            productId: 1,
            productName: 'Atta',
            quantity: 2,
            unitPrice: 250,
            priceFromWords: true,
            stock: 20,
          ),
        ],
      );
      final s = brainEntrySentence(parsed);
      expect(s.sentence,
          'Sell 2 × Atta for Rs. 500 at Rs. 250 each, as you said (Cash).');
      expect(s.reasoning, isNull);
      expect(s.dueAfter, isNull);
    });

    test('a catalog-priced sale says so, and a low stock warns', () {
      const parsed = ParsedCommand(
        action: CommandAction.sale,
        entityName: 'Atta',
        entityId: '1',
        amount: 1200,
        preview: 'Sell 2 × Atta for Rs 1200',
        confident: true,
        saleItems: [
          ParsedSaleItem(
            productId: 1,
            productName: 'Atta',
            quantity: 2,
            unitPrice: 600,
            priceFromWords: false,
            stock: 1,
          ),
        ],
      );
      final s = brainEntrySentence(parsed);
      expect(s.sentence,
          'Sell 2 × Atta for Rs. 1,200 at Rs. 600 each, the catalog price.');
      expect(s.reasoning, contains('Only 1 in stock'));
    });

    test('a khata sale adds to the customer\'s due', () {
      const parsed = ParsedCommand(
        action: CommandAction.sale,
        entityName: 'Atta',
        entityId: '1',
        amount: 500,
        preview: 'Sell 2 × Atta for Rs 500 on udhaar to Jamshad Mamu',
        confident: true,
        method: 'Khata (Udhaar)',
        saleItems: [
          ParsedSaleItem(
            productId: 1,
            productName: 'Atta',
            quantity: 2,
            unitPrice: 250,
            priceFromWords: true,
            stock: 20,
          ),
        ],
        saleCustomerId: 'c1',
        saleCustomerName: 'Jamshad Mamu',
      );
      final s = brainEntrySentence(parsed, dueBefore: 20100);
      expect(s.sentence,
          'Sell 2 × Atta for Rs. 500 at Rs. 250 each, as you said on udhaar to Jamshad Mamu.');
      expect(s.reasoning, contains('20,100 + 500 = 20,600'));
      expect(s.dueAfter, 20600);
    });
  });

  group('brain shop snapshot — v2.7.110', () {
    test('carries yesterday, vendors, stock and pending', () {
      final brain = _dec7Brain().copyWith(
        shop: BrainShopContext(
          yesterdayTotals: _dec7Totals(),
          yesterdayClosingCash: 16810,
          // The closing online BALANCE (v2.7.112), never the 2,130 take.
          yesterdayClosingOnline: 11880,
          vendorDues: const [
            BrainVendorDue(
                name: 'Falak Naz', key: 'v1', due: 8800, openOrders: 1),
            BrainVendorDue(
                name: 'Zia ur Rehman',
                key: 'v2',
                due: 5000,
                openOrders: 2),
          ],
          pendingDeliveries: const [
            BrainPendingDelivery(
              vendorName: 'Nestle Distributor',
              label:
                  'Nestle Distributor — PO #12 · Rs. 3,000 still to pay',
            ),
          ],
          lowStock: const [
            BrainLowStock(name: 'Sugar', stock: 3),
            BrainLowStock(name: 'Atta', stock: 8),
          ],
          outOfStockCount: 1,
          stockLoaded: true,
        ),
      );
      final snap = brainShopSnapshot(brain);
      expect(snap, contains('Yesterday: sale 28,330'));
      expect(snap, contains('Vendors you owe in total 13,800'));
      expect(snap, contains('low: Sugar (3 left), Atta (8 left)'));
      expect(
        snap,
        contains(
            'Pending deliveries: Nestle Distributor — PO #12 · Rs. 3,000 '
            'still to pay.'),
      );
    });

    test('an unloaded stock list is omitted, not invented', () {
      final snap = brainShopSnapshot(
        _dec7Brain().copyWith(shop: BrainShopContext.empty),
      );
      expect(snap, isNot(contains('Low stock')));
      expect(snap, contains('Vendors you owe: none on the books.'));
    });
  });

  group('brain watch items — v2.7.110', () {
    BrainDayData shopBrain({double? countedPile}) {
      return _dec7Brain(countedPile: countedPile).copyWith(
        shop: const BrainShopContext(
          vendorDues: [
            BrainVendorDue(
                name: 'Falak Naz', key: 'v1', due: 8800, openOrders: 1),
          ],
          pendingDeliveries: [
            BrainPendingDelivery(
              vendorName: 'Nestle Distributor',
              label: 'Nestle Distributor — PO #12 · not received yet',
            ),
          ],
          lowStock: [BrainLowStock(name: 'Sugar', stock: 3)],
          outOfStockCount: 1,
          stockLoaded: true,
        ),
      );
    }

    test('a counted pile of 6,000 flags the 1,510 gap, in plain words', () {
      final items = brainWatchItems(shopBrain(countedPile: 6000));
      final gap = items.firstWhere((i) => i.title.contains('pile'));
      expect(gap.severity, BrainFlagSeverity.amber);
      expect(gap.detail, contains('Rs. 1,510'));
      expect(gap.detail, contains('extra in hand'));
      expect(gap.question, 'How big is the pile?');
    });

    test('red sorts first: out of stock before the amber pile gap', () {
      final items = brainWatchItems(shopBrain(countedPile: 6000));
      expect(items.first.severity, BrainFlagSeverity.red);
      expect(items.first.title, contains('out of stock'));
    });

    test('vendor dues and pending deliveries join the watch list', () {
      final items = brainWatchItems(shopBrain());
      expect(
        items.any((i) => i.title == 'Vendors are owed Rs. 8,800'),
        isTrue,
      );
      expect(
        items.any((i) => i.title == 'One delivery is still pending'),
        isTrue,
      );
    });

    test('a clean day with no shop context has nothing to warn about', () {
      expect(brainWatchItems(_dec7Brain()), isEmpty);
    });
  });

  group('search by words — dispatch (v2.7.136, step 12)', () {
    /// A Dec 9 brain carrying the records a search can find: the
    /// Lays sale from last week, the 5000 atta sale on Tuesday
    /// (Dec 8), Jamshad's wasool, and Falak's order. The Dec 7
    /// figures stay locked — a search only reads.
    BrainDayData searchBrain() {
      return BrainDayData(
        day: DateTime(2026, 12, 9),
        totals: _dec7Totals(),
        closingCashBalance: 16810,
        khata: [
          _khata(
            customerId: '1',
            type: 'PAYMENT',
            amount: 5000,
            key: 'w1',
            timestamp: '2026-12-08T12:00:00',
          ),
          _khata(
            customerId: '1',
            type: 'PAYMENT',
            amount: 3000,
            key: 'w2',
            timestamp: '2026-12-06T12:00:00',
          ),
        ],
        customerNames: const {'1': 'Jamshad Mamu'},
        orders: [
          _po(
            vendorName: 'Falak Naz',
            payments: const [],
          ),
        ],
        sales: [
          _sale(
            total: 500,
            paymentMethod: 'Cash',
            timestamp: '2026-12-07T10:00:00',
            items: [
              SaleItem(
                productId: 1,
                productName: 'Lays Classic',
                quantity: 2,
                price: 250,
              ),
            ],
          ),
          _sale(
            total: 5000,
            paymentMethod: 'Cash',
            timestamp: '2026-12-08T10:00:00',
            items: [
              SaleItem(
                productId: 2,
                productName: 'Atta 5kg',
                quantity: 1,
                price: 5000,
              ),
            ],
          ),
        ],
      );
    }

    test('find the Lays bill from last week finds that sale', () {
      final answer = brainAnswerQuestion(
        'find the Lays bill from last week',
        searchBrain(),
      );
      expect(answer.kind, BrainAnswerKind.search);
      expect(answer.searchResults.length, 1);
      expect(answer.searchResults.first.kind, BrainSearchKind.sale);
      expect(answer.searchResults.first.title, 'Lays Classic');
      expect(answer.text, contains('Found 1 record'));
    });

    test("find Jamshad's payments finds his wasool, not the sale", () {
      final answer = brainAnswerQuestion(
        "find Jamshad's payments",
        searchBrain(),
      );
      expect(answer.kind, BrainAnswerKind.search);
      expect(answer.searchResults.length, 2);
      expect(
        answer.searchResults.map((r) => r.kind).toSet(),
        {BrainSearchKind.khataPayment},
      );
    });

    test('find the 5000 sale on Tuesday beats the sale intent', () {
      // 'sale' is in the sale intent's word set — a search verb
      // must win, or the answer would be today's sale total.
      final answer = brainAnswerQuestion(
        'find the 5000 sale on Tuesday',
        searchBrain(),
      );
      expect(answer.kind, BrainAnswerKind.search);
      expect(answer.searchResults.length, 1);
      expect(answer.searchResults.first.title, 'Atta 5kg');
    });

    test('where is the Falak order finds that vendor bill', () {
      final answer = brainAnswerQuestion(
        'where is the Falak order?',
        searchBrain(),
      );
      expect(answer.kind, BrainAnswerKind.search);
      expect(answer.searchResults.length, 1);
      expect(
        answer.searchResults.first.kind,
        BrainSearchKind.vendorOrder,
      );
    });

    test('no match says so plainly, with no results', () {
      final answer = brainAnswerQuestion(
        'find the Pepsi bill',
        searchBrain(),
      );
      expect(answer.kind, BrainAnswerKind.search);
      expect(answer.searchResults, isEmpty);
      expect(answer.text, contains("couldn't find"));
    });

    test('a report question is still a report, not a search', () {
      final answer = brainAnswerQuestion(
        'how much did I sell last week?',
        _reportsBrain(),
      );
      expect(answer.kind, BrainAnswerKind.report);
    });
  });

}
