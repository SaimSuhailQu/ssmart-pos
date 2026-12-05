/// Backup history: a Git-style log of what each snapshot changed.
///
/// After every successful Drive upload, the snapshot's per-record
/// manifest (record key -> content hash, per node) is compared with
/// the previous backup's manifest and the delta is recorded: how many
/// records were added, changed, or removed in each section. The
/// manifest and the history live in one JSON file in the app
/// documents directory, capped at the newest 50 entries. A failed
/// upload never advances the baseline, so the next backup still
/// reports the changes the failed one missed.
///
/// Hashes must be stable across app launches: Dart's String.hashCode
/// is not, so this file implements FNV-1a over the UTF-8 bytes.
/// The pure logic (hash, manifest, diff) is unit-tested in
/// test/backup_history_test.dart; the file IO is best-effort only.
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Error from a Drive backup or restore step, with a message written
/// in plain words: callers show [message] as-is. Lives here (rather
/// than in drive_backup.dart) so the snapshot parser below can throw
/// it without a circular import — drive_backup.dart imports this file.
class DriveBackupException implements Exception {
  final String message;
  final String code;

  const DriveBackupException(this.message, {required this.code});

  @override
  String toString() => message;
}

/// FNV-1a 64-bit hash, hex-encoded. Deterministic across runs and
/// platforms for the same input.
String stableHash(String input) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (final byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * prime) & 0xFFFFFFFFFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

class BackupChange {
  final String node;
  final int added;
  final int changed;
  final int removed;

  const BackupChange({
    required this.node,
    required this.added,
    required this.changed,
    required this.removed,
  });

  bool get isEmpty => added == 0 && changed == 0 && removed == 0;

  Map<String, dynamic> toJson() => {
        'node': node,
        'added': added,
        'changed': changed,
        'removed': removed,
      };

  factory BackupChange.fromJson(Map<String, dynamic> json) => BackupChange(
        node: json['node'] as String? ?? '',
        added: json['added'] as int? ?? 0,
        changed: json['changed'] as int? ?? 0,
        removed: json['removed'] as int? ?? 0,
      );
}

/// Record key -> content hash, per node. A node's value is a map of
/// records (the usual RTDB shape), a list (indexed by position), or a
/// scalar (a single pseudo-record under the empty key).
Map<String, Map<String, String>> buildManifest(
  Map<String, dynamic> jsonableData,
) {
  final manifest = <String, Map<String, String>>{};
  for (final entry in jsonableData.entries) {
    final value = entry.value;
    final records = <String, String>{};
    if (value is Map) {
      for (final record in value.entries) {
        records[record.key.toString()] =
            stableHash(jsonEncode(record.value));
      }
    } else if (value is List) {
      for (var i = 0; i < value.length; i++) {
        records['$i'] = stableHash(jsonEncode(value[i]));
      }
    } else if (value != null) {
      records[''] = stableHash(jsonEncode(value));
    }
    manifest[entry.key] = records;
  }
  return manifest;
}

/// Diff two manifests. Nodes are compared by record key; a key in
/// only the new manifest is added, in only the old one removed, in
/// both with a different hash changed. Only nodes with a delta are
/// returned, sorted by node name.
List<BackupChange> diffManifests(
  Map<String, Map<String, String>> previous,
  Map<String, Map<String, String>> current,
) {
  final changes = <BackupChange>[];
  final nodes = {...previous.keys, ...current.keys}.toList()..sort();
  for (final node in nodes) {
    final oldRecords = previous[node] ?? const {};
    final newRecords = current[node] ?? const {};
    var added = 0;
    var changed = 0;
    var removed = 0;
    for (final key in newRecords.keys) {
      if (!oldRecords.containsKey(key)) {
        added++;
      } else if (oldRecords[key] != newRecords[key]) {
        changed++;
      }
    }
    for (final key in oldRecords.keys) {
      if (!newRecords.containsKey(key)) removed++;
    }
    final change = BackupChange(
      node: node,
      added: added,
      changed: changed,
      removed: removed,
    );
    if (!change.isEmpty) changes.add(change);
  }
  return changes;
}

