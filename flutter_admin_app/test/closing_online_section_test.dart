import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';

void main() {
  testWidgets('online section renders in/out rows, till check, and balance',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClosingOnlineSection(
            onlineSales: 5310,
            extraOnlineSales: 0,
            onlineKhataReceived: 1000,
            onlineVendorPayments: 2000,
            onlineExpenses: 700,
            onlineKhataLoans: 350,
            onlineTotalIn: 6310,
            onlineTotalOut: 3050,
            typedOnlineClosing: 6310,
            expectedTillOnline: 3260,
            openingOnline: 0,
            closingOnlineBalance: 3260,
          ),
        ),
      ),
    );

    expect(find.text('ONLINE IN'), findsOneWidget);
    expect(find.text('ONLINE OUT'), findsOneWidget);
    expect(find.text('Online bills'), findsOneWidget);
    expect(find.text('Unbilled online (closing)'), findsOneWidget);
    expect(find.text('Khata Wasool'), findsOneWidget);
    expect(find.text('Vendor payments'), findsOneWidget);
    expect(find.text('Expenses'), findsOneWidget);
    expect(find.text('Udhaar out'), findsOneWidget);
    expect(find.text('Total in'), findsOneWidget);
    expect(find.text('Total out'), findsOneWidget);
    expect(find.text('TYPED ONLINE'), findsOneWidget);
    expect(find.text('EXPECTED (TODAY)'), findsOneWidget);
    expect(find.text('Opening online'), findsOneWidget);
    expect(find.text('Today net'), findsOneWidget);
    expect(find.text('Closing online balance'), findsOneWidget);
    expect(find.text(onlineColumnsCaption), findsOneWidget);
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
          ),
        ),
      ),
    );

    expect(find.text('ONLINE IN'), findsOneWidget);
    expect(find.text('EXPECTED (TODAY)'), findsOneWidget);
    expect(find.textContaining('Rs. 0'), findsWidgets);
    expect(
      find.text('No online closing typed for this day yet.'),
      findsOneWidget,
    );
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
            typedOnlineClosing: 6310,
            expectedTillOnline: 3260,
            openingOnline: 0,
            closingOnlineBalance: 3260,
          ),
        ),
      ),
    );

    // Three dividers: above the columns, above the till figures,
    // above the balance rows.
    expect(find.byType(Divider), findsNWidgets(3));
  });

  testWidgets('negative online balance shows the negative line',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClosingOnlineSection(
            onlineSales: 0,
            onlineKhataReceived: 0,
            onlineVendorPayments: 2900,
            onlineExpenses: 0,
            onlineKhataLoans: 0,
            onlineTotalIn: 0,
            onlineTotalOut: 2900,
            typedOnlineClosing: 0,
            expectedTillOnline: -2900,
            openingOnline: 2770,
            closingOnlineBalance: -130,
          ),
        ),
      ),
    );

    expect(
      find.text(negativeExpectedCaption(online: true)),
      findsOneWidget,
    );
    expect(find.text('Rs. -130'), findsOneWidget);
  });
}
