import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/features/customers/screens/customers_khata_screen.dart';
import 'package:ssmart_pos_admin/features/vendors/screens/vendors_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// The real screens read only FirebaseService from Provider, and the
/// real service cannot be constructed in a test (its constructor
/// attaches live Realtime Database listeners). This fake implements
/// the service surface and answers the handful of streams/getters
/// the two screens actually subscribe to; every other member falls
/// through to noSuchMethod and is never called by these screens.
class _FakeFirebaseService implements FirebaseService {
  List<PurchaseOrderModel> purchaseOrders = [];
  List<VendorModel> vendors = [];
  List<CustomerModel> customers = [];

  // Outbox surface the screens subscribe to since v2.7.183: the
  // khata/vendors screens listen to the version notifier and read
  // the pending list while building. Empty here — these scroll tests
  // cover layout, not pending rows.
  @override
  final ValueNotifier<int> outboxVersion = ValueNotifier<int>(0);

  @override
  List<PendingWrite> get pendingOutbox => const [];

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  List<PurchaseOrderModel>? get cachedPurchaseOrders => purchaseOrders;

  @override
  List<VendorModel>? get cachedVendors => vendors;

  @override
  List<CustomerModel>? get cachedCustomers => customers;

  @override
  List<Product>? get cachedProducts => const [];

  @override
  Stream<List<PurchaseOrderModel>> getPurchaseOrdersStream() =>
      Stream.value(purchaseOrders);

  @override
  Stream<List<VendorModel>> getVendorsStream() => Stream.value(vendors);

  @override
  Stream<List<CustomerModel>> getCustomersStream() =>
      Stream.value(customers);

  @override
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() =>
      Stream.value(const []);

  @override
  Stream<List<Product>> getProductsStream() => Stream.value(const []);

  @override
  Stream<List<KhataCashEntry>> getAllKhataEntriesStream() =>
      Stream.value(const []);
}

PurchaseOrderModel _po(int i) {
  return PurchaseOrderModel(
    id: i,
    vendorId: 1,
    vendorName: 'PO Vendor $i',
    contactPerson: '',
    phone: '0300000000',
    email: '',
    notes: '',
    status: 'Pending',
    totalCost: 1000,
    paidAmount: 200,
    paymentStatus: 'Partial',
    timestamp: '2026-12-03T10:00:00',
    items: const [],
    payments: [
      {
        'id': i,
        'amount': 200,
        'payment_method': 'Cash',
        'timestamp': '2026-12-03T10:00:00',
        'notes': 'Installment $i',
      },
    ],
    orderEntries: [
      {
        'id': 100 + i,
        'amount': 100,
        'timestamp': '2026-12-03T10:00:00',
        'notes': 'Delivery $i',
      },
    ],
  );
}

VendorModel _vendor(int i) => VendorModel(
      id: i,
      name: 'Dir Vendor $i',
      contact: '0300000000',
      category: 'General',
    );

CustomerModel _customer(int i) => CustomerModel(
      id: '$i',
      name: 'Khata Customer $i',
      phone: '0300000000',
      email: '',
      points: 0,
      balance: 100,
    );

_FakeFirebaseService _fake() {
  final fake = _FakeFirebaseService();
  fake.purchaseOrders = [for (var i = 0; i < 30; i++) _po(i)];
  fake.vendors = [for (var i = 0; i < 25; i++) _vendor(i)];
  fake.customers = [for (var i = 0; i < 25; i++) _customer(i)];
  return fake;
}

Future<void> _pumpVendors(WidgetTester tester, _FakeFirebaseService fake) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Provider<FirebaseService>.value(
          value: fake,
          child: const VendorsScreen(),
        ),
      ),
    ),
  );
}

Future<void> _pumpKhata(WidgetTester tester, _FakeFirebaseService fake) {
  return tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Provider<FirebaseService>.value(
          value: fake,
          child: const CustomersKhataScreen(),
        ),
      ),
    ),
  );
}

/// Let entrance animations finish without pumpAndSettle (which would
/// also wait out any repeating shimmer the loading states own).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Drag the active scrollable down until [row] is built, then settle.
/// Sliver lists build rows lazily, so the target row does not exist
/// until the list scrolls near it (ensureVisible/scrollUntilVisible
/// both fail here: the former needs the row built, the latter needs
/// a unique Scrollable, and keep-alive mounts one CustomScrollView
/// per visited tab plus the chips/PageView scrollables).
/// The active tab is the last-built CustomScrollView in tree order.
Future<void> _scrollToRow(WidgetTester tester, Finder row) async {
  for (var i = 0; i < 40 && row.evaluate().isEmpty; i++) {
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -500),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(row, findsOneWidget);
}

/// After scrolling, a header must no longer be visible in the
/// viewport: either still mounted with its top above the viewport,
/// or unmounted by the sliver cache because it scrolled far away.
/// Takes only plain/descendant finders: evaluating a chained
/// .first/.at finder with no matches THROWS on iteration (elementAt)
/// instead of returning empty, so those must never be checked here.
void _expectScrolledAway(WidgetTester tester, Finder finder) {
  for (final element in finder.evaluate()) {
    final box = element.renderObject! as RenderBox;
    expect(box.localToGlobal(Offset.zero).dy, lessThan(0));
  }
}

