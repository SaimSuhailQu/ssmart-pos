class CustomerModel {
  /// Neutral label for a record that carries no name (v2.7.168).
  /// Identity is (record key + name) — phone is never an identity key —
  /// so a nameless record must never render as 'Customer': that word
  /// impersonates a person and, worse, is the legacy poison value the
  /// quick-khata name logic must ignore (see [QuickKhata.fallbackName]).
  /// 'Unnamed' says plainly that no name is on file.
  static const String unnamedLabel = 'Unnamed';

  final String id;
  /// Realtime Database node key under `customers/`. This is the authoritative
  /// path segment for delete/edit/khata operations. It can differ from [id]
  /// (e.g. desktop-created records use push keys like `-NxYz...` while the
  /// stored numeric `id` field is just a legacy business identifier).
  final String key;
  final String name;
  final String phone;
  final String email;
  final int points;
  final double balance;

  /// Millisecond epoch of the last edit on any device; the desktop's
  /// cloud-first sync compares it so a stale copy never overwrites a
  /// newer edit. 0 means "unknown age" (rows written before v2.6.11).
  final int updatedAt;

  CustomerModel({
    required this.id,
    String? key,
    required this.name,
    required this.phone,
    required this.email,
    required this.points,
    required this.balance,
    this.updatedAt = 0,
  }) : key = (key != null && key.isNotEmpty) ? key : id;

  /// Convenience: the DB path segment to use for mutations.
  String get dbKey => key;

  CustomerModel copyWith({
    String? id,
    String? key,
    String? name,
    String? phone,
    String? email,
    int? points,
    double? balance,
    int? updatedAt,
  }) {
    return CustomerModel(
      id: id ?? this.id,
      key: key ?? this.key,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      points: points ?? this.points,
      balance: balance ?? this.balance,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory CustomerModel.fromJson(String key, Map<dynamic, dynamic> json) {
    final rawId = json['id']?.toString();
    final actualId = (rawId != null && rawId.isNotEmpty && rawId != '0') ? rawId : key;
    return CustomerModel(
      id: actualId,
      key: key,
      name: json['name']?.toString() ?? unnamedLabel,
      phone: json['phone']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      points: (json['points'] is num)
          ? (json['points'] as num).toInt()
          : (int.tryParse(json['points']?.toString() ?? '0') ?? 0),
      balance: (json['balance'] is num)
          ? (json['balance'] as num).toDouble()
          : (double.tryParse(json['balance']?.toString() ?? '0') ?? 0.0),
      updatedAt: (json['updated_at'] is num)
          ? (json['updated_at'] as num).toInt()
          : (int.tryParse(json['updated_at']?.toString() ?? '0') ?? 0),
    );
  }
}
