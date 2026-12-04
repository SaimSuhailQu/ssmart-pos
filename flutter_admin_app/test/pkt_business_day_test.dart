import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';

DailyClosingModel _closing(String dateKey, double cash) {
  return DailyClosingModel(
    id: 'c-$dateKey',
    date: dateKey,
    total: cash,
    cashAmount: cash,
    onlineAmount: 0,
    timestamp: '${dateKey}T23:00:00',
  );
}

void main() {
  group('PKT business day', () {
    test('UTC+05:00 wall clock, no DST', () {
      // 18:59 UTC is 23:59 PKT the same day.
      expect(
        pktBusinessDay(DateTime.utc(2026, 12, 4, 18, 59)),
        DateTime(2026, 12, 4),
      );
      // 19:00 UTC is midnight PKT the next day.
      expect(
        pktBusinessDay(DateTime.utc(2026, 12, 4, 19, 0)),
        DateTime(2026, 12, 5),
      );
      // Mid-morning UTC is the afternoon in Karachi.
      expect(
        pktBusinessDay(DateTime.utc(2026, 12, 5, 2, 30)),
        DateTime(2026, 12, 5),
      );
      expect(
        pktWallClock(DateTime.utc(2026, 12, 5, 2, 30)),
        DateTime.utc(2026, 12, 5, 7, 30),
      );
    });

    test('time until the next PKT midnight', () {
      expect(
        durationUntilNextPktMidnight(DateTime.utc(2026, 12, 4, 18, 30)),
        const Duration(minutes: 30),
      );
      expect(
        durationUntilNextPktMidnight(DateTime.utc(2026, 12, 4, 19, 0)),
        const Duration(hours: 24),
      );
      expect(
        durationUntilNextPktMidnight(DateTime.utc(2026, 12, 4, 20, 0)),
        const Duration(hours: 23),
      );
    });
  });

  group('late-closing prompt decision', () {
    test('01:30 PKT with yesterday unclosed prompts with yesterday', () {
      // 20:30 UTC on Dec 4 is 01:30 PKT on Dec 5.
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 20, 30),
        closings: const [],
      );
      expect(day, DateTime(2026, 12, 4));
    });

    test('01:30 PKT with yesterday closed prompts nothing', () {
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 20, 30),
        closings: [_closing('2026-12-04', 5000)],
      );
      expect(day, isNull);
    });

    test('a zero closing record counts as unclosed', () {
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 20, 30),
        closings: [_closing('2026-12-04', 0)],
      );
      expect(day, DateTime(2026, 12, 4));
    });

    test('04:00 PKT prompts nothing even with yesterday unclosed', () {
      // 23:00 UTC on Dec 4 is 04:00 PKT on Dec 5.
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 23, 0),
        closings: const [],
      );
      expect(day, isNull);
    });

    test('the window is 00:00 inclusive to 03:00 exclusive PKT', () {
      expect(isLateClosingWindowPkt(DateTime(2026, 12, 5, 0, 0)), isTrue);
      expect(isLateClosingWindowPkt(DateTime(2026, 12, 5, 2, 59)), isTrue);
      expect(isLateClosingWindowPkt(DateTime(2026, 12, 5, 3, 0)), isFalse);
      expect(isLateClosingWindowPkt(DateTime(2026, 12, 5, 23, 30)), isFalse);
      // Exactly midnight PKT: 19:00 UTC the day before.
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 19, 0),
        closings: const [],
      );
      expect(day, DateTime(2026, 12, 4));
      // Exactly 03:00 PKT: 22:00 UTC the day before.
      expect(
        lateClosingPromptDay(
          nowUtc: DateTime.utc(2026, 12, 4, 22, 0),
          closings: const [],
        ),
        isNull,
      );
    });

    test('a closing for another day does not satisfy yesterday', () {
      final day = lateClosingPromptDay(
        nowUtc: DateTime.utc(2026, 12, 4, 20, 30),
        closings: [_closing('2026-12-03', 5000)],
      );
      expect(day, DateTime(2026, 12, 4));
    });
  });
}
