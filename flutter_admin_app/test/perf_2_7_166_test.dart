import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

/// Pure tests for the startup repair gate (v2.7.166).
///
/// The repair downloads the customers, khata and tombstone nodes over
/// REST on EVERY launch, even when there is nothing to heal. The gate
/// compares the stored balances against the ledger balances the
/// startup cache warm-up already computed, and skips the REST reads
/// when nothing drifts. These tests pin the gate decision:
/// - clean books (stored == ledger) → no repair run;
/// - the proven drift shapes (stored 0 vs a positive ledger, stored
///   31,770 vs a 27,020 ledger) → repair runs;
/// - a stored balance with no ledger at all is drift (unless 0);
/// - differences under the epsilon are float noise, not drift.
void main() {
  group('khataStoredBalancesDrifted', () {
    test('clean books do not drift', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 27020.0, '5': 6903.0, '8': 0.0},
          ledger: {'7': 27020.0, '5': 6903.0, '8': 0.0},
        ),
        isFalse,
      );
    });

    test('empty books do not drift', () {
      expect(
        khataStoredBalancesDrifted(stored: {}, ledger: {}),
        isFalse,
      );
    });

    test('stored 0 against a positive ledger drifts (Dec 10 shape)', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 0.0},
          ledger: {'7': 27020.0},
        ),
        isTrue,
      );
    });

    test('stored above the ledger drifts (Jamshed 31,770 vs 27,020)', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 31770.0},
          ledger: {'7': 27020.0},
        ),
        isTrue,
      );
    });

    test('stored below the ledger drifts', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'5': 6000.0},
          ledger: {'5': 6903.0},
        ),
        isTrue,
      );
    });

    test('stored balance with no ledger is drift unless zero', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'9': 150.0},
          ledger: {},
        ),
        isTrue,
      );
      expect(
        khataStoredBalancesDrifted(
          stored: {'9': 0.0},
          ledger: {},
        ),
        isFalse,
      );
    });

    test('a ledger with no stored row is not drift', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {},
          ledger: {'7': 27020.0},
        ),
        isFalse,
      );
    });

    test('one drifting row among clean rows drifts', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 27020.0, '5': 0.0, '8': 28720.0},
          ledger: {'7': 27020.0, '5': 6903.0, '8': 28720.0},
        ),
        isTrue,
      );
    });

    test('differences under the epsilon are noise, not drift', () {
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 27020.0},
          ledger: {'7': 27020.009},
        ),
        isFalse,
      );
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': 27020.0},
          ledger: {'7': 27020.02},
        ),
        isTrue,
      );
    });

    test('negative stored against a zero cache reads as drift', () {
      // Documented false-positive direction (see the helper): a
      // stored overpayment against a clamped-zero ledger runs the
      // repair, which then finds nothing (or the true raw figure).
      // The gate must never silently skip in the ambiguous case.
      expect(
        khataStoredBalancesDrifted(
          stored: {'7': -50.0},
          ledger: {'7': 0.0},
        ),
        isTrue,
      );
    });
  });
}
