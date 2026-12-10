import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/write_guard.dart';

/// Pure tests for the generic server-verified write guard (v2.7.152).
///
/// The incident behind it is the MQ Rs. 60 wasool (2026-12-10 ~23:24
/// PKT): the app showed "Khata entry saved" and the list moved
/// 6,903 -> 6,843, but the entry NEVER reached the server — on reopen
/// MQ was back at 6,903 with no wasool row. A write Future resolving is
/// NOT proof the server has the write. The khata path was fixed in .151
/// and the vendor paths in .148; this generalizes the same guarantee to
/// every write that reports success (sales first), with the same
/// outcomes: landed = success, not landed = failure with a safe
/// idempotent retry, unknown = say so plainly, never success or failure.
void main() {
  group('writeVerifyOutcome', () {
    test('online read that finds the node: landed', () {
      expect(
        writeVerifyOutcome(online: true, present: true),
        WriteVerifyOutcome.landed,
      );
    });

    test('online read that misses the node: not landed', () {
      expect(
        writeVerifyOutcome(online: true, present: false),
        WriteVerifyOutcome.notLanded,
      );
    });

    test('offline read can never confirm a landing, even when it finds the node', () {
      expect(
        writeVerifyOutcome(online: false, present: true),
        WriteVerifyOutcome.unknown,
      );
    });

    test('a failed read is unknown, never success or failure', () {
      expect(
        writeVerifyOutcome(online: true, present: null),
        WriteVerifyOutcome.unknown,
      );
    });
  });

  group('runWriteWithVerify (v2.7.152)', () {
    test('attempt success + verify landed: returns normally', () async {
      await runWriteWithVerify(
        what: 'sale',
        attempt: () async {},
        verify: () async => WriteVerifyOutcome.landed,
      );
    });

    test('attempt success + verify not landed: throws (MQ case — a resolved set() is not proof)', () async {
      await expectLater(
        runWriteWithVerify(
          what: 'sale',
          attempt: () async {},
          verify: () async => WriteVerifyOutcome.notLanded,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('attempt success + verify unknown: throws unconfirmed, never success', () async {
      await expectLater(
        runWriteWithVerify(
          what: 'sale',
          attempt: () async {},
          verify: () async => WriteVerifyOutcome.unknown,
        ),
        throwsA(isA<WriteUnconfirmedException>()),
      );
    });

    test('attempt throws + verify landed: returns normally (landed — report saved, not failed)', () async {
      await runWriteWithVerify(
        what: 'sale',
        attempt: () async => throw TimeoutException('stalled'),
        verify: () async => WriteVerifyOutcome.landed,
      );
    });

    test('attempt throws + verify not landed: rethrows the original error', () async {
      final cause = TimeoutException('stalled');
      await expectLater(
        runWriteWithVerify(
          what: 'sale',
          attempt: () async => throw cause,
          verify: () async => WriteVerifyOutcome.notLanded,
        ),
        throwsA(same(cause)),
      );
    });

    test('attempt throws + verify unknown: throws unconfirmed, never the raw failure', () async {
      await expectLater(
        runWriteWithVerify(
          what: 'sale',
          attempt: () async => throw TimeoutException('stalled'),
          verify: () async => WriteVerifyOutcome.unknown,
        ),
        throwsA(isA<WriteUnconfirmedException>()),
      );
    });

    test('a throwing verify is treated as unknown, never success', () async {
      await expectLater(
        runWriteWithVerify(
          what: 'sale',
          attempt: () async {},
          verify: () async => throw Exception('read failed'),
        ),
        throwsA(isA<WriteUnconfirmedException>()),
      );
    });
  });

  group('WriteUnconfirmedException', () {
    test('message names the write, says plainly the outcome is unknown, and a retry cannot double-write', () {
      final message = WriteUnconfirmedException('sale', 'timeout').toString();
      expect(message, contains('sale'));
      expect(message, contains('may already have landed'));
      expect(message, contains('cannot record it twice'));
    });
  });
}