double _top(WidgetTester tester, Finder finder) =>
    tester.getRect(finder).top;

double _topOf(Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero).dy;
}

void main() {
  group('vendor tabs scroll as one', () {
    testWidgets('PO tab: KPI card, search and chips scroll away with the rows',
        (tester) async {
      await _pumpVendors(tester, _fake());
      await _settle(tester);

      final kpi = find.text('TOTAL VENDOR PAYABLE DUE');
      expect(kpi, findsOneWidget);
      expect(_top(tester, kpi), greaterThanOrEqualTo(0));

      // Reaching the last row must push the whole header off-screen:
      // header and list share one scrollable.
      await _scrollToRow(tester, find.textContaining('PO Vendor 29'));
      await _settle(tester);
      _expectScrolledAway(tester, kpi);
      _expectScrolledAway(
        tester,
        find.descendant(
          of: find.byType(CustomScrollView).last,
          matching: find.byType(TextField),
        ),
      );
    });

    testWidgets('Directory tab: search and chips scroll away with the rows',
        (tester) async {
      await _pumpVendors(tester, _fake());
      await _settle(tester);
      await tester.tap(find.text('Vendors Directory'));
      // Settle twice: the tab switch builds the second tab lazily,
      // and asserting on it before it exists turns a plain failure
      // into an IndexError inside the matcher.
      await _settle(tester);
      await _settle(tester);

      // Plain finders evaluated to lists only: chained .at() finders
      // throw (instead of returning empty) when the tab has not
      // built yet, which hides the real failure. Note finders skip
      // offstage widgets, and TabBarView keeps the other tabs
      // offstage — so the search is found by its hint text on the
      // current page, never by counting both tabs' fields.
      final search = find.widgetWithText(
        TextField,
        'Search vendors by name, phone, category...',
      );
      expect(search, findsOneWidget);
      final chips = find.text('ALL').evaluate().toList();
      expect(chips, hasLength(1));
      expect(_top(tester, search), greaterThanOrEqualTo(0));
      expect(_topOf(chips.single), greaterThanOrEqualTo(0));

      await _scrollToRow(tester, find.textContaining('Dir Vendor 24'));
      await _settle(tester);
      // The 'ALL' chip label: the PO tab renders 'All (30)', so the
      // bare 'ALL' text is unique to the Directory chips row.
      _expectScrolledAway(tester, find.text('ALL'));
      _expectScrolledAway(
        tester,
        find.descendant(
          of: find.byType(CustomScrollView).last,
          matching: find.byType(TextField),
        ),
      );
    });

    testWidgets('Payment Ledger tab: KPI card scrolls away with the rows',
        (tester) async {
      await _pumpVendors(tester, _fake());
      await _settle(tester);
      await tester.tap(find.text('Payment Ledger'));
      await _settle(tester);

      final kpi = find.text('Total Vendor Payments Disbursed');
      expect(kpi, findsOneWidget);
      expect(_top(tester, kpi), greaterThanOrEqualTo(0));

      await _scrollToRow(tester, find.textContaining('Installment 29'));
      await _settle(tester);
      _expectScrolledAway(tester, kpi);
    });

    testWidgets('Order Entries tab: KPI card scrolls away with the rows',
        (tester) async {
      await _pumpVendors(tester, _fake());
      await _settle(tester);
      await tester.tap(find.text('Order Entries'));
      await _settle(tester);

      final kpi = find.text('Total Stock Deliveries Invoiced');
      expect(kpi, findsOneWidget);
      expect(_top(tester, kpi), greaterThanOrEqualTo(0));

      await _scrollToRow(tester, find.textContaining('Delivery 29'));
      await _settle(tester);
      _expectScrolledAway(tester, kpi);
    });

    testWidgets('exactly one vertical scrollable per tab', (tester) async {
      await _pumpVendors(tester, _fake());
      await _settle(tester);
      // The visible tab owns one CustomScrollView; the PO list is a
      // sliver, not a nested ListView.
      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.byType(ListView), findsNothing);
    });
  });

  group('khata screen scrolls as one', () {
    testWidgets('total card and search scroll away with the list',
        (tester) async {
      await _pumpKhata(tester, _fake());
      await _settle(tester);

      final total = find.text('TOTAL UDHAAR (LOAN)');
      final search = find.byType(CupertinoSearchTextField);
      expect(total, findsOneWidget);
      expect(search, findsOneWidget);
      expect(_top(tester, total), greaterThanOrEqualTo(0));
      expect(_top(tester, search), greaterThanOrEqualTo(0));

      await _scrollToRow(tester, find.textContaining('Khata Customer 24'));
      await _settle(tester);
      _expectScrolledAway(tester, total);
      _expectScrolledAway(tester, search);
      expect(find.byType(SliverPersistentHeader), findsNothing);
    });
  });
}