/// Nodes whose read failure must fail the whole backup loudly, never
/// degrade: a snapshot missing any of these is not a backup of the
/// shop. Every other exported node degrades to a manifest-flagged
/// skip (see [partitionSnapshotSections]) when its read fails, so
/// one unreadable new node can never again block the whole backup
/// the way `cash_movements` did in v2.7.55 (its server rules predate
/// it, so the read is denied until the rules list the node).
const Set<String> backupCoreSections = <String>{
  'sales',
  'products',
  'customers',
  'customer_khata',
  'daily_closings',
};

/// The split of a whole-dataset read into what could be snapshotted
/// and what could not. [skipped] maps section name to the raw read
/// error string, exactly as the read reported it — diagnostics, and
/// the manifest flag that travels with the snapshot so a restore
/// knows to leave the section untouched.
class SnapshotSections {
  final Map<String, dynamic> data;
  final Map<String, String> skipped;

  const SnapshotSections({required this.data, required this.skipped});
}

/// Splits a `fetchBusinessDataForExport` result. A section whose
/// value is a `{'_error': ...}` marker (its read threw) becomes a
/// skip carrying the raw error string — the marker itself must never
/// reach a payload. A section that read as null (node exists but is
/// empty — no transfers yet) snapshots as `{}`. Everything else
/// passes through untouched.
SnapshotSections partitionSnapshotSections(
  Map<String, dynamic> fetched,
) {
  final data = <String, dynamic>{};
  final skipped = <String, String>{};
  for (final entry in fetched.entries) {
    final value = entry.value;
    if (value is Map && value.containsKey('_error')) {
      skipped[entry.key] = value['_error'].toString();
    } else if (value == null) {
      data[entry.key] = <String, dynamic>{};
    } else {
      data[entry.key] = value;
    }
  }
  return SnapshotSections(data: data, skipped: skipped);
}

/// Plain-words explanation of a skipped section, for the backup
/// screen. A permission denial means the server rules do not list
/// the node yet — named as such, never "check the connection". Any
/// other error is quoted (truncated) so the exact cause stays
/// visible instead of being guessed at.
String skippedSectionMessage(String section, String rawError) {
  final lower = rawError.toLowerCase();
  if (lower.contains('permission-denied') ||
      lower.contains('permission denied')) {
    return '$section could not be read: the server rules do not list '
        'it yet. It was left out of this backup; everything else '
        'was saved.';
  }
  final quoted =
      rawError.length > 120 ? '${rawError.substring(0, 120)}…' : rawError;
  return '$section could not be read ($quoted). It was left out of '
      'this backup; everything else was saved.';
}

/// Merges a fresh manifest with the previous baseline for skipped
/// sections: a section that could not be read keeps its last known
/// manifest, so the history diff never reports its records as
/// "removed" just because one backup could not read them. The
/// baseline then recovers on its own the first run the section reads
/// again.
Map<String, Map<String, String>> carryForwardSkippedManifest({
  required Map<String, Map<String, String>> current,
  required Map<String, Map<String, String>> previous,
  required Set<String> skipped,
}) {
  final merged = Map<String, Map<String, String>>.from(current);
  for (final key in skipped) {
    final prev = previous[key];
    if (prev != null) merged[key] = prev;
  }
  return merged;
}

/// The sections a restore may write, in snapshot order: allowlisted
/// nodes minus manifest-flagged-skipped ones. A flagged section is
/// never written even if the file also carries data for it — the
/// flag means the snapshot never saw that section, so writing its
/// stale copy would destroy live data the backup never captured.
List<MapEntry<String, dynamic>> restorePlan(
  Map<String, dynamic> data,
  Set<String> allowlist,
  Map<String, String> skippedSections,
) =>
    data.entries
        .where(
          (e) =>
              allowlist.contains(e.key) &&
              !skippedSections.containsKey(e.key),
        )
        .toList();

