import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';

void main() {
  testWidgets('header shows the full date with no ellipsis', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectedClosingHeader(
            date: DateTime(2026, 12, 4),
            entryCount: 1,
            hasClosing: true,
            onDelete: () {},
            onEdit: () {},
          ),
        ),
      ),
    );

    final dateFinder = find.text('Closing — 4 Dec 2026');
    expect(dateFinder, findsOneWidget);
    // The no-ellipsis guarantee: the date Text never ellipsizes, so
    // the full date is always visible (the v2.7.53 "202..." clip).
    expect(
      tester.widget<Text>(dateFinder).overflow,
      isNot(TextOverflow.ellipsis),
    );
    expect(find.text('1 Closing Entry Recorded'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.trash), findsOneWidget);
  });

  testWidgets('header without a closing offers Add and states it',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectedClosingHeader(
            date: DateTime(2026, 12, 3),
            entryCount: 0,
            hasClosing: false,
            onDelete: null,
            onEdit: () {},
          ),
        ),
      ),
    );

    expect(find.text('Closing — 3 Dec 2026'), findsOneWidget);
    expect(find.text('No Closing Logged Yet'), findsOneWidget);
    expect(find.text('Add Closing'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.trash), findsNothing);
  });

  testWidgets('header pluralises multiple entries', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectedClosingHeader(
            date: DateTime(2026, 12, 4),
            entryCount: 3,
            hasClosing: true,
            onDelete: () {},
            onEdit: () {},
          ),
        ),
      ),
    );
    expect(find.text('3 Closing Entries Recorded'), findsOneWidget);
  });
}
