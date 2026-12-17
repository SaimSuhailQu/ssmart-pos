import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/plain_errors.dart';
import 'package:ssmart_pos_admin/core/utils/shop_setup_checklist.dart';

// v2.7.210 selling-ready: plain-words failures + first-run checklist.

void main() {
  group('plainFailureMessage', () {
    test('permission refusal names the fix, drops raw wording', () {
      final msg = plainFailureMessage(
        'delete the licence',
        Exception('[firebase_database/permission-denied] denied'),
      );
      expect(msg, contains("Couldn't delete the licence"));
      expect(msg, contains('signed in'));
      expect(msg, isNot(contains('firebase_database')));
    });

    test('network failure says nothing was changed', () {
      final msg = plainFailureMessage(
        'save that entry',
        Exception('SocketException: connection refused'),
      );
      expect(msg, contains("server didn't answer"));
      expect(msg, contains('nothing was changed'));
      expect(msg, isNot(contains('SocketException')));
    });

    test('unknown failure still plain, never raw', () {
      final msg = plainFailureMessage('extend the licence', StateError('x'));
      expect(msg, contains("Couldn't extend the licence"));
      expect(msg, isNot(contains('StateError')));
    });
  });

  group('shopSetupChecklist', () {
    test('empty shop: nothing done, order is products first', () {
      final c = shopSetupChecklist(
        productCount: 0,
        customerCount: 0,
        vendorCount: 0,
        saleCount: 0,
        adminPasswordSet: false,
        hasBackup: false,
      );
      expect(c.doneCount, 0);
      expect(c.complete, isFalse);
      expect(c.steps.first.title, 'Add your products');
      expect(c.summaryLine, '0 of 6 setup steps done.');
    });

    test('established shop: complete', () {
      final c = shopSetupChecklist(
        productCount: 120,
        customerCount: 30,
        vendorCount: 12,
        saleCount: 500,
        adminPasswordSet: true,
        hasBackup: true,
      );
      expect(c.complete, isTrue);
      expect(c.summaryLine, 'All set — every setup step is done.');
    });

    test('partial state counts exactly the proven steps', () {
      final c = shopSetupChecklist(
        productCount: 5,
        customerCount: 0,
        vendorCount: 2,
        saleCount: 1,
        adminPasswordSet: false,
        hasBackup: false,
      );
      expect(c.doneCount, 3);
      expect(c.steps[1].done, isFalse);
      expect(c.steps[4].done, isFalse);
    });
  });
}
