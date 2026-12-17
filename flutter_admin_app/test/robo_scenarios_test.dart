import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/batch_sale_repair.dart';
import 'package:ssmart_pos_admin/core/utils/khata_batch_paste.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart'
    as vendor_utils;
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

// ROBO SCENARIOS (v2.7.210): scripted end-to-end shop days against an
// in-memory shop, exercising the REAL logic the app ships — the day
// engine, batch-paste parser, batch-sale repair scan, pending-outbox
// store/duplicate verdicts, vendor record resolution — with money
// figures asserted after every scenario.
//
// Honest limit: FirebaseService is bound to FirebaseDatabase with no
// injectable backend, and there is no device/emulator in CI, so the
// transport (RTDB writes, REST verify) is NOT exercised here; the
// simulator applies writes to in-memory lists with the same keys,
// queueing and duplicate rules the service uses. What this proves is
// the money logic and the offline/pending contract end to end; the
// phone remains the proof for transport.

final _today = DateTime(2026, 12, 17);
String _ts(int day, int hour, [int minute = 0]) =>
    '2026-12-${day.toString().padLeft(2, '0')}T'
    '${hour.toString().padLeft(2, '0')}:'
    '${minute.toString().padLeft(2, '0')}:00';

class RoboShop {
  final sales = <Sale>[];
  final khata = <KhataCashEntry>[];
  final expenses = <ExpenseModel>[];
  final orders = <PurchaseOrderModel>[];
  final closings = <DailyClosingModel>[];
  final movements = <CashMovement>[];
  final adjustments = <DailyCashAdjustment>[];
  var outbox = <PendingWrite>[];
  bool online = true;
  int _seq = 0;

  String _key(String prefix) => '${prefix}_${++_seq}';

  DashboardDayTotals totals(int day) => dashboardDayTotals(
        day: DateTime(2026, 12, day),
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        closings: closings,
        movements: movements,
        adjustments: adjustments,
      );

  double khataBalance(String customerId) {
    var balance = 0.0;
    for (final e in khata.where((e) => e.customerId == customerId)) {
      balance += e.isPayment ? -e.amount : e.amount;
    }
    return balance;
  }

  double displayedBalance(String customerId) => displayedKhataBalance(
        khataBalance(customerId),
        outbox.where((p) => p.customerId == customerId),
      );

  Sale _sale({
    required double total,
    required String method,
    String? customerId,
    required String timestamp,
    String? id,
    String? clientTxId,
  }) {
    final sale = Sale(
      id: id ?? _key('sale'),
      subtotal: total,
      tax: 0,
      discount: 0,
      total: total,
      paymentMethod: method,
      amountTendered: total,
      changeGiven: 0,
      timestamp: timestamp,
      customerId: customerId,
      payments: [PaymentDetail(method: method, amount: total)],
      clientTxId: clientTxId,
    );
    sales.add(sale);
    return sale;
  }

  void checkoutCash(double total, String timestamp) =>
      _sale(total: total, method: 'Cash', timestamp: timestamp);

  void checkoutOnline(double total, String timestamp) =>
      _sale(total: total, method: 'Bank Transfer', timestamp: timestamp);

  void checkoutKhata(
    double total,
    String customerId,
    String timestamp,
  ) {
    final sale = _sale(
      total: total,
      method: 'Khata (Udhaar)',
      customerId: customerId,
      timestamp: timestamp,
    );
    khata.add(KhataCashEntry(
      customerId: customerId,
      key: 'khata_sale_${sale.id}_1',
      type: 'LOAN',
      amount: total,
      paymentMethod: 'Khata (Udhaar)',
      timestamp: timestamp,
      saleId: sale.id,
    ));
  }

  void khataLoan({
    required String customerId,
    required double amount,
    String method = 'Cash',
    required String timestamp,
    String notes = '',
    String? key,
  }) {
    if (!online) {
      outbox.add(PendingWrite(
        key: key ?? _key('khata'),
        kind: PendingWriteKind.khataMoney,
        customerId: customerId,
        customerName: customerId,
        amount: amount,
        type: 'LOAN',
        timestampIso: timestamp,
        createdAtMs: ++_seq,
        payload: const {},
      ));
      return;
    }
    khata.add(KhataCashEntry(
      customerId: customerId,
      key: key ?? _key('khata'),
      type: 'LOAN',
      amount: amount,
      paymentMethod: method,
      timestamp: timestamp,
      notes: notes,
    ));
  }

