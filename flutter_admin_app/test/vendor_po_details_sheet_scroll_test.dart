import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/vendors/widgets/vendor_po_details_sheet.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

PurchaseOrderModel _po({int entryCount = 3}) {
  return PurchaseOrderModel(
    id: 5,
    vendorId: 34,
    vendorName: 'Coca Cola Falak Naz Bahi',
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'Received',
    totalCost: 1000,
    paidAmount: 400,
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
          'notes': 'Bill / delivery',
        },
    ],
  );
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  double keyboardHeight = 0,
  int entryCount = 3,
}) {
  return tester.pumpWidget(
    MaterialApp(
      // Scaffold supplies the Material ancestor the sheet's ink
      // buttons need (in production the bottom-sheet route does).
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            viewInsets: EdgeInsets.only(bottom: keyboardHeight),
          ),
          child: VendorPODetailsSheet(
            po: _po(entryCount: entryCount),
            onEdit: ({bool passwordGated = false}) {},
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
  });
}
