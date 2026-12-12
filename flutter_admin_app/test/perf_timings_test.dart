import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/perf_timings.dart';

/// Timing recorder (v2.7.199): the dashboard recompute and the stock
/// loop had no numbers attached at all, so a fix would be a guess.
/// These tests pin the recorder itself — slowest-wins, run counts,
/// sync/async timing, and the plain-words slowest line.
void main() {
  setUp(PerfTimings.reset);

  group('PerfTimings.record', () {
    test('first record keeps its duration as last and max', () {
      PerfTimings.record('a', const Duration(milliseconds: 120));
      final snap = PerfTimings.snapshot();
      expect(snap['a']!.last, const Duration(milliseconds: 120));
      expect(snap['a']!.max, const Duration(milliseconds: 120));
      expect(snap['a']!.count, 1);
    });

    test('a slower run raises max but a faster run only moves last', () {
      PerfTimings.record('a', const Duration(milliseconds: 100));
      PerfTimings.record('a', const Duration(milliseconds: 250));
      PerfTimings.record('a', const Duration(milliseconds: 50));
      final snap = PerfTimings.snapshot();
      expect(snap['a']!.max, const Duration(milliseconds: 250));
      expect(snap['a']!.last, const Duration(milliseconds: 50));
      expect(snap['a']!.count, 3);
    });

    test('snapshot orders slowest first', () {
      PerfTimings.record('fast', const Duration(milliseconds: 10));
      PerfTimings.record('slow', const Duration(milliseconds: 900));
      PerfTimings.record('mid', const Duration(milliseconds: 300));
      expect(PerfTimings.snapshot().keys.toList(),
          ['slow', 'mid', 'fast']);
    });
  });

  group('PerfTimings.timeSync / time', () {
    test('timeSync returns the value and records the step', () {
      final value =
          PerfTimings.timeSync('sync', () => 42);
      expect(value, 42);
      expect(PerfTimings.snapshot().containsKey('sync'), isTrue);
    });

    test('timeSync still records when the step throws', () {
      expect(
        () => PerfTimings.timeSync('boom', () => throw StateError('x')),
        throwsStateError,
      );
      expect(PerfTimings.snapshot().containsKey('boom'), isTrue);
    });

    test('time returns the value and records the step', () async {
      final value = await PerfTimings.time(
        'async',
        () async => 'done',
      );
      expect(value, 'done');
      expect(PerfTimings.snapshot().containsKey('async'), isTrue);
    });
  });

  group('PerfTimings.slowestLine', () {
    test('empty when nothing has been timed', () {
      expect(PerfTimings.slowestLine(), '');
    });

    test('names the slowest step in plain words', () {
      PerfTimings.record('dashboard.recompute',
          const Duration(milliseconds: 820));
      PerfTimings.record('checkout.stockLoop',
          const Duration(milliseconds: 140));
      expect(PerfTimings.slowestLine(),
          'Slowest step so far: dashboard.recompute, 820ms (seen 1 time).');
    });

    test('pluralises the count', () {
      PerfTimings.record('dashboard.recompute',
          const Duration(milliseconds: 820));
      PerfTimings.record('dashboard.recompute',
          const Duration(milliseconds: 100));
      expect(PerfTimings.slowestLine(), contains('(seen 2 times).'));
    });
  });
}