  void khataWasool({
    required String customerId,
    required double amount,
    String method = 'Cash',
    required String timestamp,
    String? wasoolFor,
    String? key,
  }) {
    if (!online) {
      outbox.add(PendingWrite(
        key: key ?? _key('khata'),
        kind: PendingWriteKind.khataMoney,
        customerId: customerId,
        customerName: customerId,
        amount: amount,
        type: 'PAYMENT',
        timestampIso: timestamp,
        createdAtMs: ++_seq,
        payload: const {},
      ));
      return;
    }
    khata.add(KhataCashEntry(
      customerId: customerId,
      key: key ?? _key('khata'),
      type: 'PAYMENT',
      amount: amount,
      paymentMethod: method,
      timestamp: timestamp,
      wasoolFor: wasoolFor,
    ));
  }

  /// Batch paste through the REAL parser. [countInSale] mirrors the
  /// .208 toggle: udhaar lines also mint a khata bill.
  void batchPaste(String text, {required bool countInSale}) {
    final parsed = parseKhataBatchText(text, now: _today);
    for (final row in parsed.rows) {
      expect(row.isValid, isTrue, reason: 'robo paste row: ${row.rawLine}');
      final day = row.bookDate(_today);
      final timestamp = _ts(day.day, 12);
      final customerId = row.name.toLowerCase();
      if (row.isWasool) {
        khataWasool(
          customerId: customerId,
          amount: row.absAmount,
          timestamp: timestamp,
          wasoolFor: 'older',
        );
      } else if (countInSale) {
        final entryKey = _key('batch');
        final sale = _sale(
          total: row.absAmount,
          method: 'Khata (Udhaar)',
          customerId: customerId,
          timestamp: timestamp,
          id: 'batch-bill-$entryKey',
        );
        khata.add(KhataCashEntry(
          customerId: customerId,
          key: 'khata_sale_${sale.id}_1',
          type: 'LOAN',
          amount: row.absAmount,
          paymentMethod: 'Khata (Udhaar)',
          timestamp: timestamp,
          saleId: sale.id,
          notes: kBatchKhataPasteNotesMarker,
        ));
      } else {
        khataLoan(
          customerId: customerId,
          amount: row.absAmount,
          method: 'Khata (Udhaar)',
          timestamp: timestamp,
          notes: kBatchKhataPasteNotesMarker,
        );
      }
    }
  }

  /// .208 repair: mint missing bills for unbilled batch entries.
  /// Returns how many bills were created. Idempotent: a second run
  /// finds no candidates.
  int repairBatchBills() {
    final candidates = findBatchSaleRepairCandidates(
      entries: khata,
      sales: sales,
    );
    for (final c in candidates) {
      _sale(
        total: c.entry.amount,
        method: 'Khata (Udhaar)',
        customerId: c.entry.customerId,
        timestamp: c.entry.timestamp,
        id: 'repair-bill-${c.entry.key}',
        clientTxId: batchSaleClientTxId(c.entry.key),
      );
    }
    return candidates.length;
  }

  PurchaseOrderModel vendorPo(int id, String name) {
    final po = PurchaseOrderModel(
      id: id,
      vendorId: id,
      vendorName: name,
      contactPerson: '',
      phone: '',
      email: '',
      notes: '',
      status: 'open',
      totalCost: 0,
      paidAmount: 0,
      paymentStatus: 'unpaid',
      timestamp: _ts(1, 9),
      items: const [],
      payments: [],
      orderEntries: [],
    );
    orders.add(po);
    return po;
  }

  double vendorBilled(PurchaseOrderModel po) => po.orderEntries
      .whereType<Map>()
      .fold(0.0, (sum, e) => sum + (e['amount'] as num).toDouble());