/// A downloaded snapshot file, parsed and validated. [data] is the
/// whole-dataset map exactly as stored — nodes outside the backup
/// allowlist are preserved here; the restore screen filters them out
/// before writing anything. [format] is the snapshot format version
/// the file declared (1 is the only version this app writes or
/// restores); it is kept so the pre-restore validator can re-check
/// the schema version on a snapshot object built anywhere, not only
/// straight from the parser.
class ParsedBackupSnapshot {
  final Map<String, dynamic> data;
  final DateTime? exportedAt;
  final String? trigger;
  final int recordCount;
  final int format;

  /// Sections the snapshot never read, with the raw read error each
  /// reported: restoring must leave these sections completely
  /// untouched. Empty for snapshots written before this flag existed.
  final Map<String, String> skippedSections;

  const ParsedBackupSnapshot({
    required this.data,
    required this.exportedAt,
    required this.trigger,
    required this.recordCount,
    required this.format,
    this.skippedSections = const {},
  });
}

/// Nodes that must carry the shop's records for a snapshot to be
/// restorable. A snapshot with none of these — no sales, no products,
/// no customers, no khata — is an empty file: restoring it would
/// empty the shop. Other nodes (expenses, vendors, closings) are
/// legitimately empty on a real shop, so they are not core.
const Set<String> restoreCoreNodes = <String>{
  'sales',
  'products',
  'customers',
  'customer_khata',
};

/// Records held by the core nodes of [data]: each entry of a map node
/// is one record, each non-null item of a list node is one record.
/// Missing, null, and empty nodes count as zero.
int countRestoreCoreRecords(Map<String, dynamic> data) {
  var total = 0;
  for (final node in restoreCoreNodes) {
    final value = data[node];
    if (value is Map) {
      total += value.length;
    } else if (value is List) {
      total += value.where((x) => x != null).length;
    }
  }
  return total;
}

/// Pre-restore gate (Phase 4): a snapshot may overwrite live data
/// only if its schema version is the one this app restores and its
/// core tables are non-empty. Throws [DriveBackupException] with a
/// plain-words message on either failure — the caller refuses the
/// restore and leaves live data untouched. The format check is
/// repeated here even though the parser also checks it, so a
/// snapshot object built by any path is gated the same way. A core
/// node holding a non-null scalar (neither map nor list) is also
/// refused: no node this app writes has that shape, so the file is
/// damaged or foreign.
void validateRestoreSnapshot(ParsedBackupSnapshot snapshot) {
  if (snapshot.format != 1) {
    throw const DriveBackupException(
      'That backup is from a format this version cannot restore. '
      'Update the app and try again.',
      code: 'unsupported-format',
    );
  }
  for (final node in restoreCoreNodes) {
    final value = snapshot.data[node];
    if (value != null && value is! Map && value is! List) {
      throw DriveBackupException(
        'That backup file is damaged: the $node section is not a list '
        'of records.',
        code: 'invalid-snapshot',
      );
    }
  }
  if (countRestoreCoreRecords(snapshot.data) == 0) {
    throw const DriveBackupException(
      'That backup has no shop records in it — no sales, products, '
      'customers or khata. Restoring it would empty the shop, so it '
      'was refused. Nothing was changed.',
      code: 'empty-backup',
    );
  }
}

