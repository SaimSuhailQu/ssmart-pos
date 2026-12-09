import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _day = DateTime(2026, 12, 2);

Sale _sale({
  double total = 1000,
  String paymentMethod = 'Cash',
  List<PaymentDetail>? payments,
  String timestamp = '2026-12-02T10:00:00',
}) {
  return Sale(
    id: '1764000000000',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    payments: payments,
  );
}

ExpenseModel _expense({
  double amount = 500,
  String paymentMethod = 'Cash',
  String timestamp = '2026-12-02T11:00:00',
}) {
  return ExpenseModel(
    id: 1,
    amount: amount,
    description: 'Test expense',
    category: 'General',
    loggedBy: 'Test',
    timestamp: timestamp,
    paymentMethod: paymentMethod,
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
    timestamp: '2026-12-02T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

KhataCashEntry _khata({
  required String type,
  required String paymentMethod,
  double amount = 800,
  dynamic saleId,
  String timestamp = '2026-12-02T12:00:00',
  String? wasoolFor,
}) {
  return KhataCashEntry(
    customerId: '1',
    key: 'k1',
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
    saleId: saleId,
    wasoolFor: wasoolFor,
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
  String date = '2026-12-02',
}) {
  return DailyClosingModel(
    id: 'c1',
    date: date,
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '${date}T21:00:00',
  );
}

DashboardDayTotals _totals({
  List<Sale> sales = const [],
  List<ExpenseModel> expenses = const [],
  List<PurchaseOrderModel> orders = const [],
  List<KhataCashEntry> khata = const [],
  List<DailyClosingModel> closings = const [],
  double openingCash = 0.0,
  double openingOnline = 0.0,
}) {
  return dashboardDayTotals(
    day: _day,
    sales: sales,
    expenses: expenses,
    orders: orders,
    khata: khata,
    closings: closings,
    openingCash: openingCash,
    openingOnline: openingOnline,
  );
}

/// Same as [_totals] for an explicit day (v2.7.115): the Dec 2
/// fixtures above use the pre-cutoff math, the Dec 8 ones the new
/// drawer rule.
DashboardDayTotals _totalsOn(
  DateTime day, {
  List<Sale> sales = const [],
  List<ExpenseModel> expenses = const [],
  List<PurchaseOrderModel> orders = const [],
  List<KhataCashEntry> khata = const [],
  List<DailyClosingModel> closings = const [],
}) {
  return dashboardDayTotals(
    day: day,
    sales: sales,
    expenses: expenses,
    orders: orders,
    khata: khata,
    closings: closings,
  );
}

void main() {
  group('dashboardDayTotals Total Sale formula', () {
    test('closing take + outflows recover gross sales; udhaar is of-which, never double-added', () {
      final t = _totals(
        closings: [_closing(cash: 15030, online: 2070)],
        khata: [
          _khata(type: 'LOAN', paymentMethod: 'Khata Bill #7', amount: 3800),
        ],
        expenses: [_expense(amount: 2500)],
        orders: [
          _po(payments: [
            {
              'amount': 2900,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-02T15:00:00',
            },
          ]),
        ],
      );
      expect(t.closingSale, 17100);
      expect(t.usedClosingRecord, isTrue);
      expect(t.saleLinkedUdhaar, 3800);
      expect(t.expensesTotal, 2500);
      expect(t.vendorPaymentsTotal, 2900);
      // v2.7.44: the take is today's cash AFTER payouts, so the
      // payout (2500) is added back to recover gross cash sales:
      // 15030 + 2500 = 17530 cash + 2070 online + 3800 udhaar.
      // The v2.7.35 formula (closing + expenses + vendor) is gone:
      // it inflated the hero with vendor money.
      expect(t.totalSale, 23400);
      expect(t.totalOffline, 17530);
      expect(t.totalOnline, 2070);
      expect(
        t.breakdownLine((v) => v.toStringAsFixed(0)),
        'Bills 3800 + Unbilled cash 17530 + Unbilled online 2070',
      );
      expect(
        t.ofWhichUdhaarLine((v) => v.toStringAsFixed(0)),
        'of which Udhaar 3800 on credit',
      );
    });

    test('all-credit day counts the goods once (Dec 4 double count)', () {
      final t = _totals(
        sales: [
          _sale(total: 5100, paymentMethod: 'Khata (Udhaar)'),
          _sale(total: 5100, paymentMethod: 'Khata (Udhaar)'),
        ],
        khata: [
          _khata(type: 'LOAN', paymentMethod: 'Khata Bill #1', amount: 5100),
          _khata(type: 'LOAN', paymentMethod: 'Khata Bill #2', amount: 5100),
        ],
        orders: [
          _po(payments: [
            {
              'amount': 2000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-02T15:00:00',
            },
          ]),
        ],
      );
      expect(t.closingSale, 10200);
      expect(t.saleLinkedUdhaar, 10200);
      // No closing: the vendor payout is never added on top of the
      // bills. The old formula gave 22,400 here (10,200 twice) and
      // the v2.7.35 formula 12,200 (bills + vendor).
      expect(t.totalSale, 10200);
      expect(
        t.breakdownLine((v) => v.toStringAsFixed(0)),
        'Bills 10200 + Unbilled cash 0 + Unbilled online 0',
      );
      expect(
        t.ofWhichUdhaarLine((v) => v.toStringAsFixed(0)),
        'of which Udhaar 10200 on credit',
      );
    });

    test('mixed cash/credit day: udhaar shown as of-which, never added', () {
      final t = _totals(
        sales: [
          _sale(total: 6000, paymentMethod: 'Cash'),
          _sale(total: 4000, paymentMethod: 'Khata (Udhaar)'),
        ],
        khata: [
          _khata(type: 'LOAN', paymentMethod: 'Khata Bill #1', amount: 4000),
        ],
        expenses: [_expense(amount: 500)],
      );
      expect(t.closingSale, 10000);
      expect(t.saleLinkedUdhaar, 4000);
      // 6000 cash + 4000 udhaar; the 500 expense is an outflow,
      // never an addend.
      expect(t.totalSale, 10000);
      expect(
        t.ofWhichUdhaarLine((v) => v.toStringAsFixed(0)),
        'of which Udhaar 4000 on credit',
      );
    });

    test('manual cash loans are excluded from udhaar, sale-linked only', () {
      final t = _totals(
        khata: [
          // Manual cash loan: no linked sale, no marker.
          _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 5000),
          // Sale-linked by id.
          _khata(
            type: 'LOAN',
            paymentMethod: 'Credit / Loan',
            amount: 1200,
            saleId: '991',
          ),
          // Sale-linked by marker.
          _khata(
            type: 'LOAN',
            paymentMethod: 'Khata Bill #3',
            amount: 800,
          ),
          // Wasool is never udhaar, even with a sale id.
          _khata(
            type: 'PAYMENT',
            paymentMethod: 'Cash',
            amount: 700,
            saleId: '992',
          ),
        ],
      );
      expect(t.saleLinkedUdhaar, 2000);
    });

    test('no closing record falls back to the computed day sales total', () {
      final t = _totals(
        sales: [
          _sale(total: 4000),
          _sale(total: 1500, paymentMethod: 'JazzCash'),
        ],
      );
      expect(t.usedClosingRecord, isFalse);
      expect(t.closingSale, 5500);
      expect(t.totalSale, 5500);
    });

    test('a closing record with an empty split falls back too', () {
      final t = _totals(
        sales: [_sale(total: 4000)],
        closings: [_closing(cash: 0, online: 0)],
      );
      expect(t.usedClosingRecord, isFalse);
      expect(t.closingSale, 4000);
    });

    test('entries from other days do not count', () {
      final t = _totals(
        sales: [
          _sale(total: 4000),
          _sale(total: 9000, timestamp: '2026-12-01T10:00:00'),
          _sale(total: 7000, timestamp: '2026-12-03T10:00:00'),
        ],
        expenses: [
          _expense(amount: 500),
          _expense(amount: 600, timestamp: '2026-12-01T11:00:00'),
        ],
      );
      expect(t.closingSale, 4000);
      expect(t.expensesTotal, 500);
    });
  });

  group('dashboardDayTotals online / offline money in', () {
    test('split sale legs land in their own buckets', () {
      final t = _totals(
        sales: [
          _sale(
            total: 1000,
            paymentMethod: 'Split',
            payments: [
              PaymentDetail(method: 'Cash', amount: 600),
              PaymentDetail(method: 'Card', amount: 400),
            ],
          ),
        ],
      );
      expect(t.totalOffline, 600);
      expect(t.totalOnline, 400);
    });

    test('JazzCash sale is online only, khata-credit sale is neither', () {
      final t = _totals(
        sales: [
          _sale(total: 2000, paymentMethod: 'JazzCash'),
          _sale(total: 3000, paymentMethod: 'Khata (Udhaar)'),
        ],
      );
      expect(t.totalOnline, 2000);
      expect(t.totalOffline, 0);
    });

    test('wasool buckets by its own method', () {
      // Same-day Wasool is today's cash in, bucketed by its own
      // method (v2.7.113): JazzCash wasool is online in, Cash wasool
      // is offline in.
      final t = _totals(
        khata: [
          _khata(
              type: 'PAYMENT',
              paymentMethod: 'JazzCash',
              amount: 250,
              wasoolFor: 'today'),
          _khata(
              type: 'PAYMENT',
              paymentMethod: 'Cash',
              amount: 100,
              wasoolFor: 'today'),
        ],
      );
      expect(t.totalOnline, 250);
      expect(t.totalOffline, 100);
    });

    test('older wasool is previous cash, never today\'s money in', () {
      // Wasool for older credit — legacy entries with no field, and
      // explicit older — counts in the pile, not today's cash in
      // (v2.7.113), in either bucket.
      final t = _totals(
        khata: [
          _khata(type: 'PAYMENT', paymentMethod: 'JazzCash', amount: 250),
          _khata(
              type: 'PAYMENT',
              paymentMethod: 'Cash',
              amount: 100,
              wasoolFor: 'older'),
        ],
      );
      expect(t.totalOnline, 0);
      expect(t.totalOffline, 0);
    });

    test('online older wasool lands in online buckets only (v2.7.115)', () {
      // The Wasool channel ask (v2.7.115): an older Wasool received
      // online goes to the online buckets and nowhere else. With an
      // online closing take of 500, the 500 older online Wasool is
      // inside the take (so the unbilled online is 0), sits in the
      // online balance (the online pile), and never touches cash in,
      // the drawer, or the cash pile.
      final t = _totalsOn(
        DateTime(2026, 12, 8),
        khata: [
          _khata(
            type: 'PAYMENT',
            paymentMethod: 'JazzCash',
            amount: 500,
            wasoolFor: 'older',
            timestamp: '2026-12-08T11:00:00',
          ),
        ],
        closings: [_closing(cash: 0, online: 500, date: '2026-12-08')],
      );
      final a = t.accounting;
      expect(a.khataWasoolOlderOnline, 500);
      expect(a.khataWasoolSameDayOnline, 0);
      expect(a.extraOnlineSales, 0);
      expect(a.effectiveOnlineIn, 0);
      expect(a.closingOnlineBalance, 500);
      expect(a.extraCashSales, 0);
      expect(a.effectiveCashIn, 0);
      expect(a.closingCashBalance, 0);
      expect(t.totalOnline, 0);
      expect(t.totalOffline, 0);
    });
  });

  group('dashboardDayTotals vendor payments', () {
    test('all methods count on their entry date, no day-shift', () {
      final t = _totals(
        orders: [
          _po(payments: [
            {
              'amount': 1000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-02T10:00:00',
            },
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-02T11:00:00',
            },
            // Entered on the 3rd as saved cash: counts on the 3rd,
            // not the 2nd (v2.7.44 no-shift).
            {
              'amount': 500,
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-03T09:00:00',
            },
            // Entered on the 2nd as saved cash: counts on the 2nd.
            {
              'amount': 700,
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-02T09:00:00',
            },
          ]),
        ],
      );
      expect(t.vendorPaymentsTotal, 3700);
    });
  });

  group('weekSummaryLine', () {
    test('compares the last 7 days with the 7 before', () {
      final now = DateTime(2026, 12, 3, 12);
      final line = weekSummaryLine(
        [
          _sale(total: 10000, timestamp: '2026-12-03T10:00:00'),
          _sale(total: 7000, timestamp: '2026-11-28T10:00:00'),
          _sale(total: 5000, timestamp: '2026-11-25T10:00:00'),
        ],
        now,
      );
      expect(
        line,
        'In the last 7 days you sold Rs. 17,000, '
        'Rs. 12,000 more than the 7 days before.',
      );
    });

    test('no older window states the 7-day total only', () {
      final now = DateTime(2026, 12, 3, 12);
      final line = weekSummaryLine(
        [_sale(total: 4000, timestamp: '2026-12-03T10:00:00')],
        now,
      );
      expect(line, 'In the last 7 days you sold Rs. 4,000.');
    });

    test('empty week says so plainly', () {
      expect(
        weekSummaryLine([], DateTime(2026, 12, 3, 12)),
        'No sales in the last 7 days.',
      );
    });
  });

  group('sale-linked khata recognition (v2.7.43)', () {
    KhataCashEntry entry({
      String key = 'entry-1',
      String type = 'LOAN',
      double amount = 900,
      String paymentMethod = 'Khata (Udhaar)',
      dynamic saleId,
    }) {
      return KhataCashEntry(
        customerId: '7',
        key: key,
        type: type,
        amount: amount,
        paymentMethod: paymentMethod,
        timestamp: '2026-12-02T11:28:00',
        saleId: saleId,
      );
    }

    Sale khataSale({String customerId = '7', double total = 900}) {
      return Sale(
        id: '1764000000000',
        subtotal: total,
        tax: 0,
        discount: 0,
        total: total,
        paymentMethod: 'Khata (Udhaar)',
        amountTendered: 0,
        changeGiven: 0,
        timestamp: '2026-12-02T11:28:00',
        customerId: customerId,
        payments: [
          PaymentDetail(method: 'Khata (Udhaar)', amount: total),
        ],
      );
    }

    DashboardDayTotals totalsFor({
      required List<Sale> sales,
      required List<KhataCashEntry> khata,
    }) {
      return dashboardDayTotals(
        day: _day,
        sales: sales,
        expenses: const [],
        orders: const [],
        khata: khata,
        closings: const [],
      );
    }

    test('key prefix alone links the entry', () {
      expect(
        isSaleLinkedKhataEntry(
          entry(key: 'khata_sale_1764000000000_1796000000000'),
        ),
        isTrue,
      );
    });

    test('wasool is never sale-linked udhaar, key or not', () {
      expect(
        isSaleLinkedKhataEntry(
          entry(
            key: 'khata_sale_1764000000000_1796000000000',
            type: 'PAYMENT',
          ),
        ),
        isFalse,
      );
    });

    test('sale_id 0 with a plain method and key is not linked', () {
      expect(
        isSaleLinkedKhataEntry(entry(saleId: '0')),
        isFalse,
      );
    });

    test('invisible entry links only to the same customer', () {
      final totals = totalsFor(
        sales: [khataSale(customerId: '7')],
        khata: [
          KhataCashEntry(
            customerId: '8',
            key: 'entry-other-customer',
            type: 'LOAN',
            amount: 900,
            paymentMethod: 'Khata (Udhaar)',
            timestamp: '2026-12-02T11:28:00',
          ),
        ],
      );
      // The stray entry adds nothing (wrong customer, no match) — but
      // the sale itself is still goods sold on credit: its credit leg
      // counts once, so the hero is 900, never 1800 and never 0.
      expect(totals.saleLinkedUdhaar, 900);
      expect(totals.totalSale, 900);
    });

    test('invisible entry links only on the same amount', () {
      final totals = totalsFor(
        sales: [khataSale(total: 850)],
        khata: [entry(amount: 900)],
      );
      // Amount mismatch: the entry adds nothing; the sale's own
      // credit leg (850) counts once.
      expect(totals.saleLinkedUdhaar, 850);
      expect(totals.totalSale, 850);
    });

    test('a khata sale with no entry at all still counts once', () {
      final totals = totalsFor(
        sales: [khataSale(total: 1200)],
        khata: const [],
      );
      expect(totals.saleLinkedUdhaar, 1200);
      expect(totals.totalSale, 1200);
      expect(totals.closingSale, 1200);
    });
  });

  group('dashboardDayTotals opening (v2.7.119)', () {
    test('the opening passes through to the day model', () {
      final t = _totals(openingCash: 22320, openingOnline: 17400);
      expect(t.accounting.openingCash, 22320);
      expect(t.accounting.openingOnline, 17400);
      // An empty day opens at its opening and closes at the same figure.
      expect(t.accounting.closingCashBalance, 22320);
      expect(t.accounting.closingOnlineBalance, 17400);
      // Sale and in/out are computed from today's flows alone.
      expect(t.totalSale, 0);
      expect(t.totalOffline, 0);
      expect(t.totalOnline, 0);
    });

    test('a closed day keeps its opening in the carried balance', () {
      final t = _totals(
        sales: [_sale(total: 1000, paymentMethod: 'Cash')],
        closings: [_closing(cash: 1000, online: 0)],
        openingCash: 22320,
      );
      expect(t.accounting.openingCash, 22320);
      expect(t.accounting.closingCashBalance, 23320);
      expect(t.totalSale, 1000);
    });

    test('no opening passed still defaults to 0', () {
      expect(_totals().accounting.openingCash, 0);
      expect(_totals().accounting.openingOnline, 0);
    });
  });
}
