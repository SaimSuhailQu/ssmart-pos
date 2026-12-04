import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// Ledger parity fixtures: the canonical cases in
/// `fixtures/ledger_parity.json` at the repo root, shared with the
/// desktop suite (`tests/ledgerParity.test.ts`). Both suites read the
/// same file, so the phone computation (`lib/models/daily_cash.dart` +
/// `khata_utils.dart`) and the desktop computation
/// (`src/core/money.ts` + `src/utils/dailyCash.ts`) cannot drift apart
/// silently.
///
/// The fixture records use the Firebase/snake_case shape the models
/// already read through their `fromJson` constructors; the only
/// adaptation here is structural (vendor payments become one
/// [PurchaseOrderModel] each, khata rows become [KhataCashEntry]).
/// Money figures are never transformed.
///
/// Cases with an `expectedDesktop` override assert `expected` here and
/// the override on desktop: desktop expense rows carry no payment
/// method, so an online-method expense lands in cash there (see the
/// fixture meta `knownDivergences`); since v2.7.44 the desktop also
/// asserts its online figures via `expectedDesktopOnline`. The phone
/// additionally asserts `expectedOnline` whenever the case carries
/// one.
///
/// The `utc-stamp-prefix` case is TZ-sensitive (see the fixture note):
/// it pins the UTC-runner behaviour of both sides. On a PKT device the
/// phone reads that stamp a day later than desktop does, by design of
/// the two day-bucketing rules — neither side is changed here.
///
/// The `dashboardCases` array is phone-only until the desktop parity
/// follow-up lands (see the fixture meta `phone-only-sale-link-recognition`
/// divergence): the desktop suite ignores that array. Each case asserts
/// the dashboard's five numbers plus the Daily Cash agreement on the
/// same inputs — sale-linked entries feed the "of which Udhaar" line
/// while moving no cash and no online money.

const _tolerance = 0.005;

Map<String, dynamic> _loadFixture() {
  // `flutter test` runs with cwd = flutter_admin_app in the Android
  // workflow; the iOS workflow may run from the repo root. Try both.
  const candidates = [
    '../fixtures/ledger_parity.json',
    'fixtures/ledger_parity.json',
    'flutter_admin_app/../fixtures/ledger_parity.json',
  ];
  for (final candidate in candidates) {
    final file = File(candidate);
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
  }
  throw StateError(
    'ledger_parity.json not found; tried ${candidates.join(', ')} '
    '(cwd: ${Directory.current.path})',
  );
}