/// The payload of a local pre-restore safety snapshot: the same
/// whole-dataset shape the Drive uploader writes (same `app`,
/// `format`, and `data`), marked with the `pre-restore` trigger so
/// it is never mistaken for a routine backup. No backup-format
/// change: the file is readable by the same parser a Drive snapshot
/// is. The shape is unit-tested (only `exported_at` varies); the file
/// write itself is [writePreRestoreSafetySnapshot]. [skippedSections]
/// travels with the payload when the snapshot could not read a
/// section, so restoring from the safety copy leaves that section
/// untouched too.
Map<String, dynamic> buildSafetySnapshotPayload(
  Map<String, dynamic> data, {
  Map<String, String> skippedSections = const {},
}) =>
    <String, dynamic>{
      'app': 'SSmart POS',
      'format': 1,
      'source': 'phone',
      'trigger': 'pre-restore',
      'exported_at': DateTime.now().toIso8601String(),
      if (skippedSections.isNotEmpty)
        'skipped_sections': skippedSections,
      'data': data,
    };

/// Writes one local pre-restore safety snapshot: the current shop
/// data, saved to the app documents directory before a restore
/// overwrites anything. One fixed file name, overwritten on each
/// restore — the file that matters is always the state just before
/// the latest restore. Throws on IO failure: the caller must refuse
/// the restore rather than overwrite live data with no safety copy.
/// Best-effort is not enough here; a restore with no safety snapshot
/// is a restore that cannot be undone.
Future<File> writePreRestoreSafetySnapshot(String jsonText) async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File('${dir.path}/pre_restore_safety_snapshot.json');
  await file.writeAsString(jsonText);
  return file;
}

/// Counts records the same way the backup uploader does: each entry
/// of a map node is one record, each non-null item of a list node is
/// one record, anything else counts as nothing.
int countBackupRecords(Map<String, dynamic> data) {
  var total = 0;
  for (final v in data.values) {
    if (v is Map) {
      total += v.length;
    } else if (v is List) {
      total += v.where((x) => x != null).length;
    }
  }
  return total;
}

/// Encodes [payload] to the exact JSON bytes that will be uploaded and
/// runs the restore-time validator ([parseBackupSnapshot]) over those
/// bytes FIRST. A snapshot that fails its own check is never uploaded:
/// throws [DriveBackupException] with a plain-words message instead.
/// The upload caller records the failure and, for the automatic path,
/// leaves the history baseline un-advanced so the next run retries
/// the same changes. No backup-format change — the bytes are
/// byte-identical to what was uploaded before; only the pre-upload
/// validation is new.
String validatedBackupJson(Map<String, dynamic> payload) {
  final json = jsonEncode(payload);
  parseBackupSnapshot(json);
  return json;
}

