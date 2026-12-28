import Foundation

// MARK: - Khata + Vendor ledger core (Phase 3)
//
// Pure Foundation port of the Flutter ledger rules:
//   flutter_admin_app/lib/core/utils/quick_khata.dart
//   flutter_admin_app/lib/core/utils/khata_utils.dart (balance, keys)
//   flutter_admin_app/lib/core/utils/khata_batch_paste.dart
//   flutter_admin_app/lib/core/commands/duplicate_check.dart
//   flutter_admin_app/lib/core/utils/vendor_utils.dart
//   flutter_admin_app/lib/core/utils/vendor_write_guard.dart (PO mutations)
//   flutter_admin_app/lib/models/customer.dart / vendor.dart
//
// No SwiftUI, no networking: CI runs Tests/LedgerCoreTests with
// `swift test` against mocks only — nothing here touches live data.
// Identity rule (owner, locked): record key + name; phone is NEVER
// identity; a nameless record shows "Unnamed", never "Customer".

public enum LedgerJSON {
    public static func number(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }
    public static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
    /// RTDB list-or-keyed-map rows, in key order for maps.
    public static func rows(_ value: Any?) -> [(key: String, row: [String: Any])] {
        if let map = value as? [String: Any] {
            return map.keys.sorted().compactMap { key in
                (map[key] as? [String: Any]).map { (key, $0) }
            }
        }
        if let list = value as? [Any] {
            return list.enumerated().compactMap { index, item in
                (item as? [String: Any]).map { (String(index), $0) }
            }
        }
        return []
    }
    /// poList rule: a keyed-map row without `id` takes its Firebase
    /// key as `id`, so edit/delete identity matches the stored node.
    public static func poRows(_ value: Any?) -> [[String: Any]] {
        if let list = value as? [Any] {
            return list.compactMap { $0 as? [String: Any] }
        }
        if let map = value as? [String: Any] {
            return map.keys.sorted().compactMap { key in
                guard var row = map[key] as? [String: Any] else { return nil }
                if row["id"] == nil { row["id"] = key }
                return row
            }
        }
        return []
    }
    public static func data(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    }
    public static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

// MARK: - Quick khata identity

public enum QuickKhata {
    public static let keyPrefix = "quick_"
    public static func isQuickKey(_ key: String) -> Bool { key.hasPrefix(keyPrefix) }
    /// Display form: trimmed, single spaces, casing kept.
    public static func normalizeName(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    public static func normalizedKeyPart(_ raw: String) -> String {
        normalizeName(raw).lowercased()
    }
    /// Deterministic ledger key: FNV-1a 64 over UTF-16 code units,
    /// exactly Dart's `codeUnits` loop in quick_khata.dart, so the
    /// same typed name lands on the same ledger on every device.
    public static func keyForName(_ rawName: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for unit in normalizedKeyPart(rawName).utf16 {
            hash ^= UInt64(unit)
            hash = hash &* 0x100000001b3
        }
        return keyPrefix + String(format: "%016llx", hash)
    }
    /// Legacy poison / fallback labels are never a real typed name.
    public static func isUsableQuickName(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        return name != "Customer" && name != "Unnamed"
    }
}

// MARK: - Khata models

public struct KhataEntryRow: Identifiable {
    public var customerId: String
    /// sync_id / id / raw key — the dedupe identity.
    public var key: String
    /// The actual RTDB child key (delete/edit address this).
    public var rawKey: String
    public var type: String // LOAN / PAYMENT (missing reads LOAN)
    public var amount: Double
    public var method: String
    public var timestamp: String
    public var createdAt: String
    public var notes: String
    public var wasoolFor: String?
    public var saleId: String?
    public var quickName: String
    public var id: String { customerId + "::" + rawKey }
    public var isPayment: Bool { type.uppercased() != "LOAN" }
    public var day: DayKey? { DayKey.parse(timestamp) }
    public var balanceDelta: Double { isPayment ? -amount : amount }
    /// Sale-linked goods udhaar: edit/delete here would split the
    /// ledger from its sale, so Phase 3 refuses and points to Flutter.
    public var isSaleLinked: Bool {
        if let saleId, !saleId.isEmpty, saleId != "0" { return true }
        if method.lowercased().hasPrefix("khata bill") { return true }
        return key.lowercased().hasPrefix("khata_sale_")
            || rawKey.lowercased().hasPrefix("khata_sale_")
    }
    /// Plain-words kind for the detail list.
    public var kindLabel: String {
        if isPayment { return "Wasool received" }
        if isSaleLinked || method == "Khata (Udhaar)" { return "Udhaar (goods)" }
        if DayEngine.isPreviousDayCashMethod(method) { return "Cash loan (previous cash)" }
        if DayEngine.isOnlineMethod(method) { return "Loan (online)" }
        return "Cash loan given"
    }
}

public struct KhataPerson: Identifiable {
    public var key: String
    public var name: String
    public var phone: String
    public var isQuick: Bool
    public var storedBalance: Double
    public var entries: [KhataEntryRow] // newest first
    public var id: String { key }
    /// Ledger-computed balance (tombstone-filtered, deduped). Raw:
    /// negative = overpaid / advance, shown as such, never hidden.
    public var cachedBalance: Double?
    public var balance: Double {
        cachedBalance ?? entries.reduce(0) { $0 + $1.balanceDelta }
    }
    public var lastTimestamp: String { entries.first?.timestamp ?? "" }
}

public enum KhataCore {
    public static func newEntryKey(now: Date = Date(),
                                   random: Int = Int.random(in: 0..<9999)) -> String {
        "khata_\(Int64(now.timeIntervalSince1970 * 1000))_\(random)"
    }

