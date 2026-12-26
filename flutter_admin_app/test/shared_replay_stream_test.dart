import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/shared_replay_stream.dart';
import 'package:ssmart_pos_admin/core/widgets/success_overlay.dart';

void main() {
  group('SharedReplayStream (v2.7.231)', () {
    test('one source subscription serves every listener', () async {
      var factoryCalls = 0;
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() {
        factoryCalls++;
        return source.stream;
      });
      final a = <int>[];
      final b = <int>[];
      final subA = shared.stream.listen(a.add);
      final subB = shared.stream.listen(b.add);
      source.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(factoryCalls, 1);
      expect(a, [1]);
      expect(b, [1]);
      await subA.cancel();
      await subB.cancel();
      await source.close();
    });

    test('new listener replays latest value at once', () async {
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() => source.stream);
      final first = shared.stream.listen((_) {});
      source.add(7);
      await Future<void>.delayed(Duration.zero);
      expect(await shared.stream.first, 7);
      await first.cancel();
      await source.close();
    });

    test('no replay before first value (never empty-as-fact)', () async {
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() => source.stream);
      var emitted = false;
      final sub = shared.stream.listen((_) => emitted = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(emitted, isFalse);
      expect(shared.hasValue, isFalse);
      await sub.cancel();
      await source.close();
    });

    test('dispose drops cached value', () async {
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() => source.stream);
      final sub = shared.stream.listen((_) {});
      source.add(3);
      await Future<void>.delayed(Duration.zero);
      expect(shared.hasValue, isTrue);
      shared.dispose();
      expect(shared.hasValue, isFalse);
      await sub.cancel();
      await source.close();
    });

    // v2.7.235: a stored stream instance handed to a StreamBuilder in
    // a lazy list is cancelled on dispose and listened to again on
    // recreate — that must replay, never throw "Bad state: Stream has
    // already been listened to".
    test('same instance: listen, cancel, listen again replays', () async {
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() => source.stream);
      final stream = shared.stream; // stored once
      final seen1 = <int>[];
      final sub1 = stream.listen(seen1.add);
      source.add(7);
      await Future<void>.delayed(Duration.zero);
      expect(seen1, [7]);
      await sub1.cancel();
      final seen2 = <int>[];
      final sub2 = stream.listen(seen2.add);
      await Future<void>.delayed(Duration.zero);
      expect(seen2, [7]);
      source.add(8);
      await Future<void>.delayed(Duration.zero);
      expect(seen2, [7, 8]);
      await sub2.cancel();
      await source.close();
    });

    test('same instance: two simultaneous listeners both served', () async {
      final source = StreamController<int>.broadcast();
      final shared = SharedReplayStream<int>(() => source.stream);
      final stream = shared.stream;
      final a = <int>[];
      final b = <int>[];
      final subA = stream.listen(a.add);
      final subB = stream.listen(b.add);
      source.add(1);
      await Future<void>.delayed(Duration.zero);
      expect(a, [1]);
      expect(b, [1]);
      await subA.cancel();
      await subB.cancel();
      await source.close();
    });
  });

  group('success overlay (v2.7.231)', () {
    testWidgets('non-blocking: future completes at once, taps pass',
        (tester) async {
      var taps = 0;
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            ctx = context;
            return Center(
              child: ElevatedButton(
                onPressed: () => taps++,
                child: const Text('Under'),
              ),
            );
          }),
        ),
      ));
      var completed = false;
      unawaited(showSuccessOverlay(ctx, message: 'Payment done')
          .then((_) => completed = true));
      await tester.pump();
      expect(completed, isTrue);
      expect(find.text('Payment done'), findsOneWidget);
      await tester.tap(find.text('Under'));
      expect(taps, 1);
      // Auto-removes; a second message replaces, never stacks.
      unawaited(showSuccessOverlay(ctx, message: 'Again'));
      await tester.pump();
      expect(find.text('Payment done'), findsNothing);
      expect(find.text('Again'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.text('Again'), findsNothing);
    });
  });
}
