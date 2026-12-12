/// Offline outbox (v2.7.178, rule changed v2.7.183): pending is a
/// real state, saved is server proof. The outbox is a durable JSON
/// file in the app documents directory; pending rows show in the
/// ledger as Pending and COUNT in the shown balance/total at once —
/// a wasool deducts before it gets online — always with an amber
/// Pending marker, and never reported as saved. The stored/server
/// balance only moves on confirmed writes.
///
/// These tests cover the outbox itself (codec, store, merge, server
/// refusal, pending-inclusive display deltas): the service wiring
/// (enqueue on unknown verify, flush on reconnect, no double-add)
/// is exercised by the service tests and the device checks, because
/// it needs a live Firebase connection.
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';

PendingWrite _money({
  String key = 'khata_1',
  double amount = 500,
  int createdAtMs = 1000,
  String type = 'LOAN',
  String timestampIso = '2026-12-12T10:55:00.000',
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.khataMoney,
      customerId: '7',
      customerName: 'Jamshad Mamu',
      amount: amount,
      type: type,
      timestampIso: timestampIso,
      createdAtMs: createdAtMs,
      payload: {
        'entryJson': {
          'id': key,
          'sync_id': key,
          'customer_id': 7,
          'type': type,
          'amount': amount,
          'payment_method': 'Cash',
          'notes': 'Mobile App Udhaar Entry',
          'timestamp': timestampIso,
          'created_at': '2026-12-12T10:55:00.000',
        },
        'ledgerRow': {
          'id': key,
          'sync_id': key,
          'customer_id': 7,
          'type': type,
          'amount': amount,
          'payment_method': 'Cash',
          'notes': 'Mobile App Udhaar Entry',
          'timestamp': timestampIso,
          'created_at': '2026-12-12T10:55:00.000',
        },
      },
    );

PendingWrite _leg({String key = 'khata_sale_s1_1', int createdAtMs = 2000}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.khataSaleLeg,
      customerId: '7',
      customerName: 'Jamshad Mamu',
      amount: 220,
      type: 'LOAN',
      timestampIso: '2026-12-12T11:00:00.000',
      createdAtMs: createdAtMs,
      payload: {
        'saleJson': {
          'id': 's1',
          'subtotal': 220,
          'discount': 0,
          'tax': 0,
          'total': 220,
          'paymentMethod': 'Khata (Udhaar)',
          'amountTendered': 0,
          'changeGiven': 0,
          'timestamp': '2026-12-12T11:00:00.000',
          'customerId': '7',
          'customerName': 'Jamshad Mamu',
          'items': [
            {
              'productId': 0,
              'productName': 'atta',
              'quantity': 2,
              'price': 110,
            },
          ],
        },
        'ledgerRow': {
          'id': key,
          'sync_id': key,
          'type': 'LOAN',
          'amount': 220,
          'payment_method': 'Khata Bill #s1',
          'notes': 'Mobile POS Checkout: 2x atta',
          'timestamp': '2026-12-12T11:00:00.000',
          'created_at': '2026-12-12T11:00:00.000',
        },
      },
    );

PendingWrite _sale({String key = 'tx_1', int createdAtMs = 3000}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.sale,
      customerId: '7',
      customerName: 'Jamshad Mamu',
      amount: 220,
      type: 'LOAN',
      timestampIso: '2026-12-12T11:05:00.000',
      createdAtMs: createdAtMs,
      payload: {
        'saleId': 's1',
        'clientTxId': 'tx_1',
        'subtotal': 220,
        'discount': 0,
        'tax': 0,
        'total': 220,
        'paymentMethod': 'Khata (Udhaar)',
        'amountTendered': 0,
        'changeGiven': 0,
        'timestampIso': '2026-12-12T11:05:00.000',
        'customerId': '7',
        'customerName': 'Jamshad Mamu',
        'items': [
          {
            'productId': 0,
            'productName': 'atta',
            'quantity': 2,
            'price': 110,
          },
        ],
      },
    );

void main() {
  group('PendingWrite codec', () {
    test('round-trips all three kinds', () {
      for (final item in [_money(), _leg(), _sale()]) {
        final back = PendingWrite.fromJson(
            jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
        expect(back, isNotNull);
        expect(back!.key, item.key);
        expect(back.kind, item.kind);
        expect(back.customerId, item.customerId);
        expect(back.customerName, item.customerName);
        expect(back.amount, item.amount);
        expect(back.type, item.type);
        expect(back.timestampIso, item.timestampIso);
        expect(back.createdAtMs, item.createdAtMs);
        expect(back.payload, item.payload);
      }
    });

    test('malformed JSON is dropped, never crashes', () {
      expect(PendingWrite.fromJson({}), isNull);
      expect(PendingWrite.fromJson({'key': 'x'}), isNull);
      expect(
          PendingWrite.fromJson({'key': 'x', 'kind': 'nope'}), isNull);
      expect(
          PendingWrite.fromJson({
            'key': 'x',
            'kind': 'khataMoney',
            'amount': 'not-a-number',
          }),
          isNull);
      expect(
          PendingWrite.fromJson({
            'key': 'x',
            'kind': 'khataMoney',
            'amount': 5,
            'payload': 'not-a-map',
          }),
          isNull);
    });

    test('missing optional fields get sane defaults', () {
      final back = PendingWrite.fromJson({
        'key': 'x',
        'kind': 'khataMoney',
        'customerId': '7',
        'amount': 5,
        'type': 'PAYMENT',
        'timestampIso': '2026-12-12T00:00:00.000',
      });
      expect(back, isNotNull);
      expect(back!.customerName, '');
      expect(back.attempts, 0);
      expect(back.payload, isEmpty);
      expect(back.createdAtMs, greaterThan(0));
    });
  });

  group('mergePendingWrites', () {
    test('dedupes by key, first enqueued kept', () {
      final a = _money(key: 'k1', amount: 100, createdAtMs: 1000);
      final b = _money(key: 'k1', amount: 999, createdAtMs: 2000);
      // b enqueued first, a re-enqueued with the same key: the
      // original item stays, never a second row for the same write.
      final merged = [b, a].fold<List<PendingWrite>>([], mergePendingWrites);
      expect(merged.length, 1);
      expect(merged.first.amount, 999);
    });

    test('sorts FIFO by creation time', () {
      final merged = [_sale(createdAtMs: 3000), _money(createdAtMs: 1000), _leg(createdAtMs: 2000)]
          .fold<List<PendingWrite>>([], mergePendingWrites);
      expect(
          merged.map((w) => w.key).toList(),
          ['khata_1', 'khata_sale_s1_1', 'tx_1']);
    });
  });

  group('toLedgerRow', () {
    test('khata money row carries the entry shape plus pending flag', () {
      final row = _money().toLedgerRow();
      expect(row, isNotNull);
      expect(row!['key'], 'khata_1');
      expect(row['pending'], true);
      expect(row['type'], 'LOAN');
      expect(row['amount'], 500);
      expect(row['timestamp'], '2026-12-12T10:55:00.000');
    });

    test('leg row carries the leg shape plus pending flag', () {
      final row = _leg().toLedgerRow();
      expect(row, isNotNull);
      expect(row!['key'], 'khata_sale_s1_1');
      expect(row['pending'], true);
      expect(row['amount'], 220);
      expect(row['payment_method'], 'Khata Bill #s1');
    });

    test('sale row is null when there is no ledger row (cash sale)', () {
      final cashSale = PendingWrite(
        key: 'tx_2',
        kind: PendingWriteKind.sale,
        customerId: '',
        customerName: '',
        amount: 100,
        type: 'LOAN',
        timestampIso: '2026-12-12T11:05:00.000',
        createdAtMs: 4000,
        payload: {'saleId': 's2'},
      );
      expect(cashSale.toLedgerRow(), isNull);
    });
  });

  group('mergeLedgerRows', () {
    test('merges newest-first and keeps the pending flag', () {
      final server = [
        {'key': 'a', 'timestamp': '2026-12-12T10:00:00.000', 'amount': 100},
        {'key': 'b', 'timestamp': '2026-12-12T09:00:00.000', 'amount': 50},
      ];
      final pending = [_money(key: 'p1', createdAtMs: 1500)];
      // Pending row timestamp 10:55 sits between the two server rows.
      final merged = mergeLedgerRows(server, pending);
      expect(merged.map((r) => r['key']).toList(), ['p1', 'a', 'b']);
      expect(merged.first['pending'], true);
      expect(merged[1]['pending'], isNot(true));
    });

    test('same key in both lists keeps the server row, not the pending one', () {
      final server = [
        {'key': 'khata_1', 'timestamp': '2026-12-12T10:55:00.000'},
      ];
      final merged = mergeLedgerRows(server, [_money()]);
      expect(merged.length, 1);
      expect(merged.first['pending'], isNot(true));
    });
  });

  group('findPendingFlushDuplicate', () {
    Map<String, dynamic> row({
      String key = 'srv_1',
      String type = 'LOAN',
      double amount = 500,
      String timestamp = '2026-12-12T09:30:00.000',
    }) =>
        {
          'key': key,
          'type': type,
          'amount': amount,
          'timestamp': timestamp,
        };

    test('money entry matching a server entry same day/amount/type → hit',
        () {
      final hit = findPendingFlushDuplicate(_money(), [row()]);
      expect(hit, isNotNull);
      expect(hit!.kind, 'khata');
      expect(hit.describe(),
          contains('Rs 500 loan (udhaar) already on this khata'));
    });

    test('wasool match describes a wasool', () {
      final hit = findPendingFlushDuplicate(
        _money(type: 'PAYMENT'),
        [row(type: 'PAYMENT')],
      );
      expect(hit, isNotNull);
      expect(hit!.describe(), contains('wasool'));
    });

    test('different day → no hit', () {
      expect(
          findPendingFlushDuplicate(
              _money(), [row(timestamp: '2026-12-11T09:30:00.000')]),
          isNull);
    });

    test('different amount → no hit', () {
      expect(findPendingFlushDuplicate(_money(), [row(amount: 501)]), isNull);
    });

    test('different direction → no hit', () {
      expect(
          findPendingFlushDuplicate(_money(), [row(type: 'PAYMENT')]), isNull);
      expect(
          findPendingFlushDuplicate(
              _money(type: 'PAYMENT'), [row(type: 'LOAN')]),
          isNull);
    });

    test('own key on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicate(_money(), [row(key: 'khata_1')]), isNull);
    });

    test('unreadable server timestamp never matches', () {
      expect(findPendingFlushDuplicate(_money(), [row(timestamp: 'not-a-date')]),
          isNull);
    });

    test('leg matches a LOAN of the sale total, not a PAYMENT', () {
      expect(
          findPendingFlushDuplicate(_leg(), [row(amount: 220)]), isNotNull);
      expect(
          findPendingFlushDuplicate(
              _leg(), [row(amount: 220, type: 'PAYMENT')]),
          isNull);
    });

    test('khata sale matches its leg; cash sale never matches', () {
      expect(
          findPendingFlushDuplicate(_sale(), [row(amount: 220)]), isNotNull);
      final cashSale = PendingWrite(
        key: 'tx_9',
        kind: PendingWriteKind.sale,
        customerId: '',
        customerName: '',
        amount: 220,
        type: 'LOAN',
        timestampIso: '2026-12-12T11:05:00.000',
        createdAtMs: 9000,
        payload: {'saleId': 's9', 'paymentMethod': 'Cash'},
      );
      expect(findPendingFlushDuplicate(cashSale, [row(amount: 220)]), isNull);
    });

    test('a sale never flags its own leg', () {
      final rows = [
        row(key: 'khata_sale_s1_1797000000000', amount: 220),
      ];
      expect(findPendingFlushDuplicate(_sale(), rows), isNull);
    });

    test('send-anyway item is never flagged', () {
      final item = _money().copyWith(duplicateAllowed: true);
      expect(findPendingFlushDuplicate(item, [row()]), isNull);
    });

    test('undatable pending entry never matches (fail-open)', () {
      final item = _money(timestampIso: 'garbage');
      expect(findPendingFlushDuplicate(item, [row()]), isNull);
    });
  });

  group('duplicate flags', () {
    test('duplicate flags round-trip through JSON', () {
      final item = _money().copyWith(
        duplicateSuspected: true,
        duplicateDetail:
            'Rs 500 loan (udhaar) already on this khata (12 Dec 2026).',
      );
      final back = PendingWrite.fromJson(
          jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
      expect(back, isNotNull);
      expect(back!.duplicateSuspected, true);
      expect(back.duplicateDetail, contains('already on this khata'));
      expect(back.duplicateAllowed, false);
    });

    test('send-anyway flag round-trips', () {
      final item = _money().copyWith(
        duplicateSuspected: true,
        duplicateAllowed: true,
      );
      final back = PendingWrite.fromJson(
          jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
      expect(back!.duplicateSuspected, true);
      expect(back.duplicateAllowed, true);
    });

    test('copyWith can clear the duplicate flag and detail', () {
      final flagged = _money().copyWith(
        duplicateSuspected: true,
        duplicateDetail: 'Rs 500 loan (udhaar) already on this khata.',
      );
      final cleared = flagged.copyWith(
        duplicateSuspected: false,
        duplicateDetail: null,
      );
      expect(cleared.duplicateSuspected, false);
      expect(cleared.duplicateDetail, isNull);
    });

    test('toLedgerRow carries the duplicate flag and detail', () {
      final row = _money()
          .copyWith(
            duplicateSuspected: true,
            duplicateDetail:
                'Rs 500 loan (udhaar) already on this khata (12 Dec 2026).',
          )
          .toLedgerRow();
      expect(row, isNotNull);
      expect(row!['duplicateSuspected'], true);
      expect(row['duplicateDetail'], contains('already on this khata'));
      expect(row['pending'], true);
    });

    test('toLedgerRow omits the flag when not suspected', () {
      expect(_money().toLedgerRow()!['duplicateSuspected'], isNull);
    });
  });

  group('isServerRefusedWrite', () {
    test('permission-denied is a refusal — never queued', () {
      expect(
          isServerRefusedWrite(FirebaseException(
              plugin: 'firebase_database', code: 'permission-denied')),
          true);
    });

    test('timeouts, sockets and other failures may queue', () {
      expect(
          isServerRefusedWrite(
              FirebaseException(plugin: 'x', code: 'timeout')),
          false);
      expect(isServerRefusedWrite(Exception('socket closed')), false);
      expect(isServerRefusedWrite(StateError('did not land')), false);
      expect(
          isServerRefusedWrite(
              FirebaseException(plugin: 'x', code: 'unavailable')),
          false);
    });
  });

  group('pending exceptions', () {
    test('khata pending exception says pending, never saved', () {
      final e = KhataWritePendingException(_money());
      expect(e.message, contains('pending'));
      expect(e.message, contains('will send when you\u2019re back online'));
      expect(e.message, contains('NOT on the server yet'));
      expect(e.toString(), contains('pending'));
    });

    test('sale pending exception says pending, never saved', () {
      final e = SaleWritePendingException(_sale());
      expect(e.message, contains('pending'));
      expect(e.message, contains('will send when you\u2019re back online'));
    });

    test('note is appended when provided', () {
      final e = KhataWritePendingException(
        _money(),
        note: '2 of 3 saved; 1 pending — will send when back online.',
      );
      expect(e.message, contains('2 of 3 saved'));
    });
  });

  group('pending counts in the shown balance (v2.7.183)', () {
    PendingWrite cashItem({
      String key = 'cash_1',
      double amount = 5000,
      String kind = 'deposit',
      String pool = 'cash',
    }) =>
        PendingWrite(
          key: key,
          kind: PendingWriteKind.cashMovement,
          customerId: '',
          customerName: '',
          amount: amount,
          type: 'CASH',
          timestampIso: '2026-12-12T10:55:00.000',
          createdAtMs: 1000,
          payload: {
            'movementId': key,
            'kind': kind,
            'sourcePool': pool,
          },
        );

    PendingWrite vendorItem({
      String key = 'vendor_bill_1',
      PendingWriteKind kind = PendingWriteKind.vendorBill,
      double amount = 3000,
      String poId = 'po1',
      double totalAmount = 0,
      double paidAmount = 0,
    }) =>
        PendingWrite(
          key: key,
          kind: kind,
          customerId: '',
          customerName: 'Falak Naz',
          amount: amount,
          type: 'BILL',
          timestampIso: '2026-12-12T10:55:00.000',
          createdAtMs: 1000,
          payload: {
            'poId': poId,
            if (kind == PendingWriteKind.vendorPo) ...{
              'totalAmount': totalAmount,
              'paidAmount': paidAmount,
            },
          },
        );

    test('a pending wasool deducts from the shown balance at once', () {
      expect(
          displayedKhataBalance(
              330, [_money(type: 'PAYMENT', amount: 330)]),
          0);
    });

    test('a pending loan adds to the shown balance at once', () {
      expect(displayedKhataBalance(0, [_money(amount: 500)]), 500);
    });

    test('a pending khata sale leg adds; a cash sale adds nothing', () {
      expect(displayedKhataBalance(0, [_leg()]), 220);
      expect(displayedKhataBalance(0, [_sale()]), 220);
      final cashSale = PendingWrite(
        key: 'tx_cash',
        kind: PendingWriteKind.sale,
        customerId: '',
        customerName: '',
        amount: 220,
        type: 'LOAN',
        timestampIso: '2026-12-12T11:05:00.000',
        createdAtMs: 9000,
        payload: {'saleId': 's9', 'paymentMethod': 'Cash'},
      );
      expect(displayedKhataBalance(0, [cashSale]), 0);
    });

    test('mixed pending khata items sum: loan + wasool + leg', () {
      expect(
          displayedKhataBalance(1000, [
            _money(amount: 500),
            _money(key: 'khata_2', type: 'PAYMENT', amount: 330),
            _leg(),
          ]),
          1390);
    });

    test('a duplicate-flagged pending item still counts until decided',
        () {
      final flagged = _money(type: 'PAYMENT', amount: 330).copyWith(
        duplicateSuspected: true,
        duplicateDetail: 'Rs 330 wasool already on this khata.',
      );
      expect(displayedKhataBalance(330, [flagged]), 0);
    });

    test('landing does not move the shown figure', () {
      // Before: confirmed 330, pending wasool 330 → shown 0.
      expect(
          displayedKhataBalance(
              330, [_money(type: 'PAYMENT', amount: 330)]),
          0);
      // After: the wasool landed, the pending row is gone at the
      // same moment — confirmed 0, nothing pending → shown 0.
      expect(displayedKhataBalance(0, const <PendingWrite>[]), 0);
    });

    test('non-khata kinds contribute zero to the khata delta', () {
      final expense = PendingWrite(
        key: 'expense_1',
        kind: PendingWriteKind.expense,
        customerId: '',
        customerName: '',
        amount: 200,
        type: 'EXPENSE',
        timestampIso: '2026-12-12T10:55:00.000',
        createdAtMs: 1000,
        payload: const {},
      );
      expect(pendingKhataDelta([expense]), 0);
    });

    test('pending expenses add to the shown expense total', () {
      final expense = PendingWrite(
        key: 'expense_1',
        kind: PendingWriteKind.expense,
        customerId: '',
        customerName: '',
        amount: 200,
        type: 'EXPENSE',
        timestampIso: '2026-12-12T10:55:00.000',
        createdAtMs: 1000,
        payload: const {},
      );
      expect(pendingExpenseDelta([expense, _money()]), 200);
    });

    test('pending cash deposit moves cash to online; withdrawal reverses',
        () {
      final deposit = pendingCashDelta([cashItem(amount: 5000)]);
      expect(deposit.cash, -5000);
      expect(deposit.online, 5000);
      final withdrawal =
          pendingCashDelta([cashItem(kind: 'withdrawal', amount: 2000)]);
      expect(withdrawal.cash, 2000);
      expect(withdrawal.online, -2000);
    });

    test('pending owner draw leaves its source pool', () {
      final fromCash =
          pendingCashDelta([cashItem(kind: 'ownerDraw', pool: 'cash')]);
      expect(fromCash.cash, -5000);
      expect(fromCash.online, 0);
      final fromOnline =
          pendingCashDelta([cashItem(kind: 'ownerDraw', pool: 'online')]);
      expect(fromOnline.cash, 0);
      expect(fromOnline.online, -5000);
    });

    test('pending vendor bill adds billed, payment adds paid', () {
      final d = pendingVendorDelta([
        vendorItem(),
        vendorItem(
            key: 'vendor_payment_1',
            kind: PendingWriteKind.vendorPayment,
            amount: 1000),
      ], 'po1');
      expect(d.billed, 3000);
      expect(d.paid, 1000);
    });

    test('pending whole-PO save adds its total and paid; other POs zero',
        () {
      final d = pendingVendorDelta([
        vendorItem(
          key: 'vendor_po_1',
          kind: PendingWriteKind.vendorPo,
          amount: 8000,
          totalAmount: 8000,
          paidAmount: 2000,
        ),
      ], 'po1');
      expect(d.billed, 8000);
      expect(d.paid, 2000);
      final other = pendingVendorDelta([vendorItem()], 'po-other');
      expect(other.billed, 0);
      expect(other.paid, 0);
    });

    test('pending closing counts on its day only; counted pile never',
        () {
      final closing = PendingWrite(
        key: 'closing_2026-12-12',
        kind: PendingWriteKind.dailyClosing,
        customerId: '',
        customerName: '',
        amount: 28330,
        type: 'CLOSING',
        timestampIso: '2026-12-12T23:00:00.000',
        createdAtMs: 1000,
        payload: {'dateKey': '2026-12-12'},
      );
      final pile = PendingWrite(
        key: 'pile_2026-12-12',
        kind: PendingWriteKind.countedPile,
        customerId: '',
        customerName: '',
        amount: 6000,
        type: 'PILE',
        timestampIso: '2026-12-12T23:00:00.000',
        createdAtMs: 1001,
        payload: {'dateKey': '2026-12-12'},
      );
      expect(pendingClosingDelta([closing, pile], '2026-12-12'), 28330);
      expect(pendingClosingDelta([closing], '2026-12-11'), 0);
    });
  });

  group('PendingOutboxStore', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('outbox_test_');
    });

    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    PendingOutboxStore store() =>
        PendingOutboxStore(directoryProvider: () async => dir);

    test('save/load round-trip in a temp dir', () async {
      final items = [_money(), _leg(), _sale()];
      await store().save(items);
      final loaded = await store().load();
      expect(loaded.map((w) => w.key).toList(),
          ['khata_1', 'khata_sale_s1_1', 'tx_1']);
      expect(loaded.first.kind, PendingWriteKind.khataMoney);
      expect(loaded[1].kind, PendingWriteKind.khataSaleLeg);
      expect(loaded[2].kind, PendingWriteKind.sale);
    });

    test('load of a missing file is empty, not an error', () async {
      expect(await store().load(), isEmpty);
    });

    test('corrupt file loads empty and is not left to poison the next save',
        () async {
      final file = File('${dir.path}/pending_outbox.json');
      await file.writeAsString('{not json at all');
      expect(await store().load(), isEmpty);
      await store().save([_money()]);
      expect((await store().load()).length, 1);
    });

    test('corrupt entries inside a valid file are dropped', () async {
      final file = File('${dir.path}/pending_outbox.json');
      await file.writeAsString(jsonEncode([
        _money().toJson(),
        {'key': 'bad', 'kind': 'nope'},
        {'kind': 'khataMoney'},
      ]));
      final loaded = await store().load();
      expect(loaded.length, 1);
      expect(loaded.first.key, 'khata_1');
    });

    test('write is atomic: no tmp file left behind', () async {
      await store().save([_money()]);
      expect(
          await File('${dir.path}/pending_outbox.json.tmp').exists(), false);
      expect(await File('${dir.path}/pending_outbox.json').exists(), true);
    });

    test('saving an empty list clears the file', () async {
      await store().save([_money()]);
      await store().save([]);
      expect(await store().load(), isEmpty);
    });
  });

  // v2.7.186 regression: the .185 outbox handed the service
  // unmodifiable lists (mergePendingWrites wrapped both branches,
  // the store returned const []), so _removePendingByKey's
  // removeWhere threw AFTER every verified write had already landed
  // on the server — Shani bill + payment, 2026-12-12 18:01/18:02.
  // The service mutates its in-memory outbox in place (removeWhere,
  // index assignment in the flush), so the merged / loaded list must
  // stay growable. The public pendingOutbox getter is the read-only
  // boundary and stays an unmodifiable view (firebase_service.dart);
  // it cannot be instantiated in unit tests because the service needs
  // live Firebase, so that line is verified by inspection, not here.
  group('outbox list stays growable (v2.7.186)', () {
    test('merged list supports removeWhere for a present and an absent key',
        () {
      var merged = <PendingWrite>[];
      merged = mergePendingWrites(merged, _money(key: 'k1'));
      merged = mergePendingWrites(merged, _money(key: 'k2'));
      // Absent key: the _removePendingByKey no-op path — must not throw.
      merged.removeWhere((p) => p.key == 'missing');
      expect(merged.length, 2);
      // Present key: the verified-write cleanup path — must drop it.
      merged.removeWhere((p) => p.key == 'k1');
      expect(merged.map((w) => w.key).toList(), ['k2']);
    });

    test('merge dedupe branch also returns a growable list', () {
      var merged = mergePendingWrites([], _money(key: 'k1', amount: 500));
      merged = mergePendingWrites(merged, _money(key: 'k1', amount: 999));
      expect(merged.length, 1);
      expect(merged.first.amount, 500);
      merged.removeWhere((p) => p.key == 'k1');
      expect(merged, isEmpty);
    });

    test('merged list supports index assignment (flush attempt bumps)', () {
      final merged = mergePendingWrites([], _money(key: 'k1'));
      merged[0] = merged[0].copyWith(attempts: 1);
      expect(merged.first.attempts, 1);
    });

    test('store load with no file returns a growable list', () async {
      final dir = await Directory.systemTemp.createTemp('outbox_grow_');
      try {
        final store =
            PendingOutboxStore(directoryProvider: () async => dir);
        final loaded = await store.load();
        // Fresh .185 install: _initOutbox loaded this const list, then
        // the first verified write's cleanup threw on it.
        loaded.removeWhere((p) => p.key == 'absent');
        loaded.add(_money(key: 'k1'));
        expect(loaded.length, 1);
      } finally {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    });

    test('store load of a corrupt file returns a growable list', () async {
      final dir = await Directory.systemTemp.createTemp('outbox_grow_');
      try {
        final file = File('${dir.path}/pending_outbox.json');
        await file.writeAsString('{not json at all');
        final store =
            PendingOutboxStore(directoryProvider: () async => dir);
        final loaded = await store.load();
        expect(loaded, isEmpty);
        loaded.removeWhere((p) => p.key == 'absent');
        loaded.add(_money(key: 'k1'));
        expect(loaded.length, 1);
      } finally {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    });

    test('simulated verified write: load, enqueue, clear by key succeeds',
        () async {
      // The service sequence, with the real functions: _initOutbox
      // loads, enqueuePendingWrite merges, the verified write lands,
      // _removePendingByKey clears. Before .186 this threw
      // UnsupportedError at the last step — after the write landed.
      final dir = await Directory.systemTemp.createTemp('outbox_grow_');
      try {
        final store =
            PendingOutboxStore(directoryProvider: () async => dir);
        var outbox = await store.load();
        final item = _money(key: 'khata_9');
        outbox = mergePendingWrites(outbox, item);
        expect(outbox.length, 1);
        // Write lands on the server here; then the cleanup runs.
        outbox.removeWhere((p) => p.key == item.key);
        expect(outbox, isEmpty);
      } finally {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
    });
  });
}
