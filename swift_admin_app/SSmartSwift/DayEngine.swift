import Foundation

// MARK: - Unified day engine (Phase 2)
//
// Faithful Swift port of the Flutter unified day model:
//   flutter_admin_app/lib/models/daily_cash.dart
//     (DayAccounting.fromParts, computeDayAccounting, summarizeDailyCash,
//      sameDayWasoolByKey, dayUdhaarBreakdown, buildCash/OnlineFlowEvents)
//   flutter_admin_app/lib/models/dashboard_metrics.dart
//     (dashboardDayTotals, totalSaleHistory)
//
// Locked spec (shopkeeper, 2026-12-05, amended 2026-12-08):
//   totalSale = effectiveCashSales + effectiveOnlineSales + udhaarBills
//   (goods on credit ONLY — never cash/online loans, never expenses or
//   vendor payments added on top). Wasool for TODAY's credit counts in
//   the sale (inside the unbilled inference); Wasool for OLDER credit
//   never does — before 2026-12-08 it is subtracted from the inference
//   (the counted drawer held it), from 2026-12-08 it goes straight to
//   the pile and was never in the drawer. Outflows: Today's Drawer ->
//   todayCashOut; Saved/Prev.Day -> savedCashOut from the Cash Pool on
//   entry date, never shifting into day-1; Online/Bank -> onlineOut.
//   Closing cash take = today's take after today's payouts, excluding
//   carried-over cash; closing online take = GROSS received before
//   online payouts. Monthly reset: the pool chain restarts at Rs. 0 on
//   the 1st, nothing deleted.
//
// Golden fixtures (locked, asserted in Tests/DayEngineTests):
//   Dec 7: sale 28,330, closing cash 16,810, closing online 14,400.
//   Dec 8: sale 27,770, closing cash 22,320, closing online 17,400.
//
// Pure Foundation, no SwiftUI, no networking: CI runs these exact
// fixtures with `swift test` (see swift_admin_app/Package.swift).

/// One PKT business day. Timestamps with an offset are converted to
/// Asia/Karachi wall clock; naive timestamps are wall clock as stored
/// (mobile writers store local ISO without offset; the shop is PKT).
public struct DayKey: Hashable, Comparable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int
    public init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year; self.month = month; self.day = day
    }
    public static func < (a: DayKey, b: DayKey) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
    public var monthStart: DayKey { DayKey(year, month, 1) }
    /// 0 = Sunday … 6 = Saturday (Gregorian).
    public var weekday: Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = cal.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
        return cal.component(.weekday, from: date) - 1
    }
    public func daysSince(_ other: DayKey) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let a = cal.date(from: DateComponents(
            year: other.year, month: other.month, day: other.day, hour: 12))!
        let b = cal.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12))!
        return cal.dateComponents([.day], from: a, to: b).day ?? 0
    }
    public func adding(days: Int) -> DayKey {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let base = cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        let moved = cal.date(byAdding: .day, value: days, to: base)!
        let c = cal.dateComponents([.year, .month, .day], from: moved)
        return DayKey(c.year!, c.month!, c.day!)
    }
    public static func todayPKT(now: Date = Date()) -> DayKey {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let c = cal.dateComponents([.year, .month, .day], from: now)
        return DayKey(c.year!, c.month!, c.day!)
    }
    /// The business day of a stored timestamp, or nil when unparseable
    /// (Dart cashFlowDay, with the device zone fixed to PKT).
    private static var parseCache: [String: DayKey?] = [:]
    private static let parseCacheLock = NSLock()
    public static func parse(_ raw: String?) -> DayKey? {
        guard let raw else { return nil }
        // History scans parse the same timestamps 30x (once per
        // day). Cache: pure function of the string.
        parseCacheLock.lock()
        if let hit = parseCache[raw] {
            parseCacheLock.unlock()
            return hit
        }
        parseCacheLock.unlock()
        let result = parseUncached(raw)
        parseCacheLock.lock()
        if parseCache.count > 20000 { parseCache.removeAll() }
        parseCache[raw] = result
        parseCacheLock.unlock()
        return result
    }
    private static func parseUncached(_ raw: String) -> DayKey? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty || s == "null" || s == "undefined" { return nil }
        // Epoch string (Dart parseDateTime numeric rule).
        if s.count >= 9, let n = Int64(s) {
            let date = s.count <= 10
                ? Date(timeIntervalSince1970: TimeInterval(n))
                : Date(timeIntervalSince1970: TimeInterval(n) / 1000)
            return todayPKT(now: date)
        }
        // Fast path: naive ISO wall clock (the common stored shape)
        // never pays for a regex / formatter.
        if s.count >= 10 {
            let c = Array(s.prefix(10))
            if c[4] == "-", c[7] == "-",
               let y = Int(String(c[0..<4])), let m = Int(String(c[5..<7])),
               let d = Int(String(c[8..<10])), (1...12).contains(m),
               (1...31).contains(d),
               !(s.hasSuffix("Z") || s.contains("+")
                 || s.dropFirst(10).contains("-")) {
                return DayKey(y, m, d)
            }
        }
        // Offset-bearing ISO: convert the instant to PKT wall clock.
        if s.hasSuffix("Z") || s.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) != nil {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: s) { return todayPKT(now: d) }
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: s) { return todayPKT(now: d) }
            return nil
        }
        // Naive wall clock: the date part IS the business day.
        let parts = s.prefix(10).split(separator: "-")
        guard parts.count == 3, s.count >= 10,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return DayKey(y, m, d)
    }
}

// MARK: - Inputs (raw RTDB rows, fields exactly as Flutter writes them)

public struct SaleInput {
    public var id: String
    public var total: Double
    public var paymentMethod: String
    public var timestamp: String
    public var customerId: String?
    public var customerName: String?
    /// Split legs; empty = whole total under paymentMethod.
    public var legs: [(method: String, amount: Double)]
    public init(id: String, total: Double, paymentMethod: String = "Cash",
                timestamp: String, customerId: String? = nil,
                customerName: String? = nil,
                legs: [(method: String, amount: Double)] = []) {
        self.id = id; self.total = total; self.paymentMethod = paymentMethod
        self.timestamp = timestamp; self.customerId = customerId
        self.customerName = customerName; self.legs = legs
    }
}

public struct ExpenseInput {
    public var amount: Double
    public var paymentMethod: String
    public var timestamp: String
    public var label: String
    public init(amount: Double, paymentMethod: String = "Cash",
                timestamp: String, label: String = "Expense") {
        self.amount = amount; self.paymentMethod = paymentMethod
        self.timestamp = timestamp; self.label = label
    }
}

public struct VendorPaymentInput {
    public var amount: Double
    public var paymentMethod: String?
    public var timestamp: String
    public var vendorName: String
    public init(amount: Double, paymentMethod: String?, timestamp: String,
                vendorName: String = "") {
        self.amount = amount; self.paymentMethod = paymentMethod
        self.timestamp = timestamp; self.vendorName = vendorName
    }
}

