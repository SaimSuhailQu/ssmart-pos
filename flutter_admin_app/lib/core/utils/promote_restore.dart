import 'dart:math';

import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';

/// Restore sources for the 2026-12-11 promote disaster (v2.7.176).
///
/// The repair sheet's cleanup only deletes the wrong copies; the
/// victims' original entries are gone from the server and come back
/// only from two verified sources, never invented:
///
/// 1. The Dec 8 phone Drive backup
///    (`ssmart-pos-backup-20261208-1229-phone.json`): the victim's
///    entries under their QUICK key in the snapshot's `customer_khata`
///    section, minus any row the backup itself had already tombstoned
///    (its `deleted_khata_entries` section). Rows keep their ORIGINAL
///    key, so the restore can never double-add them.
/// 2. The paper book, transcribed from the user's photos of
///    2026-12-11: amounts the backup predates (Dec 9-11). Paper rows
///    have no original key, so each gets one fresh `khata_<ms>_<rand>`
///    key minted ONCE when the preview is built — the sheet keeps the
///    preview rows in state, so a retry reuses the same keys and can
///    never write the same paper row twice.
///
/// Pure helpers — no reads, no writes, unit-tested. The sheet owns the
/// Drive download and the Confirm tap that calls
/// `FirebaseService.restoreKhataEntries`.

/// The Dec 8 phone backup, the last good snapshot before the promote.
const String promoteRestoreDec8BackupFileName =
    'ssmart-pos-backup-20261208-1229-phone.json';

/// One row of a restore preview: the entry map to hand to
/// `restoreKhataEntries`, plus where it came from so the sheet can
/// label it. [entry] always carries its key in `id` and `sync_id`.
class RestorePreviewRow {
  const RestorePreviewRow({
    required this.entry,
    required this.sourceLabel,
  });

  final Map<String, dynamic> entry;

  /// e.g. 'Backup Dec 8' or 'Paper book Dec 9'.
  final String sourceLabel;

  String get key =>
      (entry['id'] ?? entry['sync_id'] ?? '').toString();

  double get amount {
    final raw = entry['amount'];
    if (raw is num) return raw.toDouble();
    return double.tryParse(raw?.toString() ?? '') ?? 0;
  }

  String get type => (entry['type']?.toString() ?? 'LOAN').toUpperCase();

  bool get isLoan => type == 'LOAN';

  /// Book date of the row, from its timestamp; null when unparsable.
  DateTime? get date {
    final raw = entry['timestamp']?.toString() ?? '';
    return DateTime.tryParse(raw);
  }
}

/// Extract one victim's entries from a downloaded backup snapshot's
/// `data` map. Reads `data['customer_khata'][victim.quickKey]` only —
/// never another customer's ledger — and drops any row the backup
/// itself had tombstoned under
/// `data['deleted_khata_entries'][victim.quickKey]`, plus any row that
/// is not entry-shaped. Rows keep their original key (`id`/`sync_id`
/// filled from the map key when the row does not carry them). Returns
/// the rows sorted by timestamp, oldest first. Empty when the backup
/// holds nothing for this victim — never an error, never invented.
List<RestorePreviewRow> extractVictimBackupEntries({
  required Map<String, dynamic> snapshotData,
  required PromoteVictim victim,
}) {
  final khata = snapshotData['customer_khata'];
  if (khata is! Map) return const [];
  final ledger = khata[victim.quickKey];
  if (ledger is! Map) return const [];
  final deleted = snapshotData['deleted_khata_entries'];
  final tombstoned = <String>{};
  if (deleted is Map) {
    final victimTombs = deleted[victim.quickKey];
    if (victimTombs is Map) {
      tombstoned.addAll(victimTombs.keys.map((k) => k.toString()));
    } else if (victimTombs is List) {
      tombstoned.addAll(
          victimTombs.map((k) => k.toString()));
    }
  }
  final rows = <RestorePreviewRow>[];
  ledger.forEach((rawKey, rawValue) {
    final key = rawKey.toString();
    if (tombstoned.contains(key)) return;
    if (rawValue is! Map) return;
    final entry = Map<String, dynamic>.from(rawValue);
    entry['id'] ??= key;
    entry['sync_id'] ??= key;
    if (tombstoned.contains(entry['id']?.toString()) ||
        tombstoned.contains(entry['sync_id']?.toString())) {
      return;
    }
    if (!isEntryShaped(entry)) return;
    rows.add(RestorePreviewRow(entry: entry, sourceLabel: 'Backup Dec 8'));
  });
  rows.sort((a, b) {
    final da = a.date;
    final db = b.date;
    if (da == null && db == null) return a.key.compareTo(b.key);
    if (da == null) return 1;
    if (db == null) return -1;
    final byDate = da.compareTo(db);
    return byDate != 0 ? byDate : a.key.compareTo(b.key);
  });
  return rows;
}

/// Paper-book amounts transcribed from the user's photos of the paper
/// khata book (2026-12-11), for the victim whose record still exists.
/// Ramzan only in this release: Waleed, Naji and Imam have no customer
/// record anymore, and the restore refuses without one, so their paper
/// amounts have no restore path yet.
///
/// Ramzan, all LOAN (udhaar): Dec 9: 70, 40; Dec 10: 35, 50, 10;
/// Dec 11: 70 — Rs. 275 in total. Timestamps are noon on the book
/// date, the same convention `recordKhataTransaction` uses for a
/// supplied entry date. Each row gets one fresh key here — call this
/// ONCE per preview and keep the returned rows; calling it again
/// mints different keys for the same paper rows.
List<RestorePreviewRow> paperBookEntriesForVictim(PromoteVictim victim) {
  if (victim.newKey != '1797010264433') return const [];
  const dated = <(int year, int month, int day, double amount)>[
    (2026, 12, 9, 70),
    (2026, 12, 9, 40),
    (2026, 12, 10, 35),
    (2026, 12, 10, 50),
    (2026, 12, 10, 10),
    (2026, 12, 11, 70),
  ];
  final random = Random();
  return dated.map((row) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = 'khata_${now}_${random.nextInt(1 << 32)}';
    final stamp = DateTime(row.$1, row.$2, row.$3, 12).toIso8601String();
    return RestorePreviewRow(
      entry: {
        'id': key,
        'sync_id': key,
        'amount': row.$4,
        'type': 'LOAN',
        'timestamp': stamp,
        'payment_method': 'Khata (Udhaar)',
        'notes': 'Paper book Dec ${row.$3}',
      },
      sourceLabel: 'Paper book Dec ${row.$3}',
    );
  }).toList();
}

/// Merge backup rows and paper rows into one preview, oldest first.
/// The caller keeps the returned list: the paper rows' minted keys
/// must survive a retry unchanged.
List<RestorePreviewRow> buildRestorePreview({
  required List<RestorePreviewRow> backupRows,
  required List<RestorePreviewRow> paperRows,
}) {
  final all = [...backupRows, ...paperRows];
  all.sort((a, b) {
    final da = a.date;
    final db = b.date;
    if (da == null && db == null) return a.key.compareTo(b.key);
    if (da == null) return 1;
    if (db == null) return -1;
    final byDate = da.compareTo(db);
    return byDate != 0 ? byDate : a.key.compareTo(b.key);
  });
  return all;
}
