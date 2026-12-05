import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';

/// The search debounce (v2.7.81): rapid keystrokes coalesce into one
/// delayed filter update carrying the latest value; cancel drops a
/// pending update (dispose / clear button).
void main() {
  test('coalesces rapid calls into one run with the latest value', () {
    fakeAsync((async) {
      var runs = 0;
      String? last;
      final debouncer = Debouncer(delay: const Duration(milliseconds: 200));
      debouncer(() {
        runs++;
        last = 'a';
      });
      debouncer(() {
        runs++;
        last = 'b';
      });
      debouncer(() {
        runs++;
        last = 'c';
      });
      async.elapse(const Duration(milliseconds: 199));
      expect(runs, 0);
      async.elapse(const Duration(milliseconds: 1));
      expect(runs, 1);
      expect(last, 'c');
    });
  });

  test('a call after the delay runs separately', () {
    fakeAsync((async) {
      var runs = 0;
      final debouncer = Debouncer(delay: const Duration(milliseconds: 200));
      debouncer(() => runs++);
      async.elapse(const Duration(milliseconds: 250));
      expect(runs, 1);
      debouncer(() => runs++);
      async.elapse(const Duration(milliseconds: 250));
      expect(runs, 2);
    });
  });

  test('cancel drops the pending action', () {
    fakeAsync((async) {
      var runs = 0;
      final debouncer = Debouncer(delay: const Duration(milliseconds: 200));
      debouncer(() => runs++);
      debouncer.cancel();
      async.elapse(const Duration(milliseconds: 500));
      expect(runs, 0);
    });
  });

  test('cancel then a fresh call still runs', () {
    fakeAsync((async) {
      var runs = 0;
      final debouncer = Debouncer(delay: const Duration(milliseconds: 200));
      debouncer(() => runs++);
      debouncer.cancel();
      debouncer(() => runs++);
      async.elapse(const Duration(milliseconds: 250));
      expect(runs, 1);
    });
  });
}
