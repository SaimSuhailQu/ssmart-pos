/// Model class representing a Daily Closing record
class DailyClosingModel {
  final String id;
  final String date; // Format: YYYY-MM-DD
  final double total;
  final double cashAmount;
  final double onlineAmount;
  final String notes;
  final String loggedBy;
  final String timestamp;

  /// The saved pile the shopkeeper counted by hand for this day, or
  /// null when they have not counted it (v2.7.100, the AI brain's
  /// pile check). Null is not zero — it means "not counted". The
  /// brain compares it against the app's pile and flags a gap; it
  /// never enters the day model, so no figure moves.
  final double? countedPile;

  DailyClosingModel({
    required this.id,
    required this.date,
    required this.total,
    this.cashAmount = 0.0,
    this.onlineAmount = 0.0,
    this.notes = '',
    this.loggedBy = 'Admin',
    required this.timestamp,
    this.countedPile,
  });

  factory DailyClosingModel.fromJson(String id, Map<dynamic, dynamic> json) {
    final rawDate = json['date']?.toString();
    final rawTimestamp = json['timestamp']?.toString() ?? DateTime.now().toIso8601String();
    
    String resolvedDate = rawDate ?? '';
    if (resolvedDate.isEmpty) {
      try {
        final dt = DateTime.parse(rawTimestamp);
        resolvedDate = '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
      } catch (_) {
        resolvedDate = DateTime.now().toIso8601String().substring(0, 10);
      }
    }

    return DailyClosingModel(
      id: id,
      date: resolvedDate,
      total: (json['total'] is num)
          ? (json['total'] as num).toDouble()
          : (double.tryParse(json['total']?.toString() ?? '0') ?? 0.0),
      cashAmount: (json['cash_amount'] is num)
          ? (json['cash_amount'] as num).toDouble()
          : (double.tryParse(json['cash_amount']?.toString() ?? '0') ?? 0.0),
      onlineAmount: (json['online_amount'] is num)
          ? (json['online_amount'] as num).toDouble()
          : (double.tryParse(json['online_amount']?.toString() ?? '0') ?? 0.0),
      notes: json['notes']?.toString() ?? '',
      loggedBy: json['logged_by']?.toString() ?? 'Admin',
      timestamp: rawTimestamp,
      countedPile: (json['counted_pile'] is num)
          ? (json['counted_pile'] as num).toDouble()
          : (double.tryParse(json['counted_pile']?.toString() ?? '')),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'date': date,
      'total': total,
      'cash_amount': cashAmount,
      'online_amount': onlineAmount,
      'notes': notes,
      'logged_by': loggedBy,
      'timestamp': timestamp,
      // Omitted when null: a full-record set must not write a null
      // over a counted pile another device saved, and a null here
      // means "not counted", not a value.
      if (countedPile != null) 'counted_pile': countedPile,
    };
  }

  DailyClosingModel copyWith({
    String? id,
    String? date,
    double? total,
    double? cashAmount,
    double? onlineAmount,
    String? notes,
    String? loggedBy,
    String? timestamp,
    double? countedPile,
  }) {
    return DailyClosingModel(
      id: id ?? this.id,
      date: date ?? this.date,
      total: total ?? this.total,
      cashAmount: cashAmount ?? this.cashAmount,
      onlineAmount: onlineAmount ?? this.onlineAmount,
      notes: notes ?? this.notes,
      loggedBy: loggedBy ?? this.loggedBy,
      timestamp: timestamp ?? this.timestamp,
      countedPile: countedPile ?? this.countedPile,
    );
  }
}