void _checkCash(
  DailyCashSummary summary,
  Map<String, dynamic> expected,
  String caseId,
) {
  for (final entry in expected.entries) {
    final key = entry.key;
    final value = entry.value;
    double? actual;
    switch (key) {
      case 'openingCash':
        actual = summary.openingCash;
      case 'cashSales':
        actual = summary.cashSales;
      case 'cashSaleCount':
        actual = summary.cashSaleCount.toDouble();
      case 'khataReceived':
        actual = summary.khataReceived;
      case 'khataReceivedCount':
        actual = summary.khataReceivedCount.toDouble();
      case 'khataLoans':
        actual = summary.khataLoans;
      case 'khataLoanCount':
        actual = summary.khataLoanCount.toDouble();
      case 'vendorPayments':
        actual = summary.vendorPayments;
      case 'vendorPaymentCount':
        actual = summary.vendorPaymentCount.toDouble();
      case 'expenses':
        actual = summary.expenses;
      case 'expenseCount':
        actual = summary.expenseCount.toDouble();
      case 'adjustmentsIn':
        actual = summary.adjustmentsIn;
      case 'adjustmentInCount':
        actual = summary.adjustmentInCount.toDouble();
      case 'adjustmentsOut':
        actual = summary.adjustmentsOut;
      case 'adjustmentOutCount':
        actual = summary.adjustmentOutCount.toDouble();
      case 'totalIn':
        actual = summary.totalIn;
      case 'totalOut':
        actual = summary.totalOut;
      case 'net':
        actual = summary.net;
      case 'closingCash':
        actual = summary.closingCash;
      case 'countedClosing':
        if (value == null) {
          expect(summary.countedClosing, isNull,
              reason: '$caseId countedClosing');
        } else {
          expect(summary.countedClosing,
              closeTo((value as num).toDouble(), _tolerance),
              reason: '$caseId countedClosing');
        }
        continue;
      case 'countedDifference':
        if (value == null) {
          expect(summary.countedDifference, isNull,
              reason: '$caseId countedDifference');
        } else {
          expect(summary.countedDifference,
              closeTo((value as num).toDouble(), _tolerance),
              reason: '$caseId countedDifference');
        }
        continue;
      case 'hasHistory':
        expect(summary.hasHistory, value, reason: '$caseId hasHistory');
        continue;
      case 'hasClosingRecord':
        expect(summary.hasClosingRecord, value,
            reason: '$caseId hasClosingRecord');
        continue;
      case 'closingCashTake':
        actual = summary.closingCashTake;
      case 'closingOnlineTake':
        actual = summary.closingOnlineTake;
      case 'effectiveCashSales':
        actual = summary.effectiveCashSales;
      case 'effectiveOnlineSales':
        actual = summary.effectiveOnlineSales;
      case 'todayVendorPayments':
        actual = summary.todayVendorPayments;
      case 'todayExpenses':
        actual = summary.todayExpenses;
      case 'todayKhataLoans':
        actual = summary.todayKhataLoans;
      case 'savedVendorPayments':
        actual = summary.savedVendorPayments;
      case 'savedExpenses':
        actual = summary.savedExpenses;
      case 'savedKhataLoans':
        actual = summary.savedKhataLoans;
      case 'todayVendorPaymentCount':
        actual = summary.todayVendorPaymentCount.toDouble();
      case 'todayExpenseCount':
        actual = summary.todayExpenseCount.toDouble();
      case 'todayKhataLoanCount':
        actual = summary.todayKhataLoanCount.toDouble();
      case 'savedVendorPaymentCount':
        actual = summary.savedVendorPaymentCount.toDouble();
      case 'savedExpenseCount':
        actual = summary.savedExpenseCount.toDouble();
      case 'savedKhataLoanCount':
        actual = summary.savedKhataLoanCount.toDouble();
      case 'movementCashNet':
        actual = summary.movementCashNet;
      case 'movementOnlineNet':
        actual = summary.movementOnlineNet;
      case 'movementCount':
        actual = summary.movementCount.toDouble();
      case 'refundCashOut':
        actual = summary.refundCashOut;
      case 'refundCashCount':
        actual = summary.refundCashCount.toDouble();
      case 'refundOnlineOut':
        actual = summary.refundOnlineOut;
      case 'refundOnlineCount':
        actual = summary.refundOnlineCount.toDouble();
      case 'tomorrowOpeningCash':
        actual = summary.tomorrowOpeningCash;
      case 'extraCashSales':
        actual = summary.extraCashSales;
      case 'extraOnlineSales':
        actual = summary.extraOnlineSales;
      case 'effectiveCashIn':
        actual = summary.effectiveCashIn;
      case 'effectiveOnlineIn':
        actual = summary.effectiveOnlineIn;
      case 'todayCashOut':
        actual = summary.todayCashOut;
      case 'savedCashOut':
        actual = summary.savedCashOut;
      case 'cashShortage':
        actual = summary.cashShortage;
      case 'onlineShortage':
        actual = summary.onlineShortage;
      case 'expectedTillCash':
        actual = summary.expectedTillCash;
      case 'expectedTillOnline':
        actual = summary.expectedTillOnline;
      case 'closingCashBalance':
        actual = summary.closingCashBalance;
      case 'closingOnlineBalance':
        actual = summary.closingOnlineBalance;
      default:
        fail('$caseId: unknown expected key $key');
    }
    expect(actual, closeTo((value as num).toDouble(), _tolerance),
        reason: '$caseId $key');
  }
}

