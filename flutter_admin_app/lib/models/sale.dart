/// Model class representing a sale transaction
/// This matches the Electron POS app's Sale interface and Firebase structure
class Sale {
  final String id;
  final double subtotal;
  final double tax;
  final double discount;
  final double total;
  final String paymentMethod;
  final double amountTendered;
  final double changeGiven;
  final String timestamp;
  final String? storeBranch;
  final int? userId;
  final String? userName;
  final String? customerId;
  final String? customerName;
  final String? customerPhone;
  final List<SaleItem>? items;
  final List<PaymentDetail>? payments;

  /// The checkout-attempt id that produced this sale, when the writer
  /// supplied one (v2.7.36+). Stored as `client_tx_id` so a retried
  /// submit can be traced to the sale it already made. Null for sales
  /// written before attempt ids existed.
  final String? clientTxId;

  Sale({
    required this.id,
    required this.subtotal,
    required this.tax,
    required this.discount,
    required this.total,
    required this.paymentMethod,
    required this.amountTendered,
    required this.changeGiven,
    required this.timestamp,
    this.storeBranch,
    this.userId,
    this.userName,
    this.customerId,
    this.customerName,
    this.customerPhone,
    this.items,
    this.payments,
    this.clientTxId,
  });

  /// Create Sale from Firebase Realtime Database snapshot safely
  factory Sale.fromJson(String id, Map<dynamic, dynamic> json) {
    return Sale(
      id: id,
      subtotal: _toDouble(json['subtotal']),
      tax: _toDouble(json['tax']),
      discount: _toDouble(json['discount']),
      total: _toDouble(json['total']),
      paymentMethod: _toString(json['payment_method'], 'Cash'),
      amountTendered: _toDouble(json['amount_tendered']),
      changeGiven: _toDouble(json['change_given']),
      timestamp: _toString(json['timestamp']),
      storeBranch: json['store_branch'] != null ? _toString(json['store_branch']) : null,
      userId: json['user_id'] != null ? _toInt(json['user_id']) : null,
      userName: json['user_name'] != null ? _toString(json['user_name']) : null,
      customerId: json['customer_id'] != null ? _toString(json['customer_id']) : null,
      customerName: json['customer_name'] != null ? _toString(json['customer_name']) : null,
      customerPhone: json['customer_phone'] != null ? _toString(json['customer_phone']) : null,
      items: _parseItems(json['items']),
      payments: _parsePayments(json['payments']),
      clientTxId: json['client_tx_id']?.toString(),
    );
  }

  /// Copy of this sale re-bucketed as Khata (Udhaar): the method and
  /// the first payment leg become 'Khata (Udhaar)', everything else —
  /// totals, items, timestamp, customer, stock effect (none: this is
  /// a record edit, not a new sale) — is unchanged. Used by "Move to
  /// Khata" for sales the retry bug saved as Cash. Later legs, if a
  /// split payment ever has them, are left exactly as recorded.
  Sale withKhataMethod() {
    const khataMethod = 'Khata (Udhaar)';
    final legs = payments;
    final updatedLegs = (legs == null || legs.isEmpty)
        ? <PaymentDetail>[PaymentDetail(method: khataMethod, amount: total)]
        : <PaymentDetail>[
            for (var i = 0; i < legs.length; i++)
              if (i == 0)
                PaymentDetail(method: khataMethod, amount: legs[i].amount)
              else
                legs[i],
          ];
    return Sale(
      id: id,
      subtotal: subtotal,
      tax: tax,
      discount: discount,
      total: total,
      paymentMethod: khataMethod,
      amountTendered: amountTendered,
      changeGiven: changeGiven,
      timestamp: timestamp,
      storeBranch: storeBranch,
      userId: userId,
      userName: userName,
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      items: items,
      payments: updatedLegs,
      clientTxId: clientTxId,
    );
  }

