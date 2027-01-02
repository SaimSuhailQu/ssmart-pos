import Foundation

/// Parses the same RTDB nodes the Flutter dashboard reads
/// (getDashboardInputsStream + sales): sales, expenses,
/// purchase_orders, customer_khata (+ deleted_khata_entries
/// tombstones), daily_closings, daily_cash_adjustments,
/// cash_movements. Read-only; nothing here writes.
enum ShopData {
    /// RTDB REST returns a JSON array when a node's keys are
    /// contiguous 0...n (most vendor `payments` lists) and an
    /// object otherwise. Casting only to a dictionary silently
    /// dropped every array-shaped payments list, so the
    /// payments fetch came back partial/empty and the app
    /// warned "Vendor payments could not load". Wrap arrays
    /// as index-keyed objects so rows() sees every entry.
    static func nodeObject(_ data: Data) -> [String: Any]? {
        guard let parsed = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        if let map = parsed as? [String: Any] { return map }
        if let list = parsed as? [Any] {
            var out: [String: Any] = [:]
            for (index, item) in list.enumerated() where !(item is NSNull) {
                out[String(index)] = item
            }
            return out
        }
        return nil
    }
    static func number(_ value: Any?) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) ?? 0 }
        return 0
    }
    static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
    /// RTDB list-or-keyed-map rows, in key order for maps.
    static func rows(_ value: Any?) -> [(key: String, row: [String: Any])] {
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

    static func parseSales(_ node: [String: Any]?) -> [SaleInput] {
        rows(node).map { key, row in
            var legs: [(method: String, amount: Double)] = []
            for (_, leg) in rows(row["payments"]) {
                legs.append((string(leg["method"]) ?? string(leg["payment_method"]) ?? "Cash",
                             number(leg["amount"])))
            }
            return SaleInput(
                id: key, total: number(row["total"]),
                paymentMethod: string(row["payment_method"]) ?? "Cash",
                timestamp: string(row["timestamp"]) ?? "",
                customerId: string(row["customer_id"]),
                customerName: string(row["customer_name"]), legs: legs)
        }
    }

    static func parseExpenses(_ node: [String: Any]?) -> [ExpenseInput] {
        rows(node).map { _, row in
            ExpenseInput(amount: number(row["amount"]),
                         paymentMethod: string(row["payment_method"])
                             ?? string(row["paymentMethod"]) ?? "Cash",
                         timestamp: string(row["timestamp"]) ?? "",
                         label: string(row["description"]) ?? "Expense")
        }
    }

    static func parseVendorPayments(_ node: [String: Any]?) -> [VendorPaymentInput] {
        var out: [VendorPaymentInput] = []
        for (_, po) in rows(node) {
            let vendorName = string(po["vendor_name"]) ?? ""
            for (_, pay) in rows(po["payments"]) {
                out.append(VendorPaymentInput(
                    amount: number(pay["amount"]),
                    paymentMethod: string(pay["payment_method"]),
                    timestamp: string(pay["timestamp"]) ?? "",
                    vendorName: vendorName))
            }
        }
        return out
    }

    /// customer_khata/<customerId>/<entryKey>, tombstone-filtered and
    /// deduped by customer + sync_id/id/raw key — the exact
    /// allKhataEntriesFromData rules, so a deleted entry resurrected
    /// by a stale push never re-enters the figures.
    static func parseKhata(_ node: [String: Any]?,
                           deletedNode: [String: Any]?) -> [KhataEntryInput] {
        var deletedByCustomer: [String: Set<String>] = [:]
        if let deletedNode {
            for (customer, value) in deletedNode {
                if let map = value as? [String: Any] {
                    deletedByCustomer[customer] = Set(map.keys)
                }
            }
        }
        var entries: [KhataEntryInput] = []
        var seen: Set<String> = []
        guard let node else { return entries }
        for customerId in node.keys.sorted() {
            let deleted = deletedByCustomer[customerId] ?? []
            for (rawKey, row) in rows(node[customerId]) {
                let syncId = string(row["sync_id"]) ?? ""
                let id = string(row["id"]) ?? ""
                let entryKey = !syncId.isEmpty ? syncId : (!id.isEmpty ? id : rawKey)
                if deleted.contains(rawKey)
                    || (!syncId.isEmpty && deleted.contains(syncId))
                    || (!id.isEmpty && deleted.contains(id)) { continue }
                guard seen.insert("\(customerId)::\(entryKey)").inserted else { continue }
                entries.append(KhataEntryInput(
                    customerId: customerId, key: entryKey,
                    type: string(row["type"]) ?? "LOAN",
                    amount: number(row["amount"]),
                    paymentMethod: string(row["payment_method"]) ?? "Cash",
                    timestamp: string(row["timestamp"]) ?? "",
                    saleId: string(row["sale_id"]),
                    quickName: string(row["quick_name"]) ?? "",
                    wasoolFor: DayEngine.tryParseWasoolFor(string(row["wasool_for"])),
                    notes: string(row["notes"]) ?? ""))
            }
        }
        return entries
    }

    static func parseClosings(_ node: [String: Any]?) -> [ClosingInput] {
        rows(node).map { key, row in
            let timestamp = string(row["timestamp"]) ?? ""
            var date = string(row["date"]) ?? ""
            if date.isEmpty, let day = DayKey.parse(timestamp) { date = day.description }
            return ClosingInput(id: key, date: date, total: number(row["total"]),
                                cashAmount: number(row["cash_amount"]),
                                onlineAmount: number(row["online_amount"]),
                                timestamp: timestamp)
        }
    }

    static func parseAdjustments(_ node: [String: Any]?) -> [AdjustmentInput] {
        rows(node).map { key, row in
            AdjustmentInput(
                id: key, amount: number(row["amount"]),
                timestamp: string(row["timestamp"]) ?? "",
                bucketSaved: (string(row["bucket"]) ?? "")
                    .trimmingCharacters(in: .whitespaces).lowercased() == "saved",
                reason: string(row["reason"]) ?? "")
        }
    }

    static func parseMovements(_ node: [String: Any]?) -> [CashMovementInput] {
        rows(node).compactMap { key, row in
            guard let kind = CashMovementKind.parse(
                    string(row["kind"]) ?? string(row["type"])),
                  number(row["amount"]) > 0,
                  DayKey.parse(string(row["timestamp"])) != nil else { return nil }
            let pool = (string(row["source_pool"]) ?? string(row["pool"]) ?? "cash")
                .trimmingCharacters(in: .whitespaces).lowercased()
            let rawSource = (string(row["cash_source"]) ?? "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            return CashMovementInput(
                id: key, kind: kind, sourcePool: pool == "online" ? "online" : "cash",
                amount: number(row["amount"]),
                timestamp: string(row["timestamp"]) ?? "",
                cashSource: (rawSource == "today" || rawSource == "saved") ? rawSource : nil)
        }
    }
}

