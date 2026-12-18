import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_client.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/frosted_surface.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/utils/receipt_printer_helper.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/core/widgets/app_loading_indicator.dart';
import 'package:ssmart_pos_admin/core/widgets/barcode_scanner_sheet.dart';
import 'package:ssmart_pos_admin/core/widgets/glass_card.dart';
import 'package:ssmart_pos_admin/core/widgets/offline_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/sync_health_strip.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/items_to_bring_screen.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

class CartItemModel {
  final int? productId;
  final String name;
  final String barcode;
  final double price;
  int quantity;

  /// Catalog stock seen when the item was added (0 = unknown / custom
  /// item with no stock limit). Used by the cart sheet's + button so a
  /// quantity can never be raised above the stock on hand from the
  /// cart alone; the service transaction still clamps at 0 as backstop.
  final int availableStock;

  CartItemModel({
    this.productId,
    required this.name,
    required this.barcode,
    required this.price,
    this.quantity = 1,
    this.availableStock = 0,
  });

  double get total => price * quantity;
}

class MobileCheckoutScreen extends StatefulWidget {
  const MobileCheckoutScreen({super.key});

  @override
  State<MobileCheckoutScreen> createState() => _MobileCheckoutScreenState();
}

class _MobileCheckoutScreenState extends State<MobileCheckoutScreen> {
  final List<CartItemModel> _cart = [];

  /// The cart toast's own controller (v2.7.160): a cart toast is
  /// replaced by closing THIS controller, never
  /// hideCurrentSnackBar() — which hides whatever snackbar is
  /// current, and during a retried khata save that is the "Saving
  /// khata entry…" indicator (the .151 bug, in miniature: the
  /// indicator would vanish early while the save still runs, and
  /// its controller-close afterwards would be a no-op on a toast
  /// that is already gone).
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
      _cartToastController;

  /// Synchronous submit lock: set on the first tap of Complete Sale,
  /// before the first await, so a double tap can never start a second
  /// save. Reset in `finally` — every path, including validation
  /// failures after the lock and unmounted early-returns. The modal
  /// closes on the first valid tap, so the lock only ever guards the
  /// one-frame window between two taps.
  bool _isFinalizingSale = false;
  final TextEditingController _searchController = TextEditingController();
  // Search debounce (v2.7.231): typing used to setState the whole
  // screen and re-filter the catalog on every keystroke.
  final Debouncer _searchDebouncer =
      Debouncer(delay: const Duration(milliseconds: 150));
  String _searchQuery = '';
  String _selectedCategory = 'ALL';
  double _discount = 0.0;
  double _tax = 0.0;

  /// Streams created once in initState and reused by the two
  /// StreamBuilders (catalog grid + customer picker): creating them
  /// in build() would resubscribe — and replay the whole list — on
  /// every cart tap.
  late final Stream<List<Product>> _productsStream;
  late final Stream<List<CustomerModel>> _customersStream;

  /// Quick ledgers, for the customer picker: merged with the customers
  /// stream through QuickKhata.mergeRows (the Khata page's pattern)
  /// so quick ledgers appear under their real typed names.
  late final Stream<List<QuickKhataLedger>> _quickLedgersStream;

  @override
  void initState() {
    super.initState();
    _productsStream = context.read<FirebaseService>().getProductsStream();
    _customersStream =
        context.read<FirebaseService>().getCustomersStream();
    _quickLedgersStream =
        context.read<FirebaseService>().getQuickKhataLedgersStream();
  }

  @override
  void dispose() {
    _searchDebouncer.cancel();
    _searchController.dispose();
    super.dispose();
  }

  // Selected customer for this bill (null = Walk-in Cash Customer)
  CustomerModel? _selectedCustomer;

  /// Payment method picked in the payment sheet, kept on State (not
  /// local to [_openPaymentModal]) so a reopened sheet — e.g. after a
  /// failed save closed the first one — still shows the method the
  /// cashier picked, in step with [_selectedCustomer]. Reset only
  /// when the sale completes or the cart empties (see the success
  /// clear in [_finalizeSale] and the cart-sheet removal below).
  String _selectedMethod = 'Cash';

  double get _subtotal => _cart.fold(0.0, (sum, item) => sum + item.total);
  double get _total => (_subtotal - _discount + _tax).clamp(0.0, double.infinity);
  int get _totalItemCount => _cart.fold(0, (sum, item) => sum + item.quantity);

