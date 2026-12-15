import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/features/vendors/widgets/vendor_po_details_sheet.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// The Record Payment dialog reads the closings stream for the
/// post-closing payout guardrail (v2.7.44). The real service cannot
/// be constructed in a test, so this fake answers that one stream
/// with no closings; every other member falls through to
/// noSuchMethod and is never called by this sheet.
class _FakeFirebaseService implements FirebaseService {
  // Outbox surface the sheet subscribes to since v2.7.183: it
  // listens to the version notifier and reads the pending list
  // while building. Empty here — these scroll tests cover layout,
  // not pending rows.
  @override
  final ValueNotifier<int> outboxVersion = ValueNotifier<int>(0);

  @override
  List<PendingWrite> get pendingOutbox => const [];

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<DailyClosingModel>> getDailyClosingsStream() =>
      Stream.value(const []);

  @override
  Stream<List<Product>> getProductsStream() =>
      Stream.value(const <Product>[]);

  @override
  List<Product>? get cachedProducts => const <Product>[];
}

PurchaseOrderModel _po({
  int entryCount = 3,
  String vendorName = 'Coca Cola Falak Naz Bahi',
  double totalCost = 1000,
  double paidAmount = 400,
  String entryNotes = 'Bill / delivery',
  String status = 'Received',
}) {
  return PurchaseOrderModel(
    id: 5,
    vendorId: 34,
    vendorName: vendorName,
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: status,
    totalCost: totalCost,
    paidAmount: paidAmount,
    paymentStatus: 'Partial',
    timestamp: '2026-12-03T10:00:00',
    items: const [],
    payments: [
      {
        'id': 1,
        'amount': 400,
        'payment_method': 'Cash',
        'timestamp': '2026-12-03T10:00:00',
        'notes': '',
      },
    ],
    orderEntries: [
      for (var i = 0; i < entryCount; i++)
        {
          'id': 100 + i,
          'amount': 100,
          'timestamp': '2026-12-03T10:00:00',
          'notes': entryNotes,
        },
    ],
  );
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  double keyboardHeight = 0,
  int entryCount = 3,
  PurchaseOrderModel? po,
  double width = 400,
}) {
  return tester.pumpWidget(
    // The provider wraps MaterialApp, not the home scaffold: the
    // sheet's cost-guard section reads FirebaseService in initState,
    // and a provider inside `home:` would still be an ancestor here
    // — but wrapping outside matches the bottom-sheet route group
    // below and the production tree in main.dart, so the sheet
    // always sees the service at pump time.
    Provider<FirebaseService>.value(
      value: _FakeFirebaseService(),
      child: MaterialApp(
        // Scaffold supplies the Material ancestor the sheet's ink
        // buttons need (in production the bottom-sheet route does).
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 800),
              viewInsets: EdgeInsets.only(bottom: keyboardHeight),
            ),
            // SizedBox pins the layout width: MediaQuery size alone
            // does not constrain the sheet, and the overflow tests
            // below need a genuinely narrow card.
            child: SizedBox(
              width: width,
              child: VendorPODetailsSheet(
                po: po ?? _po(entryCount: entryCount),
                onEdit: ({bool passwordGated = false}) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('VendorPODetailsSheet scrolling', () {
    testWidgets('the whole sheet is one scrollable list, no nested scroller',
        (tester) async {
      await _pumpSheet(tester, entryCount: 30);

      expect(find.byType(ListView), findsOneWidget);
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(find.byType(CustomScrollView), findsNothing);

      // The single list actually scrolls.
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump();
    });

    testWidgets('bottom padding grows with the keyboard so content stays reachable',
        (tester) async {
      await _pumpSheet(tester, keyboardHeight: 0);
      final noKeyboardPadding = tester
          .widget<ListView>(find.byType(ListView))
          .padding!
          .resolve(TextDirection.ltr);
      expect(noKeyboardPadding.bottom, 16);

      await _pumpSheet(tester, keyboardHeight: 300);
      await tester.pump();
      final keyboardPadding = tester
          .widget<ListView>(find.byType(ListView))
          .padding!
          .resolve(TextDirection.ltr);
      expect(keyboardPadding.bottom, 316);
    });

    testWidgets('dragging dismisses the keyboard on every vendor scroller',
        (tester) async {
      await _pumpSheet(tester, keyboardHeight: 300);
      final list = tester.widget<ListView>(find.byType(ListView));
      expect(
        list.keyboardDismissBehavior,
        ScrollViewKeyboardDismissBehavior.onDrag,
      );
    });
  });

  group('VendorPODetailsSheet via the real bottom-sheet route', () {
    Future<void> pumpOpener(WidgetTester tester) async {
      // The provider wraps MaterialApp, not the home scaffold: the
      // bottom-sheet route is a sibling of the home route under the
      // Navigator, so a provider inside `home:` is invisible to it.
      await tester.pumpWidget(
        Provider<FirebaseService>.value(
          value: _FakeFirebaseService(),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () {
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => VendorPODetailsSheet(
                          po: _po(entryCount: 30),
                          onEdit: ({bool passwordGated = false}) {},
                        ),
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();
    }

    testWidgets('the sheet scrolls end to end through the route',
        (tester) async {
      await pumpOpener(tester);
      expect(find.byType(ListView), findsOneWidget);

      // The last entry starts off screen; dragging the list brings
      // it into view — the exact gesture the shopkeeper uses.
      final lastEntry = find.text('Bill / delivery').last;
      await tester.ensureVisible(lastEntry);
      await tester.pumpAndSettle();
      final rect = tester.getRect(lastEntry);
      expect(rect.top, lessThan(600));
      expect(rect.top, greaterThanOrEqualTo(0));
    });

    testWidgets('Record Payment Save button is reachable by scrolling',
        (tester) async {
      await pumpOpener(tester);
      await tester.tap(find.byTooltip('Record Payment'));
      await tester.pumpAndSettle();

      // The dialog scrolls, and dragging dismisses the keyboard.
      final scroller = find.byType(SingleChildScrollView);
      expect(scroller, findsOneWidget);
      expect(
        tester.widget<SingleChildScrollView>(scroller).keyboardDismissBehavior,
        ScrollViewKeyboardDismissBehavior.onDrag,
      );

      // Dragging the dialog actually moves its content…
      final before = tester.getRect(find.text('Save Payment'));
      await tester.drag(scroller, const Offset(0, -300));
      await tester.pump();
      final afterDrag = tester.getRect(find.text('Save Payment'));
      expect(afterDrag.top, lessThan(before.top));

      // …and the Save button scrolls into view and can be tapped.
      await tester.ensureVisible(find.text('Save Payment'));
      await tester.pumpAndSettle();
      final saveRect = tester.getRect(find.text('Save Payment'));
      expect(saveRect.top, greaterThanOrEqualTo(0));
      expect(saveRect.bottom, lessThanOrEqualTo(600));
    });
  });

  // v2.7.203 card refinement: the delivery state was labelled
  // "Status" inside the money card, reading as payment pending on
  // a cleared account; long invoice titles crowded the amount;
  // the export icon was white on near-white.
  group('VendorPODetailsSheet card refinement (v2.7.203)', () {
    testWidgets('delivery state is labelled Delivery, not Status',
        (tester) async {
      await _pumpSheet(tester, po: _po(status: 'Pending'));

      expect(find.text('Delivery'), findsOneWidget);
      expect(find.text('Delivery Status'), findsOneWidget);
      expect(find.text('Status'), findsNothing);
      expect(find.text('Order Status'), findsNothing);
      // The value itself is unchanged.
      expect(find.text('Pending'), findsWidgets);
    });

    testWidgets('export icon is dark on its near-white button',
        (tester) async {
      await _pumpSheet(tester);

      final exportButton = find.byTooltip(
          'Export Account PDF & Share (WhatsApp, Email…)');
      expect(exportButton, findsOneWidget);
      final icon = tester.widget<Icon>(
        find.descendant(of: exportButton, matching: find.byType(Icon)),
      );
      expect(icon.color, Colors.black);
    });

    testWidgets(
        'long names, titles and large amounts do not overflow a narrow sheet',
        (tester) async {
      await _pumpSheet(
        tester,
        width: 320,
        po: _po(
          vendorName: 'Hafiz Bilal Sahab Wholesale General Store Havelian',
          totalCost: 172470,
          paidAmount: 156210,
          entryNotes:
              'Purchase order delivery / bill for the full month of December',
          status: 'Pending',
        ),
      );
      // Scroll the whole sheet so every card lays out.
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pump();

      expect(tester.takeException(), isNull);
    });
  });
}
