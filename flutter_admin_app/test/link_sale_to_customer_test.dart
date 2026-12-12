import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/day_udhaar_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Link-a-khata-bill repair (v2.7.189): on v2.7.185 a sale that landed
/// lost its khata leg, so the bill saved as walk-in with no ledger
/// entry. The Day Udhaar screen now offers "Link to customer" on
/// those rows; the leg is written for the picked customer with the
/// sale's own timestamp, moves no cash, and is refused when a leg
/// already exists. The post-sale cleanup can no longer abort the leg.
Sale _sale({
  required String id,
  required double total,
  required String timestamp,
  String? customerId,
  String? customerName,
  String paymentMethod = 'Khata (Udhaar)',
  List<PaymentDetail>? payments,
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerId: customerId,
    customerName: customerName,
    payments: payments,
  );
}

KhataCashEntry _entry({
  required String key,
  required double amount,
  required String timestamp,
  String customerId = 'c1',
  String type = 'LOAN',
  String paymentMethod = 'Cash',
  dynamic saleId,
  String quickName = '',
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
    saleId: saleId,
    quickName: quickName,
  );
}

DayUdhaarBreakdown _unmatchedBreakdown() {
  return DayUdhaarBreakdown(
    day: DateTime(2026, 12, 12),
    entries: [
      UdhaarBreakdownEntry(
        kind: UdhaarBreakdownKind.unmatchedSaleLeg,
        amount: 2310,
        customerId: '',
        timestamp: '2026-12-12T20:53:50',
        source: 'Bill, no khata entry',
        entryKey: '1797090829616',
      ),
    ],
  );
}

CustomerModel _bablo() => CustomerModel(
      id: '1790573660955',
      key: '1790573660955',
      name: 'Bablo',
      phone: '',
      email: '',
      points: 0,
      balance: 2150,
    );

class _FakeLinkService implements FirebaseService {
  _FakeLinkService({required this.customers, required this.quickLedgers});

  final List<CustomerModel> customers;
  final List<QuickKhataLedger> quickLedgers;
  final List<({String saleId, String customerId, double amount})> links =
      [];

  /// When set, the link call runs this instead of recording success.
  Future<({String? error, bool unconfirmed, PendingWrite? pending, String? entryKey})> Function({
    required String saleId,
    required String customerId,
    String? customerName,
    required double amount,
  })? linkBehavior;

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<CustomerModel>> getCustomersStream() =>
      Stream.value(customers);

  @override
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() =>
      Stream.value(quickLedgers);

  @override
  Future<({String? error, bool unconfirmed, PendingWrite? pending, String? entryKey})>
      linkSaleToCustomer({
    required String saleId,
    required String customerId,
    String? customerName,
    required double amount,
  }) async {
    if (linkBehavior != null) {
      return linkBehavior!(
        saleId: saleId,
        customerId: customerId,
        customerName: customerName,
        amount: amount,
      );
    }
    links.add((saleId: saleId, customerId: customerId, amount: amount));
    return (
      error: null,
      unconfirmed: false,
      pending: null,
      entryKey: 'khata_sale_${saleId}_1',
    );
  }
}