  /// Convert Sale to JSON for Firebase
  Map<String, dynamic> toJson() {
    // `ts` (epoch millis) is the canonical timestamp for future server-side
    // date queries: the `timestamp` string is ambiguous across writers
    // (mobile ISO local wall-clock vs desktop SQLite UTC strings), while
    // `ts` is one number. Computed on-device, so local wall-clock ISO
    // strings parse correctly; unparseable timestamps omit `ts` (never guess).
    final ts = DateTime.tryParse(timestamp)?.millisecondsSinceEpoch;
    return {
      'id': id,
      'subtotal': subtotal,
      'tax': tax,
      'discount': discount,
      'total': total,
      'payment_method': paymentMethod,
      'amount_tendered': amountTendered,
      'change_given': changeGiven,
      'timestamp': timestamp,
      if (ts != null) 'ts': ts,
      if (storeBranch != null) 'store_branch': storeBranch,
      if (userId != null) 'user_id': userId,
      if (userName != null) 'user_name': userName,
      if (customerId != null) 'customer_id': customerId,
      if (customerName != null) 'customer_name': customerName,
      if (customerPhone != null) 'customer_phone': customerPhone,
      if (items != null) 'items': items!.map((i) => i.toJson()).toList(),
      if (payments != null) 'payments': payments!.map((p) => p.toJson()).toList(),
      if (clientTxId != null) 'client_tx_id': clientTxId,
    };
  }

  /// Parse items array from Firebase data
  static List<SaleItem>? _parseItems(dynamic itemsData) {
    if (itemsData == null) return null;

    try {
      if (itemsData is List) {
        return itemsData
            .where((item) => item != null && item is Map)
            .map((item) => SaleItem.fromJson(item as Map<dynamic, dynamic>))
            .toList();
      } else if (itemsData is Map) {
        return itemsData.values
            .where((item) => item != null && item is Map)
            .map((item) => SaleItem.fromJson(item as Map<dynamic, dynamic>))
            .toList();
      }
    } catch (e) {
      print('Error parsing items: $e');
    }
    return null;
  }

  /// Parse payments array from Firebase data
  static List<PaymentDetail>? _parsePayments(dynamic paymentsData) {
    if (paymentsData == null) return null;

    try {
      if (paymentsData is List) {
        return paymentsData
            .where((payment) => payment != null && payment is Map)
            .map((payment) => PaymentDetail.fromJson(payment as Map<dynamic, dynamic>))
            .toList();
      } else if (paymentsData is Map) {
        return paymentsData.values
            .where((payment) => payment != null && payment is Map)
            .map((payment) => PaymentDetail.fromJson(payment as Map<dynamic, dynamic>))
            .toList();
      }
    } catch (e) {
      print('Error parsing payments: $e');
    }
    return null;
  }

  /// Create a copy with modified fields
  Sale copyWith({
    String? id,
    double? subtotal,
    double? tax,
    double? discount,
    double? total,
    String? paymentMethod,
    double? amountTendered,
    double? changeGiven,
    String? timestamp,
    String? storeBranch,
    int? userId,
    String? userName,
    String? customerId,
    String? customerName,
    String? customerPhone,
    List<SaleItem>? items,
    List<PaymentDetail>? payments,
    String? clientTxId,
  }) {
    return Sale(
      id: id ?? this.id,
      subtotal: subtotal ?? this.subtotal,
      tax: tax ?? this.tax,
      discount: discount ?? this.discount,
      total: total ?? this.total,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      amountTendered: amountTendered ?? this.amountTendered,
      changeGiven: changeGiven ?? this.changeGiven,
      timestamp: timestamp ?? this.timestamp,
      storeBranch: storeBranch ?? this.storeBranch,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      customerId: customerId ?? this.customerId,
      customerName: customerName ?? this.customerName,
      customerPhone: customerPhone ?? this.customerPhone,
      items: items ?? this.items,
      payments: payments ?? this.payments,
      clientTxId: clientTxId ?? this.clientTxId,
    );
  }