/// Refresh retry policy (v1.7.5): a single failed essential
/// fetch must not degrade the whole load to a saved copy.
/// Figure/khata-critical nodes retry sequentially (no
/// contention) before any cache fallback is declared.
enum RefreshRetryPolicy {
    static let priorityNodes = ["customer_khata", "sales",
        "daily_closings", "deleted_khata_entries", "customers"]
    static let maxRounds = 2
    static func retryOrder(failed: [String],
                           degraded: [String]) -> [String] {
        let bad = Set(failed + degraded)
        return priorityNodes.filter { bad.contains($0) }
            + (failed + degraded).filter {
                !priorityNodes.contains($0) }
    }
    static func backoffSeconds(round: Int) -> Double {
        round <= 0 ? 1 : 2.5
    }
    /// Vendor phase (8.5 MB payments + 32 MB purchase_orders
    /// live) must never hold the essential khata load hostage:
    /// it refreshes in the background, at most this often.
    static let paymentsRefreshSeconds: TimeInterval = 180
    static let purchaseOrdersRefreshSeconds: TimeInterval = 900
    static func vendorRefreshDue(paymentsAge: TimeInterval?,
                                 purchaseOrdersAge: TimeInterval?) -> Bool {
        (paymentsAge ?? .infinity) > paymentsRefreshSeconds
            || (purchaseOrdersAge ?? .infinity)
                > purchaseOrdersRefreshSeconds
    }
}

/// What the Khata page may claim: only a khata/sales failure
/// puts a saved-copy warning over khata. Vendor payments still
/// loading in the background is a dashboard Incomplete state,
/// never "Khata could not refresh" (2 Jan screenshot).
enum KhataFreshnessPolicy {
    static func error(degraded: [String], failed: [String]) -> String? {
        if degraded.contains("customer_khata")
            || failed.contains("customer_khata") {
            return "Khata could not refresh — showing saved copy. Retrying by itself…"
        }
        if degraded.contains("sales") || failed.contains("sales") {
            return "Sales could not refresh — showing saved copy. Retrying by itself…"
        }
        return nil
    }
}
