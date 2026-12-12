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
  List<SaleItem>? items,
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
    items: items,
    payments: payments,
  );
}

/// Bablo's Rs. 2,310 bill exactly as the server holds it (sale
/// 1797090829616, 2026-12-12 20:53:50): 11 items summing to 2,310 and
/// one Khata payment of 2,310. [staleTotal] mimics the phone's
/// 2026-12-12 re-read, which returned a Sale with total 0.
Sale _babloBill({double staleTotal = 0}) {
  return _sale(
    id: '1797090829616',
    total: staleTotal,
    timestamp: '2026-12-12T20:53:50',
    items: [
      SaleItem(productId: 0, productName: 'Zaib', quantity: 2, price: 500),
      SaleItem(
        productId: 27,
        productName: 'Lemon Max Soap (Medium)',
        quantity: 1,
        price: 60,
      ),
      SaleItem(productId: 0, productName: 'Sabat Moong', quantity: 1, price: 85),
      SaleItem(productId: 0, productName: 'Eggs', quantity: 1, price: 175),
      SaleItem(productId: 0, productName: 'Masoor', quantity: 1, price: 85),
      SaleItem(productId: 0, productName: 'Sugar', quantity: 2, price: 140),
      SaleItem(productId: 0, productName: 'Maash', quantity: 1, price: 120),
      SaleItem(
        productId: 0,
        productName: 'Lays And Bisc',
        quantity: 1,
        price: 160,
      ),
      SaleItem(productId: 0, productName: 'Channa', quantity: 1, price: 85),
      SaleItem(productId: 0, productName: 'Pati', quantity: 1, price: 240),
      SaleItem(productId: 0, productName: 'Misc', quantity: 1, price: 20),
    ],
    payments: [
      PaymentDetail(method: 'Khata (Udhaar)', amount: 2310),
    ],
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
        // The sale as the stream holds it (v2.7.196): the screen
        // passes this to the link call, never a re-read.
        sale: _babloBill(staleTotal: 2310),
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

  /// The Sale the last link call carried (v2.7.196): the screen must
  /// pass the already-loaded sale, never leave it to a re-read.
  Sale? lastLinkedSale;

  /// When set, the link call runs this instead of recording success.
  Future<({String? error, bool unconfirmed, PendingWrite? pending, String? entryKey})> Function({
    required String saleId,
    required String customerId,
    String? customerName,
    required double amount,
    Sale? sale,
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
    Sale? sale,
  }) async {
    if (linkBehavior != null) {
      return linkBehavior!(
        saleId: saleId,
        customerId: customerId,
        customerName: customerName,
        amount: amount,
        sale: sale,
      );
    }
    lastLinkedSale = sale;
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

  group('dayUdhaarBreakdown carries the sale (v2.7.196)', () {
    test('an unmatched row carries the stream-parsed sale', () {
      // The .194/.195 refusal: the one-shot re-read returned an
      // all-zero sale for 1797090829616 while the stream holds it in
      // full. The breakdown must hand the screen the stream sale, so
      // the link never depends on the re-read.
      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 12),
        sales: [_babloBill(staleTotal: 2310)],
        khata: const [],
      );
      expect(breakdown.entries.length, 1);
      final entry = breakdown.entries.first;
      expect(entry.kind, UdhaarBreakdownKind.unmatchedSaleLeg);
      expect(entry.entryKey, '1797090829616');
      expect(entry.sale?.id, '1797090829616');
      expect(entry.sale?.corroboratedTotal, 2310);
      expect(entry.sale?.items?.length, 11);
      expect(entry.sale?.payments?.length, 1);
    });

    test('linked rows carry no sale: only unmatched rows link', () {
      // A sale-linked entry row never offers a link, so it must not
      // carry a sale into the link call.
      final breakdown = dayUdhaarBreakdown(
        day: DateTime(2026, 12, 12),
        sales: [_babloBill(staleTotal: 2310)],
        khata: [
          _entry(
            key: 'khata_sale_1797090829616_1797090830275',
            amount: 2310,
            timestamp: '2026-12-12T20:53:50',
            paymentMethod: 'Khata Bill #1797090829616',
          ),
        ],
      );
      expect(breakdown.entries.length, 1);
      expect(
        breakdown.entries.first.kind,
        UdhaarBreakdownKind.saleLinkedEntry,
      );
      expect(breakdown.entries.first.sale, isNull);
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

    testWidgets('the link call carries the screen sale, not a re-read',
        (tester) async {
      // v2.7.196: the one-shot re-read returned an all-zero sale
      // for this bill on .194 and .195, so the screen must hand the
      // link the sale it already holds from the stream.
      final fake = _FakeLinkService(
        customers: [_bablo()],
        quickLedgers: const [],
      );
      await pumpScreen(tester, fake);
      await openPickerAndPickBablo(tester);
      expect(fake.links, hasLength(1));
      expect(fake.lastLinkedSale?.id, '1797090829616');
      expect(fake.lastLinkedSale?.corroboratedTotal, 2310);
      expect(fake.lastLinkedSale?.items?.length, 11);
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
        Sale? sale,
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
        Sale? sale,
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

  group('Sale.corroboratedTotal (v2.7.195)', () {
    test('the exact 1797090829616 shape corroborates 2310', () {
      final sale = _babloBill();
      expect(sale.total, 0);
      expect(sale.corroboratedTotal, 2310);
    });

    test('a stored total that reads 0 is corroborated by its items', () {
      final sale = _sale(
        id: 's1',
        total: 0,
        timestamp: '2026-12-12T15:39:21',
        items: [
          SaleItem(productId: 0, productName: 'misc', quantity: 1, price: 30),
        ],
      );
      expect(sale.corroboratedTotal, 30);
    });

    test('payments corroborate when items are absent', () {
      final sale = _sale(
        id: 's1',
        total: 0,
        timestamp: '2026-12-12T15:39:21',
        payments: [
          PaymentDetail(method: 'Cash', amount: 500),
          PaymentDetail(method: 'Khata (Udhaar)', amount: 400),
        ],
      );
      expect(sale.corroboratedTotal, 900);
    });

    test('an intact stored total needs no corroboration', () {
      expect(_babloBill(staleTotal: 2310).corroboratedTotal, 2310);
    });

    test('a discounted bill is capped by its pre-discount items sum', () {
      final sale = Sale(
        id: 's1',
        subtotal: 1000,
        tax: 0,
        discount: 200,
        total: 800,
        paymentMethod: 'Khata (Udhaar)',
        amountTendered: 800,
        changeGiven: 0,
        timestamp: '2026-12-12T10:00:00',
        items: [
          SaleItem(productId: 0, productName: 'goods', quantity: 1, price: 1000),
        ],
        payments: [
          PaymentDetail(method: 'Khata (Udhaar)', amount: 800),
        ],
      );
      expect(sale.corroboratedTotal, 1000);
    });

    test('a sale with no figure at all corroborates 0', () {
      final sale = _sale(id: 's1', total: 0, timestamp: '2026-12-12T10:00:00');
      expect(sale.corroboratedTotal, 0);
    });
  });

  group('linkAmountRefusal (v2.7.195)', () {
    test('links Bablo Rs. 2310 when the stored total reads 0', () {
      expect(linkAmountRefusal(_babloBill(), 2310), isNull);
    });

    test('links when the stored total is intact', () {
      expect(linkAmountRefusal(_babloBill(staleTotal: 2310), 2310), isNull);
    });

    test('links a partial khata share below the bill', () {
      final sale = _sale(
        id: 's1',
        total: 1000,
        timestamp: '2026-12-12T10:00:00',
        payments: [PaymentDetail(method: 'Khata (Udhaar)', amount: 1000)],
      );
      expect(linkAmountRefusal(sale, 600), isNull);
    });

    test('links exactly at the corroborated ceiling', () {
      expect(linkAmountRefusal(_babloBill(), 2310), isNull);
    });

    test('refuses an amount above every corroborating figure', () {
      expect(
        linkAmountRefusal(_babloBill(), 2311),
        'Cannot link Rs. 2311 to a bill of Rs. 2310.',
      );
    });

    test('refuses any amount for a sale with no corroborating figure', () {
      final sale = _sale(id: 's1', total: 0, timestamp: '2026-12-12T10:00:00');
      expect(
        linkAmountRefusal(sale, 100),
        'Cannot link Rs. 100 to a bill of Rs. 0.',
      );
    });

    test('refuses a non-positive amount', () {
      final sale = _babloBill(staleTotal: 2310);
      expect(
        linkAmountRefusal(sale, 0),
        'Nothing to link: the bill amount must be more than Rs. 0.',
      );
      expect(
        linkAmountRefusal(sale, -50),
        'Nothing to link: the bill amount must be more than Rs. 0.',
      );
    });
  });

  group('Sale.isEmptyRead (v2.7.197)', () {
    test('an all-zero read is empty: zero total, no items, no payments', () {
      final sale = _sale(id: 's1', total: 0, timestamp: '2026-12-12T10:00:00');
      expect(sale.isEmptyRead, isTrue);
    });

    test('Bablo bill with a stale zero total is NOT empty (items + payments)', () {
      expect(_babloBill().isEmptyRead, isFalse);
    });

    test('a normal bill is not empty', () {
      expect(_babloBill(staleTotal: 2310).isEmptyRead, isFalse);
    });

    test('a fully discounted bill is not empty: it still has items', () {
      final sale = _sale(
        id: 's1',
        total: 0,
        timestamp: '2026-12-12T10:00:00',
        items: [SaleItem(productId: 1, productName: 'Soap', quantity: 1, price: 100)],
      );
      expect(sale.isEmptyRead, isFalse);
    });

    test('a zero-total sale with payments only is not empty', () {
      final sale = _sale(
        id: 's1',
        total: 0,
        timestamp: '2026-12-12T10:00:00',
        payments: [PaymentDetail(method: 'Cash', amount: 0)],
      );
      expect(sale.isEmptyRead, isFalse);
    });
  });

  group('hasSaleLinkedEntry / linkedSaleEntryKey (v2.7.197)', () {
    test('key-prefix match finds the leg', () {
      final entries = {
        'khata_sale_1797090829616_1797072058256': {'amount': 30},
      };
      expect(hasSaleLinkedEntry(entries, '1797090829616'), isTrue);
      expect(
        linkedSaleEntryKey(entries, '1797090829616'),
        'khata_sale_1797090829616_1797072058256',
      );
    });

    test('method-marker match finds the leg', () {
      final entries = {
        'khata_1797072058256_1': {
          'payment_method': 'Khata Bill #1797090829616',
          'amount': 2310,
        },
      };
      expect(hasSaleLinkedEntry(entries, '1797090829616'), isTrue);
      expect(
        linkedSaleEntryKey(entries, '1797090829616'),
        'khata_1797072058256_1',
      );
    });

    test('no match for another sale', () {
      final entries = {
        'khata_sale_1797090829616_1797072058256': {'amount': 30},
      };
      expect(hasSaleLinkedEntry(entries, '1797090829617'), isFalse);
      expect(linkedSaleEntryKey(entries, '1797090829617'), isNull);
    });

    test('key match is case-insensitive', () {
      final entries = {
        'KHATA_SALE_1797090829616_1': {'amount': 30},
      };
      expect(hasSaleLinkedEntry(entries, '1797090829616'), isTrue);
    });

    test('null, empty and non-map ledgers hold no leg', () {
      expect(hasSaleLinkedEntry(null, 's9'), isFalse);
      expect(hasSaleLinkedEntry({}, 's9'), isFalse);
      expect(hasSaleLinkedEntry('nope', 's9'), isFalse);
      expect(linkedSaleEntryKey(null, 's9'), isNull);
      expect(linkedSaleEntryKey({}, 's9'), isNull);
    });
  });
}
