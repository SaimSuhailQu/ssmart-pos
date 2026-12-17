import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart';

void main() {
  group('admin password hashing', () {
    test('same password + same salt verifies; different salt does not', () {
      final salt = generateAdminPasswordSalt(random: Random(42));
      final hash = hashAdminPassword('shop1234', salt);
      expect(hash, isNot('shop1234'));
      expect(hash.length, 64); // SHA-256 hex
      expect(verifyAdminPassword('shop1234', salt, hash), isTrue);
      expect(verifyAdminPassword('shop1235', salt, hash), isFalse);
      final otherSalt = generateAdminPasswordSalt(random: Random(7));
      expect(verifyAdminPassword('shop1234', otherSalt, hash), isFalse);
    });

    test('stored hash is never equal to the password', () {
      final salt = base64Encode(utf8.encode('0123456789abcdef'));
      final hash = hashAdminPassword('abcd', salt);
      expect(hash, isNot(contains('abcd')));
      expect(hash, isNot('abcd'));
    });

    test('minimum length is enforced by the constant', () {
      expect(kMinAdminPasswordLength, 4);
      expect('abc'.length < kMinAdminPasswordLength, isTrue);
      expect('abcd'.length >= kMinAdminPasswordLength, isTrue);
    });
  });

  group('vendor grace window', () {
    test('young timestamps are inside the window, old ones outside', () {
      final now = DateTime.now();
      expect(
        isPastVendorGraceWindow(
          now.subtract(const Duration(minutes: 5)).toIso8601String(),
        ),
        isFalse,
      );
      expect(
        isPastVendorGraceWindow(
          now.subtract(const Duration(minutes: 31)).toIso8601String(),
        ),
        isTrue,
      );
      expect(
        isPastVendorGraceWindow(
          now.subtract(const Duration(days: 40)).toIso8601String(),
        ),
        isTrue,
      );
    });

    test('unparseable timestamps are treated as young (fail closed to no gate)', () {
      expect(isPastVendorGraceWindow(''), isFalse);
      expect(isPastVendorGraceWindow('not-a-date'), isFalse);
    });

    test('grace window constant is 30 minutes', () {
      expect(kVendorGraceWindowMinutes, 30);
    });
  });

  group('vendor record grace runs from entry time (v2.7.206)', () {
    final now = DateTime(2026, 12, 17, 12, 20);

    test('backdated payment entered minutes ago is young', () {
      final payment = <String, dynamic>{
        'id': 14,
        'amount': 3010,
        'timestamp': '2026-12-16T12:00:00.000',
        'created_at': '2026-12-17T12:10:00.000',
      };
      expect(isVendorRecordPastGraceWindow(payment, now: now), isFalse);
      expect(vendorRecordGraceRemainingMinutes(payment, now: now), 20);
    });

    test('backdated bill entered minutes ago is young', () {
      final bill = <String, dynamic>{
        'id': 15,
        'amount': 3010,
        'timestamp': '2026-12-10T12:00:00.000',
        'created_at': '2026-12-17T12:19:00.000',
      };
      expect(isVendorRecordPastGraceWindow(bill, now: now), isFalse);
      expect(vendorRecordGraceRemainingMinutes(bill, now: now), 29);
    });

    test('genuinely old entry remains gated', () {
      final payment = <String, dynamic>{
        'id': 16,
        'timestamp': '2026-12-17T12:00:00.000',
        'created_at': '2026-12-16T12:10:00.000',
      };
      expect(isVendorRecordPastGraceWindow(payment, now: now), isTrue);
      expect(vendorRecordGraceRemainingMinutes(payment, now: now), 0);
    });

    test('legacy row falls back to plausible id epoch', () {
      final entered = DateTime(2026, 12, 17, 12, 10);
      final payment = <String, dynamic>{
        'id': entered.millisecondsSinceEpoch,
        'timestamp': '2026-12-16T12:00:00.000',
      };
      expect(vendorRecordCreatedAt(payment, now: now), entered);
      expect(isVendorRecordPastGraceWindow(payment, now: now), isFalse);
    });

    test('small legacy id falls back to business timestamp', () {
      final payment = <String, dynamic>{
        'id': 14,
        'timestamp': '2026-12-16T12:00:00.000',
      };
      expect(isVendorRecordPastGraceWindow(payment, now: now), isTrue);
    });

    test('malformed created_at falls through to id, then timestamp', () {
      final entered = DateTime(2026, 12, 17, 12, 10);
      expect(
        vendorRecordCreatedAt({
          'id': entered.millisecondsSinceEpoch,
          'created_at': 'not-a-date',
          'timestamp': '2026-12-16T12:00:00.000',
        }, now: now),
        entered,
      );
      expect(
        isVendorRecordPastGraceWindow({
          'id': 14,
          'created_at': 'not-a-date',
          'timestamp': '2026-12-16T12:00:00.000',
        }, now: now),
        isTrue,
      );
    });

    test('numeric created_at accepts epoch milliseconds and seconds', () {
      final entered = DateTime(2026, 12, 17, 12, 10);
      expect(
        vendorRecordCreatedAt({
          'created_at': entered.millisecondsSinceEpoch,
          'timestamp': '2026-12-16T12:00:00.000',
        }, now: now),
        entered,
      );
      expect(
        vendorRecordCreatedAt({
          'created_at': entered.millisecondsSinceEpoch ~/ 1000,
          'timestamp': '2026-12-16T12:00:00.000',
        }, now: now),
        entered,
      );
    });

    test('failure messages name the cause in plain words', () {
      expect(
        vendorRecordActionFailureMessage(
          action: 'delete this payment',
          error: Exception(
              'This payment was entered more than 30 minutes ago, so the admin password is needed to delete it.'),
        ),
        contains('admin password is needed'),
      );
      expect(
        vendorRecordActionFailureMessage(
          action: 'delete this payment',
          error: Exception('Payment record not found on PO #14'),
        ),
        contains('no longer on this purchase order'),
      );
      expect(
        vendorRecordActionFailureMessage(
          action: 'edit this payment',
          error: Exception('permission-denied'),
        ),
        contains('server refused'),
      );
      expect(
        vendorRecordActionFailureMessage(
          action: 'delete this bill',
          error: Exception("Couldn't reach the server"),
        ),
        contains("server didn't answer"),
      );
      expect(
        vendorRecordActionFailureMessage(
          action: 'delete this bill',
          error: Exception('Purchase Order #14 could not be updated (it changed during the write). Please retry.'),
        ),
        contains('changed while saving'),
      );
    });
  });

  group('correction audit notes', () {
    test('payment audit note records old, new, timestamp and CORRECTED', () {
      final note = correctionAuditSuffix(
        oldAmount: 17525,
        newAmount: 14525,
        now: DateTime(2026, 12, 2, 15, 30),
      );
      expect(note, contains('CORRECTED'));
      expect(note, contains('17,525'));
      expect(note, contains('14,525'));
      expect(note, contains('2026-12-02 15:30'));
    });

    test('PO audit note records billed and paid old/new', () {
      final note = poCorrectionAuditSuffix(
        oldBilled: 68171,
        oldPaid: 55171,
        newBilled: 82491,
        newPaid: 73691,
        now: DateTime(2026, 12, 2, 15, 30),
      );
      expect(note, contains('CORRECTED'));
      expect(note, contains('68,171'));
      expect(note, contains('82,491'));
      expect(note, contains('55,171'));
      expect(note, contains('73,691'));
    });
  });

  group('due previews after correction', () {
    test('payment correction recomputes due from billed minus paid', () {
      // Falak Naz shape: billed 68,171, paid 55,171 -> due 13,000.
      // Correcting the 17,525 payment down to 14,525 -> due 16,000.
      expect(
        dueAfterPaymentCorrection(68171, 55171, 17525, 14525),
        16000,
      );
    });

    test('entry correction recomputes due from entries minus paid', () {
      // Adding the missing 5,800 bill: due rises by 5,800.
      expect(
        dueAfterEntryCorrection(68171, 55171, 0, 5800),
        18800,
      );
    });

    test('due never goes below zero', () {
      expect(
        dueAfterPaymentCorrection(1000, 1000, 0, 500),
        0,
      );
    });
  });
}