void _checkOnline(
  DailyCashSummary summary,
  Map<String, dynamic> expected,
  String caseId,
) {
  for (final entry in expected.entries) {
    final key = entry.key;
    final value = (entry.value as num).toDouble();
    double actual;
    switch (key) {
      case 'openingOnline':
        actual = summary.openingOnline;
      case 'onlineSales':
        actual = summary.onlineSales;
      case 'onlineSaleCount':
        actual = summary.onlineSaleCount.toDouble();
      case 'onlineKhataReceived':
        actual = summary.onlineKhataReceived;
      case 'onlineKhataReceivedCount':
        actual = summary.onlineKhataReceivedCount.toDouble();
      case 'onlineKhataLoans':
        actual = summary.onlineKhataLoans;
      case 'onlineKhataLoanCount':
        actual = summary.onlineKhataLoanCount.toDouble();
      case 'onlineVendorPayments':
        actual = summary.onlineVendorPayments;
      case 'onlineVendorPaymentCount':
        actual = summary.onlineVendorPaymentCount.toDouble();
      case 'onlineExpenses':
        actual = summary.onlineExpenses;
      case 'onlineExpenseCount':
        actual = summary.onlineExpenseCount.toDouble();
      case 'onlineTotalIn':
        actual = summary.onlineTotalIn;
      case 'onlineTotalOut':
        actual = summary.onlineTotalOut;
      case 'onlineNet':
        actual = summary.onlineNet;
      case 'onlineClosing':
        actual = summary.onlineClosing;
      default:
        fail('$caseId: unknown expectedOnline key $key');
    }
    expect(actual, closeTo(value, _tolerance), reason: '$caseId $key');
  }
}

