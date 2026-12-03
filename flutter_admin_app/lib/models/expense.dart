class ExpenseModel {
  final int id;

  /// Realtime Database node key under `expenses/` — the authoritative path
  /// segment for delete/update. It is the map key the record was read
  /// under, which for desktop-written rows is NOT the numeric [id]
  /// (desktop rows are keyed by SQLite id while the stored `id` field
  /// can be a different value, so delete/update under [id] missed).
  final String key;
  final double amount;
  final String description;
  final String category;
  final String loggedBy;
  final String timestamp;

  /// How the expense was paid ('Cash', 'Bank Transfer', 'JazzCash',
  /// 'EasyPaisa', 'Card', 'Cheque'). Additive (v2.7.25): rows written
  /// before the field existed carry no value and read as 'Cash' — the
  /// historical default — so legacy expenses keep reducing drawer
  /// cash exactly as before. Daily Cash buckets by it: cash methods
  /// reduce the drawer, online methods reduce the online balance.
  final String paymentMethod;

  String get date => timestamp;

  /// The DB path segment to use for mutations.
  String get dbKey => key;

  ExpenseModel({
    required this.id,
    String? key,
    required this.amount,
    required this.description,
    required this.category,
    required this.loggedBy,
    required this.timestamp,
    this.paymentMethod = 'Cash',
  }) : key = (key != null && key.isNotEmpty) ? key : id.toString();

  factory ExpenseModel.fromJson(String id, Map<dynamic, dynamic> json) {
    return ExpenseModel(
      id: int.tryParse(id) ?? (json['id'] is int ? json['id'] : 0),
      key: id,
      amount: (json['amount'] is num) ? (json['amount'] as num).toDouble() : 0.0,
      description: json['description']?.toString() ?? '',
      category: json['category']?.toString() ?? 'Others',
      loggedBy: json['logged_by']?.toString() ?? json['loggedBy']?.toString() ?? 'Staff',
      timestamp: json['timestamp']?.toString() ?? DateTime.now().toIso8601String(),
      paymentMethod: json['payment_method']?.toString() ??
          json['paymentMethod']?.toString() ??
          'Cash',
    );
  }
}
