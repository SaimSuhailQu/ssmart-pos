import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_delete_guard.dart';

void main() {
  group('awaitVendorDelete', () {
    test('a delete that never settles surfaces the plain message instead of hanging', () async {
      final stopwatch = Stopwatch()..start();
      await expectLater(
        awaitVendorDelete(
          Completer<void>().future,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            kVendorDeleteTimeoutMessage,
          ),
        ),
      );
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a delete that settles in time passes through silently', () async {
      await awaitVendorDelete(
        Future<void>.value(),
        timeout: const Duration(milliseconds: 50),
      );
    });

    test("a failing delete keeps its own error, unmapped", () async {
      await expectLater(
        awaitVendorDelete(
          Future<void>.error(Exception('Order entry record not found')),
          timeout: const Duration(seconds: 5),
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'toString',
            contains('Order entry record not found'),
          ),
        ),
      );
    });

    test('the default timeout stays generous for slow shop connections', () {
      expect(kVendorDeleteTimeout, const Duration(seconds: 30));
    });
  });
}