public struct KhataEntryInput {
    public var customerId: String
    public var key: String
    public var type: String // LOAN (udhaar) or PAYMENT (wasool)
    public var amount: Double
    public var paymentMethod: String
    public var timestamp: String
    public var saleId: String?
    public var quickName: String
    /// "today" / "older" / nil (legacy = older unless the read-time
    /// same-day-loan match proves it same-day).
    public var wasoolFor: String?
    public var notes: String
    public init(customerId: String, key: String, type: String, amount: Double,
                paymentMethod: String, timestamp: String, saleId: String? = nil,
                quickName: String = "", wasoolFor: String? = nil, notes: String = "") {
        self.customerId = customerId; self.key = key; self.type = type
        self.amount = amount; self.paymentMethod = paymentMethod
        self.timestamp = timestamp; self.saleId = saleId
        self.quickName = quickName; self.wasoolFor = wasoolFor; self.notes = notes
    }
    public var isPayment: Bool { type.uppercased() == "PAYMENT" }
}

public struct ClosingInput {
    public var id: String
    public var date: String // YYYY-MM-DD
    public var total: Double
    public var cashAmount: Double
    public var onlineAmount: Double
    public var timestamp: String
    public init(id: String, date: String, total: Double, cashAmount: Double,
                onlineAmount: Double, timestamp: String) {
        self.id = id; self.date = date; self.total = total
        self.cashAmount = cashAmount; self.onlineAmount = onlineAmount
        self.timestamp = timestamp
    }
}

public enum CashMovementKind: String {
    case deposit, withdrawal, ownerDraw
    public static func parse(_ raw: String?) -> CashMovementKind? {
        switch (raw ?? "").trimmingCharacters(in: .whitespaces).lowercased() {
        case "deposit", "cash_to_online": return .deposit
        case "withdrawal", "online_to_cash": return .withdrawal
        case "owner_draw", "ownerdraw", "draw": return .ownerDraw
        default: return nil
        }
    }
}

public struct CashMovementInput {
    public var id: String
    public var kind: CashMovementKind
    public var sourcePool: String // cash / online (owner draw only)
    public var amount: Double
    public var timestamp: String
    /// "today" / "saved" / nil (legacy, pre-v2.7.96).
    public var cashSource: String?
    public init(id: String, kind: CashMovementKind, sourcePool: String = "cash",
                amount: Double, timestamp: String, cashSource: String? = nil) {
        self.id = id; self.kind = kind; self.sourcePool = sourcePool
        self.amount = amount; self.timestamp = timestamp; self.cashSource = cashSource
    }
    public var day: DayKey? { DayKey.parse(timestamp) }
    public var cashDelta: Double {
        switch kind {
        case .deposit: return -amount
        case .withdrawal: return amount
        case .ownerDraw: return sourcePool == "cash" ? -amount : 0
        }
    }
    public var onlineDelta: Double {
        switch kind {
        case .deposit: return amount
        case .withdrawal: return -amount
        case .ownerDraw: return sourcePool == "online" ? -amount : 0
        }
    }
}

public struct AdjustmentInput {
    public var id: String
    public var amount: Double // signed
    public var timestamp: String
    public var bucketSaved: Bool // false = drawer (legacy default)
    public var reason: String
    public init(id: String, amount: Double, timestamp: String,
                bucketSaved: Bool = false, reason: String = "") {
        self.id = id; self.amount = amount; self.timestamp = timestamp
        self.bucketSaved = bucketSaved; self.reason = reason
    }
}

/// Everything the day engine reads, from the same RTDB nodes Flutter uses.
public struct ShopInputs {
    public var sales: [SaleInput] = []
    public var expenses: [ExpenseInput] = []
    public var vendorPayments: [VendorPaymentInput] = []
    public var khata: [KhataEntryInput] = []
    public var closings: [ClosingInput] = []
    public var movements: [CashMovementInput] = []
    public var adjustments: [AdjustmentInput] = []
    public init() {}
}

// MARK: - Method predicates (daily_cash.dart, verbatim rules)

