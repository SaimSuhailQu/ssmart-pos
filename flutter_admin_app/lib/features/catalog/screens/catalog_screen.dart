import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_client.dart';
import 'package:ssmart_pos_admin/core/printing/usb_printer_service.dart';
import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/currency_formatter.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/shakable.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/success_overlay.dart';
import 'package:ssmart_pos_admin/core/widgets/swipe_to_delete.dart';
import 'package:ssmart_pos_admin/core/widgets/barcode_scanner_sheet.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_empty_state.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/items_to_bring_screen.dart';

/// Screen displaying the items catalog database with real-time sync
class CatalogScreen extends StatefulWidget {
  const CatalogScreen({super.key});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  // Keystroke filter updates wait for a typing pause (v2.7.81):
  // re-filtering the full catalog on every keystroke stuttered.
  final Debouncer _searchDebouncer = Debouncer();
  String _selectedCategory = 'All';

  /// When true, the list shows only out-of-stock & low-stock items.
  /// Replaces the Stock Alerts card that used to live on the dashboard.
  bool _showStockAlertsOnly = false;

  bool _isStockProblem(Product p) => p.stock < 15;

  /// Bulk-edit selection mode: tapping a card toggles its selection
  /// instead of opening it; the bottom bar offers Bulk Edit. Keys are
  /// product syncKeys.
  bool _selectionMode = false;
  final Set<String> _selectedKeys = {};

