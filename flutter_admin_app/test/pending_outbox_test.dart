/// Offline outbox (v2.7.178): pending is a real state, saved is
/// server proof. The outbox is a durable JSON file in the app
/// documents directory; pending rows show in the ledger as Pending
/// and are never counted in totals until the server confirms them.
///
/// These tests cover the outbox itself (codec, store, merge, server
/// refusal): the service wiring (enqueue on unknown verify, flush on
/// reconnect, no double-add) is exercised by the service tests and
/// the device checks, because it needs a live Firebase connection.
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
}
