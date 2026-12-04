import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/closing_anomalies.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';

/// The warnings render in the Daily Closing dialog, above Save, for
/// each trigger case — and Save stays enabled: warnings never block.
/// Inputs are passed directly, so no Firebase is involved.

ClosingAnomalyInputs _inputs({
  List<Sale> sales = const [],
  Map<int, double> costPrices = const {},
  List<KhataCashEntry> khata = const [],
  Set<String> known = const {},
}) =>
    ClosingAnomalyInputs(
      sales: sales,
      costPrices: costPrices,
      khataEntries: khata,
      knownCustomerIds: known,
    );

Sale _sale({
  required String id,
  required double subtotal,
  required double discount,
  required double total,
  List<SaleItem>? items,
}) =>
    Sale(
      id: id,
      subtotal: subtotal,
      tax: 0,
      discount: discount,
      total: total,
      paymentMethod: 'Cash',
      amountTendered: total,
      changeGiven: 0,
      timestamp: '2026-12-04T10:00:00.000',
      items: items,
    );

Future<void> _pumpDialog(
  WidgetTester tester,
  ClosingAnomalyInputs inputs,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ManualClosingDialog(
          initialDate: DateTime(2026, 12, 4),
          anomalyInputs: inputs,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('below-cost warning renders with figures', (tester) async {
    await _pumpDialog(
      tester,
      _inputs(
        sales: [
          _sale(
            id: '1',
            subtotal: 1000,
            discount: 0,
            total: 800,
            items: [
              SaleItem(
                productId: 1,
                productName: 'Sugar',
                quantity: 2,
                price: 500,
              ),
            ],
          ),
        ],
        costPrices: {1: 600},
      ),
    );
    expect(find.text('Check before saving — 1 thing looks unusual'),
        findsOneWidget);
    expect(find.text('A bill sold below cost'), findsOneWidget);
    expect(find.textContaining('Bill #1'), findsOneWidget);
    expect(
      find.text('Warnings only — nothing is blocked and no figure is changed.'),
      findsOneWidget,
    );
    // Save is still enabled: warnings never block.
    final save = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Save Daily Closing Sale'),
    );
    expect(save.onPressed, isNotNull);
  });

  testWidgets('discount and unverified-khata warnings render together',
      (tester) async {
    await _pumpDialog(
      tester,
      _inputs(
        sales: [
          _sale(id: '1', subtotal: 1000, discount: 300, total: 700),
        ],
        khata: [
          const KhataCashEntry(
            customerId: '999',
            key: 'k1',
            type: 'LOAN',
            amount: 500,
            paymentMethod: 'Cash',
            timestamp: '2026-12-04T11:00:00.000',
          ),
        ],
      ),
    );
    expect(find.text('Check before saving — 3 things look unusual'),
        findsOneWidget);
    expect(find.text('A bill has a big discount'), findsOneWidget);
    expect(find.text('Discounts are high today'), findsOneWidget);
    expect(find.text('A khata entry has no customer record'),
        findsOneWidget);
  });

  testWidgets('a clean day shows no warnings section', (tester) async {
    await _pumpDialog(
      tester,
      _inputs(
        sales: [_sale(id: '1', subtotal: 500, discount: 0, total: 500)],
      ),
    );
    expect(find.textContaining('Check before saving'), findsNothing);
    expect(find.text('Save Daily Closing Sale'), findsOneWidget);
  });

  testWidgets('no inputs means no warnings until the load lands',
      (tester) async {
    // Without inputs the dialog would load from FirebaseService; in
    // this test there is no provider, so it must still build without
    // crashing and show no warnings. The load path fails open.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ManualClosingDialog(initialDate: DateTime(2026, 12, 4)),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Save Daily Closing Sale'), findsOneWidget);
    expect(find.textContaining('Check before saving'), findsNothing);
  });
}
