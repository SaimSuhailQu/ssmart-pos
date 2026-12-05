import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/day_udhaar_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

Sale _sale({
  required String id,
  required double total,
  required String timestamp,
  String? customerId,
  String? customerName,
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: 'Khata (Udhaar)',
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerId: customerId,
    customerName: customerName,
  );
}

void main() {
  testWidgets('DayUdhaarView renders rows summing to the header total',
      (tester) async {
    final breakdown = dayUdhaarBreakdown(
      day: DateTime(2026, 12, 3),
      sales: [
        _sale(
          id: 'a',
          total: 5000,
          timestamp: '2026-12-03T10:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        ),
        _sale(
          id: 'b',
          total: 3000,
          timestamp: '2026-12-03T11:00:00',
          customerId: 'c2',
          customerName: 'Falak Naz',
        ),
        _sale(
          id: 'c',
          total: 1750,
          timestamp: '2026-12-03T12:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        ),
      ],
      khata: [
        KhataCashEntry(
          customerId: 'c1',
          key: 'k-a',
          type: 'LOAN',
          amount: 5000,
          paymentMethod: 'Cash',
          timestamp: '2026-12-03T10:05:00',
          saleId: 'a',
        ),
        KhataCashEntry(
          customerId: 'c2',
          key: 'plain-key',
          type: 'LOAN',
          amount: 3000,
          paymentMethod: 'Khata (Udhaar)',
          timestamp: '2026-12-03T11:05:00',
        ),
        // Direct money loan: must not render anywhere.
        KhataCashEntry(
          customerId: 'c1',
          key: 'loan-c',
          type: 'LOAN',
          amount: 1750,
          paymentMethod: 'Credit / Loan',
          timestamp: '2026-12-03T12:05:00',
        ),
      ],
    );
    expect(breakdown.total, 9750);

    await tester.pumpWidget(
      MaterialApp(
        home: DayUdhaarView(
          day: DateTime(2026, 12, 3),
          breakdown: breakdown,
          customerNames: const {'c1': 'Jamshed Mamu', 'c2': 'Falak Naz'},
        ),
      ),
    );

    // Header total, whole rupees, no decimals.
    expect(find.text('Rs. 9,750'), findsOneWidget);
    expect(find.text('Goods sold on credit · 3 entries'), findsOneWidget);
    // Names resolve; the loan customer never appears as a row.
    expect(find.text('Jamshed Mamu'), findsWidgets);
    expect(find.text('Falak Naz'), findsOneWidget);
    expect(find.text('Rs. 5,000'), findsOneWidget);
    expect(find.text('Rs. 3,000'), findsOneWidget);
    expect(find.text('Rs. 1,750'), findsOneWidget);
    expect(find.textContaining('POS bill'), findsOneWidget);
    expect(find.textContaining('Bill, no khata entry'), findsOneWidget);
    expect(
      find.text(
        'Direct money loans are not included — this is goods sold on '
        'credit only. Each entry counts once.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('DayUdhaarView empty day shows the empty state',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: DayUdhaarView(
          day: DateTime(2026, 12, 4),
          breakdown: DayUdhaarBreakdown(
            day: DateTime(2026, 12, 4),
            entries: const [],
          ),
        ),
      ),
    );
    expect(find.text('No udhaar recorded this day.'), findsOneWidget);
  });
}
