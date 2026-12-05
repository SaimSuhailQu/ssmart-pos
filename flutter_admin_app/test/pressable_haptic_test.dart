import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/pressable.dart';

/// Pressable taps must never wait on the haptic platform channel
/// (v2.7.81): the tick is fire-and-forget and the tap runs at once.
/// The mock channel below NEVER answers `HapticFeedback.vibrate`, so
/// any `await` on the tick would stall the tap forever — the tap
/// must still fire after a single pump.
void main() {
  final hapticCalls = <MethodCall>[];
  Completer<ByteData?>? pendingHaptic;

  setUp(() {
    hapticCalls.clear();
    pendingHaptic = Completer<ByteData?>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        hapticCalls.add(call);
        // Never completes: a slow/never-answering channel on device.
        return pendingHaptic!.future;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    if (!(pendingHaptic?.isCompleted ?? true)) {
      pendingHaptic!.complete(null);
    }
  });

  testWidgets('tap fires onTap without waiting for the haptic channel',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Pressable(
          onTap: () => tapped = true,
          child: const Text('tap me'),
        ),
      ),
    );

    await tester.tap(find.text('tap me'));
    await tester.pump();

    expect(tapped, isTrue);
    expect(hapticCalls, hasLength(1));
    expect(
      hapticCalls.single.arguments,
      'HapticFeedbackType.lightImpact',
    );
  });

  testWidgets('tap with haptic disabled fires without a haptic call',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Pressable(
          haptic: false,
          onTap: () => tapped = true,
          child: const Text('tap me'),
        ),
      ),
    );

    await tester.tap(find.text('tap me'));
    await tester.pump();

    expect(tapped, isTrue);
    expect(hapticCalls, isEmpty);
  });

  testWidgets('disabled pressable fires neither tap nor haptic',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Pressable(
          enabled: false,
          onTap: () => tapped = true,
          child: const Text('tap me'),
        ),
      ),
    );

    await tester.tap(find.text('tap me'));
    await tester.pump();

    expect(tapped, isFalse);
    expect(hapticCalls, isEmpty);
  });

  testWidgets('Haptics.fire still requests the tick', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    Haptics.fire(Haptics.tap());
    await tester.pump();
    expect(hapticCalls, hasLength(1));
  });
}