    /// Entries of one ledger node, tombstone-filtered + deduped by
    /// sync_id/id/raw key (allKhataEntriesFromData rules).
    public static func parseEntries(customerId: String, node: Any?,
                                    deleted: Set<String>) -> [KhataEntryRow] {
        var out: [KhataEntryRow] = []
        var seen: Set<String> = []
        for (rawKey, row) in LedgerJSON.rows(node) {
            let syncId = LedgerJSON.string(row["sync_id"]) ?? ""
            let rowId = LedgerJSON.string(row["id"]) ?? ""
            let entryKey = !syncId.isEmpty ? syncId : (!rowId.isEmpty ? rowId : rawKey)
            if deleted.contains(rawKey)
                || (!syncId.isEmpty && deleted.contains(syncId))
                || (!rowId.isEmpty && deleted.contains(rowId)) { continue }
            guard seen.insert(entryKey).inserted else { continue }
            out.append(KhataEntryRow(
                customerId: customerId, key: entryKey, rawKey: rawKey,
                type: (LedgerJSON.string(row["type"]) ?? "LOAN").uppercased(),
                amount: LedgerJSON.number(row["amount"]),
                method: LedgerJSON.string(row["payment_method"]) ?? "Cash",
                timestamp: LedgerJSON.string(row["timestamp"]) ?? "",
                createdAt: LedgerJSON.string(row["created_at"]) ?? "",
                notes: LedgerJSON.string(row["notes"]) ?? "",
                wasoolFor: DayEngine.tryParseWasoolFor(LedgerJSON.string(row["wasool_for"])),
                saleId: LedgerJSON.string(row["sale_id"]),
                quickName: LedgerJSON.string(row["quick_name"]) ?? ""))
        }
        return out.sorted { $0.timestamp > $1.timestamp }
    }

