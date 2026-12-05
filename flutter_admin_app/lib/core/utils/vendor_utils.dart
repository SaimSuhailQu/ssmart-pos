/// Pure purchase-order helpers, shared by the vendor flows. Moved verbatim
/// out of FirebaseService so they are unit-testable without Firebase.

/// Parse a Firebase numeric-ish value to double (num or numeric String).
double poNum(dynamic v) {
  if (v is num) return v.toDouble();
  if (v != null) return double.tryParse(v.toString()) ?? 0.0;
  return 0.0;
}

/// Normalize a Firebase list-or-map node into a growable List.
///
/// Map entries keep their Firebase key as the row's identity: a map
/// row without an `id` field takes its map key as its `id` (a copy is
/// made — the stored node is never mutated). Without this, keyed-map
/// rows lose their identity entirely and every id-based edit/delete
/// fails with "record not found" even though the row is on screen:
/// payments stored as `{recordId: {...}}` with no `id` field inside
/// can only be found by their key. List rows pass through untouched,
/// so the sheet's `row['id'] ?? idx` positional fallback for id-less
/// list rows still applies.
List<dynamic> poList(dynamic v) {
  final out = <dynamic>[];
  if (v is List) {
    out.addAll(v);
  } else if (v is Map) {
    v.forEach((key, item) {
      if (item == null) return;
      if (item is Map) {
        final row = Map<String, dynamic>.from(item);
        row['id'] ??= key.toString();
        out.add(row);
      } else {
        out.add(item);
      }
    });
  }
  return out;
}

/// Resolve a record identifier passed by the UI into an index into a
/// [poList]-normalized payments/entries list, or -1 when the record is
/// not there. The sheet identifies a row as `row['id'] ?? idx`, so old
/// list-stored records without an `id` field arrive here as their list
/// index — and an id-only lookup could never find them, failing every
/// edit/delete with "record not found" even though the row is on
/// screen. Map-stored rows instead arrive with their Firebase key as
/// their `id` ([poList] injects it), so they are found by exact id
/// match and never fall through to the positional rule below.
///
/// 1. Exact id match first: a row whose `id?.toString()` equals
///    `target.toString()`. An id always wins over a position.
/// 2. Positional fallback ONLY when [target] parses as a non-negative
///    integer index in bounds AND the row at that index has NO `id`
///    field (null or missing) — exactly the UI's `?? idx` case. When
///    the row at that index HAS an id, [target] is a stale or wrong id
///    and the answer stays -1, the previous behavior.
///
/// Never matches a row by amount or any other field. Non-map rows
/// never match either: they carry no `id` to compare, and the service
/// cannot edit them meaningfully.
int resolveVendorRecordIndex(List<dynamic> rows, dynamic target) {
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is Map && row['id']?.toString() == target.toString()) {
      return i;
    }
  }
  final index = _recordIndexTarget(target);
  if (index == null || index < 0 || index >= rows.length) return -1;
  final row = rows[index];
  if (row is Map && row['id'] == null) return index;
  return -1;
}

/// Parse an index target: ints as-is, integral doubles, and numeric
/// strings (trimmed). Anything else — including decimals and text —
/// is not an index.
int? _recordIndexTarget(dynamic target) {
  if (target is int) return target;
  if (target is double) {
    final truncated = target.truncate();
    return target == truncated.toDouble() ? truncated : null;
  }
  return int.tryParse(target.toString().trim());
}

/// Standard vendor payment status from billed vs paid totals.
String poPaymentStatus(double totalCost, double paidAmount) {
  if (totalCost > 0 && paidAmount >= totalCost) return 'Paid';
  if (paidAmount > 0) return 'Partially Paid';
  return 'Unpaid';
}

/// Balance due after correcting one payment's amount, clamped exactly
/// like [PurchaseOrderModel.balanceDue]: never below zero. Used for the
/// preview shown before a password-gated correction is confirmed.
double dueAfterPaymentCorrection(
  double totalCost,
  double paidAmount,
  double oldAmount,
  double newAmount,
) {
  final correctedPaid = paidAmount - oldAmount + newAmount;
  return (totalCost - correctedPaid).clamp(0.0, double.infinity);
}