  double vendorPaid(PurchaseOrderModel po) => po.payments
      .whereType<Map>()
      .fold(0.0, (sum, e) => sum + (e['amount'] as num).toDouble());

  void vendorBill(
    PurchaseOrderModel po,
    double amount,
    String timestamp, {
    String? id,
  }) {
    po.orderEntries.add({
      'id': id ?? _key('bill'),
      'amount': amount,
      'timestamp': timestamp,
      'created_at': timestamp,
    });
  }

  void vendorPayment(
    PurchaseOrderModel po,
    double amount,
    String method,
    String timestamp, {
    String? id,
  }) {
    po.payments.add({
      'id': id ?? _key('pay'),
      'amount': amount,
      'payment_method': method,
      'timestamp': timestamp,
      'created_at': timestamp,
    });
  }

  /// Delete via the REAL record resolution the service uses.
  bool vendorDeletePayment(PurchaseOrderModel po, String paymentId) {
    final idx = vendor_utils.resolveVendorRecordIndex(po.payments, paymentId);
    if (idx == -1) return false;
    po.payments.removeAt(idx);
    return true;
  }

  void expense(double amount, String method, String timestamp) {
    expenses.add(ExpenseModel(
      id: ++_seq,
      amount: amount,
      description: 'robo',
      category: 'General',
      loggedBy: 'robo',
      timestamp: timestamp,
      paymentMethod: method,
    ));
  }

  void closing(int day, double cash, double onlineAmount) {
    closings.add(DailyClosingModel(
      id: 'closing-$day',
      date: '2026-12-${day.toString().padLeft(2, '0')}',
      total: cash + onlineAmount,
      cashAmount: cash,
      onlineAmount: onlineAmount,
      timestamp: _ts(day, 21),
    ));
  }

  void correction(double amount, String timestamp,
      {CorrectionBucket bucket = CorrectionBucket.drawer}) {
    adjustments.add(DailyCashAdjustment(
      id: _key('adj'),
      amount: amount,
      reason: 'robo correction',
      timestamp: timestamp,
      bucket: bucket,
    ));
  }

  DailyCashSummary summary(int day) {
    final cashEvents = buildCashFlowEvents(
      sales: sales,
      expenses: expenses,
      orders: orders,
      khata: khata,
      customerNames: const {},
      adjustments: adjustments,
    );
    final onlineEvents = buildOnlineFlowEvents(
      sales: sales,
      expenses: expenses,
      orders: orders,
      khata: khata,
      customerNames: const {},
    );
    return summarizeDailyCash(
      DateTime(2026, 12, day),
      cashEvents,
      countedClosingsByDay: countedClosingsByDay(closings),
      onlineEvents: onlineEvents,
      onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings),
      closingRecordsByDay: latestClosingsByDay(closings),
      movements: movements,
    );
  }

  /// Reconnect flush: each pending item lands exactly once under its
  /// original key; a duplicate the REAL verdict flags stays held.
  ({int sent, int held}) flush() {
    var sent = 0;
    var held = 0;
    final remaining = <PendingWrite>[];
    for (final item in outbox) {
      final serverRows = khata
          .where((e) => e.customerId == item.customerId)
          .map((e) => <String, dynamic>{
                'key': e.key,
                'type': e.type,
                'amount': e.amount,
                'timestamp': e.timestamp,
              })
          .toList();
      final hit = findPendingFlushDuplicate(item, serverRows);
      if (hit != null && !item.duplicateAllowed) {
        held++;
        remaining.add(item.copyWith(
          duplicateSuspected: true,
          duplicateDetail: hit.describe(),
        ));
        continue;
      }
      // Land it — same key, exactly once (a re-flush sees the key
      // already present and the item is gone from the outbox).
      if (!khata.any((e) => e.key == item.key)) {
        khata.add(KhataCashEntry(
          customerId: item.customerId,
          key: item.key,
          type: item.type,
          amount: item.amount,
          paymentMethod: 'Cash',
          timestamp: item.timestampIso,
        ));
      }
      sent++;
    }
    outbox = remaining;
    return (sent: sent, held: held);
  }
}