  /// Bill total corroborated by the sale's own data: the stored total,
  /// the items sum (price × qty) and the payments sum, whichever is
  /// largest. The stored total can read 0 from a stale SDK snapshot
  /// for a sale the server holds in full (2026-12-12: linking Bablo's
  /// Rs. 2,310 bill was refused as "a bill of Rs. 0"), so a link
  /// guard must not trust the stored total alone — any figure that
  /// covers the amount corroborates it. A sale with no figure at all
  /// corroborates 0. The items sum is the pre-discount subtotal, so
  /// on a discounted bill it can sit above the stored total; the
  /// amount itself always comes from the Day Udhaar row computation,
  /// never from this ceiling.
  double get corroboratedTotal {
    var best = total;
    final itemList = items;
    if (itemList != null) {
      var sum = 0.0;
      for (final item in itemList) {
        sum += item.total;
      }
      if (sum > best) best = sum;
    }
    final paymentList = payments;
    if (paymentList != null) {
      var sum = 0.0;
      for (final payment in paymentList) {
        sum += payment.amount;
      }
      if (sum > best) best = sum;
    }
    return best;
  }

  /// True when this Sale holds no figures at all: a zero stored total
  /// with no items and no payments. A real sale always carries at
  /// least one figure — a discounted bill can total 0 but still has
  /// items. Used where a one-shot SDK re-read must not be trusted:
  /// on 2026-12-12 such a re-read returned an all-zero sale for a bill
  /// the server held in full, and callers that believed it skipped the
  /// khata leg or cached a zero sale as the retry result. An empty
  /// read is treated as "not found", never as a real sale.
  bool get isEmptyRead =>
      total <= 0.005 &&
      (items == null || items!.isEmpty) &&
      (payments == null || payments!.isEmpty);
}

/// Individual item in a sale
class SaleItem {
  final int productId;
  final String productName;
  final String? productBarcode;
  final String? productCategory;
  final int quantity;
  final double price;

  SaleItem({
    required this.productId,
    required this.productName,
    this.productBarcode,
    this.productCategory,
    required this.quantity,
    required this.price,
  });

  factory SaleItem.fromJson(Map<dynamic, dynamic> json) {
    return SaleItem(
      productId: _toInt(json['product_id'] ?? json['productId']),
      productName: _toString(json['product_name'] ?? json['productName'] ?? json['name'], 'Unknown Item'),
      productBarcode: json['product_barcode'] != null || json['barcode'] != null
          ? _toString(json['product_barcode'] ?? json['barcode'])
          : null,
      productCategory: json['product_category'] != null || json['category'] != null
          ? _toString(json['product_category'] ?? json['category'])
          : null,
      quantity: _toInt(json['qty'] ?? json['quantity'] ?? 1, fallback: 1),
      price: _toDouble(json['price']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'product_id': productId,
      'product_name': productName,
      if (productBarcode != null) 'product_barcode': productBarcode,
      if (productCategory != null) 'product_category': productCategory,
      'qty': quantity,
      'price': price,
    };
  }

  /// Calculate total for this item
  double get total => price * quantity;
}

/// Payment detail in a sale (for split payments)
class PaymentDetail {
  final String method;
  final double amount;

  PaymentDetail({
    required this.method,
    required this.amount,
  });

  factory PaymentDetail.fromJson(Map<dynamic, dynamic> json) {
    return PaymentDetail(
      method: _toString(json['method'] ?? json['payment_method'], 'Cash'),
      amount: _toDouble(json['amount']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'method': method,
      'amount': amount,
    };
  }
}

// Type parsing helpers
double _toDouble(dynamic val) {
  if (val == null) return 0.0;
  if (val is double) return val;
  if (val is int) return val.toDouble();
  if (val is num) return val.toDouble();
  if (val is String) {
    return double.tryParse(val.trim()) ?? 0.0;
  }
  return 0.0;
}

int _toInt(dynamic val, {int fallback = 0}) {
  if (val == null) return fallback;
  if (val is int) return val;
  if (val is num) return val.toInt();
  if (val is String) {
    return int.tryParse(val.trim()) ?? (double.tryParse(val.trim())?.toInt() ?? fallback);
  }
  return fallback;
}

String _toString(dynamic val, [String fallback = '']) {
  if (val == null) return fallback;
  final s = val.toString().trim();
  return s.isEmpty ? fallback : s;
}
