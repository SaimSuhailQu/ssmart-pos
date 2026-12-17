import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart';

class VendorModel {
  final int id;
  /// Realtime Database node key under `vendors/`. The authoritative path
  /// segment for save/delete. Desktop-created vendors use push keys
  /// (`-NxYz...`) that cannot be parsed into the numeric [id], so relying on
  /// [id] alone silently misses the real node (delete no-ops, edits duplicate).
  final String key;
  final String name;
  final String contact;
  final String category;
  final double outstandingBalance;
  final int poCount;

  VendorModel({
    required this.id,
    String? key,
    required this.name,
    required this.contact,
    required this.category,
    this.outstandingBalance = 0.0,
    this.poCount = 0,
  }) : key = (key != null && key.isNotEmpty) ? key : id.toString();

  /// Convenience: the DB path segment to use for mutations.
  String get dbKey => key;

  factory VendorModel.fromJson(String id, Map<dynamic, dynamic> json) {
    final parsedId = int.tryParse(id) ??
        (json['id'] is int
            ? json['id'] as int
            : int.tryParse(json['id']?.toString() ?? '') ?? 0);

    return VendorModel(
      id: parsedId,
      key: id,
      name: json['name']?.toString().trim().isNotEmpty == true
          ? json['name'].toString().trim()
          : 'Vendor $parsedId',
      contact: json['contact']?.toString().trim() ??
          json['phone']?.toString().trim() ??
          '',
      category: json['category']?.toString().trim().isNotEmpty == true
          ? json['category'].toString().trim()
          : 'General',
      outstandingBalance: (json['outstanding_balance'] is num)
          ? (json['outstanding_balance'] as num).toDouble()
          : (double.tryParse(json['outstanding_balance']?.toString() ?? '') ?? 0.0),
      poCount: (json['po_count'] is int)
          ? json['po_count'] as int
          : (int.tryParse(json['po_count']?.toString() ?? '') ?? 0),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'contact': contact,
      'category': category,
    };
  }

  VendorModel copyWith({
    int? id,
    String? key,
    String? name,
    String? contact,
    String? category,
    double? outstandingBalance,
    int? poCount,
  }) {
    return VendorModel(
      id: id ?? this.id,
      key: key ?? this.key,
      name: name ?? this.name,
      contact: contact ?? this.contact,
      category: category ?? this.category,
      outstandingBalance: outstandingBalance ?? this.outstandingBalance,
      poCount: poCount ?? this.poCount,
    );
  }
}

class PurchaseOrderModel {
  final String key;
  final int id;
  final int vendorId;
  final String vendorName;
  final String contactPerson;
  final String phone;
  final String email;
  final String notes;
  final String status;
  final double totalCost;
  final double paidAmount;
  final String paymentStatus;
  final String timestamp;
  final String? createdAt;
  final String? billUrl;
  final List<dynamic> items;
  final List<dynamic> payments;
  final List<dynamic> orderEntries;

  PurchaseOrderModel({
    String? key,
    required this.id,
    required this.vendorId,
    required this.vendorName,
    required this.contactPerson,
    required this.phone,
    required this.email,
    required this.notes,
    required this.status,
    required this.totalCost,
    required this.paidAmount,
    required this.paymentStatus,
    required this.timestamp,
    this.createdAt,
    this.billUrl,
    required this.items,
    required this.payments,
    required this.orderEntries,
  }) : key = (key != null && key.isNotEmpty) ? key : id.toString();

  double get balanceDue => (totalCost - paidAmount).clamp(0.0, double.infinity);
  bool get isPaid => balanceDue <= 0 && totalCost > 0;
  bool get isReceived => status.toLowerCase() == 'received';

