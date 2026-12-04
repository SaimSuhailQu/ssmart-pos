import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';

void main() {
  testWidgets('online section renders in/out rows and expected online',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClosingOnlineSection(
            onlineSales: 5310,
            onlineKhataReceived: 1000,
            onlineVendorPayments: 2000,
            onlineExpenses: 700,
            onlineKhataLoans: 350,
            onlineTotalIn: 6310,
            onlineTotalOut: 3050,
            expectedOnline: 3260,
          ),
        ),
      ),
    );

    expect(find.text('ONLINE IN'), findsOneWidget);
    expect(find.text('ONLINE OUT'), findsOneWidget);
    expect(find.text('Online sales'), findsOneWidget);
    expect(find.text('Khata Wasool'), findsOneWidget);
    expect(find.text('Vendor payments'), findsOneWidget);
    expect(find.text('Expenses'), findsOneWidget);
    expect(find.text('Udhaar out'), findsOneWidget);
    expect(find.text('EXPECTED ONLINE'), findsOneWidget);
    expect(find.textContaining('5,310'), findsWidgets);
    expect(find.textContaining('6,310'), findsWidgets);
    expect(find.textContaining('3,050'), findsWidgets);
    expect(find.textContaining('3,260'), findsWidgets);
  });

  testWidgets('online section renders zeros without crashing',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClosingOnlineSection(
            onlineSales: 0,
            onlineKhataReceived: 0,
            onlineVendorPayments: 0,
            onlineExpenses: 0,
            onlineKhataLoans: 0,
            onlineTotalIn: 0,
            onlineTotalOut: 0,
            expectedOnline: 0,
          ),
        ),
      ),
    );

    expect(find.text('ONLINE IN'), findsOneWidget);
    expect(find.text('EXPECTED ONLINE'), findsOneWidget);
    expect(find.textContaining('Rs. 0'), findsWidgets);
  });

  testWidgets('online section groups are divider-separated',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClosingOnlineSection(
            onlineSales: 5310,
            onlineKhataReceived: 1000,
            onlineVendorPayments: 2000,
            onlineExpenses: 700,
            onlineKhataLoans: 350,
            onlineTotalIn: 6310,
            onlineTotalOut: 3050,
            expectedOnline: 3260,
          ),
        ),
      ),
    );

    // One divider above the in/out columns, one above Expected.
    expect(find.byType(Divider), findsNWidgets(2));
  });
}
