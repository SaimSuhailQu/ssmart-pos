import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/write_verify.dart';

/// Pure tests for the batch-2 row-match checks (v2.7.154,
/// production-readiness batch 2): after a bounded write, the verify
/// re-reads the node from the server and these decide whether the read
/// holds what was written. An edit can only be proven by its fields —
/// the pre-edit row would satisfy an existence check too — so these
/// predicates are the difference between a verified edit and a false
/// success.
void main() {
  group('expenseRowMatches', () {
    Map<String, dynamic> row({
      Object? amount = 500.0,
      Object? description = 'Diesel',
      Object? category = 'Transport',
      Object? paymentMethod = 'Cash',
    }) {
      return {
        'id': 1796879202008,
        'amount': amount,
        'description': description,
        'category': category,
        'logged_by': 'Mobile Admin',
        'timestamp': '2026-12-11T10:00:00.000',
        'payment_method': paymentMethod,
      };
    }

    test('exact row matches', () {
      expect(
        expenseRowMatches(
          row(),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
          paymentMethod: 'Cash',
        ),
        isTrue,
      );
    });

    test('integer amount in the row matches a double expectation', () {
      expect(
        expenseRowMatches(
          row(amount: 500),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
        ),
        isTrue,
      );
    });

    test('wrong amount does not match (the edit did not land)', () {
      expect(
        expenseRowMatches(
          row(amount: 400.0),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
        ),
        isFalse,
      );
    });

    test('wrong description does not match', () {
      expect(
        expenseRowMatches(
          row(description: 'Petrol'),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
        ),
        isFalse,
      );
    });

    test('wrong category does not match', () {
      expect(
        expenseRowMatches(
          row(category: 'Shop'),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
        ),
        isFalse,
      );
    });

    test('payment method mismatch does not match when it was passed', () {
      expect(
        expenseRowMatches(
          row(paymentMethod: 'Online'),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
          paymentMethod: 'Cash',
        ),
        isFalse,
      );
    });

    test('method not passed: a row with any method matches', () {
      // An edit that did not touch the method must not fail its verify
      // on a row that carries a method the edit never wrote.
      expect(
        expenseRowMatches(
          row(paymentMethod: 'JazzCash'),
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
        ),
        isTrue,
      );
    });

    test('method passed but the row has none: does not match', () {
      final legacy = row();
      legacy.remove('payment_method');
      expect(
        expenseRowMatches(
          legacy,
          amount: 500.0,
          description: 'Diesel',
          category: 'Transport',
          paymentMethod: 'Cash',
        ),
        isFalse,
      );
    });

    test('non-map and null reads do not match', () {
      for (final bad in [null, 'nope', 500, <dynamic>[500]]) {
        expect(
          expenseRowMatches(
            bad,
            amount: 500.0,
            description: 'Diesel',
            category: 'Transport',
          ),
          isFalse,
        );
      }
    });
  });

  group('closingRowMatches', () {
    test('total matches (integer in the row, double expected)', () {
      expect(
        closingRowMatches({'total': 27770, 'cash': 19980}, total: 27770.0),
        isTrue,
      );
    });

    test('wrong total does not match', () {
      expect(
        closingRowMatches({'total': 27000}, total: 27770.0),
        isFalse,
      );
    });

    test('non-map and missing total do not match', () {
      expect(closingRowMatches(null, total: 27770.0), isFalse);
      expect(closingRowMatches({}, total: 27770.0), isFalse);
      expect(
        closingRowMatches({'total': '27770'}, total: 27770.0),
        isFalse,
      );
    });
  });

  group('countedPileMatches', () {
    test('equal pile matches, integer or double', () {
      expect(countedPileMatches(2340, 2340.0), isTrue);
      expect(countedPileMatches(2340.0, 2340.0), isTrue);
    });

    test('different pile does not match', () {
      expect(countedPileMatches(2000, 2340.0), isFalse);
    });

    test('non-number does not match', () {
      expect(countedPileMatches(null, 2340.0), isFalse);
      expect(countedPileMatches('2340', 2340.0), isFalse);
    });
  });
}
