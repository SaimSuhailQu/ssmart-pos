import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Pure builders for the khata streams in [FirebaseService].
///
/// These are the exact row-building loops the streams used to run
/// inside `onValue.asyncMap` after an `await deletedRef.get()` on
/// EVERY snapshot event (v2.7.81: the tombstone read is now a cached
/// listener, so a khata snapshot never waits on a network round-trip
/// before the screen can show it). Extracted verbatim — same rows,
/// same tombstone rules, same ordering — so they are unit-testable
/// without Firebase and the streams stay thin combiners.
///
/// Tombstone semantics (shared by all three): an entry is skipped when
/// its raw node key, its `sync_id`, or its `id` appears in the deleted
/// set, so a tombstoned entry resurrected by a stale device push never
/// re-enters a recomputed list.

/// Flat `deleted_khata_entries/<customerId>` value → the deleted keys
/// for that one customer. Any non-null value counts as deleted, matching
/// the stream code this replaces.
Set<String> deletedKeysFromValue(dynamic value) {
  final keys = <String>{};
  if (value is Map) {
    value.forEach((k, v) {
      if (v == true || v != null) keys.add(k.toString());
    });
  }
  return keys;
}

/// Whole-tree `deleted_khata_entries` value → deleted keys per customer.
Map<String, Set<String>> deletedByCustomerFromValue(dynamic value) {
  final deletedByCustomer = <String, Set<String>>{};
  if (value is Map) {
    value.forEach((custKey, v) {
      if (v is Map) {
        final keys = <String>{};
        v.forEach((k, val) {
          if (val == true || val != null) keys.add(k.toString());
        });
        deletedByCustomer[custKey.toString()] = keys;
      }
    });
  }
  return deletedByCustomer;
}

/// One customer's khata entries from a `customer_khata/<id>` snapshot
/// value: tombstone-filtered, deduped by sync_id/id/raw key, newest
/// first. Each entry carries its `key` (entryKey) and `raw_key`.
List<Map<String, dynamic>> customerKhataEntriesFromData(
  dynamic data,
  Set<String> deletedKeys,
) {
  if (data == null) return <Map<String, dynamic>>[];
  final Map<String, Map<String, dynamic>> uniqueMap = {};
  void addIfValid(String rawKey, dynamic item) {
    if (item is! Map) return;
    final entry = Map<String, dynamic>.from(item);
    final String rawK = rawKey;
    final String syncId = entry['sync_id']?.toString() ?? '';
    final String id = entry['id']?.toString() ?? '';
    final String entryKey =
        syncId.isNotEmpty ? syncId : (id.isNotEmpty ? id : rawK);

    // Filter out if marked deleted in tombstone
    if (deletedKeys.contains(rawK) ||
        (syncId.isNotEmpty && deletedKeys.contains(syncId)) ||
        (id.isNotEmpty && deletedKeys.contains(id))) {
      return;
    }

    entry['key'] = entryKey;
    entry['raw_key'] = rawK;
    uniqueMap[entryKey] = entry;
  }

  if (data is Map) {
    data.forEach((k, v) => addIfValid(k.toString(), v));
  } else if (data is List) {
    for (int i = 0; i < data.length; i++) {
      addIfValid(i.toString(), data[i]);
    }
  }
  final list = uniqueMap.values.toList();
  list.sort((a, b) {
    final tA = a['timestamp']?.toString() ?? '';
    final tB = b['timestamp']?.toString() ?? '';
    return tB.compareTo(tA);
  });
  return list;
}