  void _addToCart(Product product) {
    // Refuse quantity above the stock on hand: selling stock the shop
    // does not have would drive the catalog negative (the service only
    // clamps at 0, which silently oversells). The message names the
    // limit so the cashier knows how many are actually available.
    final existingIndex = _cart.indexWhere((item) => item.productId == product.id || item.barcode == product.barcode);
    final inCart = existingIndex >= 0 ? _cart[existingIndex].quantity : 0;
    if (inCart >= product.stock) {
      _showCartToast(
        SnackBar(
          content: Text(
            product.stock <= 0
                ? '"${product.name}" is out of stock.'
                : 'Only ${product.stock} of "${product.name}" in stock — already in the bill.',
          ),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }
    setState(() {
      if (existingIndex >= 0) {
        _cart[existingIndex].quantity += 1;
      } else {
        _cart.add(CartItemModel(
          productId: product.id,
          name: product.name,
          barcode: product.barcode,
          price: product.price,
          quantity: 1,
          availableStock: product.stock,
        ),);
      }
    });

    _showCartToast(
      SnackBar(
        content: Text('Added "${product.name}" to cart'),
        duration: const Duration(milliseconds: 1000),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Show a cart toast, replacing the previous cart toast by closing
  /// its own controller (v2.7.160 — see [_cartToastController]).
  void _showCartToast(SnackBar snackBar) {
    _cartToastController?.close();
    _cartToastController =
        ScaffoldMessenger.of(context).showSnackBar(snackBar);
  }

  void _addCustomItemDialog() {
    final nameCtrl = TextEditingController(text: 'General Item');
    final priceCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Item Name / Description'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: priceCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Unit Price (PKR)', prefixIcon: Icon(CupertinoIcons.money_dollar)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Quantity', prefixIcon: Icon(CupertinoIcons.number)),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryCyan, foregroundColor: Colors.black),
            onPressed: () {
              final rawName = nameCtrl.text.trim();
              final name = rawName.replaceAllMapped(
                RegExp(r'\b[a-z]'),
                (match) => match.group(0)!.toUpperCase(),
              );
              final price = double.tryParse(priceCtrl.text.trim()) ?? 0;
              final qty = int.tryParse(qtyCtrl.text.trim()) ?? 1;

              if (name.isEmpty || price <= 0) return;
              if (qty <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Quantity must be more than 0.'),
                    backgroundColor: AppTheme.errorRed,
                  ),
                );
                return;
              }

              setState(() {
                _cart.add(CartItemModel(
                  productId: null,
                  name: name,
                  barcode: 'MANUAL',
                  price: price,
                  quantity: qty,
                ),);
              });

              Navigator.pop(ctx);
            },
            child: const Text('Add to Bill'),
          ),
        ],
      ),
    );
  }

  void _scanBarcode(List<Product> products) async {
    final scannedBarcode = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const BarcodeScannerSheet(),
    );

    if (!mounted) return;

    if (scannedBarcode != null && scannedBarcode.isNotEmpty) {
      final matchingProduct = products.firstWhere(
        (p) => p.barcode.trim().toLowerCase() == scannedBarcode.trim().toLowerCase(),
        orElse: () => Product(id: 0, name: '', barcode: '', price: 0, stock: 0, category: '', costPrice: 0),
      );

      if (matchingProduct.id > 0) {
        _addToCart(matchingProduct);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No product found for barcode: $scannedBarcode')),
        );
      }
    }
  }

  void _showCartSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Container(
            height: MediaQuery.of(ctx).size.height * 0.85,
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              top: 16,
              left: 16,
              right: 16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Current Bill Items (${_cart.length})', style: AppTheme.headlineMedium.copyWith(color: AppTheme.primaryCyan)),
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle_fill, color: Colors.white60),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(color: Colors.white24),
                Expanded(
                  child: _cart.isEmpty
                      ? const Center(child: Text('Cart is empty. Add products to continue.', style: TextStyle(color: AppTheme.textSecondary)))
                      : ListView.separated(
                          itemCount: _cart.length,
                          separatorBuilder: (_, __) => const Divider(color: Colors.white10),
                          itemBuilder: (context, index) {
                            final item = _cart[index];
                            return Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 14)),
                                      Text('${AppDateUtils.formatCurrency(item.price)} each', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(CupertinoIcons.minus_circle, color: AppTheme.errorRed, size: 22),
                                      onPressed: () {
                                        setSheetState(() {
                                          if (item.quantity > 1) {
                                            item.quantity--;
                                          } else {
                                            _cart.removeAt(index);
                                          }
                                        });
                                        setState(() {
                                          // An emptied cart starts fresh:
                                          // the next bill defaults to
                                          // Cash instead of inheriting
                                          // the previous bill's method.
                                          if (_cart.isEmpty) {
                                            _selectedMethod = 'Cash';
                                          }
                                        });
                                      },
                                    ),
                                    Text('${item.quantity}', style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 15)),
                                    IconButton(
                                      icon: const Icon(CupertinoIcons.plus_circle, color: AppTheme.successGreen, size: 22),
                                      onPressed: () {
                                        // Same stock gate as _addToCart: the
                                        // cart sheet has no product list, so
                                        // it uses the stock seen at add time.
                                        // Custom items (no product) are
                                        // exempt. The service clamp at 0
                                        // remains the backstop.
                                        if (item.productId != null &&
                                            item.availableStock > 0 &&
                                            item.quantity >= item.availableStock) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            SnackBar(
                                              content: Text('Only ${item.availableStock} of "${item.name}" in stock.'),
                                              backgroundColor: AppTheme.errorRed,
                                            ),
                                          );
                                          return;
                                        }
                                        setSheetState(() {
                                          item.quantity++;
                                        });
                                        setState(() {});
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      AppDateUtils.formatCurrency(item.total),
                                      maxLines: 1,
                                      style: const TextStyle(color: AppTheme.primaryCyan, fontWeight: FontWeight.bold, fontSize: 14),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
                const Divider(color: Colors.white24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Total Bill:', style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(
                      '${AppDateUtils.formatCurrency(_total)}',
                      style: const TextStyle(color: AppTheme.primaryCyan, fontSize: 20, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryCyan,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(CupertinoIcons.checkmark_alt_circle_fill),
                    label: const Text('Proceed to Payment', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    onPressed: _cart.isEmpty
                        ? null
                        : () async {
                            // v2.7.141: the cart sheet snaps shut first;
                            // the payment modal opens only after the
                            // dismiss finishes, so the two animations
                            // never fight.
                            await dismissSheetPromptly(ctx);
                            _openPaymentModal();
                          },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openPaymentModal() {
    // The picked method lives on State ([_selectedMethod]), NOT here:
    // a local would reset to 'Cash' on every reopen, silently
    // re-bucketing a retried Khata sale as cash (2026-12-05, Rs. 300
    // pickle sale). The field survives reopenings for the same cart.
    // One id per modal open = one id per checkout attempt. A retried
    // submit from this modal (validation fix, failed save, double
    // tap) carries the same id, so the writer returns the original
    // sale instead of a second one. A new modal open mints a new id.
    final clientTxId = newClientTxId();
    final tenderedCtrl = TextEditingController(text: _total.toStringAsFixed(0));
    final discountCtrl = TextEditingController(text: _discount > 0 ? _discount.toStringAsFixed(0) : '');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setPayState) {
          final double curDiscount = double.tryParse(discountCtrl.text.trim()) ?? 0.0;
          final double curTotal = (_subtotal - curDiscount + _tax).clamp(0.0, double.infinity);
          final double tendered = double.tryParse(tenderedCtrl.text.trim()) ?? curTotal;
          final double change = (tendered - curTotal).clamp(0.0, double.infinity);

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // The title is ~324px in real Inter Bold 22pt
                      // (measured) against 350px of phone content
                      // width: without the Flexible the X button is
                      // pushed partly off-screen on device, and the
                      // test fallback font overflows outright.
                      Flexible(
                        child: Text(
                          'Complete Payment & Checkout',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.headlineMedium.copyWith(color: AppTheme.primaryCyan),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Bill Total Banner
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.primaryCyan.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('TOTAL PAYABLE AMOUNT', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.1)),
                            const SizedBox(height: 2),
                            Text(
                              '${AppDateUtils.formatCurrency(curTotal)}',
                              style: const TextStyle(color: AppTheme.primaryCyan, fontSize: 24, fontWeight: FontWeight.w900),
                            ),
                          ],
                        ),
                        Text(
                          '${_cart.length} items ($_totalItemCount pcs)',
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Customer Assignment
                  const Text('Customer Account:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.borderColor),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Expanded + ellipsis (v2.7.203): a long
                        // customer name with phone overflowed this
                        // row beside the Change button.
                        Expanded(
                          child: Row(
                          children: [
                            const Icon(CupertinoIcons.person_crop_circle_fill, color: AppTheme.textPrimary, size: 20),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                              _selectedCustomer == null
                                  ? 'Walk-in Cash Customer'
                                  : QuickKhata.isQuickKey(
                                          _selectedCustomer!.dbKey)
                                      ? '${_selectedCustomer!.name} • Quick khata'
                                      : '${_selectedCustomer!.name} (${_selectedCustomer!.phone})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ),
                          ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => _pickCustomerDialog(setPayState),
                          child: Text(_selectedCustomer != null ? 'Change' : 'Select Khata', style: const TextStyle(color: AppTheme.primaryCyan, fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // A Khata sale with no customer has nowhere to record
                  // the debt — say so in the modal, before Complete.
                  if (isKhataPaymentMethod(_selectedMethod) &&
                      _selectedCustomer == null) ...[
                    const Text(
                      'Required for Khata: pick the customer above, or the debt has no name in the ledger.',
                      style: TextStyle(
                          color: AppTheme.errorRed,
                          fontSize: 12,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // Payment Method Selector
                  const Text('Payment Method:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['Cash', 'Card', 'JazzCash', 'EasyPaisa', 'Bank Transfer', 'Khata (Udhaar)'].map((method) {
                      final isSelected = _selectedMethod == method;
                      return ChoiceChip(
                        label: Text(method),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryCyan.withValues(alpha: 0.3),
                        backgroundColor: GraphiteTheme.chipFill,
                        labelStyle: TextStyle(
                          color: isSelected ? AppTheme.primaryCyan : AppTheme.textTertiary,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 12,
                        ),
                        onSelected: (val) {
                          if (val) setPayState(() => _selectedMethod = method);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),

                  // Tendered & Discount inputs
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: tenderedCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold),
                          decoration: const InputDecoration(
                            labelText: 'Amount Tendered (PKR)',
                            prefixIcon: Icon(CupertinoIcons.money_dollar),
                          ),
                          onChanged: (_) => setPayState(() {}),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: discountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: AppTheme.textPrimary),
                          decoration: const InputDecoration(
                            labelText: 'Discount (PKR)',
                            prefixIcon: Icon(CupertinoIcons.tag_fill),
                          ),
                          onChanged: (val) {
                            setState(() {
                              _discount = double.tryParse(val.trim()) ?? 0.0;
                            });
                            setPayState(() {});
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  if (_selectedMethod == 'Cash' && change > 0) ...[
                    Text(
                      'Change to return: ${AppDateUtils.formatCurrency(change)}',
                      style: const TextStyle(color: AppTheme.successGreen, fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                  ],

                  const SizedBox(height: 16),
                  // Complete Sale & Print Action
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryCyan,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.printer_fill),
                      label: const Text('Complete Sale & Print Bill', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                      onPressed: () => _finalizeSale(
                        context: context,
                        modalCtx: ctx,
                        discount: curDiscount,
                        total: curTotal,
                        paymentMethod: _selectedMethod,
                        amountTendered: tendered,
                        changeGiven: change,
                        clientTxId: clientTxId,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _pickCustomerDialog(StateSetter setPayState) {
    // Search text lives in the dialog's own state so typing never
    // rebuilds the payment modal underneath.
    String query = '';
    String quickName = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        final fService = context.read<FirebaseService>();
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) => StreamBuilder<List<CustomerModel>>(
          initialData: fService.cachedCustomers,
          stream: _customersStream,
          builder: (context, snap) {
            final rawCustomers = snap.data ?? [];
            // Quick ledgers ride a second stream nested here (the
            // Khata page's pattern) so the picker shows merged rows:
            // a quick ledger under its real typed name, with its
            // stray nameless customers/<quickKey> record hidden.
            // Otherwise the picker offers a "Customer" row whose
            // bill stamps the fallback name onto the ledger and the
            // Khata page flips back to "Customer" (2026-12-05).
            return StreamBuilder<List<QuickKhataLedger>>(
              stream: _quickLedgersStream,
              builder: (context, quickSnap) {
            final allCustomers = QuickKhata.mergeRows(
              customers: rawCustomers,
              ledgers: quickSnap.data ?? const [],
            );
            final q = query.trim().toLowerCase();
            final customers = q.isEmpty
                ? allCustomers
                : allCustomers.where((c) =>
                    c.name.toLowerCase().contains(q) ||
                    c.phone.toLowerCase().contains(q)).toList();
          return Container(
            height: MediaQuery.of(ctx).size.height * 0.7,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Select Customer for Khata Bill', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
                    IconButton(icon: const Icon(CupertinoIcons.xmark_circle), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const Divider(),
                TextField(
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search by name or phone…',
                    prefixIcon: const Icon(CupertinoIcons.search, color: AppTheme.textSecondary),
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(CupertinoIcons.xmark_circle_fill, color: AppTheme.textSecondary),
                            onPressed: () => setDialogState(() => query = ''),
                          )
                        : null,
                  ),
                  onChanged: (val) => setDialogState(() => query = val),
                ),
                const SizedBox(height: 8),
                // Quick khata: name only, no customer record. The typed
                // name becomes a quick ledger; the debt is tracked
                // under just this name and can be made a full customer
                // later from the Khata screen.
                TextField(
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    hintText: 'Quick khata name (no customer needed)…',
                    prefixIcon: Icon(CupertinoIcons.bolt, color: AppTheme.textSecondary),
                  ),
                  onChanged: (val) => setDialogState(() => quickName = val),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: QuickKhata.normalizeName(quickName).isEmpty
                        ? null
                        : () {
                            final displayName =
                                QuickKhata.normalizeName(quickName);
                            setState(() => _selectedCustomer =
                                QuickKhata.asCustomer(
                              key: QuickKhata.keyForName(displayName),
                              displayName: displayName,
                            ));
                            setPayState(() {});
                            Navigator.pop(ctx);
                          },
                    child: Text(
                      quickName.trim().isEmpty
                          ? 'Type a name for quick khata'
                          : 'Use "$quickName" for Quick Khata',
                      style: const TextStyle(color: AppTheme.primaryCyan, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(CupertinoIcons.person_crop_circle_badge_xmark, color: AppTheme.textTertiary),
                  title: const Text('Walk-in Cash Customer', style: TextStyle(color: AppTheme.textPrimary)),
                  onTap: () {
                    setState(() => _selectedCustomer = null);
                    setPayState(() {});
                    Navigator.pop(ctx);
                  },
                ),
                Expanded(
                  child: customers.isEmpty
                      ? Center(
                          child: Text(
                            q.isEmpty
                                ? 'No customers yet.'
                                : 'No customer matches "$query".',
                            style: const TextStyle(color: AppTheme.textSecondary),
                          ),
                        )
                      : ListView.builder(
                    itemCount: customers.length,
                    itemBuilder: (context, i) {
                      final c = customers[i];
                      return ListTile(
                        leading: const Icon(CupertinoIcons.person_fill, color: AppTheme.textPrimary),
                        title: Text(c.name, style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold)),
                        subtitle: Text(c.phone.isEmpty ? 'Udhaar: ${AppDateUtils.formatCurrency(c.balance)}' : '${c.phone} • Udhaar: ${AppDateUtils.formatCurrency(c.balance)}', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
                        onTap: () {
                          setState(() => _selectedCustomer = c);
                          setPayState(() {});
                          Navigator.pop(ctx);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
              },
            );
        },
        ),
        );
    },
  );
}

  Future<void> _finalizeSale({
    required BuildContext context,
    required BuildContext modalCtx,
    required double discount,
    required double total,
    required String paymentMethod,
    required double amountTendered,
    required double changeGiven,
    required String clientTxId,
  }) async {
    if (_cart.isEmpty) return;

    // Discount must stay inside [0, subtotal]: a negative discount
    // inflates the bill and a discount above the subtotal would make
    // the total meaningless (the total getter clamps at 0, hiding it).
    // Checked here — before the modal is closed — so the cashier can
    // fix the figure and retry.
    if (discount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Discount cannot be negative.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }
    if (discount > _subtotal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Discount cannot be more than the bill subtotal.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    // Underpayment: never complete a cash/card/online sale for less
    // than the total. No partial-payment recording exists, so the
    // sale is refused and the modal stays open for the cashier to
    // correct the tendered amount. Khata sales are exempt: nothing is
    // tendered, the whole total is owed on the ledger.
    if (!isKhataPaymentMethod(paymentMethod) && amountTendered < total) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Amount tendered (${AppDateUtils.formatCurrency(amountTendered)}) is less than the total (${AppDateUtils.formatCurrency(total)}). Collect the full amount before completing the sale.',
          ),
          backgroundColor: AppTheme.errorRed,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    // A Khata sale with no picked customer would record the sale and
    // move stock with no ledger trace — refuse it while the modal is
    // still open, so the cashier can pick the customer and retry.
    // A quick-khata name satisfies this gate: picking it sets a
    // synthetic _selectedCustomer whose dbKey is the quick ledger
    // key, so the ledger write in processMobileSale has a home.
    if (isKhataPaymentMethod(paymentMethod) &&
        _selectedCustomer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Pick the customer first — a Khata sale needs a name for the ledger.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    // v2.7.141: the payment modal snaps shut first (keyboard dismissed,
    // dismiss awaited); the save runs after it, and the receipt lands on
    // the live checkout screen — never mid-dismiss.
    await dismissSheetPromptly(modalCtx);

    final firebaseService = context.read<FirebaseService>();

    final List<SaleItem> saleItems = _cart.map((c) {
      return SaleItem(
        productId: c.productId ?? 0,
        productName: c.name,
        productBarcode: c.barcode,
        quantity: c.quantity,
        price: c.price,
      );
    }).toList();

    // Synchronous submit lock: set here, before the first await, so a
    // second tap can never start a second save. Set after validation
    // (above) so a fixable error never locks the modal. The `finally`
    // on the try below resets it on every path.
    if (_isFinalizingSale) return;
    _isFinalizingSale = true;

    // One save closure for the first attempt and for the retry below:
    // the same clientTxId makes a retry idempotent (it returns the
    // sale the first attempt wrote, and finishes a missing ledger leg
    // instead of reporting success without one).
    Future<
        ({
          Sale sale,
          String? khataError,
          bool khataPending,
          PendingWrite? khataPendingItem,
        })> saveSale() =>
        firebaseService.processMobileSale(
          items: saleItems,
          subtotal: _subtotal,
          discount: discount,
          tax: _tax,
          total: total,
          paymentMethod: paymentMethod,
          amountTendered: amountTendered,
          changeGiven: changeGiven,
          cashierName: 'Mobile Admin',
          customerId: _selectedCustomer?.id.toString(),
          customerName: _selectedCustomer?.name,
          customerPhone: _selectedCustomer?.phone,
          clientTxId: clientTxId,
        );

    // Fresh bill after a save — pending or saved: the cart, discount,
    // tax, customer and method are done, so the next checkout starts
    // clean instead of re-selling the same bill.
    void clearBill() {
      setState(() {
        _cart.clear();
        _discount = 0.0;
        _tax = 0.0;
        _selectedCustomer = null;
        // Fresh bill, fresh method: the next checkout defaults to
        // Cash instead of inheriting this bill's Khata selection.
        _selectedMethod = 'Cash';
      });
    }

    try {
      await runSaveWithFeedback<
          ({
            Sale sale,
            String? khataError,
            bool khataPending,
            PendingWrite? khataPendingItem,
          })>(
        screenContext: context,
        savingMessage: 'Saving sale…',
        failedMessage: 'Error saving sale',
        save: saveSale,
        onSaved: (result) async {
          final sale = result.sale;

          clearBill();

          if (!context.mounted) return;

          // The sale itself is recorded even when the ledger write failed —
          // say so plainly, with a retry that finishes the missing leg,
          // so the cashier does not have to add the entry by hand.
          if (result.khataError != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                    'Sale recorded, but the Khata entry failed: ${result.khataError}'),
                backgroundColor: AppTheme.errorRed,
                duration: const Duration(seconds: 8),
                action: SnackBarAction(
                  label: 'Retry',
                  textColor: Colors.white,
                  onPressed: () {
                    unawaited(runSaveWithFeedback<
                        ({
                          Sale sale,
                          String? khataError,
                          bool khataPending,
                          PendingWrite? khataPendingItem,
                        })>(
                      screenContext: context,
                      savingMessage: 'Saving khata entry…',
                      failedMessage: 'Khata entry failed',
                      save: saveSale,
                      onSaved: (_) async {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Khata entry saved!'),
                            backgroundColor: AppTheme.successGreen,
                          ),
                        );
                      },
                    ));
                  },
                ),
              ),
            );
          } else if (result.khataPending) {
            // Sale landed, ledger leg queued: the debt is NOT on the
            // books yet — say so in amber, never as saved. The outbox
            // sends it when the connection is back.
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                    'Sale recorded — the Khata entry is pending and will send when you are back online.'),
                backgroundColor: AppTheme.warningOrange,
                duration: Duration(seconds: 8),
              ),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content:
                    Text('Sale successfully recorded & stock updated!'),
                backgroundColor: AppTheme.successGreen,
              ),
            );
          }

          // Auto-print to the saved USB printer when enabled in USB
          // Printer settings. Fire-and-forget: never blocks the receipt
          // sheet, and a failed print still leaves the sheet open for a
          // manual retry via its Print USB button.
          unawaited(_autoPrintIfEnabled(sale));

          // Open printable visual receipt sheet with WhatsApp & Print options
          ReceiptPrinterHelper.showReceiptDialog(context, sale: sale);
        },
        // The sale itself could not be verified (no connection): it is
        // queued as pending, not lost and not saved. Clear the bill
        // exactly like a saved sale — the outbox sends it when back
        // online — and open no receipt for a sale that has not landed.
        onPending: (item) async {
          if (!context.mounted) return;
          clearBill();
        },
      );
    } finally {
      _isFinalizingSale = false;
    }
  }

  /// Sends the bill to the saved USB printer when auto-print is on.
  /// Silent no-op when auto-print is off or no printer is saved, so
  /// checkout behaviour is unchanged for everyone else. On iPhone,
  /// "saved printer" means the paired Android relay: the bill goes
  /// over the shop Wi-Fi to the Android, which prints it on USB.
  Future<void> _autoPrintIfEnabled(Sale sale) async {
    final settings = await UsbPrinterService().loadSettings();
    if (!settings.autoPrint) return;
    if (Platform.isAndroid) {
      if (settings.device == null) return;
      final result = await UsbPrinterService().printSale(sale);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.ok ? '🖨️ ${result.message}' : result.message),
          backgroundColor:
              result.ok ? AppTheme.successGreen : AppTheme.errorRed,
        ),
      );
      return;
    }
    final relay = settings.pairedRelay;
    if (relay == null) return;
    final result = await PrintRelayClient().printSale(relay, sale);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.ok ? '🖨️ ${result.message}' : result.message),
        backgroundColor:
            result.ok ? AppTheme.successGreen : AppTheme.errorRed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
    final firebaseService = context.read<FirebaseService>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Mobile POS & Billing'),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.list_bullet_below_rectangle, color: AppTheme.primaryCyan),
            tooltip: 'Items to Bring',
            onPressed: () {
              Navigator.push(
                context,
                CupertinoPageRoute(builder: (_) => const ItemsToBringScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.plus_app, color: AppTheme.primaryCyan),
            tooltip: 'Add Custom Item',
            onPressed: _addCustomItemDialog,
          ),
        ],
      ),
      // v2.7.218: frosted like the pill — shared floatingAlpha +
      // backdrop blur, so transparency/blur match app-wide.
      bottomNavigationBar: FrostedSurface(
        borderRadius: BorderRadius.zero,
        child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: GraphiteTheme.graphiteCard
              .withValues(alpha: GraphiteTheme.floatingAlpha),
          border: const Border(top: BorderSide(color: GraphiteTheme.cardBorderHi)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.3),
              blurRadius: 10,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: SafeArea(
          child: Row(
            children: [
              // Cart info button
              Expanded(
                child: InkWell(
                  onTap: _showCartSheet,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(CupertinoIcons.cart_fill, color: AppTheme.primaryCyan, size: 18),
                          const SizedBox(width: 6),
                          Text(
                            '$_totalItemCount Items in Cart',
                            style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Total: ${AppDateUtils.formatCurrency(_total)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppTheme.primaryCyan, fontWeight: FontWeight.w900, fontSize: 16),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _cart.isNotEmpty ? AppTheme.primaryCyan : Colors.grey.shade700,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(CupertinoIcons.checkmark_seal_fill, size: 18),
                label: const Text('Checkout', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                onPressed: _cart.isEmpty ? null : _openPaymentModal,
              ),
            ],
          ),
        ),
        ),
      ),
      body: Column(
        children: [
          const OfflineBanner(),
          const SyncHealthStrip(),
          Expanded(
            child: StreamBuilder<List<Product>>(
        initialData: firebaseService.cachedProducts,
        stream: _productsStream,
        builder: (context, snapshot) {
          // Loading while the first sync is still landing: waiting with
          // no data OR with an empty list (a stale empty cache from a
          // previous sync is not proof the catalog is empty). The
          // empty state below renders only once the stream is active
          // with a genuinely empty list — never on the pre-sync replay
          // (v2.7.86: the false "No products in catalog." flash).
          if (snapshot.connectionState == ConnectionState.waiting &&
              (snapshot.data == null || snapshot.data!.isEmpty)) {
            return const AppLoadingIndicator(message: 'Loading product catalog...');
          }

          if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
            return AppErrorWidget(
              message: 'Failed to load catalog: ${snapshot.error}',
              onRetry: () => setState(() {}),
            );
          }

          final products = snapshot.data ?? [];

          // Extract categories
          final categories = {'ALL', ...products.map((p) => p.category.trim()).where((c) => c.isNotEmpty)}.toList();

          final q = _searchQuery.trim().toLowerCase();
          final tokens = q.isEmpty ? const <String>[] : q.split(RegExp(r'\s+'));
          List<Product> filteredProducts = products.where((p) {
            if (q.isNotEmpty) {
              final searchable = p.searchableText;
              final matchesAllTokens = tokens.every((t) => searchable.contains(t));
              if (!matchesAllTokens) return false;
            }

            if (_selectedCategory != 'ALL' && p.category.trim().toLowerCase() != _selectedCategory.toLowerCase()) {
              return false;
            }
            return true;
          }).toList();

          // If category filter returned 0 results when searching, search across all categories
          if (filteredProducts.isEmpty && q.isNotEmpty && _selectedCategory != 'ALL') {
            final tokens = q.split(RegExp(r'\s+'));
            filteredProducts = products.where((p) {
              final searchable = p.searchableText;
              return tokens.every((t) => searchable.contains(t));
            }).toList();
          }

          return Column(
            children: [
              // Search & Barcode Scan Header
              Padding(
                padding: const EdgeInsets.fromLTRB(AppTheme.spacingM, AppTheme.spacingM, AppTheme.spacingM, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        style: const TextStyle(color: AppTheme.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Search products by name or barcode...',
                          hintStyle: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          prefixIcon: const Icon(CupertinoIcons.search, size: 20, color: AppTheme.textSecondary),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(CupertinoIcons.clear_circled_solid, size: 18, color: Colors.white54),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: GraphiteTheme.inputFill,
                          contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.radiusM), borderSide: const BorderSide(color: AppTheme.borderColor)),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.radiusM), borderSide: const BorderSide(color: AppTheme.borderColor)),
                        ),
                        onChanged: (val) => _searchDebouncer(() {
                            if (mounted) {
                              setState(() => _searchQuery = val);
                            }
                          }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: AppTheme.primaryCyan, foregroundColor: Colors.black),
                      icon: const Icon(CupertinoIcons.barcode_viewfinder, size: 22),
                      tooltip: 'Scan Barcode with Camera',
                      onPressed: () => _scanBarcode(products),
                    ),
                  ],
                ),
              ),

              // Categories Row
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: 4),
                child: Row(
                  children: categories.map((cat) {
                    final isSelected = _selectedCategory == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text(cat),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryCyan.withValues(alpha: 0.3),
                        backgroundColor: GraphiteTheme.chipFill,
                        labelStyle: TextStyle(
                          color: isSelected ? AppTheme.primaryCyan : AppTheme.textTertiary,
                          fontSize: 11,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(color: isSelected ? AppTheme.primaryCyan : AppTheme.borderColor),
                        ),
                        onSelected: (val) => setState(() => _selectedCategory = cat),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 4),

              // Product Catalog Grid / List
              Expanded(
                child: filteredProducts.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(CupertinoIcons.cube_box, size: 64, color: AppTheme.textSecondary),
                            const SizedBox(height: 12),
                            Text(
                              products.isEmpty ? 'No products in catalog.' : 'No products match "$_searchQuery".',
                              style: const TextStyle(color: AppTheme.textSecondary),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryCyan, foregroundColor: Colors.black),
                              icon: const Icon(CupertinoIcons.plus),
                              label: const Text('Add Custom Item to Bill'),
                              onPressed: _addCustomItemDialog,
                            ),
                          ],
                        ),
                      )
                    : GridView.builder(
                        padding: const EdgeInsets.all(AppTheme.spacingM),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 1.25,
                        ),
                        itemCount: filteredProducts.length,
                        itemBuilder: (context, index) {
                          final product = filteredProducts[index];
                          final cartItem = _cart.firstWhere(
                            (c) => c.productId == product.id || c.barcode == product.barcode,
                            orElse: () => CartItemModel(productId: null, name: '', barcode: '', price: 0, quantity: 0),
                          );

                          return GlassCard(
                            padding: const EdgeInsets.all(12),
                            onTap: () => _addToCart(product),
                            borderRadius: AppTheme.radiusM,
                            borderColor: cartItem.quantity > 0 ? AppTheme.primaryCyan : AppTheme.borderColor,
                            borderWidth: cartItem.quantity > 0 ? 1.5 : 1,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        product.name,
                                        style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold, fontSize: 13),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (cartItem.quantity > 0) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primaryCyan,
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Text(
                                          '${cartItem.quantity}x',
                                          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 11),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        '${AppDateUtils.formatCurrency(product.price)}',
                                        style: const TextStyle(color: AppTheme.primaryCyan, fontWeight: FontWeight.w900, fontSize: 15),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Stock: ${product.stock}',
                                          style: TextStyle(
                                            color: product.stock > 5 ? AppTheme.textSecondary : AppTheme.warningOrange,
                                            fontSize: 11,
                                          ),
                                        ),
                                        const Icon(CupertinoIcons.plus_circle_fill, color: AppTheme.primaryCyan, size: 20),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
        ),
        ),
      ],
    ),
  );
  }
}