void main() {
  final fixture = _loadFixture();

  group('ledger parity fixtures', () {
    for (final rawCase in fixture['dailyCashCases'] as List) {
      final c = Map<String, dynamic>.from(rawCase as Map);
      test(c['id'] as String, () {
        final day = DateTime.parse(c['day'] as String);
        final sales = (c['sales'] as List)
            .map((s) => Sale.fromJson(
                  (s as Map)['id'].toString(),
                  Map<String, dynamic>.from(s as Map),
                ))
            .toList();
        final expenses = (c['expenses'] as List)
            .map((e) => ExpenseModel.fromJson(
                  '0',
                  Map<String, dynamic>.from(e as Map),
                ))
            .toList();
        final orders = (c['vendorPayments'] as List).map((p) {
          final pay = Map<String, dynamic>.from(p as Map);
          return PurchaseOrderModel.fromJson(
            pay['po_id'].toString(),
            {
              'id': pay['po_id'],
              'vendor_id': 0,
              'vendor_name': pay['vendor_name'],
              'payments': [pay],
              'total_cost': 0,
              'paid_amount': pay['amount'],
            },
          );
        }).toList();
        final khata = (c['khata'] as List).map((k) {
          final entry = Map<String, dynamic>.from(k as Map);
          return KhataCashEntry(
            customerId: entry['customer_id'].toString(),
            key: entry['key']?.toString() ?? '',
            type: entry['type']?.toString() ?? 'LOAN',
            amount: (entry['amount'] as num).toDouble(),
            paymentMethod: entry['payment_method']?.toString() ?? 'Cash',
            timestamp: entry['timestamp']?.toString() ?? '',
            saleId: entry['sale_id'],
            quickName: entry['quick_name']?.toString() ?? '',
          );
        }).toList();
        final adjustments = (c['adjustments'] as List)
            .map((a) => DailyCashAdjustment.fromMap(
                  'a',
                  Map<String, dynamic>.from(a as Map),
                ))
            .toList();
        final closings = (c['closings'] as List)
            .map((cl) => DailyClosingModel.fromJson(
                  (cl as Map)['id'].toString(),
                  Map<String, dynamic>.from(cl as Map),
                ))
            .toList();
        // Phase 3: movements/refunds ride in the fixture like the
        // other rows. Unrecognised kinds / non-positive amounts are
        // skipped by tryFromMap, never invented — the same rule the
        // Daily Cash stream applies to live data.
        final movements = <CashMovement>[];
        for (final raw in (c['movements'] as List? ?? const [])) {
          final parsed = CashMovement.tryFromMap(
            (raw as Map)['id']?.toString() ?? '',
            Map<String, dynamic>.from(raw as Map),
          );
          if (parsed != null) movements.add(parsed);
        }
        final refunds = (c['refunds'] as List? ?? const [])
            .map((raw) {
              final r = Map<String, dynamic>.from(raw as Map);
              return SaleRefundOutflow(
                saleId: r['sale_id'].toString(),
                amount: (r['amount'] as num).toDouble(),
                paymentMethod: r['payment_method']?.toString() ?? 'Cash',
                timestamp: r['timestamp']?.toString() ?? '',
                note: r['note']?.toString() ?? '',
              );
            })
            .toList();

        final cashEvents = buildCashFlowEvents(
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          customerNames: const {},
          adjustments: adjustments,
        );
        final hasOnline = c['expectedOnline'] != null;
        final onlineEvents = hasOnline
            ? buildOnlineFlowEvents(
                sales: sales,
                expenses: expenses,
                orders: orders,
                khata: khata,
                customerNames: const {},
              )
            : null;
        final summary = summarizeDailyCash(
          day,
          cashEvents,
          countedClosingsByDay: countedClosingsByDay(closings),
          onlineEvents: onlineEvents,
          onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings),
          movements: movements,
          refunds: refunds,
        );
        _checkCash(
          summary,
          Map<String, dynamic>.from(c['expected'] as Map),
          c['id'] as String,
        );
        if (hasOnline) {
          _checkOnline(
            summary,
            Map<String, dynamic>.from(c['expectedOnline'] as Map),
            c['id'] as String,
          );
        } else {
          // The drawer view's contract: without the online list every
          // online figure stays zero.
          expect(summary.openingOnline, 0);
          expect(summary.onlineSales, 0);
          expect(summary.onlineExpenses, 0);
          expect(summary.onlineClosing, 0);
        }
      });
    }

    // Dashboard cases (v2.7.43): phone-only until the desktop parity
    // follow-up lands — the desktop suite ignores the `dashboardCases`
    // array (see the fixture meta `phone-only-sale-link-recognition`
    // divergence). Each case asserts the dashboard's five numbers AND
    // the Daily Cash agreement: sale-linked entries feed the "of
    // which Udhaar" line while moving no cash and no online money.
    for (final rawCase in fixture['dashboardCases'] as List) {
      final c = Map<String, dynamic>.from(rawCase as Map);
      test('dashboard: ${c['id']}', () {
        final day = DateTime.parse(c['day'] as String);
        final sales = (c['sales'] as List)
            .map((s) => Sale.fromJson(
                  (s as Map)['id'].toString(),
                  Map<String, dynamic>.from(s as Map),
                ))
            .toList();
        final expenses = (c['expenses'] as List)
            .map((e) => ExpenseModel.fromJson(
                  '0',
                  Map<String, dynamic>.from(e as Map),
                ))
            .toList();
        final orders = (c['vendorPayments'] as List).map((p) {
          final pay = Map<String, dynamic>.from(p as Map);
          return PurchaseOrderModel.fromJson(
            pay['po_id'].toString(),
            {
              'id': pay['po_id'],
              'vendor_id': 0,
              'vendor_name': pay['vendor_name'],
              'payments': [pay],
              'total_cost': 0,
              'paid_amount': pay['amount'],
            },
          );
        }).toList();
        final khata = (c['khata'] as List).map((k) {
          final entry = Map<String, dynamic>.from(k as Map);
          return KhataCashEntry(
            customerId: entry['customer_id'].toString(),
            key: entry['key']?.toString() ?? '',
            type: entry['type']?.toString() ?? 'LOAN',
            amount: (entry['amount'] as num).toDouble(),
            paymentMethod: entry['payment_method']?.toString() ?? 'Cash',
            timestamp: entry['timestamp']?.toString() ?? '',
            saleId: entry['sale_id'],
            quickName: entry['quick_name']?.toString() ?? '',
          );
        }).toList();
        final closings = (c['closings'] as List)
            .map((cl) => DailyClosingModel.fromJson(
                  (cl as Map)['id'].toString(),
                  Map<String, dynamic>.from(cl as Map),
                ))
            .toList();

        final totals = dashboardDayTotals(
          day: day,
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          closings: closings,
        );
        final caseId = c['id'] as String;
        for (final entry
            in Map<String, dynamic>.from(c['expected'] as Map).entries) {
          if (entry.key == 'usedClosingRecord') {
            expect(totals.usedClosingRecord, entry.value,
                reason: '$caseId usedClosingRecord');
            continue;
          }
          final value = (entry.value as num).toDouble();
          switch (entry.key) {
            case 'closingSale':
              expect(totals.closingSale, closeTo(value, _tolerance),
                  reason: '$caseId closingSale');
            case 'saleLinkedUdhaar':
              expect(totals.saleLinkedUdhaar, closeTo(value, _tolerance),
                  reason: '$caseId saleLinkedUdhaar');
            case 'expensesTotal':
              expect(totals.expensesTotal, closeTo(value, _tolerance),
                  reason: '$caseId expensesTotal');
            case 'vendorPaymentsTotal':
              expect(totals.vendorPaymentsTotal, closeTo(value, _tolerance),
                  reason: '$caseId vendorPaymentsTotal');
            case 'totalOnline':
              expect(totals.totalOnline, closeTo(value, _tolerance),
                  reason: '$caseId totalOnline');
            case 'totalOffline':
              expect(totals.totalOffline, closeTo(value, _tolerance),
                  reason: '$caseId totalOffline');
            case 'totalSale':
              expect(totals.totalSale, closeTo(value, _tolerance),
                  reason: '$caseId totalSale');
            default:
              fail('$caseId: unknown expected key ${entry.key}');
          }
        }

        // Daily Cash agreement on the same inputs: the sale-linked
        // entries move no cash and no online money, and only a
        // cash-moving loan lands in khataLoans.
        final cashEvents = buildCashFlowEvents(
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          customerNames: const {},
          adjustments: const [],
        );
        final onlineEvents = buildOnlineFlowEvents(
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          customerNames: const {},
        );
        final summary = summarizeDailyCash(
          day,
          cashEvents,
          countedClosingsByDay: countedClosingsByDay(closings),
          onlineEvents: onlineEvents,
          onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings),
        );
        for (final entry in Map<String, dynamic>.from(
                c['expectedDailyCash'] as Map)
            .entries) {
          final value = (entry.value as num).toDouble();
          switch (entry.key) {
            case 'cashSales':
              expect(summary.cashSales, closeTo(value, _tolerance),
                  reason: '$caseId cashSales');
            case 'cashSaleCount':
              expect(summary.cashSaleCount, value.toInt(),
                  reason: '$caseId cashSaleCount');
            case 'khataLoans':
              expect(summary.khataLoans, closeTo(value, _tolerance),
                  reason: '$caseId khataLoans');
            case 'khataLoanCount':
              expect(summary.khataLoanCount, value.toInt(),
                  reason: '$caseId khataLoanCount');
            case 'onlineKhataLoans':
              expect(summary.onlineKhataLoans, closeTo(value, _tolerance),
                  reason: '$caseId onlineKhataLoans');
            case 'onlineKhataLoanCount':
              expect(summary.onlineKhataLoanCount, value.toInt(),
                  reason: '$caseId onlineKhataLoanCount');
            default:
              fail('$caseId: unknown expectedDailyCash key ${entry.key}');
          }
        }
      });
    }

    for (final rawCase in fixture['khataBalanceCases'] as List) {
      final c = Map<String, dynamic>.from(rawCase as Map);
      test('khata balance: ${c['id']}', () {
        final deleted =
            (c['deletedKeys'] as List).map((k) => k.toString()).toSet();
        final balance = khataBalanceFromEntries(
          c['entries'],
          deletedKeys: deleted,
        );
        expect(
          balance,
          closeTo((c['expected'] as num).toDouble(), _tolerance),
        );
      });
    }

    for (final rawCase in fixture['roundingCases'] as List) {
      final c = Map<String, dynamic>.from(rawCase as Map);
      test('rounding: ${c['id']}', () {
        // The phone's arithmetic: doubles summed, discount clamped,
        // tax on the discounted amount, everything rounded to minor
        // units (paisa) at the end — the same order of operations as
        // the desktop's integer-minor computeTotals.
        final lines = c['lines'] as List;
        var subtotal = 0.0;
        for (final rawLine in lines) {
          final line = Map<String, dynamic>.from(rawLine as Map);
          subtotal += (line['price'] as num).toDouble() *
              (line['qty'] as num).toDouble();
        }
        final discount = (c['discountMinor'] as num) / 100;
        final discounted = max(0.0, subtotal - discount);
        final tax =
            ((discounted * (c['taxRateBps'] as num) / 10000) * 100).round() /
                100;
        final total = discounted + tax;
        // One minor unit of slack: binary floating point makes the
        // last paisa fuzzy on the double path; the integer path is
        // exact. A larger gap is a real divergence.
        expect(
          ((subtotal * 100).round() - (c['expectedSubtotalMinor'] as num))
              .abs(),
          lessThanOrEqualTo(1),
        );
        expect(
          ((tax * 100).round() - (c['expectedTaxMinor'] as num)).abs(),
          lessThanOrEqualTo(1),
        );
        expect(
          ((total * 100).round() - (c['expectedTotalMinor'] as num)).abs(),
          lessThanOrEqualTo(1),
        );
      });
    }
  });
}
