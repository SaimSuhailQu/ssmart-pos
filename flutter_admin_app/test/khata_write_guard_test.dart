import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_write_guard.dart';

/// Pure tests for the verified khata save (v2.7.149).
///
/// The incident, 2026-12-10 ~23:24 PKT: the user recorded a Rs. 60
/// Cash wasool (Older credit) for MQ. The app showed "Khata entry
/// saved", the list card moved 6,903 -> 6,843 — but the entry NEVER
/// reached the server (live data: customer_khata/5, 137 rows, ledger
/// 6,903; no Dec-10-23h key; not under another customer; not
/// tombstoned). On reopen MQ was back at 6,903 with no wasool row.
/// The same evening Jamshed Mamu's list card read 26,770 while his
/// detail read 27,020: the ledger sums to 26,770 over all rows, but
/// 27,020 once the tombstoned Rs. 250 PAYMENT (2026-09-28,
/// resurrected by a stale push) is excluded — the detail stream
/// excludes tombstones, the list cache did not. His stored balance
/// was a third number again (31,770).
///
/// These tests pin the pure pieces: the verify outcome decision, the
/// receipt-balance choice (6,843, never the stale 6,903), and the
/// tombstone-aware balance (27,020, never 26,770). The Firebase
/// wiring (verify-after-set, tombstone cache, two-way repair) has no
/// RTDB mock in this repo, so it is covered by the same patterns as
/// vendor_write_guard_test.dart at the helper level.