    /// Customers + quick ledgers merged into list rows: one row per
    /// key; a stray customers/<quickKey> record never renders twice
    /// (the ledger row wins with its real name + live balance).
    public static func parsePeople(customersNode: [String: Any]?,
                                   khataNode: [String: Any]?,
                                   deletedNode: [String: Any]?) -> [KhataPerson] {
        var deletedByCustomer: [String: Set<String>] = [:]
        if let deletedNode {
            for (customer, value) in deletedNode {
                if let map = value as? [String: Any] {
                    deletedByCustomer[customer] = Set(map.keys)
                }
            }
        }
        var entriesByKey: [String: [KhataEntryRow]] = [:]
        if let khataNode {
            for key in khataNode.keys {
                entriesByKey[key] = parseEntries(
                    customerId: key, node: khataNode[key],
                    deleted: deletedByCustomer[key] ?? [])
            }
        }
        var people: [KhataPerson] = []
        var quickLedgerKeys: Set<String> = []
        for (key, entries) in entriesByKey where QuickKhata.isQuickKey(key) && !entries.isEmpty {
            quickLedgerKeys.insert(key)
            // Newest usable quick_name wins; poisoned stamps skipped.
            var displayName = ""
            var newestTs = ""
            for e in entries where QuickKhata.isUsableQuickName(e.quickName) {
                if e.timestamp >= newestTs { displayName = e.quickName; newestTs = e.timestamp }
            }
            people.append(KhataPerson(
                key: key,
                name: displayName.isEmpty ? "Unnamed quick khata" : displayName,
                phone: "", isQuick: true, storedBalance: 0, entries: entries))
        }
        for (key, row) in LedgerJSON.rows(customersNode) {
            if quickLedgerKeys.contains(key) { continue }
            let rawName = (LedgerJSON.string(row["name"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            people.append(KhataPerson(
                key: key,
                name: rawName.isEmpty ? "Unnamed" : rawName,
                phone: LedgerJSON.string(row["phone"]) ?? "",
                isQuick: QuickKhata.isQuickKey(key),
                storedBalance: LedgerJSON.number(row["balance"]),
                entries: entriesByKey[key] ?? []))
        }
        // Ledgers with entries but no customer record and not quick
        // (desktop push keys etc.) still show — money must not hide.
        let known = Set(people.map(\.key))
        for (key, entries) in entriesByKey where !known.contains(key) && !entries.isEmpty {
            people.append(KhataPerson(
                key: key, name: "Unnamed", phone: "",
                isQuick: QuickKhata.isQuickKey(key), storedBalance: 0,
                entries: entries))
        }
        // Balance computed once here, not re-reduced over every
        // entry on every SwiftUI render of list/dashboard/brain.
        for i in people.indices {
            people[i].cachedBalance =
                people[i].entries.reduce(0) { $0 + $1.balanceDelta }
        }
        return people.sorted {
            if abs($0.balance - $1.balance) > 0.005 { return $0.balance > $1.balance }
            return $0.name.lowercased() < $1.name.lowercased()
        }
    }

    /// The exact entry payload recordKhataTransaction writes.
    public static func entryJSON(key: String, customerId: String,
                                 customerName: String, type: String,
                                 amount: Double, method: String,
                                 notes: String?, timestampIso: String,
                                 createdAtIso: String,
                                 wasoolFor: String?) -> [String: Any] {
        var json: [String: Any] = [
            "id": key,
            "sync_id": key,
            "customer_id": Int(customerId).map { $0 as Any } ?? customerId,
            "type": type,
            "amount": amount,
            "payment_method": method,
            "notes": notes ?? (type == "LOAN" ? "Mobile App Udhaar Entry"
                                              : "Mobile App Loan Repayment"),
            "timestamp": timestampIso,
            "created_at": createdAtIso,
        ]
        if type == "PAYMENT", let wasoolFor { json["wasool_for"] = wasoolFor }
        if QuickKhata.isQuickKey(customerId) {
            json["quick"] = true
            if QuickKhata.isUsableQuickName(customerName) {
                json["quick_name"] = customerName
            }
        }
        return json
    }

    /// When the entry was recorded (30-minute edit lock): created_at,
    /// then the epoch inside the key, then timestamp. Nil = unknown
    /// (Flutter treats unparseable as young, never locks the owner out).
    public static func recordedAt(_ entry: KhataEntryRow, now: Date = Date()) -> Date? {
        if let d = parseStamp(entry.createdAt) { return d }
        for candidate in [entry.key, entry.rawKey] {
            let parts = candidate.split(separator: "_")
            for part in parts where part.count >= 12 && part.count <= 14
                && part.allSatisfy(\.isNumber) {
                if let ms = Int64(part) {
                    let d = Date(timeIntervalSince1970: Double(ms) / 1000)
                    if d > Date(timeIntervalSince1970: 1_577_836_800),
                       d < now.addingTimeInterval(86_400) { return d }
                }
            }
        }
        return parseStamp(entry.timestamp)
    }
    public static func pastEditWindow(_ entry: KhataEntryRow, now: Date = Date()) -> Bool {
        guard let recorded = recordedAt(entry, now: now) else { return false }
        return now.timeIntervalSince(recorded) > 30 * 60
    }
    public static func parseStamp(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        // Naive local ISO (Dart toIso8601String): wall clock as stored.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Karachi")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss",
                       "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
    /// Dart-style naive local ISO in PKT (the shop's wall clock).
    public static func isoPKT(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Karachi")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return f.string(from: date)
    }
    /// Book-date stamp: picked day at noon PKT (Flutter backdate rule).
    public static func bookStamp(_ day: DayKey) -> String {
        String(format: "%04d-%02d-%02dT12:00:00.000", day.year, day.month, day.day)
    }
}

// MARK: - Duplicate warnings (warning, never a rejection / never skip)

public struct DuplicateWarning {
    public var amount: Double
    public var day: DayKey
    public var detail: String
    public init(amount: Double, day: DayKey, detail: String) {
        self.amount = amount; self.day = day; self.detail = detail
    }
}

public enum DuplicateCheck {
    static func sameAmount(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }
    static func displayMethod(_ method: String) -> String {
        method.trimmingCharacters(in: .whitespaces).lowercased() == "cash (tomorrow)"
            ? "Cash (Previous Day)" : method
    }
    /// Same person, same day, same amount, same direction.
    public static func khata(entries: [KhataEntryRow], amount: Double,
                             day: DayKey, type: String,
                             excludingKey: String? = nil) -> DuplicateWarning? {
        for e in entries {
            if let excludingKey, e.key == excludingKey || e.rawKey == excludingKey { continue }
            guard e.day == day, sameAmount(e.amount, amount),
                  e.type.uppercased() == type.uppercased() else { continue }
            return DuplicateWarning(
                amount: e.amount, day: day,
                detail: "Rs. \(fmt(e.amount)) \(type == "LOAN" ? "udhaar" : "wasool") already on this khata (\(day)).")
        }
        return nil
    }
    public static func vendorBill(bills: [VendorRecordRow], amount: Double,
                                  day: DayKey,
                                  excludingId: String? = nil) -> DuplicateWarning? {
        for b in bills {
            if let excludingId, b.id == excludingId { continue }
            guard b.day == day, sameAmount(b.amount, amount) else { continue }
            return DuplicateWarning(amount: b.amount, day: day,
                detail: "Rs. \(fmt(b.amount)) bill already recorded (\(day)).")
        }
        return nil
    }
    public static func vendorPayment(payments: [VendorRecordRow], amount: Double,
                                     day: DayKey, method: String,
                                     excludingId: String? = nil) -> DuplicateWarning? {
        for p in payments {
            if let excludingId, p.id == excludingId { continue }
            guard p.day == day, sameAmount(p.amount, amount),
                  displayMethod(p.method).lowercased()
                    == displayMethod(method).lowercased() else { continue }
            return DuplicateWarning(amount: p.amount, day: day,
                detail: "Rs. \(fmt(p.amount)) via \(displayMethod(p.method)) already recorded (\(day)).")
        }
        return nil
    }
    static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int64(v)) : String(format: "%.2f", v)
    }
}

// MARK: - Vendor models

public struct VendorRecordRow: Identifiable {
    public var id: String
    public var amount: Double
    public var method: String // payments; "" for bills
    public var notes: String
    public var timestamp: String
    public var createdAt: String
    /// RTDB child key/index inside order_entries/payments, for
    /// fetching ONLY this row's bill photo on tap.
    public var sourceKey: String = ""
    /// A bill/receipt photo is stored on this row (the load
    /// strips the megabytes to a marker; photo loads on tap).
    public var hasBillPhoto: Bool = false
    public var day: DayKey? { DayKey.parse(timestamp) }
    public func pastGrace(now: Date = Date()) -> Bool {
        let probe = KhataEntryRow(
            customerId: "", key: id, rawKey: id, type: "LOAN", amount: amount,
            method: method, timestamp: timestamp, createdAt: createdAt,
            notes: notes, wasoolFor: nil, saleId: nil, quickName: "")
        return KhataCore.pastEditWindow(probe, now: now)
    }
}

public struct VendorItemRow: Identifiable {
    public var id: String
    public var name: String
    public var qty: Double
    public var cost: Double
    public var total: Double { qty * cost }
}

public struct VendorAccount: Identifiable {
    /// purchase_orders child key; nil for a vendor record with no PO yet.
    public var poKey: String?
    public var vendorKey: String?
    public var vendorId: Int
    public var name: String
    public var contact: String
    public var category: String
    public var billed: Double
    public var paid: Double
    public var status: String
    public var paymentStatus: String
    public var bills: [VendorRecordRow] // newest first
    public var payments: [VendorRecordRow]
    public var items: [VendorItemRow] = []
    public var notes: String = ""
    public var hasBillPhoto: Bool = false
    public var id: String { poKey ?? ("vendor:" + (vendorKey ?? name)) }
    public var due: Double { max(0, billed - paid) }
    public var isCleared: Bool { due <= 0.005 && billed > 0 }
}

public enum VendorCore {
    public static func paymentStatus(billed: Double, paid: Double) -> String {
        if billed > 0 && paid >= billed { return "Paid" }
        if paid > 0 { return "Partially Paid" }
        return "Unpaid"
    }

    static func recordRows(_ value: Any?) -> [VendorRecordRow] {
        LedgerJSON.rows(value).map { key, row in
            let photo = LedgerJSON.string(row["bill_url"])
                ?? LedgerJSON.string(row["receipt_url"]) ?? ""
            return VendorRecordRow(
                id: LedgerJSON.string(row["id"]) ?? key,
                amount: LedgerJSON.number(row["amount"]),
                method: LedgerJSON.string(row["payment_method"]) ?? "",
                notes: LedgerJSON.string(row["notes"]) ?? "",
                timestamp: LedgerJSON.string(row["timestamp"]) ?? "",
                createdAt: LedgerJSON.string(row["created_at"])
                    ?? LedgerJSON.string(row["createdAt"]) ?? "",
                sourceKey: key,
                hasBillPhoto: !photo.isEmpty)
        }.sorted { $0.timestamp > $1.timestamp }
    }

    static func itemRows(_ value: Any?) -> [VendorItemRow] {
        LedgerJSON.rows(value).compactMap { key, row in
            let name = (LedgerJSON.string(row["name"])
                ?? LedgerJSON.string(row["product_name"])
                ?? LedgerJSON.string(row["item_name"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            if name.isEmpty { return nil }
            let qty = LedgerJSON.number(
                row["quantity"] ?? row["qty"] ?? row["units"])
            var cost = LedgerJSON.number(
                row["cost_price"] ?? row["unit_cost"]
                ?? row["price"] ?? row["rate"])
            let total = LedgerJSON.number(
                row["total"] ?? row["amount"] ?? row["line_total"])
            if cost == 0, qty > 0, total > 0 { cost = total / qty }
            return VendorItemRow(id: key, name: name,
                                 qty: qty == 0 ? 1 : qty, cost: cost)
        }
    }

    /// PO accounts (the Flutter vendors list) + vendor records that
    /// have no PO yet. A vendor record matches a PO by vendor_id or
    /// exact normalized name — never by phone.
    public static func parseAccounts(vendorsNode: [String: Any]?,
                                     poNode: [String: Any]?) -> [VendorAccount] {
        let vendors = LedgerJSON.rows(vendorsNode).map { key, row in
            (key: key,
             id: Int(LedgerJSON.number(row["id"])),
             name: (LedgerJSON.string(row["name"]) ?? "").trimmingCharacters(in: .whitespaces),
             contact: LedgerJSON.string(row["contact"])
                ?? LedgerJSON.string(row["phone"]) ?? "",
             category: LedgerJSON.string(row["category"]) ?? "General")
        }
        var matchedVendorKeys: Set<String> = []
        var accounts: [VendorAccount] = []
        for (poKey, po) in LedgerJSON.rows(poNode) {
            let vendorId = Int(LedgerJSON.number(po["vendor_id"]))
            let rawName = (LedgerJSON.string(po["vendor_name"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            let match = vendors.first {
                (vendorId != 0 && $0.id == vendorId)
                    || (!rawName.isEmpty
                        && QuickKhata.normalizedKeyPart($0.name)
                            == QuickKhata.normalizedKeyPart(rawName))
            }
            if let match { matchedVendorKeys.insert(match.key) }
            let bills = recordRows(po["order_entries"])
            let payments = recordRows(po["payments"])
            var billed = LedgerJSON.number(po["total_cost"] ?? po["total_amount"] ?? po["amount"])
            if po["total_cost"] == nil && po["total_amount"] == nil && po["amount"] == nil {
                billed = bills.reduce(0) { $0 + $1.amount }
            }
            var paid = LedgerJSON.number(po["paid_amount"] ?? po["amount_paid"])
            if po["paid_amount"] == nil && po["amount_paid"] == nil {
                paid = payments.reduce(0) { $0 + $1.amount }
            }
            accounts.append(VendorAccount(
                poKey: poKey, vendorKey: match?.key, vendorId: vendorId,
                name: rawName.isEmpty ? (match?.name ?? "Vendor #\(vendorId)") : rawName,
                contact: LedgerJSON.string(po["phone"])
                    ?? LedgerJSON.string(po["vendor_contact"])
                    ?? match?.contact ?? "",
                category: match?.category ?? "General",
                billed: billed, paid: paid,
                status: LedgerJSON.string(po["status"]) ?? "Pending",
                paymentStatus: LedgerJSON.string(po["payment_status"])
                    ?? paymentStatus(billed: billed, paid: paid),
                bills: bills, payments: payments,
                items: itemRows(po["items"]),
                notes: LedgerJSON.string(po["notes"]) ?? "",
                hasBillPhoto: !(LedgerJSON.string(po["bill_url"]) ?? "").isEmpty))
        }
        for vendor in vendors where !matchedVendorKeys.contains(vendor.key) {
            accounts.append(VendorAccount(
                poKey: nil, vendorKey: vendor.key, vendorId: vendor.id,
                name: vendor.name.isEmpty ? "Vendor \(vendor.id)" : vendor.name,
                contact: vendor.contact, category: vendor.category,
                billed: 0, paid: 0, status: "Pending",
                paymentStatus: "Unpaid", bills: [], payments: []))
        }
        return accounts.sorted {
            if abs($0.due - $1.due) > 0.005 { return $0.due > $1.due }
            return $0.name.lowercased() < $1.name.lowercased()
        }
    }

    // PO mutations: pure, idempotent on record id, input never mutated
    // (applyVendorBillToPo / applyVendorPaymentToPo verbatim rules).
    public static func applyBill(_ po: [String: Any], poKey: String,
                                 entryId: Int64, amount: Double,
                                 notes: String?, stampIso: String,
                                 createdAtIso: String) -> [String: Any] {
        let totalCost = LedgerJSON.number(po["total_cost"] ?? po["total_amount"])
        let currentPaid = LedgerJSON.number(po["paid_amount"])
        var entries = LedgerJSON.poRows(po["order_entries"])
        let already = entries.contains { LedgerJSON.string($0["id"]) == String(entryId) }
        let noteText = (notes?.isEmpty == false) ? notes! : "Purchase order delivery / bill"
        if !already {
            entries.append([
                "id": entryId,
                "po_id": Int64(poKey).map { $0 as Any } ?? poKey,
                "vendor_id": po["vendor_id"] ?? (Int64(poKey) ?? 0),
                "amount": amount,
                "notes": noteText,
                "timestamp": stampIso,
                "created_at": createdAtIso,
            ])
        }
        var updated = po
        let newTotal = already ? totalCost : totalCost + amount
        updated["total_cost"] = newTotal
        updated["total_amount"] = newTotal
        updated["payment_status"] = paymentStatus(billed: newTotal, paid: currentPaid)
        updated["order_entries"] = entries
        let prevNotes = LedgerJSON.string(po["notes"]) ?? ""
        updated["notes"] = (!already && notes?.isEmpty == false)
            ? (prevNotes.isEmpty ? noteText : prevNotes + " | " + noteText)
            : prevNotes
        return updated
    }

    public static func applyPayment(_ po: [String: Any], paymentId: Int64,
                                    amount: Double, method: String,
                                    notes: String?, stampIso: String,
                                    createdAtIso: String) -> [String: Any] {
        let totalCost = LedgerJSON.number(po["total_cost"] ?? po["total_amount"])
        var payments = LedgerJSON.poRows(po["payments"])
        let already = payments.contains { LedgerJSON.string($0["id"]) == String(paymentId) }
        if !already {
            payments.append([
                "id": paymentId,
                "amount": amount,
                "payment_method": method,
                "notes": notes ?? "Payment recorded from mobile app",
                "timestamp": stampIso,
                "created_at": createdAtIso,
            ])
        }
        var verifiedPaid = payments.reduce(0) { $0 + LedgerJSON.number($1["amount"]) }
        if verifiedPaid <= 0 {
            verifiedPaid = LedgerJSON.number(po["paid_amount"]) + amount
        }
        var updated = po
        updated["paid_amount"] = verifiedPaid
        updated["payment_status"] = paymentStatus(billed: totalCost, paid: verifiedPaid)
        updated["payments"] = payments
        return updated
    }

    /// Edit/delete one bill or payment row; totals recomputed from
    /// the rows (Flutter delete rule). Nil when the record is absent
    /// — the caller refuses plainly, never guesses a row.
    public static func mutateRecord(_ po: [String: Any], field: String,
                                    recordId: String,
                                    newAmount: Double?, newMethod: String?,
                                    newNotes: String?,
                                    delete: Bool) -> [String: Any]? {
        var rows = LedgerJSON.poRows(po[field])
        guard let index = resolveIndex(rows, recordId) else { return nil }
        if delete {
            rows.remove(at: index)
        } else {
            if let newAmount { rows[index]["amount"] = newAmount }
            if let newMethod { rows[index]["payment_method"] = newMethod }
            if let newNotes { rows[index]["notes"] = newNotes }
        }
        var updated = po
        updated[field] = rows
        if field == "payments" {
            let paid = rows.reduce(0) { $0 + LedgerJSON.number($1["amount"]) }
            let billed = LedgerJSON.number(po["total_cost"] ?? po["total_amount"])
            updated["paid_amount"] = paid
            updated["payment_status"] = paymentStatus(billed: billed, paid: paid)
        } else {
            let billed = rows.reduce(0) { $0 + LedgerJSON.number($1["amount"]) }
            let paid = LedgerJSON.number(po["paid_amount"])
            updated["total_cost"] = billed
            updated["total_amount"] = billed
            updated["payment_status"] = paymentStatus(billed: billed, paid: paid)
        }
        return updated
    }

    /// Exact id wins; positional fallback only for an id-less row at
    /// that index (resolveVendorRecordIndex verbatim).
    public static func resolveIndex(_ rows: [[String: Any]],
                                    _ target: String) -> Int? {
        for (i, row) in rows.enumerated()
        where LedgerJSON.string(row["id"]) == target { return i }
        guard let index = Int(target.trimmingCharacters(in: .whitespaces)),
              index >= 0, index < rows.count, rows[index]["id"] == nil
        else { return nil }
        return index
    }

    public static func poContains(_ po: [String: Any], field: String,
                                  recordId: String) -> Bool {
        resolveIndex(LedgerJSON.poRows(po[field]), recordId) != nil
    }
}

// MARK: - Batch paste (khata_batch_paste.dart, verbatim rules)

public struct BatchRow {
    public var lineNumber: Int
    public var rawLine: String
    public var name: String
    public var amount: Double? // signed: + udhaar, − wasool
    public var date: DayKey?
    public var note: String
    public var error: String?
    public var isValid: Bool { error == nil }
    public var isWasool: Bool { (amount ?? 0) < 0 }
    public var type: String { isWasool ? "PAYMENT" : "LOAN" }
    public var absAmount: Double { abs(amount ?? 0) }
    public func bookDay(today: DayKey) -> DayKey { date ?? today }
}

public enum BatchPaste {
    public static func parse(_ input: String, today: DayKey) -> [BatchRow] {
        var rows: [BatchRow] = []
        for (i, raw) in input.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.replacingOccurrences(of: "\r", with: "")
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            rows.append(parseLine(line, lineNumber: i + 1, today: today))
        }
        return rows
    }

    static func parseLine(_ rawLine: String, lineNumber: Int, today: DayKey) -> BatchRow {
        var name = ""
        var amount: Double?
        var date: DayKey?
        var note = ""
        func invalid(_ message: String) -> BatchRow {
            BatchRow(lineNumber: lineNumber, rawLine: rawLine, name: name,
                     amount: amount, date: date, note: note, error: message)
        }
        let columns = rawLine.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if columns.count < 2 {
            return invalid("Expected: Name, Amount — or Name, Amount, Date, Note.")
        }
        if columns.count > 4 {
            return invalid("Too many commas — use Name, Amount, Date, Note. "
                + "Amounts cannot use thousand separators (write 1000, not 1,000) "
                + "and notes cannot contain commas.")
        }
        name = columns[0]
        let amountText = columns[1]
        let third = columns.count >= 3 ? columns[2] : ""
        let fourth = columns.count == 4 ? columns[3] : ""
        if name.isEmpty {
            return invalid("Name is missing — start the line with the person's name.")
        }
        if amountText.range(of: #"^-?\d+$"#, options: .regularExpression) != nil,
           third.range(of: #"^\d{3}$"#, options: .regularExpression) != nil {
            let joined = amountText.hasPrefix("-")
                ? "-" + amountText.dropFirst() + third : amountText + third
            return invalid("This looks like an amount with a comma in it "
                + "(\(amountText),\(third)). Write it without the comma: \(joined).")
        }
        amount = parseAmount(amountText)
        guard amount != nil else {
            return invalid("Amount must be a number: 500 for udhaar given, "
                + "-500 for wasool received. No Rs, no commas, not zero.")
        }
        if !third.isEmpty {
            if looksLikeDate(third) {
                date = parseDate(third)
                guard let parsed = date else {
                    return invalid("Date must be DD-MM-YYYY or YYYY-MM-DD, a real date.")
                }
                if parsed > today { return invalid("Date cannot be in the future.") }
                note = fourth
            } else if !fourth.isEmpty {
                return invalid("Expected: Name, Amount, Date, Note — when a note "
                    + "follows, the third column must be the date (DD-MM-YYYY). "
                    + "Notes cannot contain commas.")
            } else {
                note = third
            }
        } else {
            note = fourth
        }
        return BatchRow(lineNumber: lineNumber, rawLine: rawLine, name: name,
                        amount: amount, date: date, note: note, error: nil)
    }

    static func parseAmount(_ text: String) -> Double? {
        guard text.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil,
              let value = Double(text), value != 0 else { return nil }
        return value
    }
    static func looksLikeDate(_ text: String) -> Bool {
        text.range(of: #"^\d{1,4}[-/]\d{1,2}[-/]\d{1,4}$"#,
                   options: .regularExpression) != nil
    }
    static func parseDate(_ text: String) -> DayKey? {
        let parts = text.split(separator: "-").map(String.init)
        guard parts.count == 3,
              let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2])
        else { return nil }
        let day: DayKey
        if parts[0].count == 4 { day = DayKey(a, b, c) }
        else if parts[2].count == 4 { day = DayKey(c, b, a) }
        else { return nil }
        // Real-date round trip (Feb 30 must not normalize away).
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = cal.date(from: DateComponents(
                year: day.year, month: day.month, day: day.day)),
              cal.component(.year, from: date) == day.year,
              cal.component(.month, from: date) == day.month,
              cal.component(.day, from: date) == day.day else { return nil }
        return day
    }

    /// Name resolution: exact normalized match (or a remembered
    /// alias) resolves; anything else is a pick list — unknown names
    /// are NEVER guessed.
    public static func resolve(name: String, people: [KhataPerson],
                               aliases: [String: String])
        -> (person: KhataPerson?, candidates: [KhataPerson]) {
        let wanted = QuickKhata.normalizedKeyPart(name)
        if let aliasKey = aliases[wanted],
           let person = people.first(where: { $0.key == aliasKey }) {
            return (person, [])
        }
        let exact = people.filter { QuickKhata.normalizedKeyPart($0.name) == wanted }
        if exact.count == 1 { return (exact[0], []) }
        if exact.count > 1 { return (nil, exact) }
        let scored = people.map { person -> (KhataPerson, Double) in
            (person, similarity(wanted, QuickKhata.normalizedKeyPart(person.name)))
        }.filter { $0.1 >= 0.45 }
            .sorted { $0.1 > $1.1 }
            .prefix(5)
            .map { $0.0 }
        return (nil, Array(scored))
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        if b.contains(a) || a.contains(b) { return 0.9 }
        let aWords = Set(a.split(separator: " ").map(String.init))
        let bWords = Set(b.split(separator: " ").map(String.init))
        if !aWords.isDisjoint(with: bWords) { return 0.7 }
        let distance = levenshtein(Array(a), Array(b))
        return 1.0 - Double(distance) / Double(max(a.count, b.count))
    }
    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1,
                             prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