/// EVERY khata entry across all customers from a `customer_khata`
/// snapshot value: tombstone-filtered per customer, deduped by
/// customer + sync_id/id/raw key. Insertion order preserved (no sort —
/// callers order it).
List<KhataCashEntry> allKhataEntriesFromData(
  dynamic data,
  Map<String, Set<String>> deletedByCustomer,
) {
  if (data == null) return <KhataCashEntry>[];
  final entries = <KhataCashEntry>[];
  final seen = <String>{};

  void addCustomerEntries(String customerId, dynamic node) {
    final deleted = deletedByCustomer[customerId] ?? const <String>{};
    void addIfValid(String rawKey, dynamic item) {
      if (item is! Map) return;
      final entry = Map<String, dynamic>.from(item);
      final syncId = entry['sync_id']?.toString() ?? '';
      final id = entry['id']?.toString() ?? '';
      final entryKey =
          syncId.isNotEmpty ? syncId : (id.isNotEmpty ? id : rawKey);
      if (deleted.contains(rawKey) ||
          (syncId.isNotEmpty && deleted.contains(syncId)) ||
          (id.isNotEmpty && deleted.contains(id))) {
        return;
      }
      if (!seen.add('$customerId::$entryKey')) return;
      final rawAmount = entry['amount'];
      entries.add(KhataCashEntry(
        customerId: customerId,
        key: entryKey,
        type: entry['type']?.toString() ?? 'LOAN',
        amount: rawAmount is num
            ? rawAmount.toDouble()
            : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0),
        paymentMethod: entry['payment_method']?.toString() ?? 'Cash',
        timestamp: entry['timestamp']?.toString() ?? '',
        saleId: entry['sale_id'],
        quickName: entry['quick_name']?.toString() ?? '',
        // The Wasool period (v2.7.97): 'today' when the Wasool is
        // for credit given today, 'older' for previous days' credit,
        // null on legacy entries (older by default, the read-time
        // same-day-loan match can still prove one same-day).
        wasoolFor: tryParseWasoolFor(entry['wasool_for']),
        notes: entry['notes']?.toString() ?? '',
      ));
    }

    if (node is Map) {
      node.forEach((k, v) => addIfValid(k.toString(), v));
    } else if (node is List) {
      for (var i = 0; i < node.length; i++) {
        addIfValid(i.toString(), node[i]);
      }
    }
  }

  if (data is Map) {
    data.forEach((k, v) => addCustomerEntries(k.toString(), v));
  }
  return entries;
}

/// Name-only quick-khata ledgers from a `customer_khata` snapshot
/// value: every `quick_` child, display name from the newest entry
/// carrying a usable `quick_name` (the code fallbacks — legacy
/// 'Customer', current 'Unnamed' — are ignored, so a poisoned newest
/// entry repairs to the older real name),
/// tombstone-filtered balance and entry count. Newest first.
List<QuickKhataLedger> quickKhataLedgersFromData(
  dynamic data,
  Map<String, Set<String>> deletedByCustomer,
) {
  if (data is! Map) return <QuickKhataLedger>[];
  final ledgers = <QuickKhataLedger>[];
  data.forEach((rawKey, node) {
    final key = rawKey.toString();
    if (!QuickKhata.isQuickKey(key)) return;
    if (node is! Map && node is! List) return;

    final deleted = deletedByCustomer[key] ?? const <String>{};
    final kept = <String, Map<String, dynamic>>{};
    String lastTs = '';

    void addEntry(String entryRawKey, dynamic item) {
      if (item is! Map) return;
      final e = Map<String, dynamic>.from(item);
      final syncId = e['sync_id']?.toString() ?? '';
      final id = e['id']?.toString() ?? '';
      if (deleted.contains(entryRawKey) ||
          (syncId.isNotEmpty && deleted.contains(syncId)) ||
          (id.isNotEmpty && deleted.contains(id))) {
        return;
      }
      kept[entryRawKey] = e;
      final ts = e['timestamp']?.toString() ?? '';
      if (ts.compareTo(lastTs) > 0) lastTs = ts;
    }

    if (node is Map) {
      node.forEach((k, v) => addEntry(k.toString(), v));
    } else if (node is List) {
      for (var i = 0; i < node.length; i++) {
        addEntry(i.toString(), node[i]);
      }
    }
    if (kept.isEmpty) return;
    // The display name comes from the newest entry carrying a
    // usable quick_name; a code fallback stamped by a
    // bill picked from a nameless stray row is ignored, so a
    // poisoned newest entry repairs to the older real name
    // (Ramzan) with no data touched.
    final displayName = QuickKhata.displayNameFromEntries(kept.values);
    ledgers.add(QuickKhataLedger(
      key: key,
      displayName: displayName.isNotEmpty ? displayName : 'Quick khata',
      balance: khataBalanceFromEntries(kept),
      entryCount: kept.length,
      lastTimestamp: lastTs,
    ));
  });
  ledgers.sort((a, b) => b.lastTimestamp.compareTo(a.lastTimestamp));
  return ledgers;
}