/// Balance due after correcting one bill/order-entry amount, clamped
/// exactly like [PurchaseOrderModel.balanceDue].
double dueAfterEntryCorrection(
  double totalCost,
  double paidAmount,
  double oldAmount,
  double newAmount,
) {
  final correctedTotal = totalCost - oldAmount + newAmount;
  return (correctedTotal - paidAmount).clamp(0.0, double.infinity);
}

/// Resolve the Firebase child key of the purchase order identified by
/// [poId] inside a whole-collection snapshot value, or null when no
/// child matches.
///
/// [poId] may be the child KEY (what the UI passes: `po.key`) or the
/// PO's `id` field (what the ledger flow passes: `po.id`). The two can
/// differ — the desktop pushes keyed by its SQLite id, while mobile
/// merges can create nodes where key and `id` field don't line up — so
/// a key match wins, then an `id`-field match, and the returned value
/// is ALWAYS the entry key, never the id field: building a ref from
/// the id field addresses the wrong node whenever key != id.
///
/// List collections: an integer [poId] counts as an index ONLY when the
/// element at that index carries no conflicting `id` field. A
/// conflicting id means that index addresses a different PO (holes from
/// deletions shift positions away from ids), so the id scan decides
/// instead. Never returns a guess: no match means null.
String? resolvePoChildKey(dynamic collectionValue, String poId) {
  if (collectionValue is Map) {
    for (final entry in collectionValue.entries) {
      if (entry.key.toString() == poId) return entry.key.toString();
    }
    for (final entry in collectionValue.entries) {
      final value = entry.value;
      if (value is Map && value['id']?.toString() == poId) {
        return entry.key.toString();
      }
    }
    return null;
  }
  if (collectionValue is List) {
    // Id-field scan first: list position is not identity.
    for (var i = 0; i < collectionValue.length; i++) {
      final value = collectionValue[i];
      if (value is Map && value['id']?.toString() == poId) {
        return i.toString();
      }
    }
    // Verified index addressing only.
    final index = int.tryParse(poId);
    if (index != null && index >= 0 && index < collectionValue.length) {
      final value = collectionValue[index];
      if (value is Map) {
        final idField = value['id']?.toString();
        if (idField == null || idField == poId) return index.toString();
      }
    }
    return null;
  }
  return null;
}