void main() {
  group('robo: a trading day', () {
    test('cash + online + khata checkout counts once in sale', () {
      final shop = RoboShop();
      shop.checkoutCash(1200, _ts(17, 10));
      shop.checkoutOnline(700, _ts(17, 11));
      shop.checkoutKhata(2000, 'umer', _ts(17, 12));
      final t = shop.totals(17);
      expect(t.totalSale, 3900);
      expect(t.accounting.cashBills, 1200);
      expect(t.accounting.onlineBills, 700);
      expect(t.accounting.udhaarBills, 2000);
      expect(shop.khataBalance('umer'), 2000);
    });

    test('wasool today vs older: sale and pile split holds', () {
      final shop = RoboShop();
      shop.checkoutCash(5000, _ts(17, 10));
      shop.khataLoan(customerId: 'mq', amount: 1000, timestamp: _ts(16, 10));
      // Older credit repaid today: cash in, never today's sale.
      shop.khataWasool(
        customerId: 'mq',
        amount: 1000,
        timestamp: _ts(17, 13),
        wasoolFor: 'older',
      );
      final t = shop.totals(17);
      expect(t.totalSale, 5000);
      expect(t.accounting.khataWasoolOlderCash, 1000);
      expect(shop.khataBalance('mq'), 0);
    });

    test('batch paste count-in-sale ON enters sale; OFF is ledger-only',
        () {
      const paste = 'Baba, 330, 17-12-2026\n'
          'Shoaib chachu, 1260, 17-12-2026\n'
          'Ramzan, -60, 17-12-2026';
      final on = RoboShop()..batchPaste(paste, countInSale: true);
      expect(on.totals(17).totalSale, 1590);
      expect(on.totals(17).accounting.udhaarBills, 1590);
      expect(on.khataBalance('baba'), 330);

      final off = RoboShop()..batchPaste(paste, countInSale: false);
      expect(off.totals(17).totalSale, 0);
      expect(off.khataBalance('baba'), 330);
    });

    test('repair mints missing batch bills exactly once', () {
      final shop = RoboShop();
      shop.batchPaste(
        'Baba, 330, 16-12-2026\nMQ, 100, 17-12-2026',
        countInSale: false,
      );
      expect(shop.totals(16).totalSale, 0);
      expect(shop.repairBatchBills(), 2);
      expect(shop.totals(16).totalSale, 330);
      expect(shop.totals(17).totalSale, 100);
      // Re-run: nothing left, figures unmoved, balances unmoved.
      expect(shop.repairBatchBills(), 0);
      expect(shop.totals(16).totalSale, 330);
      expect(shop.khataBalance('baba'), 330);
    });

    test('vendor bill/payment/edit/delete and cash buckets', () {
      final shop = RoboShop();
      final laal = shop.vendorPo(14, 'Laal Traders');
      shop.vendorBill(laal, 3010, _ts(16, 21), id: 'bill-1');
      shop.vendorPayment(laal, 3010, 'Cash (Previous Day)', _ts(16, 21),
          id: 'pay-real');
      shop.vendorPayment(laal, 3010, 'Cash (Previous Day)', _ts(16, 12),
          id: 'pay-extra');
      expect(shop.vendorBilled(laal), 3010);
      expect(shop.vendorPaid(laal), 6020);
      // Saved-cash payments deduct the pile on entry date, never sale.
      expect(shop.totals(16).accounting.savedVendorPayments, 6020);
      expect(shop.totals(16).totalSale, 0);
      // Delete the extra payment by id — the .205-.207 saga end state.
      expect(shop.vendorDeletePayment(laal, 'pay-extra'), isTrue);
      expect(shop.vendorPaid(laal), 3010);
      expect(shop.vendorDeletePayment(laal, 'pay-extra'), isFalse);
      expect(shop.totals(16).accounting.savedVendorPayments, 3010);
    });

    test('expense + closing + drawer/saved corrections', () {
      final shop = RoboShop();
      shop.checkoutCash(10000, _ts(17, 10));
      shop.expense(660, 'Cash', _ts(17, 12));
      shop.closing(17, 8850, 500);
      final before = shop.summary(17);
      final saleBefore = shop.totals(17).totalSale;
      shop.correction(1200, _ts(17, 13), bucket: CorrectionBucket.saved);
      final after = shop.summary(17);
      // Saved correction moves pile/closing, never the drawer or sale.
      expect(after.closingCashBalance, before.closingCashBalance + 1200);
      expect(shop.totals(17).totalSale, saleBefore);
    });
  });

  group('robo: offline / online', () {
    test('offline wasool counts in displayed balance, flushes once',
        () async {
      final shop = RoboShop();
      shop.khataLoan(customerId: 'mq', amount: 1000, timestamp: _ts(16, 10));
      shop.online = false;
      shop.khataWasool(
        customerId: 'mq',
        amount: 400,
        timestamp: _ts(17, 13),
        wasoolFor: 'older',
      );
      expect(shop.khataBalance('mq'), 1000); // server truth unmoved
      expect(shop.displayedBalance('mq'), 600); // pending counts once
      expect(shop.outbox.length, 1);

      // App restart: outbox survives via the real store.
      final dir = await Directory.systemTemp.createTemp('robo_outbox');
      addTearDown(() => dir.delete(recursive: true));
      final store = PendingOutboxStore(directoryProvider: () async => dir);
      await store.save(shop.outbox);
      final restored = await store.load();
      expect(restored.length, 1);
      expect(restored.single.key, shop.outbox.single.key);
      shop.outbox = restored;

      shop.online = true;
      final first = shop.flush();
      expect(first.sent, 1);
      expect(first.held, 0);
      expect(shop.khataBalance('mq'), 600);
      expect(shop.displayedBalance('mq'), 600);
      // Flush again: nothing to send, nothing double-counts.
      final second = shop.flush();
      expect(second.sent, 0);
      expect(shop.khataBalance('mq'), 600);
    });

    test('duplicate hold: flagged, Send anyway sends, Discard reverts',
        () {
      final shop = RoboShop();
      // Same entry already landed from another device.
      shop.khataLoan(
        customerId: 'mq',
        amount: 500,
        timestamp: _ts(17, 10),
        key: 'other-device',
      );
      shop.online = false;
      shop.khataLoan(
        customerId: 'mq',
        amount: 500,
        timestamp: _ts(17, 10, 5),
        key: 'this-device',
      );
      expect(shop.displayedBalance('mq'), 1000);
      shop.online = true;
      final held = shop.flush();
      expect(held.sent, 0);
      expect(held.held, 1);
      expect(shop.outbox.single.duplicateSuspected, isTrue);
      expect(shop.khataBalance('mq'), 500);

      // Discard: displayed balance reverts, server untouched.
      shop.outbox = [];
      expect(shop.displayedBalance('mq'), 500);

      // Same setup, Send anyway: genuine repeat lands once.
      shop.online = false;
      shop.khataLoan(
        customerId: 'mq',
        amount: 500,
        timestamp: _ts(17, 10, 5),
        key: 'this-device-2',
      );
      shop.online = true;
      shop.flush();
      shop.outbox = [
        shop.outbox.single.copyWith(duplicateAllowed: true),
      ];
      final sent = shop.flush();
      expect(sent.sent, 1);
      expect(shop.khataBalance('mq'), 1000);
    });

    test('server-refused writes are classified, never queued', () {
      expect(
        isServerRefusedWrite(
          FirebaseException(
            plugin: 'firebase_database',
            code: 'permission-denied',
          ),
        ),
        isTrue,
      );
      expect(
        isServerRefusedWrite(Exception('Network unavailable')),
        isFalse,
      );
    });
  });

  group('robo: new shop / empty states', () {
    test('empty shop: zero figures, plain week line, no history', () {
      final shop = RoboShop();
      expect(shop.totals(17).totalSale, 0);
      expect(
        weekSummaryLine(shop.sales, _today),
        'No sales in the last 7 days.',
      );
      final history = totalSaleHistory(
        now: _today,
        sales: shop.sales,
        expenses: shop.expenses,
        orders: shop.orders,
        khata: shop.khata,
        closings: shop.closings,
      );
      expect(history, isEmpty);
    });
  });
}