/// Parses and validates a downloaded snapshot file. [jsonText] is the
/// raw file content. Throws [DriveBackupException] with a plain-words
/// message on any invalid shape — malformed JSON, the wrong app
/// marker, an unsupported format, or a missing/non-map `data` node.
/// Never throws a raw FormatException or TypeError.
ParsedBackupSnapshot parseBackupSnapshot(String jsonText) {
  final Object? decoded;
  try {
    decoded = jsonDecode(jsonText);
  } catch (_) {
    throw const DriveBackupException(
      'That file is not an SSmart POS backup. The download may have '
      'been interrupted — try again.',
      code: 'invalid-snapshot',
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const DriveBackupException(
      'That file is not an SSmart POS backup.',
      code: 'invalid-snapshot',
    );
  }
  if (decoded['app'] != 'SSmart POS') {
    throw const DriveBackupException(
      'That file is not an SSmart POS backup.',
      code: 'invalid-snapshot',
    );
  }
  if (decoded['format'] != 1) {
    throw const DriveBackupException(
      'That backup is from a format this version cannot restore. '
      'Update the app and try again.',
      code: 'unsupported-format',
    );
  }
  final data = decoded['data'];
  if (data is! Map<String, dynamic>) {
    throw const DriveBackupException(
      'That backup file is damaged: it has no shop data in it.',
      code: 'invalid-snapshot',
    );
  }
  DateTime? exportedAt;
  final rawExported = decoded['exported_at'];
  if (rawExported is String) exportedAt = DateTime.tryParse(rawExported);
  final rawTrigger = decoded['trigger'];
  final trigger = rawTrigger is String ? rawTrigger : null;
  // Sections the snapshot never read: a map of section name to the
  // raw read error. Malformed or absent settles to empty — snapshots
  // written before this flag existed simply have no skips.
  final skippedSections = <String, String>{};
  final rawSkipped = decoded['skipped_sections'];
  if (rawSkipped is Map) {
    for (final entry in rawSkipped.entries) {
      skippedSections[entry.key.toString()] = entry.value.toString();
    }
  }
  return ParsedBackupSnapshot(
    data: data,
    exportedAt: exportedAt,
    trigger: trigger,
    recordCount: countBackupRecords(data),
    format: 1,
    skippedSections: skippedSections,
  );
}

class BackupHistoryEntry {
  final DateTime occurredAt;
  final String trigger; // 'manual', 'sale', 'nightly', or 'closing'
  final String fileName;
  final int recordCount;
  final bool isFirst;
  final List<BackupChange> changes;  const BackupHistoryEntry({
    required this.occurredAt,
    required this.trigger,
    required this.fileName,
    required this.recordCount,
    required this.isFirst,
    required this.changes,
  });

  Map<String, dynamic> toJson() => {
        'occurredAt': occurredAt.toIso8601String(),
        'trigger': trigger,
        'fileName': fileName,
        'recordCount': recordCount,
        'isFirst': isFirst,
        'changes': changes.map((c) => c.toJson()).toList(),
      };

  factory BackupHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawChanges = json['changes'] as List? ?? const [];
    return BackupHistoryEntry(
      occurredAt: DateTime.tryParse(json['occurredAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      trigger: json['trigger'] as String? ?? 'manual',
      fileName: json['fileName'] as String? ?? '',
      recordCount: json['recordCount'] as int? ?? 0,
      isFirst: json['isFirst'] as bool? ?? false,
      changes: rawChanges
          .whereType<Map<String, dynamic>>()
          .map(BackupChange.fromJson)
          .toList(),
    );
  }
}

class BackupHistoryState {
  final Map<String, Map<String, String>> manifest;
  final List<BackupHistoryEntry> entries;

  const BackupHistoryState({required this.manifest, required this.entries});
}

class BackupHistoryStore {
  static const String _fileName = 'drive_backup_history.json';
  static const int _maxEntries = 50;

  /// Load the stored manifest + history. Missing, empty, or corrupt
  /// files settle to an empty state — history must never crash the
  /// app or block a backup.
  static Future<BackupHistoryState> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) {
        return const BackupHistoryState(manifest: {}, entries: []);
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return const BackupHistoryState(manifest: {}, entries: []);
      }
      final rawManifest = decoded['manifest'] as Map? ?? {};
      final manifest = <String, Map<String, String>>{};
      for (final node in rawManifest.entries) {
        final records = node.value;
        if (records is Map) {
          manifest[node.key.toString()] = {
            for (final r in records.entries)
              r.key.toString(): r.value.toString(),
          };
        }
      }
      final rawEntries = decoded['history'] as List? ?? const [];
      final entries = rawEntries
          .whereType<Map<String, dynamic>>()
          .map(BackupHistoryEntry.fromJson)
          .toList();
      return BackupHistoryState(manifest: manifest, entries: entries);
    } catch (_) {
      return const BackupHistoryState(manifest: {}, entries: []);
    }
  }

  /// Persist the new baseline manifest plus the entry, newest first,
  /// capped. Best-effort: IO failure is swallowed.
  static Future<void> record(
    Map<String, Map<String, String>> manifest,
    BackupHistoryEntry entry,
  ) async {
    try {
      final previous = await load();
      final entries = [entry, ...previous.entries]
          .take(_maxEntries)
          .toList();
      final file = await _file();
      await file.writeAsString(
        jsonEncode({
          'manifest': manifest,
          'history': entries.map((e) => e.toJson()).toList(),
        }),
      );
    } catch (_) {
      // History is a nicety, never a blocker.
    }
  }

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }
}