  void _toggleSelection(Product product) {
    setState(() {
      if (!_selectedKeys.remove(product.syncKey)) {
        _selectedKeys.add(product.syncKey);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedKeys.clear();
    });
  }

  /// Created once in initState and reused by the StreamBuilder:
  /// creating it in build() would resubscribe — and replay the whole
  /// catalog — on every rebuild. Pull-to-refresh swaps in a fresh
  /// instance via setState; never .first-probe the live one.
  late Stream<List<Product>> _productsStream;

  @override
  void initState() {
    super.initState();
    _productsStream = context.read<FirebaseService>().getProductsStream();
  }

  Future<void> _refreshProducts() async {
    setState(() {
      _productsStream = context.read<FirebaseService>().getProductsStream();
    });
  }

  @override
  void dispose() {
    _searchDebouncer.cancel();
    _searchController.dispose();
    super.dispose();
  }

  List<Product> _filterProducts(List<Product> products) {
    var filtered = products;
    final query = _searchQuery.trim().toLowerCase();

    if (query.isNotEmpty) {
      final tokens = query.split(RegExp(r'\s+'));
      // First try matching within selected category if not 'All'
      filtered = products.where((p) {
        final searchable = '${p.name} ${p.barcode.trim()} ${p.category.trim()} ${p.price.toStringAsFixed(0)}'.toLowerCase();
        final matchesQuery = tokens.every((token) => searchable.contains(token));
        if (!matchesQuery) return false;

        if (_selectedCategory != 'All') {
          return p.category.trim().toLowerCase() == _selectedCategory.toLowerCase();
        }
        return true;
      }).toList();

      // If category filter returned 0 results, automatically search across ALL products
      if (filtered.isEmpty && _selectedCategory != 'All') {
        filtered = products.where((p) {
          final searchable = '${p.name} ${p.barcode.trim()} ${p.category.trim()} ${p.price.toStringAsFixed(0)}'.toLowerCase();
          return tokens.every((token) => searchable.contains(token));
        }).toList();
      }
    } else if (_selectedCategory != 'All') {
      filtered = filtered.where((p) => p.category.trim().toLowerCase() == _selectedCategory.toLowerCase()).toList();
    }

    // Stock alerts filter: most urgent first (out-of-stock before low).
    if (_showStockAlertsOnly) {
      filtered = filtered.where(_isStockProblem).toList()
        ..sort((a, b) => a.stock.compareTo(b.stock));
    }

    return filtered;
  }

  Set<String> _extractCategories(List<Product> products) {
    final categories = {'All'};
    for (var p in products) {
      if (p.category.isNotEmpty) {
        categories.add(p.category);
      }
    }
    return categories;
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();

    return Scaffold(
      backgroundColor: GraphiteTheme.screenBase,
      appBar: AppBar(
        title: Text(_selectionMode
            ? '${_selectedKeys.length} selected'
            : 'Items Catalog'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _selectionMode
                  ? CupertinoIcons.xmark_circle
                  : CupertinoIcons.checkmark_circle,
              color: GraphiteTheme.platinum,
            ),
            tooltip: _selectionMode ? 'Cancel selection' : 'Select items',
            onPressed: () {
              if (_selectionMode) {
                _exitSelectionMode();
              } else {
                setState(() => _selectionMode = true);
              }
            },
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.list_bullet_below_rectangle, color: GraphiteTheme.platinum),
            tooltip: 'Items to Bring',
            onPressed: () {
              Navigator.push(
                context,
                CupertinoPageRoute(builder: (_) => const ItemsToBringScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.add_circled, color: GraphiteTheme.platinum),
            tooltip: 'Add New Item',
            onPressed: () => _showProductDialog(context, null),
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: GraphiteTheme.primaryButtonDecoration,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showProductDialog(context, null),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.plus, color: GraphiteTheme.graphiteDeep, size: 20),
                  const SizedBox(width: 8),
                  Text('Add Product', style: GraphiteTheme.primaryButtonText.copyWith(fontSize: 14)),
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: _selectionMode
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppTheme.surfaceDark,
                  border: Border(top: BorderSide(color: AppTheme.borderColor)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_selectedKeys.length} selected',
                        style: const TextStyle(
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _exitSelectionMode,
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryCyan,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _selectedKeys.isEmpty
                          ? null
                          : () => _showBulkEditSheet(
                              context, _selectedKeys.toList()),
                      child: const Text('Bulk Edit',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: StreamBuilder<List<Product>>(
        initialData: firebaseService.cachedProducts,
        stream: _productsStream,
        builder: (context, snapshot) {
          // Loading state - only display if no cached data is present yet
          if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
            return const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: ShimmerList(itemCount: 6, itemHeight: 190),
            );
          }

          // Error state - only display if no data is present
          if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
            return AppErrorWidget(
              message: 'Failed to load products database',
              error: snapshot.error.toString(),
              onRetry: () => setState(() {}),
            );
          }

          // Empty state
          if (!snapshot.hasData || snapshot.data!.isEmpty) {
            return _buildEmptyState();
          }

          final allProducts = snapshot.data!;
          final filteredProducts = _filterProducts(allProducts);
          final categories = _extractCategories(allProducts);

          return Column(
            children: [
              // Search & Categories header
              Container(
                color: AppTheme.cardBackground,
                padding: const EdgeInsets.all(AppTheme.spacingM),
                child: Column(
                  children: [
                    // Search bar with camera scan button
                    TextField(
                      controller: _searchController,
                      style: AppTheme.bodyMedium,
                      decoration: InputDecoration(
                        hintText: 'Search or scan barcode...',
                        prefixIcon: const Icon(CupertinoIcons.search, color: AppTheme.textSecondary),
                        suffixIcon: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_searchQuery.isNotEmpty)
                              IconButton(
                                icon: const Icon(CupertinoIcons.xmark_circle_fill, color: AppTheme.textSecondary, size: 18),
                                onPressed: () {
                                  _searchDebouncer.cancel();
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              ),
                            IconButton(
                              icon: const Icon(CupertinoIcons.barcode_viewfinder, color: AppTheme.primaryCyan, size: 22),
                              tooltip: 'Scan Barcode with Camera',
                              onPressed: () async {
                                final scanned = await showModalBottomSheet<String>(
                                  context: context,
                                  isScrollControlled: true,
                                  backgroundColor: Colors.transparent,
                                  builder: (ctx) => const BarcodeScannerSheet(),
                                );
                                if (scanned != null && scanned.isNotEmpty) {
                                  _searchDebouncer.cancel();
                                  _searchController.text = scanned;
                                  setState(() => _searchQuery = scanned);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      onChanged: (val) => _searchDebouncer(
                        () {
                          if (mounted) setState(() => _searchQuery = val);
                        },
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingS),

                    // Categories horizontal list
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: categories.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, idx) {
                          final cat = categories.elementAt(idx);
                          final isSelected = cat.toLowerCase() == _selectedCategory.toLowerCase();

                          return FilterChip(
                            label: Text(cat),
                            selected: isSelected,
                            onSelected: (selected) {
                              Haptics.select();
                              setState(() {
                                _selectedCategory = cat;
                              });
                            },
                          );
                        },
                      ),
                    ),

                    // Stock alerts filter (moved off the dashboard): one tap
                    // shows only out-of-stock & low-stock items.
                    Builder(
                      builder: (context) {
                        final outCount = allProducts.where((p) => p.stock <= 0).length;
                        final lowCount = allProducts.where((p) => p.stock > 0 && p.stock < 15).length;
                        if (outCount + lowCount == 0 && !_showStockAlertsOnly) {
                          return const SizedBox.shrink();
                        }
                        final active = _showStockAlertsOnly;
                        return Padding(
                          padding: const EdgeInsets.only(top: AppTheme.spacingS),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: () {
                                  Haptics.select();
                                  setState(() => _showStockAlertsOnly = !_showStockAlertsOnly);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: active ? AppTheme.warningOrange : AppTheme.warningOrange.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: AppTheme.warningOrange.withValues(alpha: active ? 1 : 0.4),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        CupertinoIcons.exclamationmark_triangle_fill,
                                        size: 14,
                                        color: active ? Colors.black : AppTheme.warningOrange,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Stock Alerts',
                                        style: AppTheme.labelSmall.copyWith(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: active ? Colors.black : AppTheme.warningOrange,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              _stockAlertStat('$outCount', 'Out of stock', AppTheme.errorRed),
                              const SizedBox(width: 12),
                              _stockAlertStat('$lowCount', 'Low stock', AppTheme.warningOrange),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Total items summary bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: AppTheme.spacingS),
                child: Row(
                  children: [
                    Text(
                      'Showing ${filteredProducts.length} of ${allProducts.length} items',
                      style: AppTheme.bodySmall,
                    ),
                    const Spacer(),
                    const Icon(CupertinoIcons.circle_fill, size: 8, color: AppTheme.primaryTeal),
                    const SizedBox(width: 4),
                    Text(
                      'Real-time Synced',
                      style: AppTheme.labelSmall.copyWith(color: AppTheme.primaryTeal),
                    ),
                  ],
                ),
              ),

              // Products list
              Expanded(
                child: filteredProducts.isEmpty
                    ? _buildNoResultsState()
                    : RefreshIndicator(
                        onRefresh: _refreshProducts,
                        child: ListView.builder(
                          physics:
                              const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.only(bottom: AppTheme.spacingXL * 2),
                        itemCount: filteredProducts.length,
                        itemBuilder: (context, index) {
                          final product = filteredProducts[index];
                          final isSelected =
                              _selectedKeys.contains(product.syncKey);
                          return SwipeToDelete(
                            key: ValueKey('product_${product.syncKey}'),
                            enabled: !_selectionMode,
                            onDelete: () =>
                                _confirmDeleteProduct(context, product),
                            child: GestureDetector(
                              onTap: _selectionMode
                                  ? () => _toggleSelection(product)
                                  : null,
                              child: StaggeredEntrance(
                                delay:
                                    Duration(milliseconds: (index % 12) * 35),
                                child: _ProductCatalogCard(
                                  product: product,
                                  isSelected: isSelected,
                                  selectionMode: _selectionMode,
                                  onEdit: () =>
                                      _showProductDialog(context, product),
                                  onDelete: () =>
                                      _confirmDeleteProduct(context, product),
                                  onPrintLabels: () =>
                                      _showLabelPrintDialog(context, product),
                                  onLongPress: _selectionMode
                                      ? () => _toggleSelection(product)
                                      : () =>
                                          _showProductDialog(context, product),
                                ),
                              ),
                            ),
                          );
                        },
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Small colored count + caption used beside the Stock Alerts filter.
  Widget _stockAlertStat(String count, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          count,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: AppTheme.labelSmall.copyWith(
            fontSize: 10,
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }

  void _showProductDialog(BuildContext context, Product? product) {
    final isEditing = product != null;
    // v2.7.157: one id per dialog for a new product, minted here (not
    // per save attempt) — the service verifies the write and a retry
    // with the same id writes the same node, so a retried save can
    // never duplicate the product. An edit reuses its syncKey.
    final String productId = product?.syncKey ??
        DateTime.now().millisecondsSinceEpoch.toString();
    final nameCtrl = TextEditingController(text: product?.name ?? '');
    final barcodeCtrl = TextEditingController(text: product?.barcode ?? '');
    final priceCtrl = TextEditingController(text: product?.price != null ? product!.price.toString() : '');
    final costCtrl = TextEditingController(text: product?.costPrice != null ? product!.costPrice.toString() : '');
    final stockCtrl = TextEditingController(text: product?.stock != null ? product!.stock.toString() : '0');
    final catCtrl = TextEditingController(text: product?.category ?? 'General');
    final shakeCtrl = ShakeController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Shakable(
        controller: shakeCtrl,
        child: Padding(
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
                  Text(
                    isEditing ? 'Edit Product' : 'Add New Product',
                    style: AppTheme.headlineMedium.copyWith(color: AppTheme.primaryTeal),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Item Name', prefixIcon: Icon(CupertinoIcons.tag)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: barcodeCtrl,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Barcode / SKU',
                  prefixIcon: const Icon(CupertinoIcons.barcode),
                  suffixIcon: IconButton(
                    icon: const Icon(CupertinoIcons.camera_fill, color: AppTheme.primaryCyan),
                    tooltip: 'Scan Barcode',
                    onPressed: () async {
                      final scanned = await showModalBottomSheet<String>(
                        context: ctx,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (scannerCtx) => const BarcodeScannerSheet(),
                      );
                      if (scanned != null && scanned.isNotEmpty) {
                        barcodeCtrl.text = scanned;
                      }
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: priceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: AppTheme.textPrimary),
                      decoration: const InputDecoration(labelText: 'Retail Price (Rs)', prefixIcon: Icon(CupertinoIcons.money_dollar)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: costCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: AppTheme.textPrimary),
                      decoration: const InputDecoration(labelText: 'Cost Price (Rs)', prefixIcon: Icon(CupertinoIcons.cart)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: stockCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: AppTheme.textPrimary),
                      decoration: const InputDecoration(labelText: 'Stock Qty', prefixIcon: Icon(CupertinoIcons.cube_box)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: catCtrl,
                      style: const TextStyle(color: AppTheme.textPrimary),
                      decoration: const InputDecoration(labelText: 'Category', prefixIcon: Icon(CupertinoIcons.folder)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryTeal,
                    foregroundColor: Colors.black,
                  ),
                  icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                  label: Text(isEditing ? 'Save Changes' : 'Create Item', style: const TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    final barcode = barcodeCtrl.text.trim();
                    final price = double.tryParse(priceCtrl.text.trim()) ?? 0;
                    final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
                    final stock = int.tryParse(stockCtrl.text.trim()) ?? 0;
                    final cat = catCtrl.text.trim().isEmpty ? 'General' : catCtrl.text.trim();

                    if (name.isEmpty || barcode.isEmpty) {
                      Haptics.error();
                      shakeCtrl.shake();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please fill item name and barcode')),
                      );
                      return;
                    }

                    // Price must be > 0 and stock >= 0: a zero-priced
                    // item bills for free and negative stock corrupts
                    // the stock gate at checkout.
                    if (price <= 0) {
                      Haptics.error();
                      shakeCtrl.shake();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Retail price must be more than 0.')),
                      );
                      return;
                    }
                    if (stock < 0) {
                      Haptics.error();
                      shakeCtrl.shake();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Stock cannot be negative.')),
                      );
                      return;
                    }

                    // Duplicate barcode is a WARNING only: the same
                    // barcode on two products is usually a mistake, but
                    // the cashier may genuinely mean it (shared barcode).
                    final others = context
                            .read<FirebaseService>()
                            .cachedProducts ??
                        <Product>[];
                    final duplicate = others.where((p) =>
                        p.barcode.trim().isNotEmpty &&
                        p.barcode.trim().toLowerCase() ==
                            barcode.toLowerCase() &&
                        p.syncKey != product?.syncKey).toList();
                    if (duplicate.isNotEmpty) {
                      final proceed = await showDialog<bool>(
                        context: context,
                        builder: (dialogCtx) => AlertDialog(
                          backgroundColor: AppTheme.surfaceDark,
                          title: const Text('Barcode already used'),
                          content: Text(
                            'Barcode "$barcode" is already used by "${duplicate.first.name}". Save anyway?',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(dialogCtx, false),
                              child: const Text('Go back'),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryTeal),
                              onPressed: () => Navigator.pop(dialogCtx, true),
                              child: const Text('Save anyway'),
                            ),
                          ],
                        ),
                      );
                      if (proceed != true) return;
                      if (!context.mounted) return;
                    }

                    // v2.7.141: the sheet snaps shut first; the save
                    // runs after it. The upsert is idempotent (same
                    // product id), so a retry is safe.
                    await completeSheetSave<void>(
                      sheetContext: ctx,
                      screenContext: context,
                      savingMessage: 'Saving product…',
                      savedMessage: isEditing ? '"$name" updated' : '"$name" saved',
                      failedMessage: 'Failed to save product',
                      save: () => context.read<FirebaseService>().saveProduct(
                        id: productId,
                        name: name,
                        barcode: barcode,
                        price: price,
                        costPrice: cost,
                        stock: stock,
                        category: cat,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  /// Barcode-label print: copies stepper + Print. Prints on the saved
  /// USB printer when this phone is the Android connected to it, else
  /// through the shop Wi-Fi relay when the iPhone is paired with it.
  Future<void> _showLabelPrintDialog(
      BuildContext context, Product product) async {
    var copies = 1;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Print labels · ${product.name}',
                style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
              ),
              const SizedBox(height: 4),
              Text(
                '${AppDateUtils.formatCurrency(product.price)} · ${product.barcode}',
                style: const TextStyle(
                    color: GraphiteTheme.slate, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('Copies',
                      style: TextStyle(color: AppTheme.textPrimary)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(CupertinoIcons.minus_circle_fill),
                    color: copies > 1
                        ? GraphiteTheme.platinumLight
                        : GraphiteTheme.slateDim,
                    onPressed: copies > 1
                        ? () => setSheetState(() => copies--)
                        : null,
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('$copies',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.plus_circle_fill),
                    color: AppTheme.primaryCyan,
                    onPressed: copies < 50
                        ? () => setSheetState(() => copies++)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryCyan,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(CupertinoIcons.printer_fill, size: 18),
                  label: const Text('Print',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  onPressed: () => Navigator.pop(ctx, true),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Printing labels…')),
    );
    final result = await _printLabels(product, copies);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.ok
            ? 'Printed $copies label${copies == 1 ? '' : 's'}.'
            : result.message),
        backgroundColor:
            result.ok ? AppTheme.successGreen : AppTheme.errorRed,
      ),
    );
  }

  Future<UsbPrintResult> _printLabels(Product product, int copies) async {
    final settings = await UsbPrinterService().loadSettings();
    if (Platform.isAndroid && settings.device != null) {
      return UsbPrinterService().printBarcodeLabels(
        name: product.name,
        price: product.price,
        barcode: product.barcode,
        copies: copies,
      );
    }
    final relay = settings.pairedRelay;
    if (relay != null) {
      final label = UsbReceiptBuilder.buildBarcodeLabel(
        name: product.name,
        price: product.price,
        barcode: product.barcode,
        paperSize: relay.paperSize,
      );
      final bytes = <int>[];
      for (var i = 0; i < copies; i++) {
        bytes.addAll(label);
      }
      return PrintRelayClient().printBytes(relay, bytes);
    }
    return UsbPrintResult.failure(
      'No USB printer selected. Open USB Printer settings and tap your printer first.',
    );
  }

  /// Bulk edit for the selected products: each field is optional —
  /// empty means "keep each item's current value". Writes go through
  /// the same saveProduct the single-item dialog uses, one per item.
  Future<void> _showBulkEditSheet(
      BuildContext context, List<String> keys) async {
    final service = context.read<FirebaseService>();
    final selected = (service.cachedProducts ?? const <Product>[])
        .where((p) => keys.contains(p.syncKey))
        .toList();
    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Those items are no longer in the catalog.'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }

    final priceCtrl = TextEditingController();
    final costCtrl = TextEditingController();
    final stockCtrl = TextEditingController();
    final categoryCtrl = TextEditingController();
    var saving = false;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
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
                    Text(
                      'Bulk edit · ${selected.length} items',
                      style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
                    ),
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle,
                          color: GraphiteTheme.slate),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  'Leave a field empty to keep each item\u2019s current value.',
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: priceCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Selling price (Rs.)',
                    prefixIcon: Icon(CupertinoIcons.money_dollar),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: costCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Cost price (Rs.)',
                    prefixIcon: Icon(CupertinoIcons.money_dollar),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: stockCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Stock (set to this amount)',
                    prefixIcon: Icon(CupertinoIcons.cube_box),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: categoryCtrl,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    prefixIcon: Icon(CupertinoIcons.tag),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryCyan,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: saving
                        ? null
                        : () async {
                            final price = priceCtrl.text.trim().isEmpty
                                ? null
                                : double.tryParse(priceCtrl.text.trim());
                            final cost = costCtrl.text.trim().isEmpty
                                ? null
                                : double.tryParse(costCtrl.text.trim());
                            final stock = stockCtrl.text.trim().isEmpty
                                ? null
                                : int.tryParse(stockCtrl.text.trim());
                            final category = categoryCtrl.text.trim().isEmpty
                                ? null
                                : categoryCtrl.text.trim();
                            if (price == null &&
                                cost == null &&
                                stock == null &&
                                category == null) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Fill at least one field to change.'),
                                  backgroundColor: AppTheme.errorRed,
                                ),
                              );
                              return;
                            }
                            if ((priceCtrl.text.trim().isNotEmpty &&
                                    price == null) ||
                                (costCtrl.text.trim().isNotEmpty &&
                                    cost == null) ||
                                (stockCtrl.text.trim().isNotEmpty &&
                                    stock == null)) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Check the numbers — one field is not a valid number.'),
                                  backgroundColor: AppTheme.errorRed,
                                ),
                              );
                              return;
                            }
                            setSheetState(() => saving = true);
                            var failed = 0;
                            for (final p in selected) {
                              try {
                                await service.saveProduct(
                                  id: p.syncKey,
                                  name: p.name,
                                  barcode: p.barcode,
                                  price: price ?? p.price,
                                  costPrice: cost ?? p.costPrice,
                                  stock: stock ?? p.stock,
                                  category: category ?? p.category,
                                );
                              } catch (_) {
                                failed++;
                              }
                            }
                            if (ctx.mounted) Navigator.pop(ctx, failed == 0);
                            if (failed > 0 && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Updated ${selected.length - failed} of ${selected.length} items — $failed failed.'),
                                  backgroundColor: AppTheme.errorRed,
                                  duration: const Duration(seconds: 5),
                                ),
                              );
                            }
                          },
                    child: Text(
                      saving
                          ? 'Updating…'
                          : 'Apply to ${selected.length} items',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (applied == true) {
      _exitSelectionMode();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated ${selected.length} items.'),
            backgroundColor: AppTheme.successGreen,
          ),
        );
      }
    }
  }

  /// Confirm dialog + delete. Returns true only when the product was
  /// actually deleted, so the swipe-to-delete row dismisses on success
  /// and snaps back on cancel or failure.
  Future<bool> _confirmDeleteProduct(BuildContext context, Product product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Product?'),
        content: Text('Are you sure you want to delete "${product.name}" (${product.barcode})?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    try {
      await context.read<FirebaseService>().deleteProduct(product.syncKey);
    } catch (e) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete "${product.name}": $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return false;
    }
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Deleted "${product.name}"'),
        backgroundColor: AppTheme.errorRed,
      ),
    );
    return true;
  }

  Widget _buildEmptyState() {
    return const GraphiteEmptyState(
      icon: CupertinoIcons.cube_box,
      title: 'No Catalog Data',
      message: 'Your items database has not been synced from the Electron POS app yet.',
      iconColor: GraphiteTheme.platinum,
    );
  }

  Widget _buildNoResultsState() {
    return GraphiteEmptyState(
      icon: CupertinoIcons.search,
      title: 'No Matching Items',
      message: 'No inventory items match your current query or category filters.',
      iconColor: GraphiteTheme.slate,
      actionLabel: 'Reset Filters',
      actionIcon: CupertinoIcons.arrow_counterclockwise,
      onAction: () {
        setState(() {
          _searchController.clear();
          _searchQuery = '';
          _selectedCategory = 'All';
          _showStockAlertsOnly = false;
        });
      },
    );
  }
}

/// Card showing individual product details
class _ProductCatalogCard extends StatelessWidget {
  final Product product;
  final bool isSelected;
  final bool selectionMode;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onPrintLabels;
  final VoidCallback onLongPress;

  const _ProductCatalogCard({
    required this.product,
    this.isSelected = false,
    this.selectionMode = false,
    required this.onEdit,
    required this.onDelete,
    required this.onPrintLabels,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final bool isLowStock = product.stock > 0 && product.stock < 15;
    final bool isOutOfStock = product.stock == 0;

    Color stockColor = AppTheme.primaryTeal;
    String stockLabel = 'In Stock';
    if (isOutOfStock) {
      stockColor = AppTheme.errorRed;
      stockLabel = 'Out of Stock';
    } else if (isLowStock) {
      stockColor = AppTheme.warningOrange;
      stockLabel = 'Low Stock';
    }

    return GestureDetector(
      onLongPress: onLongPress,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusM),
          side: BorderSide(
            color: isSelected
                ? AppTheme.primaryCyan
                : AppTheme.borderColor,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Padding(
        padding: const EdgeInsets.all(AppTheme.spacingM),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Category Tag, Stock Level Badge & Action Buttons
            Row(
              children: [
                // Category badge — shrinks instead of pushing the
                // stock badge and action buttons off the card.
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: GraphiteTheme.platinumFaint,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: GraphiteTheme.cardBorder, width: 0.5),
                    ),
                    child: Text(
                      product.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GraphiteTheme.captionPlatinum.copyWith(fontSize: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Stock level indicator
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: stockColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: stockColor.withValues(alpha: 0.25), width: 0.5),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: stockColor,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(color: stockColor, blurRadius: 4, spreadRadius: 1),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${product.stock} ($stockLabel)',
                        style: TextStyle(
                          color: stockColor,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                if (selectionMode)
                  Icon(
                    isSelected
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.circle,
                    size: 22,
                    color: isSelected
                        ? AppTheme.primaryCyan
                        : GraphiteTheme.slate,
                  )
                else ...[
                  // Print barcode labels
                  IconButton(
                    icon: const Icon(CupertinoIcons.printer_fill, size: 18, color: GraphiteTheme.slate),
                    onPressed: onPrintLabels,
                    tooltip: 'Print barcode labels',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 12),
                  // Edit button
                  IconButton(
                    icon: const Icon(CupertinoIcons.pencil, size: 18, color: GraphiteTheme.slate),
                    onPressed: onEdit,
                    tooltip: 'Edit Item',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                  const SizedBox(width: 12),
                  // Delete button
                  IconButton(
                    icon: const Icon(CupertinoIcons.trash, size: 18, color: GraphiteTheme.errorRed),
                    onPressed: onDelete,
                    tooltip: 'Delete Item',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppTheme.spacingS),

            // Row 2: Product Name
            Text(
              product.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GraphiteTheme.bodyStrong,
            ),
            const SizedBox(height: AppTheme.spacingXS),

            // Row 3: Barcode
            Row(
              children: [
                const Icon(CupertinoIcons.barcode, size: 14, color: AppTheme.textSecondary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    product.barcode,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.bodySmall.copyWith(fontFamily: 'monospace'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.spacingM),

            const Divider(color: AppTheme.borderColor, height: 1),
            const SizedBox(height: AppTheme.spacingM),

            // Row 4: Pricing Columns (Selling Price, Cost Price, Markup)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Selling Price
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SELLING PRICE',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.labelSmall,
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          CurrencyFormatter.formatCurrency(product.price),
                          maxLines: 1,
                          style: AppTheme.titleLarge.copyWith(color: AppTheme.primaryCyan),
                        ),
                      ),
                    ],
                  ),
                ),
                // Cost Price
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'COST PRICE',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.labelSmall,
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          CurrencyFormatter.formatCurrency(product.costPrice),
                          maxLines: 1,
                          style: AppTheme.titleLarge.copyWith(color: AppTheme.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
                // Markup
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'MARKUP',
                      style: AppTheme.labelSmall,
                    ),
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryTeal.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '+${product.markupPercentage.toStringAsFixed(1)}%',
                        style: AppTheme.labelMedium.copyWith(
                          color: AppTheme.primaryTeal,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppTheme.spacingM),
            _StockStepper(product: product),
          ],
        ),
      ),
      ),
    );
  }
}

/// Quick stock adjust: − / + stepper on each catalog card, writing
/// through the same [FirebaseService.saveProduct] the edit dialog
/// uses (full set with the product's current fields, new stock).
/// A local pending delta keeps rapid taps correct while the stream
/// catches up; a failed write rolls the delta back and says so.
class _StockStepper extends StatefulWidget {
  final Product product;

  const _StockStepper({required this.product});

  @override
  State<_StockStepper> createState() => _StockStepperState();
}

class _StockStepperState extends State<_StockStepper> {
  int _pending = 0;

  @override
  void didUpdateWidget(covariant _StockStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The stream caught up with the saved stock: the pending delta is
    // now baked into the product, so clear it instead of double-counting.
    if (oldWidget.product.stock != widget.product.stock) _pending = 0;
  }

  Future<void> _adjust(int delta) async {
    final next = widget.product.stock + _pending + delta;
    if (next < 0) return;
    setState(() => _pending += delta);
    Haptics.fire(Haptics.tap());
    try {
      final p = widget.product;
      await context.read<FirebaseService>().saveProduct(
            id: p.syncKey,
            name: p.name,
            barcode: p.barcode,
            price: p.price,
            costPrice: p.costPrice,
            stock: next,
            category: p.category,
          );
    } catch (e) {
      if (!mounted) return;
      setState(() => _pending -= delta);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update stock: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.product.stock + _pending;
    return Row(
      children: [
        Text('STOCK', style: AppTheme.labelSmall),
        const Spacer(),
        IconButton(
          icon: const Icon(CupertinoIcons.minus_circle_fill, size: 24),
          color: shown > 0 ? GraphiteTheme.platinumLight : GraphiteTheme.slateDim,
          onPressed: shown > 0 ? () => _adjust(-1) : null,
          tooltip: 'Decrease stock by 1',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 44,
          child: Text(
            '$shown',
            textAlign: TextAlign.center,
            style: AppTheme.titleLarge.copyWith(
              color: shown == 0 ? AppTheme.errorRed : AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        IconButton(
          icon: const Icon(CupertinoIcons.plus_circle_fill, size: 24),
          color: AppTheme.primaryCyan,
          onPressed: () => _adjust(1),
          tooltip: 'Increase stock by 1',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
        ),
      ],
    );
  }
}
