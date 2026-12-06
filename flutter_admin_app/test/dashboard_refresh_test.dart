import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/dashboard_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Pull-to-refresh policy (v2.7.86): an ordinary swipe-down refresh
/// must NOT call getDashboardSalesStream again and must NOT listen to
/// the stream (no `.first` probe) — the live stream is already fresh,
/// and recreating it flashed the dashboard blank and rebuilt the whole
/// day engine on the UI thread (the refresh hang). Only a PKT-midnight
/// rollover recreates the stream.
class _CountingFakeFirebaseService implements FirebaseService {
  _CountingFakeFirebaseService(this._controller);

  final StreamController<List<Sale>> _controller;
  var dashboardSalesCalls = 0;

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<Sale>> getDashboardSalesStream() {
    dashboardSalesCalls++;
    return _controller.stream;
  }
}

void main() {
  group('dashboardSalesStreamForRefresh (v2.7.86)', () {
    test('same business day: no stream call, no probe, returns null',
        () async {
      // Broadcast: close() on a never-listened single-subscription
      // controller never completes (the done event waits for a
      // listener), which hung these tests for the full 30s timeout.
      final controller = StreamController<List<Sale>>.broadcast();
      final fake = _CountingFakeFirebaseService(controller);
      // 10:00 UTC = 15:00 PKT; 12:00 UTC = 17:00 PKT: same PKT day.
      final shownDay = pktBusinessDay(DateTime.utc(2026, 12, 6, 10));
      final result = dashboardSalesStreamForRefresh(
        service: fake,
        shownDay: shownDay,
        nowUtc: DateTime.utc(2026, 12, 6, 12),
      );
      expect(result, isNull);
      expect(fake.dashboardSalesCalls, 0);
      // The never-emitting stream was never listened to: no probe.
      expect(controller.hasListener, isFalse);
      await controller.close();
    });

    test('rolled-over day: recreates the stream, still without probing',
        () async {
      final controller = StreamController<List<Sale>>.broadcast();
      final fake = _CountingFakeFirebaseService(controller);
      final shownDay = pktBusinessDay(DateTime.utc(2026, 12, 6, 10));
      // 20:00 UTC = 01:00 PKT next day: the business day rolled over.
      final result = dashboardSalesStreamForRefresh(
        service: fake,
        shownDay: shownDay,
        nowUtc: DateTime.utc(2026, 12, 6, 20),
      );
      expect(result, isNotNull);
      expect(fake.dashboardSalesCalls, 1);
      // Returned, not listened to: the caller subscribes via its
      // StreamBuilder. No `.first` probe, no network wait.
      expect(controller.hasListener, isFalse);
      await controller.close();
    });

    test('exactly at PKT midnight: the new day recreates', () async {
      final controller = StreamController<List<Sale>>.broadcast();
      final fake = _CountingFakeFirebaseService(controller);
      final shownDay = pktBusinessDay(DateTime.utc(2026, 12, 6, 10));
      // 19:00 UTC = 00:00 PKT next day: midnight exactly.
      final result = dashboardSalesStreamForRefresh(
        service: fake,
        shownDay: shownDay,
        nowUtc: DateTime.utc(2026, 12, 6, 19),
      );
      expect(result, isNotNull);
      expect(fake.dashboardSalesCalls, 1);
      await controller.close();
    });
  });
}
