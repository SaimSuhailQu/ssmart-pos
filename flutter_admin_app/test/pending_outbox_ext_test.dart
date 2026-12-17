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

  // v2.7.205: the stuck Laal Traders bill — counted in totals and
  // banner, duplicate-held by every flush, no tappable row, banner
  // tap a silent retry loop. One shared matcher, always-visible
  // rows, landed copies clear, honest held wording.
  group('pendingVendorItemMatchesPo — one matcher (v2.7.205)', () {
    test('numeric-id PO (key and id both 14) matches', () {
      final item = _vendorBill(poId: '14');
      expect(
          pendingVendorItemMatchesPo(item, poKey: '14', poId: '14'), isTrue);
    });

    test('push-key PO matches by key and by numeric id form', () {
      expect(
          pendingVendorItemMatchesPo(_vendorBill(poId: '-NxAbc'),
              poKey: '-NxAbc', poId: '1796483034803'),
          isTrue);
      expect(
          pendingVendorItemMatchesPo(_vendorBill(poId: '1796483034803'),
              poKey: '-NxAbc', poId: '1796483034803'),
          isTrue);
    });

    test('empty payload poId matches nothing, not even an empty key',
        () {
      final item = _vendorBill(poId: '');
      expect(pendingVendorItemMatchesPo(item, poKey: '', poId: '14'),
          isFalse);
      expect(pendingVendorItemMatchesPo(item, poKey: '', poId: ''),
          isFalse);
    });

    test('another PO and non-vendor kinds never match', () {
      expect(
          pendingVendorItemMatchesPo(_vendorBill(poId: '14'),
              poKey: '15', poId: '15'),
          isFalse);
      expect(
          pendingVendorItemMatchesPo(_expense(), poKey: '14', poId: '14'),
          isFalse);
    });

    test('delta counts once when key and id are the same form', () {
      final d = pendingVendorDeltaForPo(
        [_vendorBill(poId: '14', amount: 3010)],
        poKey: '14',
        poId: '14',
      );
      expect(d.billed, 3010);
    });

    test('orphan empty-poId item counts in no PO totals', () {
      final d = pendingVendorDeltaForPo(
        [_vendorBill(poId: '', amount: 3010)],
        poKey: '',
        poId: '14',
      );
      expect(d.billed, 0);
      expect(pendingVendorDelta([_vendorBill(poId: '')], '').billed, 0);
    });

    test('items-for-PO and delta read the same list', () {
      final items = [
        _vendorBill(key: 'vendor_bill_a', poId: '14', amount: 3010),
        _vendorPayment(key: 'vendor_payment_a', poId: '14', amount: 3010),
        _vendorBill(key: 'vendor_bill_b', poId: '99', amount: 500),
      ];
      final mine =
          pendingVendorItemsForPo(items, poKey: '14', poId: '14');
      expect(mine.map((p) => p.key),
          ['vendor_bill_a', 'vendor_payment_a']);
      final d =
          pendingVendorDeltaForPo(items, poKey: '14', poId: '14');
      expect(d.billed, 3010);
      expect(d.paid, 3010);
    });
  });

  group('displayRowOrFallback — always a tappable row (v2.7.205)', () {
    test('missing displayRow synthesises amount/notes/timestamp/key',
        () {
      final row = _vendorBill(amount: 3010).displayRowOrFallback();
      expect(row['pending'], isTrue);
      expect(row['key'], 'vendor_bill_1');
      expect(row['amount'], 3010);
      expect(row['timestamp'], _day);
      expect(row['id'], 8);
    });

    test('empty entry id still yields a row keyed by the outbox key',
        () {
      final item = PendingWrite(
        key: 'vendor_bill_x',
        kind: PendingWriteKind.vendorBill,
        customerId: '',
        customerName: 'Laal Traders',
        amount: 3010,
        type: 'BILL',
        timestampIso: _day,
        createdAtMs: 1000,
        payload: {'poId': '14', 'entryId': ''},
      );
      final row = item.displayRowOrFallback();
      expect(row['pending'], isTrue);
      expect(row['key'], 'vendor_bill_x');
      expect(row['amount'], 3010);
    });

    test('duplicate flag rides the fallback row', () {
      final item = _vendorBill().copyWith(
        duplicateSuspected: true,
        duplicateDetail: 'Rs 3000 bill already recorded (12 Dec 2026).',
      );
      final row = item.displayRowOrFallback();
      expect(row['duplicateSuspected'], isTrue);
      expect(row['duplicateDetail'], contains('already recorded'));
    });

    test('stored displayRow still wins over the fallback', () {
      final item = PendingWrite(
        key: 'vendor_bill_y',
        kind: PendingWriteKind.vendorBill,
        customerId: '',
        customerName: 'Laal Traders',
        amount: 3010,
        type: 'BILL',
        timestampIso: _day,
        createdAtMs: 1000,
        payload: {
          'poId': '14',
          'entryId': 42,
          'displayRow': {
            'id': 42,
            'amount': 3010,
            'notes': 'cigarettes',
            'timestamp': _day,
          },
        },
      );
      expect(item.displayRowOrFallback()['notes'], 'cigarettes');
    });
  });

  group('pendingItemAlreadyOnServer — landed clear (v2.7.205)', () {
    test('own bill id + amount on the PO → landed', () {
      final server = {
        'order_entries': [
          {'id': 8, 'amount': 3000, 'timestamp': _day},
          {'id': 7, 'amount': 3000, 'timestamp': _day},
        ],
      };
      expect(pendingItemAlreadyOnServer(_vendorBill(), server), isTrue);
    });

    test('same id, different amount → not a silent clear', () {
      final server = {
        'order_entries': [
          {'id': 8, 'amount': 2500, 'timestamp': _day},
        ],
      };
      expect(pendingItemAlreadyOnServer(_vendorBill(), server), isFalse);
    });

    test('lookalike bill under another id → not landed (user decides)',
        () {
      final server = {
        'order_entries': [
          {'id': 7, 'amount': 3000, 'timestamp': _day},
        ],
      };
      expect(pendingItemAlreadyOnServer(_vendorBill(), server), isFalse);
    });

    test('own payment id + amount → landed; other payment → not', () {
      final server = {
        'payments': [
          {'id': 4, 'amount': 1000, 'timestamp': _day},
        ],
      };
      expect(
          pendingItemAlreadyOnServer(_vendorPayment(), server), isTrue);
      expect(
          pendingItemAlreadyOnServer(
              _vendorPayment(paymentId: 5), server),
          isFalse);
    });

    test('expense, cash and closing own ids → landed', () {
      expect(
          pendingItemAlreadyOnServer(_expense(), {
            'exp2': {'id': 'exp2', 'amount': 200, 'timestamp': _day},
          }),
          isTrue);
      expect(
          pendingItemAlreadyOnServer(_cash(), {
            'm2': {'id': 'm2', 'amount': 5000, 'timestamp': _day},
          }),
          isTrue);
      expect(
          pendingItemAlreadyOnServer(_closing(), {
            'c2': {'id': 'c2', 'total': 28330, 'timestamp': _day},
          }),
          isTrue);
    });

    test('null server and khata kinds never clear here', () {
      expect(pendingItemAlreadyOnServer(_vendorBill(), null), isFalse);
      expect(pendingItemAlreadyOnServer(_pile(), {
        'c2': {'id': 'c2', 'amount': 6000},
      }), isFalse);
    });
  });

  group('held wording — never blame the connection (v2.7.205)', () {
    test('banner names the duplicate hold and the decision', () {
      final text = pendingBannerText(
        count: 1,
        heldCount: 1,
        singularNoun: 'vendor bill/payment',
        pluralNoun: 'vendor bills/payments',
      );
      expect(text, contains('possible duplicate'));
      expect(text, contains('Tap to decide'));
      expect(text, isNot(contains('back online')));
    });

    test('banner without a hold keeps the online wording', () {
      final text = pendingBannerText(
        count: 2,
        heldCount: 0,
        singularNoun: 'expense',
        pluralNoun: 'expenses',
      );
      expect(text, contains('2 expenses pending'));
      expect(text, contains('back online'));
    });

    test('flush snackbar names held items, not the connection', () {
      final text = pendingFlushSnackText(
          sent: 0, stillPending: 1, heldCount: 1);
      expect(text, contains('possible duplicate'));
      expect(text, isNot(contains('back online')));
      expect(
          pendingFlushSnackText(sent: 1, stillPending: 0, heldCount: 0),
          contains('confirmed on the server'));
      expect(
          pendingFlushSnackText(sent: 0, stillPending: 2, heldCount: 0),
          contains('back online'));
    });
  });

  group('pending vendor row entry time (v2.7.206)', () {
    test('display row carries original created_at, not flush time', () {
      final entered = DateTime(2026, 12, 17, 12, 10);
      final item = PendingWrite(
        key: 'vendor_payment_3010',
        kind: PendingWriteKind.vendorPayment,
        customerId: '',
        customerName: 'Laal Traders',
        amount: 3010,
        type: 'PAYMENT',
        timestampIso: '2026-12-16T12:00:00.000',
        createdAtMs: entered.millisecondsSinceEpoch,
        payload: {
          'poId': '14',
          'paymentId': 3010,
          'createdAtIso': entered.toIso8601String(),
          'displayRow': {
            'id': 3010,
            'amount': 3010,
            'timestamp': '2026-12-16T12:00:00.000',
          },
        },
      );
      final row = item.displayRowOrFallback();
      expect(row['timestamp'], '2026-12-16T12:00:00.000');
      expect(row['created_at'], entered.toIso8601String());
    });

    test('legacy queued payload falls back to outbox creation time', () {
      final entered = DateTime(2026, 12, 17, 12, 10);
      final item = _vendorBill(
        poId: '14',
        amount: 3010,
        createdAtMs: entered.millisecondsSinceEpoch,
      );
      final row = item.displayRowOrFallback();
      expect(row['created_at'], entered.toIso8601String());
    });
  });

  group('discard — totals revert, nothing survives restart', () {
    test('removing a duplicate-held bill reverts the PO delta', () {
      final held = _vendorBill(poId: '14', amount: 3010)
          .copyWith(duplicateSuspected: true);
      final outbox = [held];
      expect(
          pendingVendorDeltaForPo(outbox, poKey: '14', poId: '14')
              .billed,
          3010);
      expect(removePendingWriteByKey(outbox, held.key), isTrue);
      expect(
          pendingVendorDeltaForPo(outbox, poKey: '14', poId: '14')
              .billed,
          0);
      // What a restart loads is the persisted JSON of the list:
      // the discarded key is nowhere in it.
      final persisted =
          jsonEncode(outbox.map((p) => p.toJson()).toList());
      expect(persisted, isNot(contains(held.key)));
      final reloaded = (jsonDecode(persisted) as List)
          .map(PendingWrite.fromJson)
          .whereType<PendingWrite>()
          .toList();
      expect(reloaded, isEmpty);
    });
  });
}