void main() {
  group('saleIdFromKhataSaleKey', () {
    test('parses the sale id from a khata_sale_ key', () {
      expect(
        saleIdFromKhataSaleKey(
          'khata_sale_1797090829616_1797090830275',
          null,
        ),
        '1797090829616',
      );
    });

    test('falls back to the Khata Bill method marker', () {
      expect(
        saleIdFromKhataSaleKey(
          'khata_1797090829616_1',
          'Khata Bill #1797090829616',
        ),
        '1797090829616',
      );
    });

    test('returns null for non-sale keys', () {
      expect(saleIdFromKhataSaleKey('khata_1797090829616_1', 'Cash'), isNull);
      expect(
        saleIdFromKhataSaleKey('khata_sale_1797090829616', null),
        isNull,
      );
      expect(saleIdFromKhataSaleKey('', null), isNull);
    });
  });

  group('dayUdhaarBreakdown after linking', () {
    test('a linked leg claims its sale by key even at a partial amount',
        () {
      // Split bill: Rs. 500 total, Rs. 300 cash, Rs. 200 on credit.
      // The linked leg records only the Rs. 200 credit share — the
      // sale must still be released, or the day would count 200 +
      // 200.
      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 12),
        sales: [
          _sale(
            id: 's1',
            total: 500,
            timestamp: '2026-12-12T10:00:00',
            payments: [
              PaymentDetail(method: 'Cash', amount: 300),
              PaymentDetail(method: 'Khata (Udhaar)', amount: 200),
            ],
          ),
        ],
        khata: [
          _entry(
            key: 'khata_sale_s1_1797090830275',
            amount: 200,
            timestamp: '2026-12-12T10:00:00',
            paymentMethod: 'Khata Bill #s1',
          ),
        ],
      );
      expect(breakdown.total, 200);
      expect(breakdown.entries.length, 1);
      expect(
        breakdown.entries.first.kind,
        UdhaarBreakdownKind.saleLinkedEntry,
      );
    });

    test('a full-amount link replaces the unmatched leg, total unchanged',
        () {
      final day = DateTime(2026, 12, 12);
      final before = dayUdhaarBreakdown(
        day: day,
        sales: [
          _sale(
            id: '1797090829616',
            total: 2310,
            timestamp: '2026-12-12T20:53:50',
          ),
        ],
        khata: const [],
      );
      expect(before.total, 2310);
      expect(
        before.entries.first.kind,
        UdhaarBreakdownKind.unmatchedSaleLeg,
      );
      final after = dayUdhaarBreakdown(
        day: day,
        sales: [
          _sale(
            id: '1797090829616',
            total: 2310,
            timestamp: '2026-12-12T20:53:50',
          ),
        ],
        khata: [
          _entry(
            key: 'khata_sale_1797090829616_1797090830275',
            amount: 2310,
            timestamp: '2026-12-12T20:53:50',
            paymentMethod: 'Khata Bill #1797090829616',
          ),
        ],
      );
      expect(after.total, 2310);
      expect(after.entries.length, 1);
      expect(
        after.entries.first.kind,
        UdhaarBreakdownKind.saleLinkedEntry,
      );
    });

    test('a backdated bill appears on its own day only', () {
      const backdated = '2026-12-08T12:00:00';
      final dec8 = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 8),
        sales: [
          _sale(id: '1797072028896', total: 30, timestamp: backdated),
        ],
        khata: const [],
      );
      expect(dec8.total, 30);
      expect(
        dec8.entries.first.kind,
        UdhaarBreakdownKind.unmatchedSaleLeg,
      );
      final dec12 = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 12),
        sales: [
          _sale(id: '1797072028896', total: 30, timestamp: backdated),
        ],
        khata: const [],
      );
      expect(dec12.total, 0);
      expect(dec12.entries, isEmpty);
    });
  });

  group('linked leg moves no money', () {
    test('sale-linked loan moves no cash, online or saved cash', () {
      const method = 'Khata Bill #1797090829616';
      expect(
        khataEntryMovesCash(
          type: 'LOAN',
          paymentMethod: method,
          saleId: null,
        ),
        isFalse,
      );
      expect(
        khataEntryMovesOnline(
          type: 'LOAN',
          paymentMethod: method,
          saleId: null,
        ),
        isFalse,
      );
      expect(
        khataEntryMovesSavedCash(
          type: 'LOAN',
          paymentMethod: method,
          saleId: null,
        ),
        isFalse,
      );
      expect(
        isSaleLinkedKhataEntry(
          _entry(
            key: 'khata_sale_1797090829616_1797090830275',
            amount: 2310,
            timestamp: '2026-12-12T20:53:50',
            paymentMethod: method,
          ),
        ),
        isTrue,
      );
    });
  });

  group('removePendingWriteByKey (v2.7.189 hardening)', () {
    PendingWrite write(String key) => PendingWrite(
          key: key,
          kind: PendingWriteKind.khataSaleLeg,
          customerId: '7',
          customerName: 'Jamshad Mamu',
          amount: 500,
          type: 'LOAN',
          timestampIso: '2026-12-12T10:55:00.000',
          createdAtMs: 1000,
          payload: const {},
        );

    test('an unmodifiable list never throws: cleanup cannot abort a leg',
        () {
      final list = List<PendingWrite>.unmodifiable([write('a')]);
      expect(removePendingWriteByKey(list, 'a'), isFalse);
      expect(list.length, 1);
    });

    test('a growable list loses the key and reports it', () {
      final list = [write('a'), write('b')];
      expect(removePendingWriteByKey(list, 'a'), isTrue);
      expect(list.map((p) => p.key), ['b']);
      expect(removePendingWriteByKey(list, 'missing'), isFalse);
      expect(list.map((p) => p.key), ['b']);
    });
  });

  group('DayUdhaarView link row', () {
    testWidgets('an unmatched row offers Link to customer',
        (tester) async {
      UdhaarBreakdownEntry? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: DayUdhaarView(
            day: DateTime(2026, 12, 12),
            breakdown: _unmatchedBreakdown(),
            onLinkPressed: (entry) => tapped = entry,
          ),
        ),
      );
      expect(find.text('Link to customer'), findsOneWidget);
      await tester.tap(find.text('Link to customer'));
      expect(tapped?.entryKey, '1797090829616');
      expect(tapped?.amount, 2310);
    });

    testWidgets('a linked row names its customer and offers no link',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DayUdhaarView(
            day: DateTime(2026, 12, 12),
            breakdown: _unmatchedBreakdown(),
            linkedNames: const {'1797090829616': 'Bablo'},
            onLinkPressed: (_) {},
          ),
        ),
      );
      expect(find.text('Bablo'), findsOneWidget);
      expect(find.text('Link to customer'), findsNothing);
      expect(find.textContaining('Linked'), findsOneWidget);
    });

    testWidgets('a sale-linked entry row offers no link', (tester) async {
      final breakdown = DayUdhaarBreakdown(
        day: DateTime(2026, 12, 12),
        entries: [
          UdhaarBreakdownEntry(
            kind: UdhaarBreakdownKind.saleLinkedEntry,
            amount: 30,
            customerId: 'quick_abc',
            quickName: 'Hamza',
            timestamp: '2026-12-12T15:39:00',
            source: 'Items-mode entry',
            entryKey: 'khata_sale_1797072044524_1797072058256',
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DayUdhaarView(
            day: DateTime(2026, 12, 12),
            breakdown: breakdown,
            onLinkPressed: (_) {},
          ),
        ),
      );
      expect(find.text('Hamza'), findsOneWidget);
      expect(find.text('Link to customer'), findsNothing);
    });
  });

  group('DayUdhaarScreen link flow', () {
    Future<void> pumpScreen(
      WidgetTester tester,
      _FakeLinkService fake,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Provider<FirebaseService>.value(
            value: fake,
            child: DayUdhaarScreen(
              day: DateTime(2026, 12, 12),
              breakdown: _unmatchedBreakdown(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openPickerAndPickBablo(WidgetTester tester) async {
      await tester.tap(find.text('Link to customer'));
      // The handler loads alias memory first (a platform-channel
      // read that completes without scheduling a frame), so
      // pumpAndSettle alone can return before the picker opens.
      // Poll until the customer is actually on screen.
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.text('Bablo').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(find.text('Bablo'), findsWidgets);
      await tester.tap(find.widgetWithText(ListTile, 'Bablo'));
      await tester.pumpAndSettle();
      expect(find.text('Link this bill?'), findsOneWidget);
      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
    }

    testWidgets('picking a customer links the bill once', (tester) async {
      final fake = _FakeLinkService(
        customers: [_bablo()],
        quickLedgers: const [],
      );
      await pumpScreen(tester, fake);
      await openPickerAndPickBablo(tester);
      expect(fake.links, hasLength(1));
      expect(fake.links.first.saleId, '1797090829616');
      expect(fake.links.first.customerId, '1790573660955');
      expect(fake.links.first.amount, 2310);
      expect(find.textContaining('linked to Bablo'), findsOneWidget);
      expect(find.text('Bablo'), findsOneWidget);
      expect(find.text('Link to customer'), findsNothing);
    });

    testWidgets('a refused link is reported plainly and stays linkable',
        (tester) async {
      final fake = _FakeLinkService(
        customers: [_bablo()],
        quickLedgers: const [],
      );
      fake.linkBehavior = ({
        required String saleId,
        required String customerId,
        String? customerName,
        required double amount,
      }) async {
        throw StateError(
          'Sale $saleId already has a khata ledger entry for this customer.',
        );
      };
      await pumpScreen(tester, fake);
      await openPickerAndPickBablo(tester);
      expect(fake.links, isEmpty);
      expect(
        find.textContaining('already has a khata ledger entry'),
        findsOneWidget,
      );
      expect(find.text('Link to customer'), findsOneWidget);
    });

    testWidgets('an unconfirmed link is reported as pending, not saved',
        (tester) async {
      final fake = _FakeLinkService(
        customers: [_bablo()],
        quickLedgers: const [],
      );
      fake.linkBehavior = ({
        required String saleId,
        required String customerId,
        String? customerName,
        required double amount,
      }) async {
        return (
          error: null,
          unconfirmed: true,
          pending: null,
          entryKey: 'khata_sale_${saleId}_1',
        );
      };
      await pumpScreen(tester, fake);
      await openPickerAndPickBablo(tester);
      expect(find.textContaining('Link pending'), findsOneWidget);
      expect(find.text('Link to customer'), findsOneWidget);
    });
  });
}