  factory PurchaseOrderModel.fromJson(String id, Map<dynamic, dynamic> json) {
    final parsedId = int.tryParse(id) ??
        (json['id'] is int
            ? json['id'] as int
            : int.tryParse(json['id']?.toString() ?? '') ?? 0);

    final parsedVendorId = json['vendor_id'] is int
        ? json['vendor_id'] as int
        : (int.tryParse(json['vendor_id']?.toString() ?? '') ?? 0);

    final rawCost = json['total_cost'] ?? json['total_amount'] ?? json['amount'];
    final double totalCost = (rawCost is num)
        ? rawCost.toDouble()
        : (double.tryParse(rawCost?.toString() ?? '') ?? 0.0);

    final rawPaid = json['paid_amount'] ?? json['amount_paid'];
    final double paidAmount = (rawPaid is num)
        ? rawPaid.toDouble()
        : (double.tryParse(rawPaid?.toString() ?? '') ?? 0.0);

    final String phone = json['phone']?.toString().trim() ??
        json['vendor_contact']?.toString().trim() ??
        json['contact']?.toString().trim() ??
        '';

    final String vendorName = json['vendor_name']?.toString().trim().isNotEmpty == true
        ? json['vendor_name'].toString().trim()
        : 'Vendor #$parsedVendorId';

    final String contactPerson = json['contact_person']?.toString().trim().isNotEmpty == true
        ? json['contact_person'].toString().trim()
        : vendorName;

    // Normalizing payments list. Shared poList rule: a keyed-map row
    // without an `id` field takes its Firebase key as its `id`, so the
    // sheet's `row['id'] ?? idx` identification passes the key — the
    // same identity the edit/delete lookup matches on — instead of a
    // position that only holds on the copy the screen read.
    final List<dynamic> paymentsList = poList(json['payments']);

    // Normalizing items list
    List<dynamic> itemsList = [];
    if (json['items'] is List) {
      itemsList = json['items'] as List;
    } else if (json['items'] is Map) {
      (json['items'] as Map).forEach((_, v) {
        if (v != null) itemsList.add(v);
      });
    }

    // Normalizing order entries list. Same shared poList rule as
    // payments: a keyed-map row takes its Firebase key as its `id`.
    final List<dynamic> entriesList = poList(json['order_entries']);

    return PurchaseOrderModel(
      key: id.toString(),
      id: parsedId,
      vendorId: parsedVendorId,
      vendorName: vendorName,
      contactPerson: contactPerson,
      phone: phone,
      email: json['email']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      status: json['status']?.toString().isNotEmpty == true
          ? json['status'].toString()
          : 'Pending',
      totalCost: totalCost,
      paidAmount: paidAmount,
      paymentStatus: json['payment_status']?.toString().isNotEmpty == true
          ? json['payment_status'].toString()
          : (totalCost > 0 && paidAmount >= totalCost
              ? 'Paid'
              : (paidAmount > 0 ? 'Partially Paid' : 'Unpaid')),
      timestamp: json['timestamp']?.toString() ?? DateTime.now().toIso8601String(),
      createdAt: json['created_at']?.toString(),
      billUrl: json['bill_url']?.toString(),
      items: itemsList,
      payments: paymentsList,
      orderEntries: entriesList,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vendor_id': vendorId,
      'vendor_name': vendorName,
      'contact_person': contactPerson,
      'phone': phone,
      'email': email,
      'notes': notes,
      'status': status,
      'total_cost': totalCost,
      'total_amount': totalCost,
      'paid_amount': paidAmount,
      'payment_status': paymentStatus,
      'timestamp': timestamp,
      if (createdAt != null) 'created_at': createdAt,
      'bill_url': billUrl,
      'items': items,
      'payments': payments,
      'order_entries': orderEntries,
    };
  }

  PurchaseOrderModel copyWith({
    String? key,
    int? id,
    int? vendorId,
    String? vendorName,
    String? contactPerson,
    String? phone,
    String? email,
    String? notes,
    String? status,
    double? totalCost,
    double? paidAmount,
    String? paymentStatus,
    String? timestamp,
    String? createdAt,
    String? billUrl,
    List<dynamic>? items,
    List<dynamic>? payments,
    List<dynamic>? orderEntries,
  }) {
    return PurchaseOrderModel(
      key: key ?? this.key,
      id: id ?? this.id,
      vendorId: vendorId ?? this.vendorId,
      vendorName: vendorName ?? this.vendorName,
      contactPerson: contactPerson ?? this.contactPerson,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      notes: notes ?? this.notes,
      status: status ?? this.status,
      totalCost: totalCost ?? this.totalCost,
      paidAmount: paidAmount ?? this.paidAmount,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      timestamp: timestamp ?? this.timestamp,
      createdAt: createdAt ?? this.createdAt,
      billUrl: billUrl ?? this.billUrl,
      items: items ?? this.items,
      payments: payments ?? this.payments,
      orderEntries: orderEntries ?? this.orderEntries,
    );
  }
}