public enum DayEngine {
    public static func isPreviousDayCashMethod(_ method: String?) -> Bool {
        let m = (method ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return m == "cash (tomorrow)" || m == "cash (previous day)"
            || m == "cash (saved / prev. day)"
    }
    public static func isCashMethod(_ method: String?) -> Bool {
        let m = (method ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return m.isEmpty || m == "cash" || isPreviousDayCashMethod(method)
    }
    public static func isOnlineMethod(_ method: String?) -> Bool {
        let m = (method ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        return m.contains("bank") || m.contains("jazzcash")
            || m.contains("easypaisa") || m.contains("card")
            || m.contains("cheque") || m.contains("online")
    }
    public static func cashFromSale(_ s: SaleInput) -> Double {
        if !s.legs.isEmpty {
            return s.legs.filter { isCashMethod($0.method) }.reduce(0) { $0 + $1.amount }
        }
        return isCashMethod(s.paymentMethod) ? s.total : 0
    }
    public static func onlineFromSale(_ s: SaleInput) -> Double {
        if !s.legs.isEmpty {
            return s.legs.filter { isOnlineMethod($0.method) }.reduce(0) { $0 + $1.amount }
        }
        return isOnlineMethod(s.paymentMethod) ? s.total : 0
    }

    private static func hasSale(_ saleId: String?) -> Bool {
        guard let saleId else { return false }
        return !saleId.isEmpty && saleId != "0"
    }

    public static func isSaleLinkedKhataEntry(_ e: KhataEntryInput) -> Bool {
        if e.isPayment { return false }
        if hasSale(e.saleId) { return true }
        if e.paymentMethod.trimmingCharacters(in: .whitespaces)
            .lowercased().hasPrefix("khata bill") { return true }
        return e.key.trimmingCharacters(in: .whitespaces)
            .lowercased().hasPrefix("khata_sale_")
    }

    public static func khataEntryMovesCash(_ e: KhataEntryInput) -> Bool {
        if isOnlineMethod(e.paymentMethod) { return false }
        let m = e.paymentMethod.trimmingCharacters(in: .whitespaces).lowercased()
        if m.hasPrefix("khata bill") { return false }
        if e.isPayment { return isCashMethod(e.paymentMethod) }
        if hasSale(e.saleId) { return false }
        if m.isEmpty || m == "cash" || m == "credit / loan" { return true }
        if e.notes.contains("Store POS Order #") { return false }
        return false
    }
    public static func khataEntryMovesOnline(_ e: KhataEntryInput) -> Bool {
        let m = e.paymentMethod.trimmingCharacters(in: .whitespaces).lowercased()
        if m.hasPrefix("khata bill") { return false }
        if hasSale(e.saleId) { return false }
        if e.notes.contains("Store POS Order #") { return false }
        return isOnlineMethod(e.paymentMethod)
    }
    public static func khataEntryMovesSavedCash(_ e: KhataEntryInput) -> Bool {
        if e.isPayment { return false }
        let m = e.paymentMethod.trimmingCharacters(in: .whitespaces).lowercased()
        if m.hasPrefix("khata bill") { return false }
        if hasSale(e.saleId) { return false }
        if e.notes.contains("Store POS Order #") { return false }
        return isPreviousDayCashMethod(e.paymentMethod)
    }

    public static func tryParseWasoolFor(_ raw: String?) -> String? {
        let v = (raw ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if ["today", "for_today", "for-today", "for today"].contains(v) { return "today" }
        if ["older", "for_older", "for-older", "for older", "old", "previous"].contains(v) {
            return "older"
        }
        return nil
    }

    /// Read-time Wasool classification for one day: explicit wasool_for
    /// wins; a legacy entry is same-day ONLY when it repays a same-day
    /// manual cash loan (same customer, same day, same amount, each
    /// loan consumed once). Everything unmatched is older.
    public static func sameDayWasoolByKey(_ entries: [KhataEntryInput],
                                          day: DayKey) -> [String: Bool] {
        func matchKey(_ e: KhataEntryInput) -> String {
            "\(e.customerId)::\(e.quickName.trimmingCharacters(in: .whitespaces).lowercased())"
        }
        var loans: [String: Int] = [:]
        for e in entries where !e.isPayment {
            guard DayKey.parse(e.timestamp) == day else { continue }
            guard khataEntryMovesCash(e) || khataEntryMovesSavedCash(e) else { continue }
            let key = "\(matchKey(e))::\(String(format: "%.2f", e.amount))"
            loans[key, default: 0] += 1
        }
        var out: [String: Bool] = [:]
        for e in entries where e.isPayment {
            guard DayKey.parse(e.timestamp) == day else { continue }
            if e.wasoolFor == "today" { out[e.key] = true; continue }
            if e.wasoolFor == "older" { out[e.key] = false; continue }
            let key = "\(matchKey(e))::\(String(format: "%.2f", e.amount))"
            if (loans[key] ?? 0) > 0 {
                loans[key]! -= 1
                out[e.key] = true
            } else {
                out[e.key] = false
            }
        }
        return out
    }

    static func saleIdFromKhataSaleKey(_ entryKey: String, _ method: String?) -> String? {
        let prefix = "khata_sale_"
        if entryKey.lowercased().hasPrefix(prefix) {
            let rest = String(entryKey.dropFirst(prefix.count))
            if let sep = rest.lastIndex(of: "_"), sep != rest.startIndex {
                return String(rest[..<sep])
            }
        }
        let m = method ?? ""
        let marker = "Khata Bill #"
        if let at = m.range(of: marker) {
            let id = m[at.upperBound...].trimmingCharacters(in: .whitespaces)
            if !id.isEmpty { return id }
        }
        return nil
    }

    /// Sale-linked udhaar for one day: goods sold on credit, counted
    /// exactly once (smart dedup — check duplication, never just skip;
    /// manual cash loans are never reclassified). Returns the total
    /// and its components for the verification list.
    public static func dayUdhaarBreakdown(day: DayKey, sales: [SaleInput],
                                          khata: [KhataEntryInput])
        -> (total: Double, entries: [UdhaarComponent]) {
        var unmatched = sales.filter { DayKey.parse($0.timestamp) == day }
        func consumeMatchingSale(_ entry: KhataEntryInput) -> Bool {
            for i in unmatched.indices {
                let s = unmatched[i]
                guard let customer = s.customerId, customer == entry.customerId else { continue }
                guard abs(s.total - entry.amount) < 0.005 else { continue }
                unmatched.remove(at: i)
                return true
            }
            return false
        }
        func source(_ e: KhataEntryInput) -> String {
            if hasSale(e.saleId) { return "POS bill" }
            if e.key.trimmingCharacters(in: .whitespaces).lowercased()
                .hasPrefix("khata_sale_") { return "Items-mode entry" }
            if e.paymentMethod.trimmingCharacters(in: .whitespaces).lowercased()
                .hasPrefix("khata bill") { return "Khata bill" }
            return "Khata entry"
        }
        var entries: [UdhaarComponent] = []
        var claimedSaleIds: Set<String> = []
        for k in khata {
            guard DayKey.parse(k.timestamp) == day, !k.isPayment,
                  isSaleLinkedKhataEntry(k) else { continue }
            entries.append(UdhaarComponent(amount: k.amount, customerId: k.customerId,
                                           quickName: k.quickName, fallbackName: "",
                                           timestamp: k.timestamp, source: source(k),
                                           entryKey: k.key))
            if let saleId = k.saleId, !saleId.isEmpty { claimedSaleIds.insert(saleId) }
            if let keySaleId = saleIdFromKhataSaleKey(k.key, k.paymentMethod) {
                claimedSaleIds.insert(keySaleId)
            }
            if !consumeMatchingSale(k) {
                var claimed = false
                for i in unmatched.indices where abs(unmatched[i].total - k.amount) < 0.005 {
                    unmatched.remove(at: i); claimed = true; break
                }
                if !claimed {
                    for i in unmatched.indices
                    where unmatched[i].customerId != nil
                        && unmatched[i].customerId == k.customerId {
                        unmatched.remove(at: i); break
                    }
                }
            }
        }
        for k in khata {
            guard DayKey.parse(k.timestamp) == day, !k.isPayment,
                  !isSaleLinkedKhataEntry(k),
                  !khataEntryMovesCash(k), !khataEntryMovesOnline(k) else { continue }
            if consumeMatchingSale(k) {
                entries.append(UdhaarComponent(amount: k.amount, customerId: k.customerId,
                                               quickName: k.quickName, fallbackName: "",
                                               timestamp: k.timestamp, source: source(k),
                                               entryKey: k.key))
            }
        }
        for s in unmatched {
            if claimedSaleIds.contains(s.id) { continue }
            let leg = s.total - cashFromSale(s) - onlineFromSale(s)
            if leg > 0.005 {
                entries.append(UdhaarComponent(amount: leg, customerId: s.customerId ?? "",
                                               quickName: "", fallbackName: s.customerName ?? "",
                                               timestamp: s.timestamp,
                                               source: "Bill, no khata entry",
                                               entryKey: s.id))
            }
        }
        entries.sort { $0.timestamp < $1.timestamp }
        return (entries.reduce(0) { $0 + $1.amount }, entries)
    }

    /// Today's-cash deposits that count as operating out, net of the
    /// correction-paired portion (Dec 7: 9,390 − 6,390 = 3,000).
    public static func operatingDepositOut(_ movements: [CashMovementInput],
                                           positiveCorrections: Double) -> Double {
        var deposits = 0.0
        for m in movements where m.kind == .deposit && m.cashSource != "saved" {
            deposits += m.amount
        }
        return deposits - min(deposits, positiveCorrections)
    }

    public static func positiveCorrectionsOnDay(_ adjustments: [AdjustmentInput],
                                                day: DayKey) -> Double {
        adjustments
            .filter { DayKey.parse($0.timestamp) == day && !$0.bucketSaved && $0.amount > 0 }
            .reduce(0) { $0 + $1.amount }
    }

    /// Latest Daily Closing record per day (latest timestamp wins).
    public static func latestClosingsByDay(_ closings: [ClosingInput]) -> [DayKey: ClosingInput] {
        var out: [DayKey: ClosingInput] = [:]
        for c in closings {
            guard let d = DayKey.parse(c.date) else { continue }
            if let prev = out[d], c.timestamp <= prev.timestamp { continue }
            out[d] = c
        }
        return out
    }

    /// The typed take of a closing record, or nil when it carries
    /// nothing usable (a zero record counts as no closing).
    public static func closingTake(_ record: ClosingInput?) -> (cash: Double, online: Double)? {
        guard let record else { return nil }
        if record.cashAmount + record.onlineAmount > 0 {
            return (record.cashAmount, record.onlineAmount)
        }
        if record.total > 0 { return (record.total, 0) }
        return nil
    }
}

public struct UdhaarComponent {
    public var amount: Double
    public var customerId: String
    public var quickName: String
    public var fallbackName: String
    public var timestamp: String
    public var source: String
    public var entryKey: String
}

// MARK: - DayAccounting (the single formula core)

public struct DayAccounting {
    public var day: DayKey
    public var cashBills: Double
    public var onlineBills: Double
    public var udhaarBills: Double
    public var khataWasoolCash: Double
    public var khataWasoolOnline: Double
    public var khataWasoolSameDayCash: Double
    public var khataWasoolOlderCash: Double
    public var khataWasoolSameDayOnline: Double
    public var khataWasoolOlderOnline: Double
    public var todayCashOut: Double
    public var savedCashOut: Double
    public var onlineOut: Double
    public var todayVendorPayments: Double
    public var todayExpenses: Double
    public var todayKhataLoans: Double
    public var todayDepositOut: Double
    public var savedVendorPayments: Double
    public var savedExpenses: Double
    public var savedKhataLoans: Double
    public var onlineVendorPayments: Double
    public var onlineExpenses: Double
    public var onlineKhataLoans: Double
    public var closingCash: Double?
    public var closingOnline: Double?
    public var openingCash: Double
    public var openingOnline: Double
    public var extraCashSales: Double
    public var effectiveCashSales: Double
    public var effectiveCashIn: Double
    public var extraOnlineSales: Double
    public var effectiveOnlineSales: Double
    public var effectiveOnlineIn: Double
    public var cashShortage: Double
    public var onlineShortage: Double
    public var expectedTillCash: Double
    public var expectedTillOnline: Double
    public var closingCashBalance: Double
    public var closingOnlineBalance: Double

    public var hasClosing: Bool { closingCash != nil || closingOnline != nil }
    public var recordedBills: Double { cashBills + onlineBills + udhaarBills }
    /// The hero number. Never adds expenses/vendors/onlineOut on top.
    public var totalSale: Double {
        effectiveCashSales + effectiveOnlineSales + udhaarBills
    }
    public var cashOut: Double { todayCashOut + savedCashOut }

    /// From 2026-12-08 older Wasool cash goes straight to the pile and
    /// is never in the counted drawer; before that it was (Dec 7 locked).
    public static func countedDrawerHoldsOlderWasool(_ day: DayKey) -> Bool {
        day < DayKey(2026, 12, 8)
    }

    public var cashTillIdentityHolds: Bool {
        guard hasClosing else { return true }
        let olderInTake = Self.countedDrawerHoldsOlderWasool(day) ? khataWasoolOlderCash : 0
        let left = openingCash + effectiveCashIn + olderInTake - todayCashOut - cashShortage
        let right = openingCash + (closingCash ?? 0)
        return abs(left - right) < 0.005
    }
    public var onlineTillIdentityHolds: Bool {
        guard hasClosing else { return true }
        let left = openingOnline + effectiveOnlineIn + khataWasoolOlderOnline - onlineShortage
        let right = openingOnline + (closingOnline ?? 0)
        return abs(left - right) < 0.005
    }

    public static func fromParts(
        day: DayKey, cashBills: Double, onlineBills: Double, udhaarBills: Double,
        khataWasoolCash: Double, khataWasoolOnline: Double,
        khataWasoolSameDayCash: Double = 0, khataWasoolOlderCash: Double = 0,
        khataWasoolSameDayOnline: Double = 0, khataWasoolOlderOnline: Double = 0,
        todayCashOut: Double, savedCashOut: Double, onlineOut: Double,
        todayVendorPayments: Double = 0, todayExpenses: Double = 0,
        todayKhataLoans: Double = 0, todayDepositOut: Double = 0,
        savedVendorPayments: Double = 0, savedExpenses: Double = 0,
        savedKhataLoans: Double = 0, onlineVendorPayments: Double = 0,
        onlineExpenses: Double = 0, onlineKhataLoans: Double = 0,
        closingCash: Double? = nil, closingOnline: Double? = nil,
        openingCash: Double = 0, openingOnline: Double = 0
    ) -> DayAccounting {
        let hasClosing = closingCash != nil || closingOnline != nil
        let takeCash = closingCash ?? 0
        let takeOnline = closingOnline ?? 0
        // Unsplit Wasool total = legacy, defaults to older.
        let olderCashEff = khataWasoolOlderCash + max(
            0, khataWasoolCash - khataWasoolSameDayCash - khataWasoolOlderCash)
        let olderOnlineEff = khataWasoolOlderOnline + max(
            0, khataWasoolOnline - khataWasoolSameDayOnline - khataWasoolOlderOnline)
        let olderCashInTake = countedDrawerHoldsOlderWasool(day) ? olderCashEff : 0
        let extraCash = hasClosing
            ? max(0, (takeCash + todayCashOut) - (cashBills + olderCashInTake)) : 0
        let effectiveCashSales = cashBills + extraCash
        let effectiveCashIn = hasClosing
            ? effectiveCashSales : cashBills + khataWasoolSameDayCash
        let extraOnline = hasClosing
            ? max(0, takeOnline - (onlineBills + olderOnlineEff)) : 0
        let effectiveOnlineSales = onlineBills + extraOnline
        let effectiveOnlineIn = hasClosing
            ? effectiveOnlineSales : onlineBills + khataWasoolSameDayOnline
        let expectedTillCash = cashBills + olderCashInTake - todayCashOut
        let expectedTillOnline = onlineBills + olderOnlineEff
        return DayAccounting(
            day: day, cashBills: cashBills, onlineBills: onlineBills,
            udhaarBills: udhaarBills, khataWasoolCash: khataWasoolCash,
            khataWasoolOnline: khataWasoolOnline,
            khataWasoolSameDayCash: khataWasoolSameDayCash,
            khataWasoolOlderCash: olderCashEff,
            khataWasoolSameDayOnline: khataWasoolSameDayOnline,
            khataWasoolOlderOnline: olderOnlineEff,
            todayCashOut: todayCashOut, savedCashOut: savedCashOut,
            onlineOut: onlineOut, todayVendorPayments: todayVendorPayments,
            todayExpenses: todayExpenses, todayKhataLoans: todayKhataLoans,
            todayDepositOut: todayDepositOut,
            savedVendorPayments: savedVendorPayments,
            savedExpenses: savedExpenses, savedKhataLoans: savedKhataLoans,
            onlineVendorPayments: onlineVendorPayments,
            onlineExpenses: onlineExpenses, onlineKhataLoans: onlineKhataLoans,
            closingCash: closingCash, closingOnline: closingOnline,
            openingCash: openingCash, openingOnline: openingOnline,
            extraCashSales: extraCash, effectiveCashSales: effectiveCashSales,
            effectiveCashIn: effectiveCashIn, extraOnlineSales: extraOnline,
            effectiveOnlineSales: effectiveOnlineSales,
            effectiveOnlineIn: effectiveOnlineIn,
            cashShortage: hasClosing ? max(0, expectedTillCash - takeCash) : 0,
            onlineShortage: hasClosing
                ? max(0, (onlineBills + olderOnlineEff) - takeOnline) : 0,
            expectedTillCash: expectedTillCash,
            expectedTillOnline: expectedTillOnline,
            closingCashBalance: openingCash + effectiveCashIn
                - (todayCashOut + savedCashOut) + olderCashEff
                + (closingCash == nil ? todayDepositOut : 0),
            closingOnlineBalance: openingOnline + effectiveOnlineIn
                - onlineOut + olderOnlineEff)
    }
}

// MARK: - Assemblers

extension DayEngine {
    /// DayAccounting from the raw nodes. Outflows bucket to entry date
    /// by method, never shifted; khata keeps timestamp-day placement.
    public static func computeDayAccounting(
        day: DayKey, inputs: ShopInputs,
        openingCash: Double = 0, openingOnline: Double = 0
    ) -> DayAccounting {
        var cashBills = 0.0, onlineBills = 0.0
        for s in inputs.sales where DayKey.parse(s.timestamp) == day {
            cashBills += cashFromSale(s)
            onlineBills += onlineFromSale(s)
        }
        let udhaarBills = dayUdhaarBreakdown(day: day, sales: inputs.sales,
                                             khata: inputs.khata).total
        let wasoolToday = sameDayWasoolByKey(inputs.khata, day: day)
        var wasoolCash = 0.0, wasoolOnline = 0.0
        var sameCash = 0.0, olderCash = 0.0, sameOnline = 0.0, olderOnline = 0.0
        var todayCashOut = 0.0, savedCashOut = 0.0, onlineOut = 0.0
        var todayVendor = 0.0, todayExp = 0.0, todayLoans = 0.0
        var savedVendor = 0.0, savedExp = 0.0, savedLoans = 0.0
        var onlineVendor = 0.0, onlineExp = 0.0, onlineLoans = 0.0
        for k in inputs.khata where DayKey.parse(k.timestamp) == day {
            if k.isPayment {
                let isToday = wasoolToday[k.key] ?? false
                if khataEntryMovesCash(k) {
                    wasoolCash += k.amount
                    if isToday { sameCash += k.amount } else { olderCash += k.amount }
                }
                if khataEntryMovesOnline(k) {
                    wasoolOnline += k.amount
                    if isToday { sameOnline += k.amount } else { olderOnline += k.amount }
                }
            } else if khataEntryMovesSavedCash(k) {
                savedCashOut += k.amount; savedLoans += k.amount
            } else if khataEntryMovesCash(k) {
                todayCashOut += k.amount; todayLoans += k.amount
            } else if khataEntryMovesOnline(k) {
                onlineOut += k.amount; onlineLoans += k.amount
            }
        }
        for e in inputs.expenses where DayKey.parse(e.timestamp) == day {
            if isOnlineMethod(e.paymentMethod) {
                onlineOut += e.amount; onlineExp += e.amount
            } else if isPreviousDayCashMethod(e.paymentMethod) {
                savedCashOut += e.amount; savedExp += e.amount
            } else {
                todayCashOut += e.amount; todayExp += e.amount
            }
        }
        for p in inputs.vendorPayments where DayKey.parse(p.timestamp) == day {
            guard p.amount > 0 else { continue }
            if isOnlineMethod(p.paymentMethod) {
                onlineOut += p.amount; onlineVendor += p.amount
            } else if isPreviousDayCashMethod(p.paymentMethod) {
                savedCashOut += p.amount; savedVendor += p.amount
            } else if isCashMethod(p.paymentMethod) {
                todayCashOut += p.amount; todayVendor += p.amount
            }
            // Neither-bucket methods move no money (known hole, preserved).
        }
        let todaysMovements = inputs.movements.filter { $0.day == day }
        let depositOut = operatingDepositOut(
            todaysMovements,
            positiveCorrections: positiveCorrectionsOnDay(inputs.adjustments, day: day))
        todayCashOut += depositOut
        let take = closingTake(latestClosingsByDay(inputs.closings)[day])
        return DayAccounting.fromParts(
            day: day, cashBills: cashBills, onlineBills: onlineBills,
            udhaarBills: udhaarBills, khataWasoolCash: wasoolCash,
            khataWasoolOnline: wasoolOnline, khataWasoolSameDayCash: sameCash,
            khataWasoolOlderCash: olderCash, khataWasoolSameDayOnline: sameOnline,
            khataWasoolOlderOnline: olderOnline, todayCashOut: todayCashOut,
            savedCashOut: savedCashOut, onlineOut: onlineOut,
            todayVendorPayments: todayVendor, todayExpenses: todayExp,
            todayKhataLoans: todayLoans, todayDepositOut: depositOut,
            savedVendorPayments: savedVendor, savedExpenses: savedExp,
            savedKhataLoans: savedLoans, onlineVendorPayments: onlineVendor,
            onlineExpenses: onlineExp, onlineKhataLoans: onlineLoans,
            closingCash: take?.cash, closingOnline: take?.online,
            openingCash: openingCash, openingOnline: openingOnline)
    }

    /// The dashboard's five numbers for one day (dashboardDayTotals).
    public static func dashboardTotals(
        day: DayKey, inputs: ShopInputs,
        openingCash: Double = 0, openingOnline: Double = 0
    ) -> DashboardTotals {
        let accounting = computeDayAccounting(day: day, inputs: inputs,
                                              openingCash: openingCash,
                                              openingOnline: openingOnline)
        let expensesTotal = inputs.expenses
            .filter { DayKey.parse($0.timestamp) == day }
            .reduce(0) { $0 + $1.amount }
        let vendorTotal = inputs.vendorPayments
            .filter { DayKey.parse($0.timestamp) == day && $0.amount > 0 }
            .reduce(0) { $0 + $1.amount }
        return DashboardTotals(
            accounting: accounting, expensesTotal: expensesTotal,
            vendorPaymentsTotal: vendorTotal,
            usedClosingRecord: accounting.hasClosing,
            transfersToday: inputs.movements.filter { $0.day == day },
            billCount: inputs.sales.filter { DayKey.parse($0.timestamp) == day }.count)
    }
}

public struct DashboardTotals {
    public var accounting: DayAccounting
    public var expensesTotal: Double
    public var vendorPaymentsTotal: Double
    public var usedClosingRecord: Bool
    public var transfersToday: [CashMovementInput]
    public var billCount: Int
    public var totalSale: Double { accounting.totalSale }
    public var totalOnline: Double { accounting.effectiveOnlineIn }
    public var totalOffline: Double { accounting.effectiveCashIn }
    public var saleLinkedUdhaar: Double { accounting.udhaarBills }
    public func breakdownLine(_ fmt: (Double) -> String) -> String {
        "Bills \(fmt(accounting.recordedBills)) + Unbilled cash "
            + "\(fmt(accounting.extraCashSales)) + Unbilled online "
            + "\(fmt(accounting.extraOnlineSales))"
    }
    public func ofWhichUdhaarLine(_ fmt: (Double) -> String) -> String {
        "of which Udhaar \(fmt(saleLinkedUdhaar)) on credit"
    }
    public func inflowLine(_ fmt: (Double) -> String) -> String {
        let a = accounting
        return side("Cash in", a.effectiveCashIn,
                    [("bills", a.cashBills), ("unbilled", a.extraCashSales)]
                        + (a.hasClosing ? [] : [("wasool today", a.khataWasoolSameDayCash)]),
                    fmt)
            + " • " + side("Online in", a.effectiveOnlineIn,
                           [("bills", a.onlineBills), ("unbilled", a.extraOnlineSales)]
                               + (a.hasClosing ? [] : [("wasool today", a.khataWasoolSameDayOnline)]),
                           fmt)
    }
    public func outflowLine(_ fmt: (Double) -> String) -> String {
        let a = accounting
        return side("Cash out", a.cashOut,
                    [("vendors", a.todayVendorPayments), ("expenses", a.todayExpenses),
                     ("udhaar out", a.todayKhataLoans), ("deposits", a.todayDepositOut),
                     ("saved-cash", a.savedCashOut)], fmt)
            + " • " + side("Online out", a.onlineOut,
                           [("vendors", a.onlineVendorPayments),
                            ("expenses", a.onlineExpenses),
                            ("udhaar out", a.onlineKhataLoans)], fmt)
    }
    public func transfersLine(_ fmt: (Double) -> String) -> String {
        if transfersToday.isEmpty { return "" }
        var deposits = 0.0, withdrawals = 0.0, draws = 0.0
        for m in transfersToday {
            switch m.kind {
            case .deposit: deposits += m.amount
            case .withdrawal: withdrawals += m.amount
            case .ownerDraw: draws += m.amount
            }
        }
        return side("Transfers", deposits + withdrawals + draws,
                    [("deposit", deposits), ("withdrawal", withdrawals),
                     ("owner draw", draws)], fmt)
    }
    private func side(_ label: String, _ total: Double,
                      _ legs: [(String, Double)], _ fmt: (Double) -> String) -> String {
        let shown = legs.filter { abs($0.1) > 0.005 }
            .map { "\($0.0) \(fmt($0.1))" }
        if shown.isEmpty { return "\(label) \(fmt(total))" }
        return "\(label) \(fmt(total)) (\(shown.joined(separator: " + ")))"
    }
}

// MARK: - Pool chain summary (summarizeDailyCash)

public struct DaySummary {
    public var day: DayKey
    public var openingCash: Double
    public var openingOnline: Double
    public var hasClosingRecord: Bool
    public var closingCashTake: Double
    public var closingOnlineTake: Double
    public var extraCashSales: Double
    public var extraOnlineSales: Double
    public var effectiveCashIn: Double
    public var effectiveOnlineIn: Double
    public var todayCashOut: Double
    public var savedCashOut: Double
    public var onlineOut: Double
    public var khataReceivedSameDay: Double
    public var khataReceivedOlder: Double
    public var onlineKhataReceivedSameDay: Double
    public var onlineKhataReceivedOlder: Double
    public var adjustmentsIn: Double
    public var adjustmentsOut: Double
    public var savedAdjustmentsIn: Double
    public var savedAdjustmentsOut: Double
    public var movementCashNet: Double
    public var movementOnlineNet: Double
    public var cashShortage: Double
    public var onlineShortage: Double
    public var expectedTillCash: Double
    public var expectedTillOnline: Double
    /// True carried-forward balances: opening chain, corrections and
    /// pool movements folded in. Dec 7: 16,810 / 14,400. Dec 8:
    /// 22,320 / 17,400.
    public var closingCashBalance: Double
    public var closingOnlineBalance: Double
    public var hasHistory: Bool
    /// Drawer (today's cash) and pile (saved/previous) — always two
    /// separate numbers, never one merged total.
    public var drawer: Double {
        hasClosingRecord ? closingCashTake : effectiveCashIn - todayCashOut
    }
    public var pile: Double { closingCashBalance - drawer }
}

private struct FlowEvent {
    enum Kind {
        case cashSale, khataReceived, khataLoan, vendorPayment, expense, adjustment
        case onlineSale, onlineKhataReceived, onlineKhataLoan, onlineVendorPayment, onlineExpense
        var isIn: Bool {
            self == .cashSale || self == .khataReceived
                || self == .onlineSale || self == .onlineKhataReceived
        }
        var isOnline: Bool {
            self == .onlineSale || self == .onlineKhataReceived
                || self == .onlineKhataLoan || self == .onlineVendorPayment
                || self == .onlineExpense
        }
    }
    var kind: Kind
    var day: DayKey
    var amount: Double
    var isSavedCash = false
    var isSameDayWasool = false
    var adjustmentSavedBucket = false
}

extension DayEngine {
    private static func buildEvents(_ inputs: ShopInputs)
        -> (cash: [FlowEvent], online: [FlowEvent]) {
        // Wasool period per entry across every day present.
        var wasoolToday: [String: Bool] = [:]
        var byDay: [DayKey: [KhataEntryInput]] = [:]
        for k in inputs.khata {
            if let d = DayKey.parse(k.timestamp) { byDay[d, default: []].append(k) }
        }
        for (d, entries) in byDay {
            for (k, v) in sameDayWasoolByKey(entries, day: d) { wasoolToday[k] = v }
        }
        var cash: [FlowEvent] = []
        var online: [FlowEvent] = []
        for s in inputs.sales {
            guard let d = DayKey.parse(s.timestamp) else { continue }
            let c = cashFromSale(s)
            if c > 0 { cash.append(FlowEvent(kind: .cashSale, day: d, amount: c)) }
            let o = onlineFromSale(s)
            if o > 0 { online.append(FlowEvent(kind: .onlineSale, day: d, amount: o)) }
        }
        for e in inputs.expenses {
            guard let d = DayKey.parse(e.timestamp) else { continue }
            if isOnlineMethod(e.paymentMethod) {
                online.append(FlowEvent(kind: .onlineExpense, day: d, amount: e.amount))
            } else {
                cash.append(FlowEvent(kind: .expense, day: d, amount: e.amount,
                                      isSavedCash: isPreviousDayCashMethod(e.paymentMethod)))
            }
        }
        for p in inputs.vendorPayments {
            guard p.amount > 0, let d = DayKey.parse(p.timestamp) else { continue }
            if isCashMethod(p.paymentMethod) {
                cash.append(FlowEvent(kind: .vendorPayment, day: d, amount: p.amount,
                                      isSavedCash: isPreviousDayCashMethod(p.paymentMethod)))
            } else if isOnlineMethod(p.paymentMethod) {
                online.append(FlowEvent(kind: .onlineVendorPayment, day: d, amount: p.amount))
            }
        }
        for k in inputs.khata {
            guard let d = DayKey.parse(k.timestamp) else { continue }
            let sameDay = k.isPayment && (wasoolToday[k.key] ?? false)
            if khataEntryMovesSavedCash(k) || khataEntryMovesCash(k) {
                cash.append(FlowEvent(
                    kind: k.isPayment ? .khataReceived : .khataLoan, day: d,
                    amount: k.amount, isSavedCash: khataEntryMovesSavedCash(k),
                    isSameDayWasool: sameDay))
            } else if khataEntryMovesOnline(k) {
                online.append(FlowEvent(
                    kind: k.isPayment ? .onlineKhataReceived : .onlineKhataLoan,
                    day: d, amount: k.amount, isSameDayWasool: sameDay))
            }
        }
        for a in inputs.adjustments {
            guard a.amount != 0, let d = DayKey.parse(a.timestamp) else { continue }
            cash.append(FlowEvent(kind: .adjustment, day: d, amount: a.amount,
                                  adjustmentSavedBucket: a.bucketSaved))
        }
        return (cash, online)
    }

    /// Pool-chain summary for one day. Earlier days in the SAME month
    /// build the opening (closed day: typed take − saved out + net
    /// corrections + movement deltas + older-Wasool-in-pile from
    /// Dec 8; unclosed day: computed net). Month opens at Rs. 0.
    /// Closed-day refunds are not in the dashboard inputs (same known
    /// gap as Flutter history) and are not folded here.
    public static func summarize(day: DayKey, inputs: ShopInputs) -> DaySummary {
        summarize(day: day, inputs: inputs, events: buildEvents(inputs))
    }

    fileprivate static func summarize(
        day: DayKey, inputs: ShopInputs,
        events: (cash: [FlowEvent], online: [FlowEvent])
    ) -> DaySummary {
        let (cashEvents, onlineEvents) = events
        let monthStart = day.monthStart
        var hasHistory = false
        var cashSales = 0.0, onlineSales = 0.0
        var khataSame = 0.0, khataOlder = 0.0, khataTotal = 0.0
        var onlineSame = 0.0, onlineOlder = 0.0, onlineTotal = 0.0
        var adjIn = 0.0, adjOut = 0.0, savedAdjIn = 0.0, savedAdjOut = 0.0
        var todayVendor = 0.0, todayExp = 0.0, todayLoans = 0.0
        var savedVendor = 0.0, savedExp = 0.0, savedLoans = 0.0
        var onlineVendor = 0.0, onlineExp = 0.0, onlineLoans = 0.0
        var netsByDay: [DayKey: Double] = [:]
        var savedOutByDay: [DayKey: Double] = [:]
        var olderWasoolByDay: [DayKey: Double] = [:]
        var adjustmentNetByDay: [DayKey: Double] = [:]
        func signed(_ e: FlowEvent) -> Double {
            e.kind == .adjustment ? e.amount : (e.kind.isIn ? e.amount : -e.amount)
        }
        for e in cashEvents {
            if e.day < day {
                if e.day < monthStart { continue }
                hasHistory = true
                netsByDay[e.day, default: 0] += signed(e)
                if e.kind == .adjustment { adjustmentNetByDay[e.day, default: 0] += e.amount }
                if e.kind == .khataReceived && !e.isSameDayWasool {
                    olderWasoolByDay[e.day, default: 0] += e.amount
                }
                if e.isSavedCash { savedOutByDay[e.day, default: 0] += e.amount }
            } else if e.day == day {
                switch e.kind {
                case .cashSale: cashSales += e.amount
                case .khataReceived:
                    khataTotal += e.amount
                    if e.isSameDayWasool { khataSame += e.amount } else { khataOlder += e.amount }
                case .adjustment:
                    if e.adjustmentSavedBucket {
                        if e.amount >= 0 { savedAdjIn += e.amount } else { savedAdjOut += -e.amount }
                    } else {
                        if e.amount >= 0 { adjIn += e.amount } else { adjOut += -e.amount }
                    }
                default: break
                }
                if e.isSavedCash {
                    switch e.kind {
                    case .vendorPayment: savedVendor += e.amount
                    case .expense: savedExp += e.amount
                    case .khataLoan: savedLoans += e.amount
                    default: break
                    }
                } else {
                    switch e.kind {
                    case .vendorPayment: todayVendor += e.amount
                    case .expense: todayExp += e.amount
                    case .khataLoan: todayLoans += e.amount
                    default: break
                    }
                }
            }
        }
        var onlineInByDay: [DayKey: Double] = [:]
        var onlineOutByDay: [DayKey: Double] = [:]
        for e in onlineEvents where e.kind.isOnline {
            if e.day < day {
                if e.day < monthStart { continue }
                if e.kind.isIn {
                    onlineInByDay[e.day, default: 0] += e.amount
                } else {
                    onlineOutByDay[e.day, default: 0] += e.amount
                }
            } else if e.day == day {
                switch e.kind {
                case .onlineSale: onlineSales += e.amount
                case .onlineKhataReceived:
                    onlineTotal += e.amount
                    if e.isSameDayWasool { onlineSame += e.amount } else { onlineOlder += e.amount }
                case .onlineKhataLoan: onlineLoans += e.amount
                case .onlineVendorPayment: onlineVendor += e.amount
                case .onlineExpense: onlineExp += e.amount
                default: break
                }
            }
        }
        var movementCashByDay: [DayKey: Double] = [:]
        var movementOnlineByDay: [DayKey: Double] = [:]
        var movementsToday: [CashMovementInput] = []
        var movementCashNet = 0.0, movementOnlineNet = 0.0
        for m in inputs.movements {
            guard let d = m.day, d >= monthStart else { continue }
            if d == day {
                movementsToday.append(m)
                movementCashNet += m.cashDelta
                movementOnlineNet += m.onlineDelta
            } else if d < day {
                hasHistory = true
                movementCashByDay[d, default: 0] += m.cashDelta
                movementOnlineByDay[d, default: 0] += m.onlineDelta
            }
        }
        var takesByDay: [DayKey: (cash: Double, online: Double)] = [:]
        for (d, record) in latestClosingsByDay(inputs.closings) {
            if let take = closingTake(record) { takesByDay[d] = take }
        }
        var opening = 0.0
        var poolDays = Set(netsByDay.keys).union(savedOutByDay.keys)
            .union(adjustmentNetByDay.keys).union(movementCashByDay.keys)
        for d in takesByDay.keys where d < day && d >= monthStart {
            poolDays.insert(d)
            hasHistory = true
        }
        for d in poolDays {
            let moveDelta = movementCashByDay[d] ?? 0
            if let take = takesByDay[d] {
                let olderInPile = DayAccounting.countedDrawerHoldsOlderWasool(d)
                    ? 0 : (olderWasoolByDay[d] ?? 0)
                opening += take.cash - (savedOutByDay[d] ?? 0)
                    + (adjustmentNetByDay[d] ?? 0) + moveDelta + olderInPile
            } else {
                opening += (netsByDay[d] ?? 0) + moveDelta
            }
        }
        var openingOnline = 0.0
        let onlineDays = Set(onlineInByDay.keys).union(onlineOutByDay.keys)
            .union(takesByDay.keys).union(movementOnlineByDay.keys)
        for d in onlineDays where d < day && d >= monthStart {
            let moveDelta = movementOnlineByDay[d] ?? 0
            if let take = takesByDay[d] {
                openingOnline += take.online - (onlineOutByDay[d] ?? 0) + moveDelta
            } else {
                openingOnline += (onlineInByDay[d] ?? 0) - (onlineOutByDay[d] ?? 0) + moveDelta
            }
        }
        let depositOut = operatingDepositOut(movementsToday, positiveCorrections: adjIn)
        let todayCashOut = todayVendor + todayExp + todayLoans + depositOut
        let savedCashOut = savedVendor + savedExp + savedLoans
        let onlineOut = onlineLoans + onlineVendor + onlineExp
        let takeToday = takesByDay[day]
        let accounting = DayAccounting.fromParts(
            day: day, cashBills: cashSales, onlineBills: onlineSales, udhaarBills: 0,
            khataWasoolCash: khataTotal, khataWasoolOnline: onlineTotal,
            khataWasoolSameDayCash: khataSame, khataWasoolOlderCash: khataOlder,
            khataWasoolSameDayOnline: onlineSame, khataWasoolOlderOnline: onlineOlder,
            todayCashOut: todayCashOut, savedCashOut: savedCashOut, onlineOut: onlineOut,
            todayVendorPayments: todayVendor, todayExpenses: todayExp,
            todayKhataLoans: todayLoans, todayDepositOut: depositOut,
            savedVendorPayments: savedVendor, savedExpenses: savedExp,
            savedKhataLoans: savedLoans, onlineVendorPayments: onlineVendor,
            onlineExpenses: onlineExp, onlineKhataLoans: onlineLoans,
            closingCash: takeToday?.cash, closingOnline: takeToday?.online,
            openingCash: opening, openingOnline: openingOnline)
        return DaySummary(
            day: day, openingCash: opening, openingOnline: openingOnline,
            hasClosingRecord: takeToday != nil,
            closingCashTake: takeToday?.cash ?? 0,
            closingOnlineTake: takeToday?.online ?? 0,
            extraCashSales: accounting.extraCashSales,
            extraOnlineSales: accounting.extraOnlineSales,
            effectiveCashIn: accounting.effectiveCashIn,
            effectiveOnlineIn: accounting.effectiveOnlineIn,
            todayCashOut: todayCashOut, savedCashOut: savedCashOut,
            onlineOut: onlineOut, khataReceivedSameDay: khataSame,
            khataReceivedOlder: khataOlder,
            onlineKhataReceivedSameDay: onlineSame,
            onlineKhataReceivedOlder: onlineOlder,
            adjustmentsIn: adjIn, adjustmentsOut: adjOut,
            savedAdjustmentsIn: savedAdjIn, savedAdjustmentsOut: savedAdjOut,
            movementCashNet: movementCashNet, movementOnlineNet: movementOnlineNet,
            cashShortage: accounting.cashShortage,
            onlineShortage: accounting.onlineShortage,
            expectedTillCash: accounting.expectedTillCash,
            expectedTillOnline: accounting.expectedTillOnline,
            closingCashBalance: accounting.closingCashBalance
                + adjIn - adjOut + savedAdjIn - savedAdjOut + movementCashNet,
            closingOnlineBalance: accounting.closingOnlineBalance + movementOnlineNet,
            hasHistory: hasHistory)
    }

    /// Total Sale history: last [daysBack] days, recent first, only
    /// days with a nonzero Total Sale or a closing record.
    public static func history(today: DayKey, inputs: ShopInputs, daysBack: Int = 30)
        -> [(day: DayKey, totals: DashboardTotals, summary: DaySummary)] {
        var rows: [(DayKey, DashboardTotals, DaySummary)] = []
        // Events built ONCE for all 30 days (was rebuilt per day:
        // refresh lag on every load/SSE change).
        let events = buildEvents(inputs)
        for i in 0..<daysBack {
            let day = today.adding(days: -i)
            let summary = summarize(day: day, inputs: inputs, events: events)
            let totals = dashboardTotals(day: day, inputs: inputs,
                                         openingCash: summary.openingCash,
                                         openingOnline: summary.openingOnline)
            // Today always gets a row, even with Rs. 0 sale and
            // no closing yet — otherwise the dashboard fell back
            // to yesterday (31 Dec showed 30 Dec figures).
            if i == 0 || totals.totalSale != 0 || totals.usedClosingRecord {
                rows.append((day, totals, summary))
            }
        }
        return rows
    }
}
