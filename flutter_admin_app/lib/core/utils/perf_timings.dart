import 'package:flutter/foundation.dart';

/// One recorded timing: the slowest wall time seen, how many times the
/// step ran, and the most recent wall time.
class PerfTiming {
  final Duration last;
  final Duration max;
  final int count;

  const PerfTiming({
    required this.last,
    required this.max,
    required this.count,
  });
}

/// Lightweight in-app timing recorder (v2.7.199, whole-app perf sweep).
///
/// Why this exists: the sweep found slow spots by reading code, not by
/// measuring — the dashboard recompute and the stock loop had no
/// numbers attached at all, so a fix would be a guess. This recorder
/// gives every hot step a name and a wall time, in memory, with no
/// network and no storage. It logs to the debug console in debug
/// builds only; release builds keep the numbers in memory.
///
/// There is deliberately NO screen surface yet: the numbers are
/// readable through [snapshot] and [slowestLine], and a diagnostics
/// line in the self-check sheet is queued for v2.7.200. Do not wire
/// this into a user-facing number until the timings have been read on
/// a real phone — a timing shown wrong is worse than none.
class PerfTimings {
  static final Map<String, PerfTiming> _timings = {};

  /// Record one wall time for [name], keeping the slowest seen and
  /// the run count.
  static void record(String name, Duration duration) {
    final prev = _timings[name];
    final next = PerfTiming(
      last: duration,
      max: prev == null
          ? duration
          : (duration > prev.max ? duration : prev.max),
      count: (prev?.count ?? 0) + 1,
    );
    _timings[name] = next;
    if (kDebugMode) {
      debugPrint(
        'PerfTimings: $name ${duration.inMilliseconds}ms '
        '(max ${next.max.inMilliseconds}ms, n=${next.count})',
      );
    }
  }

  /// Time a synchronous step and record it under [name].
  static T timeSync<T>(String name, T Function() fn) {
    final stopwatch = Stopwatch()..start();
    try {
      return fn();
    } finally {
      stopwatch.stop();
      record(name, stopwatch.elapsed);
    }
  }

  /// Time an asynchronous step and record it under [name].
  static Future<T> time<T>(String name, Future<T> Function() fn) async {
    final stopwatch = Stopwatch()..start();
    try {
      return await fn();
    } finally {
      stopwatch.stop();
      record(name, stopwatch.elapsed);
    }
  }

  /// A copy of every recorded timing, slowest first.
  static Map<String, PerfTiming> snapshot() {
    final entries = _timings.entries.toList()
      ..sort((a, b) => b.value.max.compareTo(a.value.max));
    return Map.unmodifiable(Map.fromEntries(entries));
  }

  /// One plain-words line naming the slowest step seen, or '' when
  /// nothing has been timed yet. Pure — unit-tested.
  static String slowestLine() {
    if (_timings.isEmpty) return '';
    final slowest = snapshot().entries.first;
    final name = slowest.key;
    final maxMs = slowest.value.max.inMilliseconds;
    final count = slowest.value.count;
    return 'Slowest step so far: $name, ${maxMs}ms '
        '(seen $count time${count == 1 ? '' : 's'}).';
  }

  @visibleForTesting
  static void reset() => _timings.clear();
}