/// Find the Firebase child key of the PO node that actually holds a
/// record with id [recordId] in [listField] ('payments' or
/// 'order_entries'), or null when no single node can be identified.
///
/// Why this exists: key addressing alone cannot be trusted in this
/// data. Duplicate PO copies exist — the desktop pushes keyed by its
/// SQLite id while mobile merges leave key and `id` field out of line,
/// and the same payment is replicated across copies — and a
/// direct-child read can return an empty duplicate shell: a Map node
/// with zero payments, while the record lives on a sibling node. The
/// v2.7.22 diagnostic proved it live: "looked for 1031756 among 0
/// records" on a node the UI displayed as holding the row.
///
/// Selection, in order:
/// 1. Nodes whose [listField] contains a row whose `id` exactly equals
///    [recordId] (string-compared, the resolver's rule; [poList]
///    supplies the Firebase map key as the `id` of keyed-map rows, so
///    records stored without an inner `id` field are found by key).
///    Id-exact only — never amount, date, or any other field.
/// 2. When exactly ONE node holds the record, it wins outright — the
///    vendor filter below never vetoes a unique id match. The vendor
///    identity handed in comes from the directly-addressed copy, which
///    may be an empty duplicate shell whose vendor fields are stale or
///    belong to a merged vendor row; it must not discard the one node
///    that actually holds the record.
/// 3. When SEVERAL nodes hold the record and the requested PO's vendor
///    identity is known ([vendorId] / [vendorName]), only nodes of the
///    same vendor. Vendor rows are themselves duplicated in this data
///    (several vendor rows for one supplier, e.g. 'Coca Cola' and
///    'Coca Cola Falak Naz Bahi'), so a vendor matches on equal id,
///    equal normalized name, or when the shorter name's tokens are all
///    contained in the longer name (the shorter name must have at
///    least two tokens, so a lone shared word can't join two different
///    shops). A genuinely different vendor never matches. When the
///    vendor identity is unknown, this step is skipped and the
///    preference/ambiguity rules below still guard.
/// 4. Several remaining nodes: the one whose KEY equals [poId] wins,
///    then the one whose `id` field equals [poId]. Anything still
///    ambiguous is null — never a guess, so the caller throws its
///    diagnostic error instead of writing to the wrong node.
String? findPoKeyHoldingRecord(
  dynamic collectionValue,
  String listField,
  dynamic recordId,
  String poId, {
  String? vendorId,
  String? vendorName,
}) {
  final holders = <MapEntry<String, Map<dynamic, dynamic>>>[];
  void consider(String key, dynamic value) {
    if (value is! Map) return;
    final rows = poList(value[listField]);
    final holds = rows.any(
      (row) => row is Map && row['id']?.toString() == recordId.toString(),
    );
    if (holds) holders.add(MapEntry(key, value));
  }

  if (collectionValue is Map) {
    for (final entry in collectionValue.entries) {
      consider(entry.key.toString(), entry.value);
    }
  } else if (collectionValue is List) {
    for (var i = 0; i < collectionValue.length; i++) {
      consider(i.toString(), collectionValue[i]);
    }
  } else {
    return null;
  }
  if (holders.isEmpty) return null;

  var candidates = holders;
  final wantVendorId = (vendorId ?? '').trim();
  final wantNameTokens = _vendorNameTokens(vendorName);
  final vendorKnown = (wantVendorId.isNotEmpty && wantVendorId != '0') ||
      wantNameTokens.isNotEmpty;
  if (vendorKnown) {
    final sameVendor = holders
        .where((h) => _sameVendor(h.value, wantVendorId, wantNameTokens))
        .toList();
    if (sameVendor.isNotEmpty) {
      candidates = sameVendor;
    } else if (holders.length != 1) {
      // Several holders, none of the requested vendor: ambiguous,
      // never a guess.
      return null;
    }
    // Exactly one holder: the record-id match beats the vendor filter.
    // The vendor identity comes from the directly-addressed copy, which
    // may be an empty duplicate shell — it must never veto the single
    // node that actually holds the record.
  }

  if (candidates.length == 1) return candidates.first.key;
  final keyMatches = candidates.where((h) => h.key == poId).toList();
  if (keyMatches.length == 1) return keyMatches.first.key;
  final idMatches = candidates
      .where((h) => h.value['id']?.toString() == poId)
      .toList();
  if (idMatches.length == 1) return idMatches.first.key;
  return null;
}

/// Normalized vendor-name tokens: lowercase, punctuation dropped, split
/// on whitespace. 'Coca Cola Falak Naz Bahi' becomes
/// {coca, cola, falak, naz, bahi}.
Set<String> _vendorNameTokens(String? name) {
  final cleaned =
      (name ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
  return cleaned.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();
}

/// Same-vendor test for a candidate PO node against the requested PO's
/// known vendor identity ([wantVendorId] trimmed, '0' meaning unknown;
/// [wantNameTokens] normalized). Matches on equal vendor id, equal
/// normalized name, or token containment where the shorter name has at
/// least two tokens (duplicate vendor rows for one supplier differ by
/// suffixes: 'Coca Cola' vs 'Coca Cola Falak Naz Bahi'). A genuinely
/// different vendor never matches; unknown or zero ids never match on
/// id.
bool _sameVendor(
  Map<dynamic, dynamic> po,
  String wantVendorId,
  Set<String> wantNameTokens,
) {
  final vid = po['vendor_id']?.toString().trim() ?? '';
  if (wantVendorId.isNotEmpty &&
      wantVendorId != '0' &&
      vid.isNotEmpty &&
      vid != '0' &&
      vid == wantVendorId) {
    return true;
  }
  final tokens = _vendorNameTokens(po['vendor_name']?.toString());
  if (wantNameTokens.isEmpty || tokens.isEmpty) return false;
  final smaller =
      tokens.length <= wantNameTokens.length ? tokens : wantNameTokens;
  final larger =
      tokens.length <= wantNameTokens.length ? wantNameTokens : tokens;
  if (!larger.containsAll(smaller)) return false;
  // Equal token sets always match; otherwise the shorter name needs at
  // least two tokens, so one shared word can't join two shops.
  return smaller.length >= 2 || tokens.length == wantNameTokens.length;
}