void main() {
  group('khataVerifyOutcome', () {
    test('online read that finds the entry: landed', () {
      expect(
        khataVerifyOutcome(online: true, entryPresent: true),
        KhataVerifyOutcome.landed,
      );
    });

    test('online read that misses the entry: not landed', () {
      expect(
        khataVerifyOutcome(online: true, entryPresent: false),
        KhataVerifyOutcome.notLanded,
      );
    });

    test('offline read can never confirm a landing, even when it finds the entry', () {
      // Offline a get() returns the locally-queued copy — the MQ
      // entry would have "been there" while the server never got it.
      expect(
        khataVerifyOutcome(online: false, entryPresent: true),
        KhataVerifyOutcome.unknown,
      );
      expect(
        khataVerifyOutcome(online: false, entryPresent: false),
        KhataVerifyOutcome.unknown,
      );
    });

    test('a failed read is unknown, never success or failure', () {
      expect(
        khataVerifyOutcome(online: true, entryPresent: null),
        KhataVerifyOutcome.unknown,
      );
    });
  });

  group('resolveReceiptBalance', () {
    test('MQ wasool: stale server read without the entry never overrides the arithmetic', () {
      // Pre-save 6,903, wasool 60 -> 6,843. The stale stream `.first`
      // read 6,903 (no entry in it) and the receipt showed that.
      expect(
        resolveReceiptBalance(
          arithmeticBalance: 6843,
          serverBalance: 6903,
          serverContainsEntry: false,
        ),
        6843,
      );
    });

    test('server read that holds the entry is authoritative', () {
      expect(
        resolveReceiptBalance(
          arithmeticBalance: 6843,
          serverBalance: 6843,
          serverContainsEntry: true,
        ),
        6843,
      );
    });

    test('server read that holds the entry folds in concurrent entries too', () {
      // Another device added a Rs. 100 loan while this save was in
      // flight: the server figure (6,943) is the truth, not 6,843.
      expect(
        resolveReceiptBalance(
          arithmeticBalance: 6843,
          serverBalance: 6943,
          serverContainsEntry: true,
        ),
        6943,
      );
    });

    test('no server balance at all falls back to the arithmetic', () {
      expect(
        resolveReceiptBalance(
          arithmeticBalance: 6843,
          serverBalance: null,
          serverContainsEntry: false,
        ),
        6843,
      );
    });

    test('cash-given loan: arithmetic wins over a stale read the same way', () {
      expect(
        resolveReceiptBalance(
          arithmeticBalance: 7100,
          serverBalance: 6903,
          serverContainsEntry: false,
        ),
        7100,
      );
    });
  });

  group('tombstoneAwareKhataBalance', () {
    test('Jamshed Mamu: tombstoned Rs. 250 PAYMENT excluded, 27,020 not 26,770', () {
      // Ledger shape from live data (2026-12-10 ~23:31 PKT):
      // all-rows sum 26,770; one tombstoned Rs. 250 PAYMENT dated
      // 2026-09-28 (key khata_1790618700426_5791). The fixture keeps
      // the same arithmetic with fewer rows: loans 27,270, one live
      // Rs. 250 payment, one tombstoned Rs. 250 payment.
      final entries = <String, dynamic>{
        'khata_1790618700000_1': {'type': 'LOAN', 'amount': 27270},
        'khata_1790618700426_5791': {
          'type': 'PAYMENT',
          'amount': 250,
        },
        'khata_1790618700500_2': {'type': 'PAYMENT', 'amount': 250},
      };
      // Without tombstones (the old list cache): 26,770.
      expect(khataBalanceFromEntries(entries), 26770);
      // With the tombstone (the detail stream, and now the cache):
      // 27,020.
      expect(
        tombstoneAwareKhataBalance(
          entries,
          deletedKeys: {'khata_1790618700426_5791'},
        ),
        27020,
      );
    });

    test('tombstone matched by sync_id/id, not only by raw key', () {
      final entries = <String, dynamic>{
        'khata_1': {
          'type': 'LOAN',
          'amount': 1000,
          'sync_id': 'khata_old_9',
        },
        'khata_2': {'type': 'LOAN', 'amount': 500},
      };
      expect(
        tombstoneAwareKhataBalance(
          entries,
          deletedKeys: {'khata_old_9'},
        ),
        500,
      );
    });

    test('MQ ledger: 6,903 before the wasool, 6,843 after', () {
      final before = <String, dynamic>{
        'khata_1': {'type': 'LOAN', 'amount': 7000},
        'khata_2': {'type': 'PAYMENT', 'amount': 97},
      };
      expect(khataBalanceFromEntries(before), 6903);
      final after = Map<String, dynamic>.from(before)
        ..['khata_3'] = {'type': 'PAYMENT', 'amount': 60};
      expect(khataBalanceFromEntries(after), 6843);
    });

    test('guarded balance never drops below the floor when the entry is missing', () {
      // The v2.7.144 guard, unchanged: a snapshot that misses the
      // just-written entry still counts it via knownEntryDelta.
      final entries = <String, dynamic>{
        'khata_1': {'type': 'LOAN', 'amount': 6903},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_new_60',
          knownEntryDelta: -60,
          floor: 6843,
        ),
        6843,
      );
    });

    test('a drifted floor never clamps a true ledger figure upward when the entry is present (v2.7.152)', () {
      // 2026-12-11: a stored 31,770 against a true ledger 27,020 would
      // have clamped the true figure upward, because the floor comes
      // from the caller's balance, which may itself be drifted. When
      // the read CONTAINS the entry, the ledger figure is
      // authoritative — the floor only guards the missing-entry
      // stale-read case.
      final entries = <String, dynamic>{
        'khata_1': {'type': 'LOAN', 'amount': 26770},
        'khata_new_250': {'type': 'LOAN', 'amount': 250},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_new_250',
          knownEntryDelta: 250,
          floor: 31770,
        ),
        27020,
      );
    });

    test('the floor still applies when the entry is missing, even above the computed figure', () {
      // The missing-entry guard, unchanged: a stale read that misses
      // the just-written entry still floors at the optimistic balance.
      final entries = <String, dynamic>{
        'khata_1': {'type': 'LOAN', 'amount': 26770},
      };
      expect(
        guardedKhataBalance(
          entries,
          mustContainKey: 'khata_new_250',
          knownEntryDelta: 250,
          floor: 27500,
        ),
        27500,
      );
    });
  });

  group('decideAlreadyWrittenAction', () {
    test('server has the entry: skip the write, no double-write', () {
      expect(
        decideAlreadyWrittenAction(KhataVerifyOutcome.landed),
        AlreadyWrittenAction.skipWrite,
      );
    });

    test('server lacks it: the guard saw the queued copy — rewrite with the same key and verify', () {
      // 2026-12-11: khata_1796983845304_1904 — the retry's guard
      // read found the entry in the phone's memory while the server
      // had nothing; the old code skipped the write and the verify
      // and reported "Khata entry saved". The fix re-issues set()
      // on the same key and verifies instead of trusting the guard.
      expect(
        decideAlreadyWrittenAction(KhataVerifyOutcome.notLanded),
        AlreadyWrittenAction.rewriteAndVerify,
      );
    });

    test('server unreadable: unconfirmed, never success', () {
      // Offline a guard read can return the locally-queued copy, so
      // an unreadable server is unconfirmed even when the guard
      // "found" the entry — the 2026-12-10 MQ shape.
      expect(
        decideAlreadyWrittenAction(KhataVerifyOutcome.unknown),
        AlreadyWrittenAction.unconfirmed,
      );
    });
  });

  group('KhataWriteUnconfirmedException', () {
    test('message says plainly the outcome is unknown and a retry cannot double-write', () {
      final message = KhataWriteUnconfirmedException('read timed out')
          .toString();
      expect(message, contains('may already have landed'));
      expect(message, contains('cannot add it twice'));
      expect(message, contains('Retry'));
    });
  });
}
