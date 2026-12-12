/// Offline outbox extension (v2.7.183): expenses, cash movements,
/// vendor writes and daily closings queue the same way khata and
/// sales did in v2.7.182 — durable JSON, same key on retry, REST
/// server proof on flush, duplicate flagged at flush, never silently
/// dropped. Live flush against a real server is a device check, not
/// a CI test: there is no fake-Firebase-DB harness.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';

const _day = '2026-12-12T10:55:00.000';

PendingWrite _expense({
  String key = 'expense_1',
  double amount = 200,
  String description = 'Tea',
  String expenseId = 'exp2',
  int createdAtMs = 1000,
  String timestampIso = _day,
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.expense,
      customerId: '',
      customerName: '',
      amount: amount,
      type: 'EXPENSE',
      timestampIso: timestampIso,
      createdAtMs: createdAtMs,
      payload: {
        'expenseId': expenseId,
        'description': description,
        'category': 'Shop',
      },
    );

PendingWrite _cash({
  String key = 'cash_1',
  double amount = 5000,
  String kind = 'deposit',
  String pool = 'cash',
  String movementId = 'm2',
  int createdAtMs = 1000,
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.cashMovement,
      customerId: '',
      customerName: '',
      amount: amount,
      type: 'CASH',
      timestampIso: _day,
      createdAtMs: createdAtMs,
      payload: {
        'movementId': movementId,
        'kind': kind,
        'sourcePool': pool,
      },
    );

PendingWrite _vendorBill({
  String key = 'vendor_bill_1',
  double amount = 3000,
  int entryId = 8,
  String poId = 'po1',
  int createdAtMs = 1000,
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.vendorBill,
      customerId: '',
      customerName: 'Falak Naz',
      amount: amount,
      type: 'BILL',
      timestampIso: _day,
      createdAtMs: createdAtMs,
      payload: {
        'entryId': entryId,
        'poId': poId,
        'poLabel': 'PO #po1',
      },
    );

PendingWrite _vendorPayment({
  String key = 'vendor_payment_1',
  double amount = 1000,
  int paymentId = 4,
  String poId = 'po1',
  String method = 'Cash',
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.vendorPayment,
      customerId: '',
      customerName: 'Falak Naz',
      amount: amount,
      type: 'PAYMENT',
      timestampIso: _day,
      createdAtMs: 1000,
      payload: {
        'paymentId': paymentId,
        'poId': poId,
        'paymentMethod': method,
        'poLabel': 'PO #po1',
      },
    );

PendingWrite _vendorPo({
  String key = 'vendor_po_1',
  double amount = 8000,
  int entryId = 9,
  String poId = 'po2',
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.vendorPo,
      customerId: '',
      customerName: 'Falak Naz',
      amount: amount,
      type: 'BILL',
      timestampIso: _day,
      createdAtMs: 1000,
      payload: {
        'entryId': entryId,
        'poId': poId,
        'totalAmount': amount,
        'paidAmount': 2000,
        'poLabel': 'PO #po2',
      },
    );

PendingWrite _closing({
  String key = 'closing_2026-12-12',
  double amount = 28330,
  String closingId = 'c2',
  String dateKey = '2026-12-12',
  int createdAtMs = 1000,
}) =>
    PendingWrite(
      key: key,
      kind: PendingWriteKind.dailyClosing,
      customerId: '',
      customerName: '',
      amount: amount,
      type: 'CLOSING',
      timestampIso: '2026-12-12T23:00:00.000',
      createdAtMs: createdAtMs,
      payload: {
        'closingId': closingId,
        'dateKey': dateKey,
      },
    );

PendingWrite _pile({String key = 'pile_2026-12-12'}) => PendingWrite(
      key: key,
      kind: PendingWriteKind.countedPile,
      customerId: '',
      customerName: '',
      amount: 6000,
      type: 'PILE',
      timestampIso: '2026-12-12T23:00:00.000',
      createdAtMs: 1001,
      payload: {
        'closingId': 'c2',
        'dateKey': '2026-12-12',
      },
    );

void main() {
  group('new-kind codec', () {
    test('round-trips all seven new kinds', () {
      for (final item in [
        _expense(),
        _cash(),
        _vendorBill(),
        _vendorPayment(),
        _vendorPo(),
        _closing(),
        _pile(),
      ]) {
        final back = PendingWrite.fromJson(
            jsonDecode(jsonEncode(item.toJson())) as Map<String, dynamic>);
        expect(back, isNotNull);
        expect(back!.key, item.key);
        expect(back.kind, item.kind);
        expect(back.amount, item.amount);
        expect(back.payload, item.payload);
      }
    });

    test('malformed new-kind JSON is dropped, never crashes', () {
      expect(
          PendingWrite.fromJson(
              {'key': 'x', 'kind': 'expense', 'amount': 'not-a-number'}),
          isNull);
      expect(
          PendingWrite.fromJson({
            'key': 'x',
            'kind': 'vendorBill',
            'amount': 5,
            'payload': 'not-a-map',
          }),
          isNull);
      expect(
          PendingWrite.fromJson(
              {'key': 'x', 'kind': 'dailyClosing', 'amount': 5}),
          isNotNull);
    });

    test('mixed kinds sort FIFO by creation time', () {
      final merged = [
        _closing(createdAtMs: 5000),
        _expense(createdAtMs: 1000),
        _vendorBill(createdAtMs: 3000),
        _cash(createdAtMs: 2000),
      ].fold<List<PendingWrite>>([], mergePendingWrites);
      expect(
          merged.map((w) => w.key).toList(),
          ['expense_1', 'cash_1', 'vendor_bill_1', 'closing_2026-12-12']);
    });
  });

  group('findPendingFlushDuplicateForNode — expense', () {
    Map<String, dynamic> serverNode() => {
          'exp1': {
            'id': 'exp1',
            'amount': 200,
            'description': 'Tea',
            'timestamp': '2026-12-12T09:00:00.000',
          },
        };

    test('same day + amount + label → hit', () {
      final hit = findPendingFlushDuplicateForNode(_expense(), serverNode());
      expect(hit, isNotNull);
      expect(hit!.kind, 'expense');
      expect(hit.describe(), contains('expense already logged'));
    });

    test('different label → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _expense(description: 'Sugar'), serverNode()),
          isNull);
    });

    test('different day → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _expense(),
              {
                'exp1': {
                  'id': 'exp1',
                  'amount': 200,
                  'description': 'Tea',
                  'timestamp': '2026-12-11T09:00:00.000',
                },
              }),
          isNull);
    });

    test('own expense id on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(
              _expense(expenseId: 'exp1'), serverNode()),
          isNull);
    });
  });

  group('findPendingFlushDuplicateForNode — cash movement', () {
    Map<String, dynamic> serverNode() => {
          'm1': {
            'id': 'm1',
            'amount': 5000,
            'kind': 'deposit',
            'sourcePool': 'cash',
            'timestamp': '2026-12-12T09:00:00.000',
          },
        };

    test('same day + amount + kind + pool → hit', () {
      final hit = findPendingFlushDuplicateForNode(_cash(), serverNode());
      expect(hit, isNotNull);
      expect(hit!.kind, 'cash');
      expect(hit.describe(), contains('cash deposit'));
      expect(hit.describe(), contains('already recorded'));
    });

    test('different pool → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _cash(pool: 'online'), serverNode()),
          isNull);
    });

    test('different kind → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _cash(kind: 'withdrawal'), serverNode()),
          isNull);
    });

    test('own movement id on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(
              _cash(movementId: 'm1'), serverNode()),
          isNull);
    });
  });

  group('findPendingFlushDuplicateForNode — vendor bill / PO', () {
    Map<String, dynamic> serverPo() => {
          'order_entries': [
            {
              'id': 7,
              'amount': 3000,
              'timestamp': '2026-12-12T10:00:00.000',
            },
          ],
        };

    test('same day + amount bill on the PO → hit', () {
      final hit =
          findPendingFlushDuplicateForNode(_vendorBill(), serverPo());
      expect(hit, isNotNull);
      expect(hit!.kind, 'bill');
      expect(hit.describe(), contains('bill already recorded'));
    });

    test('own entry id on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(
              _vendorBill(entryId: 7), serverPo()),
          isNull);
    });

    test('different amount → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _vendorBill(amount: 3001), serverPo()),
          isNull);
    });

    test('whole-PO save matches its bill entry the same way', () {
      final po = {
        'order_entries': [
          {
            // A different id from the pending item's own entry id
            // (9): the same id would be excluded as its own entry.
            'id': 10,
            'amount': 8000,
            'timestamp': '2026-12-12T10:00:00.000',
          },
        ],
      };
      final hit = findPendingFlushDuplicateForNode(_vendorPo(), po);
      expect(hit, isNotNull);
      expect(hit!.kind, 'bill');
    });

    test('non-map server value never matches a vendor item', () {
      expect(findPendingFlushDuplicateForNode(_vendorBill(), [1, 2]), isNull);
    });
  });

  group('findPendingFlushDuplicateForNode — vendor payment', () {
    Map<String, dynamic> serverPo() => {
          'payments': [
            {
              'id': 3,
              'amount': 1000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-12T10:00:00.000',
            },
          ],
        };

    test('same day + amount + method → hit', () {
      final hit =
          findPendingFlushDuplicateForNode(_vendorPayment(), serverPo());
      expect(hit, isNotNull);
      expect(hit!.kind, 'payment');
      expect(hit.describe(), contains('via Cash already recorded'));
    });

    test('different method → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _vendorPayment(method: 'Online'), serverPo()),
          isNull);
    });

    test('own payment id on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(
              _vendorPayment(paymentId: 3), serverPo()),
          isNull);
    });
  });

  group('findPendingFlushDuplicateForNode — daily closing', () {
    Map<String, dynamic> serverNode() => {
          'c1': {
            'id': 'c1',
            'date': '2026-12-12',
            'total': 28330,
          },
        };

    test('a closing for the same date already on the server → hit', () {
      final hit = findPendingFlushDuplicateForNode(_closing(), serverNode());
      expect(hit, isNotNull);
      expect(hit!.kind, 'closing');
      expect(hit.describe(), contains('already on the server'));
    });

    test('own closing id on the server is not a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(
              _closing(closingId: 'c1'), serverNode()),
          isNull);
    });

    test('different date → no hit', () {
      expect(
          findPendingFlushDuplicateForNode(
              _closing(dateKey: '2026-12-11'), serverNode()),
          isNull);
    });
  });

  group('findPendingFlushDuplicateForNode — never flagged', () {
    test('counted pile is idempotent, never a duplicate', () {
      expect(
          findPendingFlushDuplicateForNode(_pile(), {
            'c1': {'id': 'c1', 'date': '2026-12-12', 'total': 28330},
          }),
          isNull);
    });

    test('khata and sale kinds return null here (own checker)', () {
      final money = PendingWrite(
        key: 'khata_1',
        kind: PendingWriteKind.khataMoney,
        customerId: '7',
        customerName: 'Jamshad Mamu',
        amount: 500,
        type: 'LOAN',
        timestampIso: _day,
        createdAtMs: 1000,
        payload: const {},
      );
      expect(findPendingFlushDuplicateForNode(money, {}), isNull);
    });

    test('null server value, send-anyway and undatable items → null', () {
      expect(findPendingFlushDuplicateForNode(_expense(), null), isNull);
      final allowed = _expense().copyWith(duplicateAllowed: true);
      expect(
          findPendingFlushDuplicateForNode(allowed, {
            'exp1': {
              'id': 'exp1',
              'amount': 200,
              'description': 'Tea',
              'timestamp': '2026-12-12T09:00:00.000',
            },
          }),
          isNull);
      final undatable = _expense(timestampIso: 'garbage');
      expect(findPendingFlushDuplicateForNode(undatable, {}), isNull);
    });
  });

  group('new pending exceptions', () {
    test('expense pending says pending, never saved', () {
      final e = ExpenseWritePendingException(_expense());
      expect(e, isA<PendingWriteException>());
      expect(e.item.key, 'expense_1');
      expect(e.message, contains('pending'));
      expect(e.message, contains('NOT on the server yet'));
      expect(e.message.toLowerCase(), isNot(contains('saved')));
    });

    test('cash movement pending says pending, never saved', () {
      final e = CashMovementWritePendingException(_cash());
      expect(e, isA<PendingWriteException>());
      expect(e.message, contains('pending'));
      expect(e.message, contains('NOT on the server yet'));
      expect(e.message.toLowerCase(), isNot(contains('saved')));
    });

    test('vendor pending says pending, never saved', () {
      final e = VendorWritePendingException(_vendorBill());
      expect(e, isA<PendingWriteException>());
      expect(e.message, contains('pending'));
      expect(e.message, contains('NOT on the server yet'));
      expect(e.message.toLowerCase(), isNot(contains('saved')));
    });

    test('closing pending says pending, never saved', () {
      final e = ClosingWritePendingException(_closing());
      expect(e, isA<PendingWriteException>());
      expect(e.message, contains('pending'));
      expect(e.message, contains('NOT on the server yet'));
      expect(e.message.toLowerCase(), isNot(contains('saved')));
    });
  });
}
