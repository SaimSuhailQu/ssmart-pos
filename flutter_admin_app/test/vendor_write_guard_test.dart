import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_write_guard.dart';

/// Tests for the guarded vendor writes (2026-12-10, v2.7.147): the
/// Shani/Falak/Laal incident — three writes that LANDED in live data
/// while the app reported failure / stuck spinners, because the write
/// path had unbounded steps and never verified against the server.
void main() {
  Map<String, dynamic> po() => <String, dynamic>{
        'id': 1796483034803,
        'vendor_id': 5,
        'vendor_name': 'Shani Wholesale',
        'total_cost': 11640.0,
        'total_amount': 11640.0,
        'paid_amount': 6640.0,
        'payment_status': 'Partially Paid',
        'notes': '',
        'order_entries': [
          {'id': 1, 'amount': 11640.0},
        ],
        'payments': [
          {'id': 2, 'amount': 6640.0, 'payment_method': 'Cash'},
        ],
      };

  group('applyVendorBillToPo (v2.7.147)', () {
    test('adds the bill once and bumps the totals', () {
      final before = po();
      final after = applyVendorBillToPo(
        before,
        poId: '1796483034803',
        entryId: 42,
        amount: 4980.0,
        notes: 'cigarettes',
        stampIso: '2026-12-10T21:20:26.000',
      );
      expect(after['total_cost'], 16620.0);
      expect(after['total_amount'], 16620.0);
      expect(after['payment_status'], 'Partially Paid');
      expect((after['order_entries'] as List).length, 2);
      expect((after['order_entries'] as List).last['id'], 42);
      expect((after['order_entries'] as List).last['amount'], 4980.0);
      expect(after['notes'], 'cigarettes');
      // The input map is never mutated.
      expect(before['total_cost'], 11640.0);
      expect((before['order_entries'] as List).length, 1);
    });

    test('second apply with the same entry id is a no-op (idempotent)',
        () {
      final first = applyVendorBillToPo(
        po(),
        poId: '1796483034803',
        entryId: 42,
        amount: 4980.0,
        stampIso: '2026-12-10T21:20:26.000',
      );
      final second = applyVendorBillToPo(
        first,
        poId: '1796483034803',
        entryId: 42,
        amount: 4980.0,
        stampIso: '2026-12-10T21:20:26.000',
      );
      expect(second, equals(first));
      expect(second['total_cost'], 16620.0);
      expect((second['order_entries'] as List).length, 2);
    });

    test('a different entry id adds again', () {
      final first = applyVendorBillToPo(
        po(),
        poId: '1796483034803',
        entryId: 42,
        amount: 4980.0,
        stampIso: '2026-12-10T21:20:26.000',
      );
      final second = applyVendorBillToPo(
        first,
        poId: '1796483034803',
        entryId: 43,
        amount: 500.0,
        stampIso: '2026-12-10T21:20:30.000',
      );
      expect(second['total_cost'], 17120.0);
      expect((second['order_entries'] as List).length, 3);
    });
  });

    test('backdated bill keeps book date and stamps entry time', () {
      final first = applyVendorBillToPo(
        po(),
        poId: '14',
        entryId: 3010,
        amount: 3010.0,
        stampIso: '2026-12-16T12:00:00.000',
        createdAtIso: '2026-12-17T12:10:00.000',
      );
      final row = (first['order_entries'] as List).last as Map;
      expect(row['timestamp'], '2026-12-16T12:00:00.000');
      expect(row['created_at'], '2026-12-17T12:10:00.000');

      // A flush/retry re-apply must never re-stamp creation time.
      final second = applyVendorBillToPo(
        first,
        poId: '14',
        entryId: 3010,
        amount: 3010.0,
        stampIso: '2026-12-16T12:00:00.000',
        createdAtIso: '2026-12-17T13:10:00.000',
      );
      expect(second, equals(first));
    });

  group('applyVendorPaymentToPo (v2.7.147)', () {
    test('adds the payment once and re-sums paid', () {
      final before = po();
      final after = applyVendorPaymentToPo(
        before,
        paymentId: 43,
        amount: 3000.0,
        paymentMethod: 'Cash',
        stampIso: '2026-12-10T21:19:55.000',
      );
      expect(after['paid_amount'], 9640.0);
      expect(after['payment_status'], 'Partially Paid');
      expect((after['payments'] as List).length, 2);
      expect((after['payments'] as List).last['id'], 43);
      expect((after['payments'] as List).last['payment_method'], 'Cash');
      // The input map is never mutated.
      expect(before['paid_amount'], 6640.0);
      expect((before['payments'] as List).length, 1);
    });

    test('second apply with the same payment id is a no-op (idempotent)',
        () {
      final first = applyVendorPaymentToPo(
        po(),
        paymentId: 43,
        amount: 3000.0,
        paymentMethod: 'Cash',
        stampIso: '2026-12-10T21:19:55.000',
      );
      final second = applyVendorPaymentToPo(
        first,
        paymentId: 43,
        amount: 3000.0,
        paymentMethod: 'Cash',
        stampIso: '2026-12-10T21:19:55.000',
      );
      expect(second, equals(first));
      expect(second['paid_amount'], 9640.0);
      expect((second['payments'] as List).length, 2);
    });

    test('verified-paid fallback preserved verbatim (payments sum <= 0)',
        () {
      final p = po()
        ..['paid_amount'] = 1000.0
        ..['payments'] = [
          {'id': 9, 'amount': -500.0},
        ];
      final after = applyVendorPaymentToPo(
        p,
        paymentId: 44,
        amount: 300.0,
        paymentMethod: 'Cash',
        stampIso: '2026-12-10T21:19:55.000',
      );
      // Payments sum to -200 after the add, so paid falls back to the
      // stored paid amount plus this payment.
      expect(after['paid_amount'], 1300.0);
      expect((after['payments'] as List).length, 2);
    });
  });

    test('backdated payment keeps book date and stamps entry time', () {
      final first = applyVendorPaymentToPo(
        po(),
        paymentId: 3010,
        amount: 3010.0,
        paymentMethod: 'Cash (Previous Day)',
        stampIso: '2026-12-16T12:00:00.000',
        createdAtIso: '2026-12-17T12:10:00.000',
      );
      final row = (first['payments'] as List).last as Map;
      expect(row['timestamp'], '2026-12-16T12:00:00.000');
      expect(row['created_at'], '2026-12-17T12:10:00.000');

      // A flush/retry re-apply must never re-stamp creation time.
      final second = applyVendorPaymentToPo(
        first,
        paymentId: 3010,
        amount: 3010.0,
        paymentMethod: 'Cash (Previous Day)',
        stampIso: '2026-12-16T12:00:00.000',
        createdAtIso: '2026-12-17T13:10:00.000',
      );
      expect(second, equals(first));
    });

  group('poListContainsRecord (v2.7.147)', () {
    test('finds list rows by exact id', () {
      expect(poListContainsRecord(po(), 'payments', 2), isTrue);
      expect(poListContainsRecord(po(), 'payments', 99), isFalse);
      expect(poListContainsRecord(po(), 'order_entries', 1), isTrue);
    });

    test('finds keyed-map rows by their Firebase key', () {
      final p = po()
        ..['payments'] = <String, dynamic>{
          '1796716353520': {'amount': 3000.0, 'payment_method': 'Cash'},
        };
      expect(poListContainsRecord(p, 'payments', 1796716353520), isTrue);
      expect(poListContainsRecord(p, 'payments', 123), isFalse);
    });
  });

  group('poIdQueryValues (v2.7.147)', () {
    test('numeric poId tries int first, then string', () {
      expect(
        poIdQueryValues('1796483034803'),
        [1796483034803, '1796483034803'],
      );
    });

    test('non-numeric poId has only the string form', () {
      expect(poIdQueryValues('abc'), ['abc']);
    });
  });

  group('poKeyFromIdQueryResult (v2.7.147)', () {
    test('map result yields the matching entry key', () {
      expect(
        poKeyFromIdQueryResult(
          <String, dynamic>{
            '1796483034803': {'id': 1796483034803, 'vendor_id': 5},
          },
          '1796483034803',
        ),
        '1796483034803',
      );
    });

    test('int id field matches a string poId', () {
      expect(
        poKeyFromIdQueryResult(
          <String, dynamic>{
            'k1': {'id': 14},
          },
          '14',
        ),
        'k1',
      );
    });

    test('non-matching or empty results yield null, never a guess', () {
      expect(
        poKeyFromIdQueryResult(
          <String, dynamic>{
            'k1': {'id': 99},
          },
          '14',
        ),
        isNull,
      );
      expect(poKeyFromIdQueryResult(<String, dynamic>{}, '14'), isNull);
      expect(poKeyFromIdQueryResult(null, '14'), isNull);
    });

    test('list result yields the matching index', () {
      expect(
        poKeyFromIdQueryResult(
          [
            {'id': 5},
            {'id': 1796483034803},
          ],
          '1796483034803',
        ),
        '1',
      );
    });
  });

  group('runVendorWriteWithVerify (v2.7.147)', () {
    test('attempt success returns without verifying', () async {
      var readCalled = false;
      var reconciled = false;
      await runVendorWriteWithVerify(
        attempt: () async {},
        readPo: () async {
          readCalled = true;
          return null;
        },
        reconcile: (_, __) {
          reconciled = true;
        },
        listField: 'order_entries',
        recordId: 42,
      );
      expect(readCalled, isFalse);
      expect(reconciled, isFalse);
    });

    test('stalled attempt that landed reports success and reconciles',
        () async {
      String? reconciledKey;
      Map<String, dynamic>? reconciledData;
      await runVendorWriteWithVerify(
        attempt: () async {
          throw TimeoutException('stalled', const Duration(seconds: 16));
        },
        readPo: () async => (
          key: '1796483034803',
          data: <String, dynamic>{
            'id': 1796483034803,
            'order_entries': [
              {'id': 42, 'amount': 4980.0},
            ],
          },
        ),
        reconcile: (key, data) {
          reconciledKey = key;
          reconciledData = data;
        },
        listField: 'order_entries',
        recordId: 42,
      );
      expect(reconciledKey, '1796483034803');
      expect(reconciledData?['order_entries'], hasLength(1));
    });

    test('stalled attempt that did not land rethrows the original error',
        () async {
      final boom = Exception('boom');
      var reconciled = false;
      await expectLater(
        runVendorWriteWithVerify(
          attempt: () async {
            throw boom;
          },
          readPo: () async => (
            key: '1796483034803',
            data: <String, dynamic>{
              'id': 1796483034803,
              'order_entries': [
                {'id': 1, 'amount': 11640.0},
              ],
            },
          ),
          reconcile: (_, __) {
            reconciled = true;
          },
          listField: 'order_entries',
          recordId: 42,
        ),
        throwsA(same(boom)),
      );
      // The server truth is still applied to the display even though
      // the write did not land.
      expect(reconciled, isTrue);
    });

    test('unreadable server read throws unconfirmed, not failure',
        () async {
      var reconciled = false;
      await expectLater(
        runVendorWriteWithVerify(
          attempt: () async {
            throw TimeoutException('stalled', const Duration(seconds: 16));
          },
          readPo: () async => null,
          reconcile: (_, __) {
            reconciled = true;
          },
          listField: 'payments',
          recordId: 43,
        ),
        throwsA(isA<VendorWriteUnconfirmedException>()),
      );
      expect(reconciled, isFalse);
    });

    test('a throwing server read is unconfirmed too', () async {
      await expectLater(
        runVendorWriteWithVerify(
          attempt: () async {
            throw Exception('write failed');
          },
          readPo: () async {
            throw Exception('read failed');
          },
          reconcile: (_, __) {},
          listField: 'payments',
          recordId: 43,
        ),
        throwsA(isA<VendorWriteUnconfirmedException>()),
      );
    });

    test('non-timeout failure that landed still reports success', () async {
      await runVendorWriteWithVerify(
        attempt: () async {
          throw Exception('commit unknown');
        },
        readPo: () async => (
          key: '1796716548560',
          data: <String, dynamic>{
            'id': 1796716548560,
            'payments': [
              {'id': 43, 'amount': 3000.0},
            ],
          },
        ),
        reconcile: (_, __) {},
        listField: 'payments',
        recordId: 43,
      );
    });
  });
}
