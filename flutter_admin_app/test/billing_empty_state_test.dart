import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Billing empty-state honesty (v2.7.86): opening Mobile POS must show
/// a loading indicator while the catalog sync is still landing — never
/// the "No products in catalog." message — and the empty message only
/// once the stream is active with a genuinely empty list. Regression
/// for the 2026-12-06 video: the products collection replayed its
/// pre-sync empty state to every new listener, so the false empty
/// state flashed for ~0.5s on every open, and the detach grace made
/// every reopen re-sync.
class _FakeFirebaseService implements FirebaseService {
  _FakeFirebaseService({List<Product>? cachedProducts})
      : _cachedProducts = cachedProducts;

  final _productsController = StreamController<List<Product>>();
  List<Product>? _cachedProducts;

  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<List<Product>> getProductsStream() => _productsController.stream;

  @override
  Stream<List<CustomerModel>> getCustomersStream() => Stream.value(const []);

  @override
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() =>
      Stream.value(const []);

  @override
  List<Product>? get cachedProducts => _cachedProducts;

  @override
  List<CustomerModel>? get cachedCustomers => null;

  @override
  Stream<ConnectionStatus> get connectionStatusStream =>
      Stream.value(ConnectionStatus.online);

  @override
  DateTime? get lastOnlineAt => null;

  void emitProducts(List<Product> products) =>
      _productsController.add(products);

  Future<void> close() => _productsController.close();
}

Product _product() => Product(
      id: 7,
      name: 'National Mixed Picle 400g',
      barcode: '111',
      price: 300,
      stock: 5,
      category: 'General',
      costPrice: 200,
    );

Future<void> _pumpCheckout(
    WidgetTester tester, _FakeFirebaseService fake) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Provider<FirebaseService>.value(
        value: fake,
        child: const MobileCheckoutScreen(),
      ),
    ),
  );
  // One frame only: the products stream never emits in the loading
  // case, so pumpAndSettle would time out.
  await tester.pump();
}

Finder get _searchField => find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          w.decoration?.hintText ==
              'Search products by name or barcode...',
    );

void main() {
  group('Billing empty state (v2.7.86)', () {
    testWidgets('waiting for the first sync shows loading, never the empty state',
        (tester) async {
      final fake = _FakeFirebaseService();
      await _pumpCheckout(tester, fake);
      expect(find.text('Loading product catalog...'), findsOneWidget);
      expect(find.text('No products in catalog.'), findsNothing);
      await fake.close();
    });

    testWidgets('active with an empty list shows the empty state',
        (tester) async {
      final fake = _FakeFirebaseService();
      await _pumpCheckout(tester, fake);
      fake.emitProducts([]);
      await tester.pump();
      expect(find.text('No products in catalog.'), findsOneWidget);
      expect(find.text('Loading product catalog...'), findsNothing);
      await fake.close();
    });

    testWidgets('active with products shows the grid, not the empty state',
        (tester) async {
      final fake = _FakeFirebaseService();
      await _pumpCheckout(tester, fake);
      fake.emitProducts([_product()]);
      await tester.pump();
      expect(find.text('National Mixed Picle 400g'), findsOneWidget);
      expect(find.text('No products in catalog.'), findsNothing);
      expect(find.text('Loading product catalog...'), findsNothing);
      await fake.close();
    });

    testWidgets('warm cache renders the grid at once, no loading flash',
        (tester) async {
      final fake = _FakeFirebaseService(cachedProducts: [_product()]);
      await _pumpCheckout(tester, fake);
      expect(find.text('National Mixed Picle 400g'), findsOneWidget);
      expect(find.text('Loading product catalog...'), findsNothing);
      expect(find.text('No products in catalog.'), findsNothing);
      await fake.close();
    });

    testWidgets('search with no match names the search, only once loaded',
        (tester) async {
      final fake = _FakeFirebaseService();
      await _pumpCheckout(tester, fake);
      fake.emitProducts([_product()]);
      await tester.pump();
      expect(_searchField, findsOneWidget);
      await tester.enterText(_searchField, 'zzz-no-match');
      // POS search debounces 150ms (v2.7.231).
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('No products match'), findsOneWidget);
      expect(find.text('No products in catalog.'), findsNothing);
      await fake.close();
    });
  });
}
