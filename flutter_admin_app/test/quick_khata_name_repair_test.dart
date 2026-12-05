import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Quick-khata name repair (v2.7.77): names added for quick-khata
/// customers vanished from the bill picker and the Khata page after a
/// bill. Chain, proven 2026-12-05: the checkout picker listed the
/// RAW customers stream, so a stray nameless customers/<quickKey>
/// record rendered as "Customer"; picking it stamped
/// quick_name 'Customer' onto the new ledger entry; the Khata page
/// names a ledger from its newest entry, so "Ramzan" flipped back
/// to "Customer". Fixes: the picker shows merged rows, the fallback
/// is never stamped, and the ledger derivation ignores it.

Map<String, dynamic> _entry({
  required String timestamp,
  String? quickName,
}) {
  return {
    'timestamp': timestamp,
    if (quickName != null) 'quick_name': quickName,
  };
}

void main() {
  group('QuickKhata.isUsableQuickName', () {
    test('a real typed name is usable', () {
      expect(QuickKhata.isUsableQuickName('Ramzan'), isTrue);
    });

    test('the fromJson fallback is never usable', () {
      expect(QuickKhata.isUsableQuickName('Customer'), isFalse);
    });

    test('empty and null are never usable', () {
      expect(QuickKhata.isUsableQuickName(''), isFalse);
      expect(QuickKhata.isUsableQuickName(null), isFalse);
    });
  });

  group('QuickKhata.displayNameFromEntries', () {
    test('a poisoned newest entry repairs to the older real name', () {
      // Ramzan's ledger, exactly as poisoned on device: older real
      // entries, newest entry stamped 'Customer' by the stray-row bill.
      final entries = [
        _entry(timestamp: '2026-12-03T11:23:00', quickName: 'Ramzan'),
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Customer'),
      ];
      expect(
        QuickKhata.displayNameFromEntries(entries),
        'Ramzan',
      );
    });

    test('a poisoned entry does not advance newest past an older real name', () {
      final entries = [
        _entry(timestamp: '2026-12-03T11:23:00', quickName: 'Ramzan'),
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Customer'),
        _entry(timestamp: '2026-12-04T10:00:00', quickName: 'Sahib Khan'),
      ];
      expect(
        QuickKhata.displayNameFromEntries(entries),
        'Sahib Khan',
      );
    });

    test('newest usable name still wins over older real names', () {
      final entries = [
        _entry(timestamp: '2026-12-03T11:23:00', quickName: 'Ramzan'),
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Babu Rao'),
      ];
      expect(
        QuickKhata.displayNameFromEntries(entries),
        'Babu Rao',
      );
    });

    test('all-fallback entries yield no name (caller falls back, invents nothing)', () {
      final entries = [
        _entry(timestamp: '2026-12-03T11:23:00', quickName: 'Customer'),
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Customer'),
      ];
      expect(QuickKhata.displayNameFromEntries(entries), '');
    });

    test('entries with no quick_name yield no name', () {
      final entries = [
        _entry(timestamp: '2026-12-03T11:23:00'),
        _entry(timestamp: '2026-12-05T15:21:00'),
      ];
      expect(QuickKhata.displayNameFromEntries(entries), '');
    });

    test('timestamp ties keep the later-iterated entry winning', () {
      final entries = [
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Ramzan'),
        _entry(timestamp: '2026-12-05T15:21:00', quickName: 'Babu Rao'),
      ];
      expect(
        QuickKhata.displayNameFromEntries(entries),
        'Babu Rao',
      );
    });
  });

  group('khataSaleEntryJson fallback guard', () {
    const quickKey = 'quick_0123456789abcdef';

    Map<String, dynamic> jsonFor(String? name) {
      return FirebaseService.khataSaleEntryJson(
        entryKey: 'khata_sale_s1_1',
        saleId: 's1',
        customerId: quickKey,
        amount: 300,
        notes: 'Mobile POS Checkout',
        timestamp: '2026-12-05T12:00:00',
        createdAt: '2026-12-05T13:00:00.000',
        customerName: name,
      );
    }

    test("name 'Customer' writes no quick_name", () {
      final json = jsonFor('Customer');
      expect(json['quick'], isTrue);
      expect(json.containsKey('quick_name'), isFalse);
    });

    test('null and empty names write no quick_name', () {
      expect(jsonFor(null).containsKey('quick_name'), isFalse);
      expect(jsonFor('').containsKey('quick_name'), isFalse);
    });

    test('a real name is still stamped', () {
      expect(jsonFor('Ramzan')['quick_name'], 'Ramzan');
    });
  });

  group('checkout customer picker (merged rows)', () {
    testWidgets('quick ledger shows by its real name; stray row hidden',
        (tester) async {
      _setTallSurface(tester);
      await _pumpCheckout(tester);

      await tester.tap(find.text('National Mixed Picle 400g'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Checkout'));
      await tester.pumpAndSettle();
      expect(find.text('Complete Payment & Checkout'), findsOneWidget);

      await tester.tap(_methodChip('Khata (Udhaar)'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Select Khata'));
      await tester.pumpAndSettle();
      expect(find.text('Select Customer for Khata Bill'), findsOneWidget);

      // The ledger row, under its real name and ledger balance —
      // not the stray's 999, and no second "Customer" row.
      expect(find.text('Ramzan'), findsOneWidget);
      expect(find.text('Customer'), findsNothing);
      expect(find.textContaining('Udhaar: Rs. 640'), findsOneWidget);

      // Search still works over the merged rows.
      await tester.enterText(_pickerSearchField, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No customer matches "zzz".'), findsOneWidget);
      await tester.enterText(_pickerSearchField, 'ramzan');
      await tester.pumpAndSettle();
      expect(find.text('Ramzan'), findsOneWidget);

      // Picking the row carries the ledger's display name and quick
      // key into the sale: the sheet labels it a quick khata.
      await tester.tap(find.text('Ramzan'));
      await tester.pumpAndSettle();
      expect(find.text('Ramzan • Quick khata'), findsOneWidget);
    });
  });
}

Finder _methodChip(String label) {
  return find.byWidgetPredicate(
    (w) =>
        w is ChoiceChip &&
        w.label is Text &&
        (w.label as Text).data == label,
  );
}

Finder get _pickerSearchField => find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          w.decoration?.hintText == 'Search by name or phone…',
    );

void _setTallSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 1920);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _FakeFirebaseService implements FirebaseService {
  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<Product>> getProductsStream() => Stream.value([
        Product(
          id: 7,
          name: 'National Mixed Picle 400g',
          barcode: '111',
          price: 300,
          stock: 5,
          category: 'General',
          costPrice: 200,
        ),
      ]);

  @override
  Stream<List<CustomerModel>> getCustomersStream() => Stream.value([
        // Stray nameless record sharing Ramzan's quick key: the row
        // the picker used to offer as "Customer".
        CustomerModel(
          id: _ramzanKey,
          key: _ramzanKey,
          name: 'Customer',
          phone: '',
          email: '',
          points: 0,
          balance: 999,
        ),
      ]);

  @override
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() =>
      Stream.value([
        const QuickKhataLedger(
          key: _ramzanKey,
          displayName: 'Ramzan',
          balance: 640,
          entryCount: 2,
          lastTimestamp: '2026-12-05T15:21:00',
        ),
      ]);

  @override
  List<Product>? get cachedProducts => null;

  @override
  List<CustomerModel>? get cachedCustomers => null;

  @override
  Stream<ConnectionStatus> get connectionStatusStream =>
      Stream.value(ConnectionStatus.online);

  @override
  DateTime? get lastOnlineAt => null;
}

const _ramzanKey = 'quick_0123456789abcdef';

Future<void> _pumpCheckout(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Provider<FirebaseService>.value(
        value: _FakeFirebaseService(),
        child: const MobileCheckoutScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
