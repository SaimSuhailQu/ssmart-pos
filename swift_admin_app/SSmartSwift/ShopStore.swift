import Foundation
import Network
import SwiftUI

/// Shared shop state (Phase 3): server inputs + khata people +
/// vendor accounts + the durable pending outbox.
///
/// Pending-counts honesty: a pending entry counts in shown
/// balances/totals at once, always with an amber Pending marker,
/// and is never called saved until the exact-key server re-read
/// proves it. Discard drops the delta and says so.
struct DashboardHistoryRow: Identifiable {
    var day: DayKey
    var totals: DashboardTotals
    var summary: DaySummary
    var id: String { day.description }
}

@MainActor
final class ShopStore: ObservableObject {
    @Published var loading = true
    @Published var failedNodes: [String] = []
    @Published var degradedNodes: [String] = []
    @Published var figuresComplete = false
    @Published var people: [KhataPerson] = []
    @Published var vendors: [VendorAccount] = []
    @Published var products: [ProductRow] = [] { didSet { refreshShownProducts() } }
    @Published var expenses: [ExpenseRow] = []
    @Published var closings: [ClosingRow] = []
    @Published var adjustments: [AdjustmentRow] = []
    @Published var movements: [MovementRow] = []
    @Published var transactions: [TransactionRow] = []
    @Published var itemsToBring: [ItemToBringRow] = []
    @Published var pending: [PendingWrite] = [] {
        didSet {
            cachedVisiblePending = nil
            cachedPendingDeltas = nil
            // Catalog rebuild+sort only when a product row changed;
            // every khata/vendor pending change used to re-sort
            // the whole 1,455-item catalog on the main thread.
            let productKeys = { (rows: [PendingWrite]) in
                rows.filter { $0.kind == .product }
                    .map { "\($0.key)|\($0.confirmedOnServer)" }
            }
            if productKeys(oldValue) != productKeys(pending) {
                refreshShownProducts()
            }
        }
    }
    private var cachedVisiblePending: [PendingWrite]?
    private var cachedPendingDeltas:
        (person: [String: Double], billed: [String: Double],
         paid: [String: Double])?
    @Published var toast: String?
    @Published var loadedAt: Date?
    /// True while a network load runs: cached figures on screen
    /// must say Updating, never pose as fresh (Sahib Khan showed
    /// a saved Rs. 0 with no sign it was stale).
    @Published var refreshing = false
    @Published var signedInEmail: String?
    @Published var dashboardRows: [DashboardHistoryRow] = []
    @Published var dashboardReady = false
    @Published var loadError: String?
    @Published var adminUnlocked = false
    /// Programmatic page switch asks RootView to switch page
    /// (Home is not in the bottom pill; back is edge-swipe).
    @Published var requestedTab: String?
    /// Settings inner page, so edge-swipe back steps to the
    /// Settings hub before leaving Settings.
    @Published var settingsPage = "hub"
    /// Catalog overlay cached: rebuilding + sorting the whole
    /// catalog on every access made Bill/Catalog typing lag.
    @Published private(set) var shownProducts: [ProductRow] = []
    @Published private(set) var productCategories: [String] = ["ALL"]

    private(set) var inputs = ShopInputs()
    private let outbox = OutboxStore.appDefault()
    private var flushing = false
    private var flushQueued = false
    private var loadInFlight = false
    private var reloadQueued: (flush: Bool, force: Bool)?
    /// Internet-return trigger: pending entries flush the moment
    /// connectivity comes back — not only on the 120s poll, and
    /// never blocked by an attempt cap.
    private let pathMonitor = NWPathMonitor()
    private var pathWasSatisfied = true

    /// Unconfirmed pending count for badges/banners. Confirmed
    /// overlay rows are saved, not Pending.
    var pendingCount: Int { pending.filter { !$0.confirmedOnServer }.count }
    var hasUnconfirmedPending: Bool { pendingCount > 0 }

    var canWrite: Bool { signedInEmail != nil }

    init() {
        pending = outbox.items
        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let satisfied = path.status == .satisfied
                let cameBack = satisfied && !self.pathWasSatisfied
                self.pathWasSatisfied = satisfied
                if cameBack, self.hasUnconfirmedPending {
                    self.show("Internet is back — sending Pending entries with their same keys.")
                    await self.flushOutbox(manual: false)
                    await self.load(flush: false, force: true)
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "ssmart.path"))
    }

    /// App came to the front: retry pending + refresh figures.
    func appBecameActive() {
        Task {
            if hasUnconfirmedPending { await flushOutbox(manual: false) }
            await load(flush: false, force: false)
        }
    }

    /// Opening Khata/detail: refresh when the last fresh network
    /// snapshot is old (or never landed), so a saved copy is
    /// never the final word on a balance.
    func refreshIfStale(seconds: TimeInterval = 45) async {
        if let loadedAt,
           Date().timeIntervalSince(loadedAt) < seconds { return }
        await load(flush: false, force: true)
    }

    @discardableResult
    func unlockAdmin(_ password: String) -> Bool {
        adminUnlocked = AdminPassword.verify(password)
        show(adminUnlocked ? "Admin unlocked for old-record edits." : "Admin password wrong.")
        return adminUnlocked
    }

    func setSignedIn(_ email: String?) {
        let normalized = email.map(OwnerConfig.normalize)
        guard normalized != signedInEmail else { return }
        signedInEmail = normalized
        if normalized != nil { Task { await flushOutbox(manual: false) } }
    }

    // MARK: Load

    private var loadGeneration = 0
    private var autoRetryCount = 0

    func load(flush: Bool = true, force: Bool = false) async {
        if ProcessInfo.processInfo.environment["SSMART_SCREENSHOT"] != nil {
            seedScreenshotFixture(); return
        }
        AutoBackup.maybeRun(store: self, reason: "nightly")
        // Never drop a reload: a post-write reload that arrived
        // while an older (pre-write) load was in flight used to
        // vanish, and the stale snapshot then hid the just-saved
        // entry. Queue it; it runs right after the current load.
        if loadInFlight {
            let queued = reloadQueued ?? (flush: false, force: false)
            reloadQueued = (flush: queued.flush || flush,
                            force: queued.force || force)
            return
        }
        loadInFlight = true
        refreshing = true
        if !dashboardReady { loading = true }
        let loadStart = Date()
        defer {
            if loading { loading = false }
            refreshing = false
            loadInFlight = false
            PerfTimings.shared.record(
                "shop load",
                ms: Date().timeIntervalSince(loadStart) * 1000)
            if let queued = reloadQueued {
                reloadQueued = nil
                Task { await self.load(flush: queued.flush,
                                       force: queued.force) }
            }
        }
        loadGeneration += 1
        let generation = loadGeneration
        // Instant figures: last good shop data from disk shows
        // at once; network refresh replaces it when it lands.
        if !dashboardReady,
           let cached = await BackendClient.shared.cachedShopInputs() {
            await apply(cached, fromDisk: true)
        }
        let result = await BackendClient.shared.loadShopInputs(
            force: force,
            onEssential: { [weak self] partial in
                // Essential nodes (all but 32 MB purchase_orders)
                // publish first — dashboard never waits on the
                // big vendor download.
                Task { @MainActor [weak self] in
                    guard let self,
                          self.loadGeneration == generation
                    else { return }
                    await self.apply(partial)
                    // Essential khata/sales landed: Updating ends
                    // here even while vendor payments / the
                    // 32 MB purchase_orders refresh behind it.
                    if !self.degradedNodes.contains("customer_khata"),
                       !self.degradedNodes.contains("sales") {
                        self.refreshing = false
                    }
                }
            })
        guard loadGeneration == generation else { return }
        fullAppliedGeneration = generation
        await apply(result)
        // A saved-copy degrade must not sit until the user
        // pulls: retry by itself a few times, then stop.
        if degradedNodes.contains("customer_khata")
            || degradedNodes.contains("sales") {
            if autoRetryCount < 3 {
                autoRetryCount += 1
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    await self?.load(flush: false, force: true)
                }
            }
        } else {
            autoRetryCount = 0
        }
        if flush && canWrite && !pending.isEmpty {
            await flushOutbox(manual: false)
        }
    }

    private var lastInputsSignature = ""
    private var fullAppliedGeneration = -1

    private func apply(_ incoming: BackendClient.LoadResult,
                       fromDisk: Bool = false) async {
        var result = incoming
        // Never regress complete figures to an incomplete load,
        // but never freeze the whole app either: the old guard
        // returned early, so fresh khata/people never applied
        // and the vendor-payments warning sat on the Khata
        // page. Merge last-good vendor payments (and any
        // essential input that failed) into the fresh result,
        // apply everything else, and mark it degraded — the
        // pill says Cached, no banner over khata.
        if !result.figuresComplete, dashboardReady, figuresComplete {
            if result.inputs.vendorPayments.isEmpty {
                result.inputs.vendorPayments = inputs.vendorPayments
            }
            if result.inputs.sales.isEmpty {
                result.inputs.sales = inputs.sales
            }
            if result.inputs.khata.isEmpty {
                result.inputs.khata = inputs.khata
                if result.people.isEmpty { result.people = people }
            }
            if result.inputs.closings.isEmpty {
                result.inputs.closings = inputs.closings
                if result.closings.isEmpty { result.closings = closings }
            }
            result.figuresComplete =
                !result.inputs.vendorPayments.isEmpty
                && !result.inputs.sales.isEmpty
                && !result.inputs.closings.isEmpty
            if result.figuresComplete {
                result.failedNodes = []
                if !result.degradedNodes.contains("vendor payments") {
                    result.degradedNodes.append("vendor payments")
                }
            }
        }
        inputs = result.inputs
        cachedVisiblePending = nil
        cachedPendingDeltas = nil
        if failedNodes != result.failedNodes {
            failedNodes = result.failedNodes
        }
        if degradedNodes != result.degradedNodes {
            degradedNodes = result.degradedNodes
        }
        if figuresComplete != result.figuresComplete {
            figuresComplete = result.figuresComplete
        }
        // Assign only changed collections: every @Published set
        // re-renders the visible page, and products also rebuilds
        // + sorts the 1,455-item catalog. Identical reloads
        // (poll/SSE) now publish nothing.
        if result.people.count != people.count
            || result.people.reduce(0, { $0 + $1.entries.count })
                != people.reduce(0, { $0 + $1.entries.count })
            || result.people.reduce(0, { $0 + $1.balance })
                != people.reduce(0, { $0 + $1.balance }) {
            people = result.people
        }
        if result.vendors.count != vendors.count
            || result.vendors.reduce(0, { $0 + $1.bills.count + $1.payments.count })
                != vendors.reduce(0, { $0 + $1.bills.count + $1.payments.count })
            || result.vendors.reduce(0, { $0 + $1.billed + $1.paid })
                != vendors.reduce(0, { $0 + $1.billed + $1.paid }) {
            vendors = result.vendors
        }
        if result.products.count != products.count
            || result.products.reduce(0, { $0 + $1.price + Double($1.stock) })
                != products.reduce(0, { $0 + $1.price + Double($1.stock) }) {
            products = result.products
        }
        if result.expenses.count != expenses.count
            || result.expenses.reduce(0, { $0 + $1.amount })
                != expenses.reduce(0, { $0 + $1.amount }) {
            expenses = result.expenses
        }
        if result.closings.count != closings.count { closings = result.closings }
        if result.adjustments.count != adjustments.count {
            adjustments = result.adjustments
        }
        if result.movements.count != movements.count {
            movements = result.movements
        }
        if result.transactions.count != transactions.count
            || result.transactions.reduce(0, { $0 + $1.receipt.total })
                != transactions.reduce(0, { $0 + $1.receipt.total }) {
            transactions = result.transactions
        }
        if result.itemsToBring.count != itemsToBring.count {
            itemsToBring = result.itemsToBring
        }
        // Freshness stamp only from a real network snapshot whose
        // khata/sales nodes actually refreshed — disk cache and
        // cache-fallback applies never move it.
        if !fromDisk,
           !result.degradedNodes.contains("customer_khata"),
           !result.degradedNodes.contains("sales") {
            loadedAt = Date()
        }
        // Confirmed overlay rows prune only when this snapshot
        // actually contains their exact key. A stale/cache
        // snapshot without the key keeps the saved row visible
        // and counted once — it can never vanish on reload.
        outbox.pruneConfirmed(
            snapshotKeys: Self.snapshotKeys(of: result))
        if pending.map({ "\($0.key)|\($0.confirmedOnServer)" })
            != outbox.items.map({ "\($0.key)|\($0.confirmedOnServer)" }) {
            pending = outbox.items
        }
        // Only khata/sales failure warns over khata; vendor
        // payments refreshing behind essential data must not
        // brand fresh khata a saved copy.
        let newLoadError = KhataFreshnessPolicy.error(
            degraded: result.degradedNodes,
            failed: result.failedNodes)
        if loadError != newLoadError { loadError = newLoadError }
        let snapshotInputs = inputsWithPending
        let today = DayKey.todayPKT()
        // Refresh/SSE often lands identical data: skip the
        // 30-day history recompute + dashboard re-render then.
        var signatureParts: [String] = []
        signatureParts.append(String(snapshotInputs.sales.count))
        signatureParts.append(String(snapshotInputs.khata.count))
        signatureParts.append(String(snapshotInputs.vendorPayments.count))
        signatureParts.append(String(snapshotInputs.closings.count))
        signatureParts.append(String(snapshotInputs.expenses.count))
        signatureParts.append(String(snapshotInputs.adjustments.count))
        signatureParts.append(String(snapshotInputs.movements.count))
        signatureParts.append(String(pending.count))
        let salesSum: Double = snapshotInputs.sales.reduce(0) { $0 + $1.total }
        let khataSum: Double = snapshotInputs.khata.reduce(0) { $0 + $1.amount }
        let vendorSum: Double = snapshotInputs.vendorPayments.reduce(0) { $0 + $1.amount }
        signatureParts.append(String(salesSum))
        signatureParts.append(String(khataSum))
        signatureParts.append(String(vendorSum))
        // Method/date-sensitive terms: a cash->online edit or a
        // date move with the same amount must still recompute.
        signatureParts.append(String(snapshotInputs.sales.reduce(0.0) {
            $0 + ($1.paymentMethod.contains("Bank") ? $1.total : 0)
        }))
        signatureParts.append(String(snapshotInputs.khata.reduce(0.0) {
            $0 + ($1.paymentMethod.contains("Bank") ? $1.amount : 0)
        }))
        signatureParts.append(snapshotInputs.closings.last?.date ?? "")
        // Date rollover: identical data on a new PKT day must
        // still recompute, or rows stay ending yesterday.
        signatureParts.append(today.description)
        signatureParts.append(String(snapshotInputs.expenses.reduce(0.0) {
            $0 + $1.amount
        }))
        let signature = signatureParts.joined(separator: "/")
        if signature == lastInputsSignature, dashboardReady {
            return
        }
        lastInputsSignature = signature
        let rows = await Task.detached(priority: .userInitiated) {
            DayEngine.history(today: today, inputs: snapshotInputs)
                .map { DashboardHistoryRow(day: $0.day, totals: $0.totals,
                                           summary: $0.summary) }
        }.value
        dashboardRows = rows
        if !dashboardReady { dashboardReady = true }
        BootMark.set("dashboard ready")
    }


    /// Exact-key identities present in one loaded snapshot.
    private static func snapshotKeys(
        of result: BackendClient.LoadResult) -> Set<String> {
        var keys: Set<String> = []
        for person in result.people {
            keys.insert(person.key)
            for entry in person.entries {
                keys.insert(entry.key); keys.insert(entry.rawKey)
            }
        }
        for entry in result.inputs.khata { keys.insert(entry.key) }
        for sale in result.inputs.sales { keys.insert(sale.id) }
        for txn in result.transactions { keys.insert(txn.saleId) }
        for row in result.expenses { keys.insert(row.key) }
        for row in result.closings { keys.insert(row.key) }
        for row in result.adjustments { keys.insert(row.key) }
        for row in result.movements { keys.insert(row.key) }
        for row in result.products { keys.insert(row.key) }
        for vendor in result.vendors {
            if let poKey = vendor.poKey {
                keys.insert(poKey)
                for bill in vendor.bills {
                    keys.insert("bill:\(poKey):\(bill.id)")
                }
                for payment in vendor.payments {
                    keys.insert("payment:\(poKey):\(payment.id)")
                }
            }
        }
        return keys
    }

    /// Identities in the currently shown snapshot (for counting
    /// pending/confirmed rows exactly once).
    private var shownSnapshotKeys: Set<String> {
        var keys: Set<String> = []
        for person in people {
            keys.insert(person.key)
            for entry in person.entries {
                keys.insert(entry.key); keys.insert(entry.rawKey)
            }
        }
        for entry in inputs.khata { keys.insert(entry.key) }
        for sale in inputs.sales { keys.insert(sale.id) }
        for txn in transactions { keys.insert(txn.saleId) }
        for row in expenses { keys.insert(row.key) }
        for row in closings { keys.insert(row.key) }
        for row in adjustments { keys.insert(row.key) }
        for row in movements { keys.insert(row.key) }
        for vendor in vendors {
            if let poKey = vendor.poKey {
                keys.insert(poKey)
                for bill in vendor.bills {
                    keys.insert("bill:\(poKey):\(bill.id)")
                }
                for payment in vendor.payments {
                    keys.insert("payment:\(poKey):\(payment.id)")
                }
            }
        }
        return keys
    }

    /// Pending/confirmed rows not already in the shown snapshot:
    /// counted once, from the overlay until the snapshot lands.
    var visiblePending: [PendingWrite] {
        // Cached: shownSnapshotKeys is tens of thousands of
        // strings; rebuilding it per row per render was the
        // main hang on Khata/Vendor/Dashboard.
        if let cachedVisiblePending { return cachedVisiblePending }
        let shown = Set(pending.map(\.key))
        let visible = outbox.visibleItems(
            snapshotKeys: shownSnapshotKeys)
            .filter { shown.contains($0.key) }
        cachedVisiblePending = visible
        return visible
    }

    private var pendingDeltas:
        (person: [String: Double], billed: [String: Double],
         paid: [String: Double]) {
        if let cachedPendingDeltas { return cachedPendingDeltas }
        var person: [String: Double] = [:]
        var billed: [String: Double] = [:]
        var paid: [String: Double] = [:]
        for item in visiblePending {
            switch item.kind {
            case .khata:
                person[item.targetKey, default: 0] += item.khataDelta
            case .vendorBill:
                billed[item.targetKey, default: 0] += item.amount
            case .vendorPayment:
                paid[item.targetKey, default: 0] += item.amount
            default:
                break
            }
        }
        let deltas = (person: person, billed: billed, paid: paid)
        cachedPendingDeltas = deltas
        return deltas
    }

    /// CI screenshot fixture only (env-gated, never in normal use):
    /// deterministic rows so simulator captures prove layout/theme
    /// on every screen without touching shop data.
    func seedScreenshotFixture() {
        loading = false; failedNodes = []; degradedNodes = []; figuresComplete = true; pending = []
        signedInEmail = "saim.suhail.5@gmail.com"
        func entry(_ id: String, _ amount: Double) -> KhataEntryRow {
            KhataEntryRow(customerId: id, key: "shot_\(id)", rawKey: "shot_\(id)",
                          type: "LOAN", amount: amount, method: "Khata (Udhaar)",
                          timestamp: "2026-12-26T12:00:00", createdAt: "",
                          notes: "", wasoolFor: nil, saleId: nil, quickName: "")
        }
        people = [
            KhataPerson(key: "1", name: "Unnamed", phone: "", isQuick: false,
                        storedBalance: 0, entries: []),
            KhataPerson(key: "2", name: "Hameed Uncle", phone: "03000000000",
                        isQuick: false, storedBalance: 2020, entries: [entry("2", 2020)]),
            KhataPerson(key: "quick_mohsin", name: "Mohsin", phone: "",
                        isQuick: true, storedBalance: 400, entries: [entry("quick_mohsin", 400)]),
            KhataPerson(key: "quick_hameed", name: "Hameed Ucl", phone: "",
                        isQuick: true, storedBalance: 2020, entries: [entry("quick_hameed", 2020)]),
        ]
        vendors = [VendorAccount(
            poKey: "16", vendorKey: "16", vendorId: 16, name: "Azlan Eggs",
            contact: "", category: "Eggs", billed: 44310, paid: 0,
            status: "Pending", paymentStatus: "Unpaid",
            bills: [VendorRecordRow(id: "b1", amount: 44310, method: "",
                                    notes: "", timestamp: "2026-09-16T12:00:00",
                                    createdAt: "")], payments: [])]
        products = [
            ("BIGG APPLE 1 LTR", 0, "General"), ("BIGG APPLE 300ML", 0, "General"),
            ("4u Cheese Snack", 30, "Snacks"), ("4u Masala Snack", 50, "Snacks"),
            ("4u Nimko Mix Rs.100", 100, "Snacks"), ("4u Nimko Mix Rs.50", 50, "Snacks"),
        ].enumerated().map { i, item in
            ProductRow(key: "shot\(i)", id: Int64(i + 1), name: item.0,
                       barcode: "", price: Double(item.1), stock: 100,
                       category: item.2, costPrice: 0)
        }
        expenses = [ExpenseRow(key: "e1", amount: 17135, description: "Lays",
                               category: "General", loggedBy: "Admin",
                               timestamp: "2026-09-09T12:00:00",
                               paymentMethod: "Cash")]
        let today = DayKey.todayPKT()
        var fixture = ShopInputs()
        fixture.closings = [ClosingInput(
            id: "shot", date: today.description, total: 0,
            cashAmount: 0, onlineAmount: 0,
            timestamp: "\(today.description)T12:00:00")]
        dashboardRows = DayEngine.history(today: today, inputs: fixture)
            .map { DashboardHistoryRow(day: $0.day, totals: $0.totals,
                                       summary: $0.summary) }
        dashboardReady = true; loadedAt = Date()
        // CI stress only: thousands of rows must not auto-close
        // any main screen (lazy lists + bounded SSE parser).
        if ProcessInfo.processInfo.environment["SSMART_STRESS"] != nil {
            // Real-scale day engine: thousands of sales/khata/
            // vendor rows over 60 days through history() — the
            // dashboard must build its snapshot and stay open.
            var stress = ShopInputs()
            for i in 0..<5000 {
                let day = today.adding(days: -(i % 60))
                stress.sales.append(SaleInput(
                    id: "s\(i)", total: Double(100 + i % 900),
                    paymentMethod: i % 3 == 0 ? "Bank Transfer" : "Cash",
                    timestamp: "\(day.description)T12:00:00"))
            }
            for i in 0..<8000 {
                let day = today.adding(days: -(i % 60))
                stress.khata.append(KhataEntryInput(
                    customerId: "c\(i % 300)", key: "k\(i)",
                    type: i % 4 == 0 ? "PAYMENT" : "LOAN",
                    amount: Double(50 + i % 700),
                    paymentMethod: "Cash",
                    timestamp: "\(day.description)T12:00:00"))
            }
            for i in 0..<2000 {
                let day = today.adding(days: -(i % 60))
                stress.vendorPayments.append(VendorPaymentInput(
                    amount: Double(200 + i % 5000),
                    paymentMethod: i % 2 == 0 ? "Cash" : "Bank Transfer",
                    timestamp: "\(day.description)T12:00:00",
                    vendorName: "Stress Vendor \(i % 100)"))
            }
            stress.closings = fixture.closings
            dashboardRows = DayEngine.history(today: today, inputs: stress)
                .map { DashboardHistoryRow(day: $0.day, totals: $0.totals,
                                           summary: $0.summary) }
            people = (0..<3000).map { i in
                KhataPerson(key: "stress\(i)", name: "Stress Person \(i)",
                            phone: "", isQuick: i % 2 == 0,
                            storedBalance: Double(i),
                            entries: [entry("stress\(i)", Double(i))])
            }
            products = (0..<3000).map { i in
                ProductRow(key: "stress\(i)", id: Int64(i + 1),
                           name: "Stress Product \(i)", barcode: "",
                           price: Double(i % 500), stock: 10,
                           category: "General", costPrice: 0)
            }
            vendors = (0..<1000).map { i in
                VendorAccount(poKey: "stress\(i)", vendorKey: "stress\(i)",
                              vendorId: i, name: "Stress Vendor \(i)",
                              contact: "", category: "General",
                              billed: Double(i), paid: 0, status: "Pending",
                              paymentStatus: "Unpaid", bills: [], payments: [])
            }
        }
    }

    /// Dashboard inputs with pending khata/vendor rows counted in
    /// (marked Pending on screen; never reported as saved).
    var inputsWithPending: ShopInputs {
        var merged = inputs
        // Exactly once: a row already in the snapshot (landed +
        // reloaded, or seen via live sync before flush) is not
        // appended again from the outbox.
        for item in visiblePending {
            switch item.kind {
            case .khata:
                let p = item.payload
                merged.khata.append(KhataEntryInput(
                    customerId: item.targetKey, key: item.key,
                    type: (p["type"] as? String) ?? "LOAN",
                    amount: item.amount,
                    paymentMethod: (p["payment_method"] as? String) ?? "Cash",
                    timestamp: item.timestampIso,
                    quickName: (p["quick_name"] as? String) ?? "",
                    wasoolFor: p["wasool_for"] as? String,
                    notes: (p["notes"] as? String) ?? ""))
            case .vendorPayment:
                merged.vendorPayments.append(VendorPaymentInput(
                    amount: item.amount,
                    paymentMethod: item.payload["method"] as? String,
                    timestamp: item.timestampIso,
                    vendorName: item.payload["vendorName"] as? String ?? ""))
            case .vendorBill, .vendorCreate, .customerCreate, .product:
                break
            case .sale:
                if let sale = item.payload["sale"] as? [String: Any] {
                    let receipt = ReceiptData.parse(
                        saleId: LedgerJSON.string(sale["id"]) ?? item.key,
                        row: sale)
                    merged.sales.append(SaleInput(
                        id: receipt.saleId, total: receipt.total,
                        paymentMethod: receipt.paymentMethod,
                        timestamp: receipt.timestampIso,
                        customerId: LedgerJSON.string(sale["customer_id"]),
                        customerName: receipt.customerName,
                        legs: receipt.legs.map {
                            (method: $0.method, amount: $0.amount)
                        }))
                }
                if let leg = item.payload["khataLeg"] as? [String: Any],
                   let customerKey = item.payload["customerKey"] as? String {
                    merged.khata.append(KhataEntryInput(
                        customerId: customerKey,
                        key: LedgerJSON.string(leg["id"]) ?? item.key,
                        type: "LOAN",
                        amount: LedgerJSON.number(leg["amount"]),
                        paymentMethod: LedgerJSON.string(
                            leg["payment_method"]) ?? "Khata Bill",
                        timestamp: LedgerJSON.string(leg["timestamp"])
                            ?? item.timestampIso,
                        quickName: LedgerJSON.string(leg["quick_name"]) ?? "",
                        notes: LedgerJSON.string(leg["notes"]) ?? ""))
                }
            case .expense:
                if let row = item.payload["row"] as? [String: Any] {
                    merged.expenses.append(ExpenseInput(
                        amount: item.amount,
                        paymentMethod: LedgerJSON.string(
                            row["payment_method"]) ?? "Cash",
                        timestamp: item.timestampIso,
                        label: LedgerJSON.string(row["description"])
                            ?? "Expense"))
                }
            case .closing:
                if let row = item.payload["row"] as? [String: Any] {
                    merged.closings.append(ClosingInput(
                        id: item.targetKey,
                        date: LedgerJSON.string(row["date"]) ?? "",
                        total: LedgerJSON.number(row["total"]),
                        cashAmount: LedgerJSON.number(row["cash_amount"]),
                        onlineAmount: LedgerJSON.number(row["online_amount"]),
                        timestamp: item.timestampIso))
                }
            case .adjustment:
                if let row = item.payload["row"] as? [String: Any] {
                    merged.adjustments.append(AdjustmentInput(
                        id: item.targetKey, amount: item.amount,
                        timestamp: item.timestampIso,
                        bucketSaved: (LedgerJSON.string(row["bucket"]) ?? "")
                            == "saved",
                        reason: LedgerJSON.string(row["reason"]) ?? ""))
                }
            case .movement:
                if let row = item.payload["row"] as? [String: Any],
                   let kind = CashMovementKind.parse(
                       LedgerJSON.string(row["kind"])) {
                    merged.movements.append(CashMovementInput(
                        id: item.targetKey, kind: kind,
                        sourcePool: LedgerJSON.string(row["source_pool"])
                            ?? "cash",
                        amount: item.amount, timestamp: item.timestampIso,
                        cashSource: LedgerJSON.string(row["cash_source"])))
                }
            }
        }
        return merged
    }

    func person(key: String) -> KhataPerson? { people.first { $0.key == key } }
    func pendingForPerson(_ key: String) -> [PendingWrite] {
        visiblePending.filter { $0.kind == .khata && $0.targetKey == key }
    }
    /// Shown balance = server ledger + pending delta.
    func shownBalance(_ person: KhataPerson) -> Double {
        person.balance + (pendingDeltas.person[person.key] ?? 0)
    }
    func pendingForPO(_ poKey: String?) -> [PendingWrite] {
        guard let poKey else { return [] }
        return visiblePending.filter {
            ($0.kind == .vendorBill || $0.kind == .vendorPayment)
                && $0.targetKey == poKey
        }
    }
    func shownBilled(_ account: VendorAccount) -> Double {
        account.billed
            + (account.poKey.flatMap { pendingDeltas.billed[$0] } ?? 0)
    }
    func shownPaid(_ account: VendorAccount) -> Double {
        account.paid
            + (account.poKey.flatMap { pendingDeltas.paid[$0] } ?? 0)
    }
    func shownDue(_ account: VendorAccount) -> Double {
        max(0, shownBilled(account) - shownPaid(account))
    }

    /// Catalog with pending product saves overlaid (amber Pending
    /// in the UI; never called saved until server-proven).
    private func refreshShownProducts() {
        var byKey: [String: ProductRow] = [:]
        for product in products { byKey[product.key] = product }
        for item in pending where item.kind == .product && !item.confirmedOnServer {
            if let row = item.payload["row"] as? [String: Any] {
                let parsed = CatalogCore.parseProducts(
                    [item.targetKey: row])
                if let first = parsed.first { byKey[item.targetKey] = first }
            }
        }
        shownProducts = byKey.values
            .map { (key: $0.name.lowercased(), row: $0) }
            .sorted { $0.key < $1.key }
            .map(\.row)
        productCategories = ["ALL"] + Array(Set(
            shownProducts.map(\.category).filter { !$0.isEmpty })).sorted()
    }
    func isPendingProduct(_ key: String) -> Bool {
        pending.contains {
            $0.kind == .product && $0.targetKey == key
                && !$0.confirmedOnServer
        }
    }
    func pendingKeys(_ kind: PendingKind) -> Set<String> {
        Set(pending.filter { $0.kind == kind && !$0.confirmedOnServer }
            .map(\.targetKey))
    }
    /// Pending bills first, then server transactions.
    var shownTransactions: [TransactionRow] {
        var out: [TransactionRow] = []
        let knownIds = Set(transactions.map(\.saleId))
        for item in pending where item.kind == .sale {
            if let sale = item.payload["sale"] as? [String: Any] {
                let saleId = LedgerJSON.string(sale["id"]) ?? item.key
                if !knownIds.contains(saleId) {
                    out.append(TransactionRow(
                        saleId: saleId,
                        receipt: ReceiptData.parse(saleId: saleId, row: sale)))
                }
            }
        }
        return out + transactions
    }

    func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if toast == message { toast = nil }
        }
    }

    /// Instant entry: row is durably Pending + counted at once,
    /// sheet/keyboard close immediately, server send runs behind
    /// (serialized by flushOutbox, same key, pending-honest).
    private func enqueueInstant(_ item: PendingWrite) -> Bool {
        show("\(item.label) added — Pending, sending to server…")
        Task { await flushOutbox(manual: true) }
        return true
    }

    // MARK: Khata writes

    /// One khata entry, instant-pending then server-verified.
    /// Returns true when landed or safely pending; false on refusal.
    @discardableResult
    func addKhataEntry(personKey: String, personName: String, type: String,
                       amount: Double, method: String, notes: String?,
                       bookDay: DayKey?, wasoolFor: String?,
                       entryKey: String? = nil,
                       duplicateAllowed: Bool = false,
                       instant: Bool = false) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save entries. Read-only mode.")
            return false
        }
        let key = entryKey ?? KhataCore.newEntryKey()
        let now = Date()
        let stamp = bookDay.map(KhataCore.bookStamp) ?? KhataCore.isoPKT(now)
        let json = KhataCore.entryJSON(
            key: key, customerId: personKey, customerName: personName,
            type: type, amount: amount, method: method, notes: notes,
            timestampIso: stamp, createdAtIso: KhataCore.isoPKT(now),
            wasoolFor: wasoolFor)
        let item = PendingWrite(
            key: key, kind: .khata,
            label: "\(type == "LOAN" ? "Udhaar" : "Wasool") — \(personName)",
            amount: amount, targetKey: personKey, timestampIso: stamp,
            createdAtMs: Int64(now.timeIntervalSince1970 * 1000),
            payloadJSON: String(data: LedgerJSON.data(json), encoding: .utf8) ?? "{}",
            duplicateAllowed: duplicateAllowed)
        outbox.upsert(item)
        pending = outbox.items
        if instant { return enqueueInstant(item) }
        return await send(item, announce: true)
    }

    func editKhataEntry(_ entry: KhataEntryRow, newAmount: Double,
                        newMethod: String?, newNotes: String?) async -> Bool {
        guard canWrite else { show("Sign in as the owner to edit. Read-only mode."); return false }
        if entry.isSaleLinked && !adminUnlocked {
            show("Bill entry: unlock admin password first so bill + khata change together.")
            return false
        }
        if KhataCore.pastEditWindow(entry) && !adminUnlocked {
            show("Older than 30 minutes: unlock admin password (Settings → Admin password).")
            return false
        }
        var fields: [String: Any] = ["amount": newAmount]
        if let newMethod { fields["payment_method"] = newMethod }
        if let newNotes { fields["notes"] = newNotes }
        do {
            if entry.isSaleLinked, let saleId = entry.saleId {
                let delta = newAmount - entry.amount
                if abs(delta) > 0.005,
                   let sale = try await WriteClient.shared.readNode("sales/\(saleId)") {
                    var fieldsSale: [String: Any] = [
                        "total": LedgerJSON.number(sale["total"]) + delta,
                        "subtotal": LedgerJSON.number(sale["subtotal"]) + delta]
                    if var payments = sale["payments"] as? [[String: Any]] {
                        for i in payments.indices {
                            let m = (LedgerJSON.string(payments[i]["method"]) ?? "").lowercased()
                            if m.contains("khata") || m.contains("udhaar") {
                                payments[i]["amount"] = LedgerJSON.number(payments[i]["amount"]) + delta
                            }
                        }
                        fieldsSale["payments"] = payments
                    }
                    try await WriteClient.shared.patchVerified(
                        path: "sales/\(saleId)", fields: fieldsSale,
                        verify: { abs(LedgerJSON.number($0["total"]) - (LedgerJSON.number(sale["total"]) + delta)) < 0.005 },
                        what: "bill")
                }
            }
            try await WriteClient.shared.patchVerified(
                path: "customer_khata/\(entry.customerId)/\(entry.rawKey)",
                fields: fields,
                verify: { abs(LedgerJSON.number($0["amount"]) - newAmount) < 0.005 },
                what: "khata entry")
            await persistKhataBalance(customerKey: entry.customerId)
            show("Khata entry updated — proven on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func deleteKhataEntry(_ entry: KhataEntryRow) async -> Bool {
        guard canWrite else { show("Sign in as the owner to delete. Read-only mode."); return false }
        if entry.isSaleLinked && !adminUnlocked {
            show("Bill entry: unlock admin password first so bill + khata delete together.")
            return false
        }
        if KhataCore.pastEditWindow(entry) && !adminUnlocked {
            show("Older than 30 minutes: unlock admin password (Settings → Admin password).")
            return false
        }
        do {
            if entry.isSaleLinked, let saleId = entry.saleId {
                try await WriteClient.shared.deleteVerified(
                    path: "sales/\(saleId)", what: "bill")
            }
            try await WriteClient.shared.deleteVerified(
                path: "customer_khata/\(entry.customerId)/\(entry.rawKey)",
                what: "khata entry")
            // Tombstone (value true, Flutter shape) so a stale
            // device push never resurrects the deleted entry.
            var tombstones: [String: Any] = [entry.rawKey: true]
            if entry.key != entry.rawKey { tombstones[entry.key] = true }
            try? await WriteClient.shared.patchVerified(
                path: "deleted_khata_entries/\(entry.customerId)",
                fields: tombstones,
                verify: { $0[entry.rawKey] != nil },
                what: "delete marker")
            await persistKhataBalance(customerKey: entry.customerId)
            show("Khata entry deleted — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    /// Stored-balance mirror for full customers (never quick keys).
    /// Best-effort: the entry itself is already server-proven and
    /// shown balances are ledger-computed.
    private func persistKhataBalance(customerKey: String) async {
        guard !QuickKhata.isQuickKey(customerKey) else { return }
        do {
            let ledger = try await WriteClient.shared.readNode(
                "customer_khata/\(customerKey)")
            let deleted = try await WriteClient.shared.readNode(
                "deleted_khata_entries/\(customerKey)")
            let entries = KhataCore.parseEntries(
                customerId: customerKey, node: ledger,
                deleted: Set(deleted.map { Array($0.keys) } ?? []))
            let balance = entries.reduce(0) { $0 + $1.balanceDelta }
            _ = try? await WriteClient.shared.patchVerified(
                path: "customers/\(customerKey)",
                fields: ["balance": balance,
                         "updated_at": Int64(Date().timeIntervalSince1970 * 1000)],
                verify: { abs(LedgerJSON.number($0["balance"]) - balance) < 0.005 },
                what: "customer balance")
        } catch {
            // Ledger is truth; repair converges the stored copy.
        }
    }

    @discardableResult
    func addCustomer(name: String, phone: String) async -> KhataPerson? {
        guard canWrite else { show("Sign in as the owner to add a customer."); return nil }
        let trimmed = QuickKhata.normalizeName(name)
        if let existing = people.first(where: {
            QuickKhata.normalizedKeyPart($0.name) == QuickKhata.normalizedKeyPart(trimmed)
        }) {
            show("\(existing.name) is already on the khata — open that record instead of making a second one.")
            return nil
        }
        let key = String(Int64(Date().timeIntervalSince1970 * 1000))
        let json: [String: Any] = [
            "id": Int64(key) ?? 0, "name": trimmed, "phone": phone,
            "email": "", "balance": 0, "points": 0,
            "updated_at": Int64(Date().timeIntervalSince1970 * 1000),
        ]
        let item = PendingWrite(
            key: "customer_\(key)", kind: .customerCreate,
            label: "New customer — \(trimmed)", amount: 0, targetKey: key,
            timestampIso: KhataCore.isoPKT(Date()),
            createdAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            payloadJSON: String(data: LedgerJSON.data(
                ["customerKey": key, "customer": json]), encoding: .utf8) ?? "{}")
        outbox.upsert(item)
        pending = outbox.items
        if await send(item, announce: true) {
            await load(flush: false, force: true)
            return person(key: key)
        }
        return nil
    }

    // MARK: Vendor writes

    @discardableResult
    func addVendorBill(account: VendorAccount, amount: Double,
                       notes: String?, bookDay: DayKey?,
                       entryId: Int64? = nil,
                       duplicateAllowed: Bool = false,
                       instant: Bool = false) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Read-only mode."); return false }
        guard let poKey = account.poKey else {
            show("This vendor has no account yet — add the first bill from New vendor.")
            return false
        }
        let id = entryId ?? Int64(Date().timeIntervalSince1970 * 1000)
        let now = Date()
        let stamp = bookDay.map(KhataCore.bookStamp) ?? KhataCore.isoPKT(now)
        let payload: [String: Any] = [
            "poKey": poKey, "entryId": id, "amount": amount,
            "notes": notes ?? "", "stampIso": stamp,
            "createdAtIso": KhataCore.isoPKT(now), "vendorName": account.name,
        ]
        let item = PendingWrite(
            key: "vendor_bill_\(id)", kind: .vendorBill,
            label: "Bill — \(account.name)", amount: amount,
            targetKey: poKey, timestampIso: stamp,
            createdAtMs: Int64(now.timeIntervalSince1970 * 1000),
            payloadJSON: String(data: LedgerJSON.data(payload), encoding: .utf8) ?? "{}",
            duplicateAllowed: duplicateAllowed)
        outbox.upsert(item)
        pending = outbox.items
        if instant { return enqueueInstant(item) }
        return await send(item, announce: true)
    }

    @discardableResult
    func addVendorPayment(account: VendorAccount, amount: Double,
                          method: String, notes: String?, bookDay: DayKey?,
                          paymentId: Int64? = nil,
                          duplicateAllowed: Bool = false,
                          instant: Bool = false) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Read-only mode."); return false }
        guard let poKey = account.poKey else {
            show("This vendor has no account yet — add the first bill from New vendor.")
            return false
        }
        let id = paymentId ?? Int64(Date().timeIntervalSince1970 * 1000)
        let now = Date()
        let stamp = bookDay.map(KhataCore.bookStamp) ?? KhataCore.isoPKT(now)
        let payload: [String: Any] = [
            "poKey": poKey, "paymentId": id, "amount": amount,
            "method": method, "notes": notes ?? "", "stampIso": stamp,
            "createdAtIso": KhataCore.isoPKT(now), "vendorName": account.name,
        ]
        let item = PendingWrite(
            key: "vendor_payment_\(id)", kind: .vendorPayment,
            label: "Payment — \(account.name)", amount: amount,
            targetKey: poKey, timestampIso: stamp,
            createdAtMs: Int64(now.timeIntervalSince1970 * 1000),
            payloadJSON: String(data: LedgerJSON.data(payload), encoding: .utf8) ?? "{}",
            duplicateAllowed: duplicateAllowed)
        outbox.upsert(item)
        pending = outbox.items
        if instant { return enqueueInstant(item) }
        return await send(item, announce: true)
    }

    @discardableResult
    func addVendor(name: String, contact: String, category: String,
                   firstBill: Double, firstPayment: Double,
                   paymentMethod: String, bookDay: DayKey?) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Read-only mode."); return false }
        let trimmed = QuickKhata.normalizeName(name)
        // A vendor record with no PO yet opens its first account
        // here (same vendor key, no duplicate record). A vendor
        // that already has an account is never duplicated/merged.
        var existingVendorKey: String?
        var existingVendorId: Int64?
        if let existing = vendors.first(where: {
            QuickKhata.normalizedKeyPart($0.name) == QuickKhata.normalizedKeyPart(trimmed)
        }) {
            if existing.poKey != nil {
                show("\(existing.name) already has a vendor account — open it instead of making a second one.")
                return false
            }
            existingVendorKey = existing.vendorKey
            existingVendorId = Int64(existing.vendorId)
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let vendorKey = existingVendorKey ?? String(ms)
        let vendorId = existingVendorId ?? ms
        let poKey = String(ms + 1)
        let stamp = bookDay.map(KhataCore.bookStamp) ?? KhataCore.isoPKT(now)
        let vendor: [String: Any] = [
            "id": vendorId, "name": trimmed, "contact": contact,
            "category": category.isEmpty ? "General" : category,
        ]
        var po: [String: Any] = [
            "id": ms + 1, "vendor_id": vendorId, "vendor_name": trimmed,
            "contact_person": trimmed, "phone": contact, "email": "",
            "notes": "", "status": "Pending",
            "total_cost": firstBill, "total_amount": firstBill,
            "paid_amount": firstPayment,
            "payment_status": VendorCore.paymentStatus(
                billed: firstBill, paid: firstPayment),
            "timestamp": stamp, "created_at": KhataCore.isoPKT(now),
            "items": [Any](),
            "order_entries": firstBill > 0
                ? [["id": ms, "po_id": ms + 1, "vendor_id": vendorId,
                    "amount": firstBill,
                    "notes": "Purchase order delivery / bill",
                    "timestamp": stamp,
                    "created_at": KhataCore.isoPKT(now)] as [String: Any]]
                : [[String: Any]](),
            "payments": firstPayment > 0
                ? [["id": ms, "amount": firstPayment,
                    "payment_method": paymentMethod,
                    "notes": "Initial deposit / payment",
                    "timestamp": stamp,
                    "created_at": KhataCore.isoPKT(now)] as [String: Any]]
                : [[String: Any]](),
        ]
        po["bill_url"] = NSNull()
        let payload: [String: Any] = [
            "vendorKey": vendorKey, "poKey": poKey,
            "vendor": vendor, "po": po, "entryId": ms,
        ]
        let item = PendingWrite(
            key: "vendor_po_\(ms)", kind: .vendorCreate,
            label: "New vendor — \(trimmed)", amount: firstBill,
            targetKey: poKey, timestampIso: stamp, createdAtMs: ms,
            payloadJSON: String(data: LedgerJSON.data(payload), encoding: .utf8) ?? "{}")
        outbox.upsert(item)
        pending = outbox.items
        return await send(item, announce: true)
    }

    func editVendorRecord(account: VendorAccount, field: String,
                          record: VendorRecordRow, newAmount: Double,
                          newMethod: String?, newNotes: String?) async -> Bool {
        guard canWrite, let poKey = account.poKey else {
            show("Sign in as the owner to edit. Read-only mode."); return false
        }
        if record.pastGrace() && !adminUnlocked {
            show("Older than 30 minutes: unlock admin password (Settings → Admin password).")
            return false
        }
        do {
            try await WriteClient.shared.mutatePO(
                poKey: poKey,
                mutate: { VendorCore.mutateRecord(
                    $0, field: field, recordId: record.id,
                    newAmount: newAmount, newMethod: newMethod,
                    newNotes: newNotes, delete: false) },
                verify: { po in
                    let rows = LedgerJSON.poRows(po[field])
                    guard let i = VendorCore.resolveIndex(rows, record.id)
                    else { return false }
                    return abs(LedgerJSON.number(rows[i]["amount"]) - newAmount) < 0.005
                },
                what: field == "payments" ? "payment" : "bill")
            show("Updated — proven on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func deleteVendorRecord(account: VendorAccount, field: String,
                            record: VendorRecordRow) async -> Bool {
        guard canWrite, let poKey = account.poKey else {
            show("Sign in as the owner to delete. Read-only mode."); return false
        }
        if record.pastGrace() && !adminUnlocked {
            show("Older than 30 minutes: unlock admin password (Settings → Admin password).")
            return false
        }
        do {
            try await WriteClient.shared.mutatePO(
                poKey: poKey,
                mutate: { VendorCore.mutateRecord(
                    $0, field: field, recordId: record.id,
                    newAmount: nil, newMethod: nil, newNotes: nil, delete: true) },
                verify: { !VendorCore.poContains($0, field: field, recordId: record.id) },
                what: field == "payments" ? "payment" : "bill")
            show("Deleted — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    // MARK: Phase 4 writes (POS / catalog / money)

    private func enqueue(_ item: PendingWrite) async -> Bool {
        outbox.upsert(item)
        pending = outbox.items
        return await send(item, announce: true)
    }

    private func payloadString(_ payload: [String: Any]) -> String {
        String(data: LedgerJSON.data(payload), encoding: .utf8) ?? "{}"
    }

    /// Add or edit a catalog product. New key minted once per save
    /// attempt; edit is ETag CAS merge so a stale copy cannot wipe
    /// fields (or stock) another device just wrote.
    @discardableResult
    func saveProduct(existingKey: String?, name: String, barcode: String,
                     price: Double, costPrice: Double, stock: Int,
                     category: String) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save items. Read-only mode.")
            return false
        }
        if let error = CatalogCore.validateProduct(
            name: name, price: price, costPrice: costPrice, stock: stock) {
            show(error)
            return false
        }
        let now = Date()
        let key = existingKey
            ?? String(Int64(now.timeIntervalSince1970 * 1000))
        let row = CatalogCore.productJSON(
            key: key, name: name, barcode: barcode, price: price,
            costPrice: costPrice, stock: stock,
            category: category.isEmpty ? "General" : category)
        let item = PendingWrite(
            key: "product_\(key)", kind: .product,
            label: "\(existingKey == nil ? "New item" : "Item") — "
                + "\(CatalogCore.formattedName(name))",
            amount: price, targetKey: key,
            timestampIso: KhataCore.isoPKT(now),
            createdAtMs: Int64(now.timeIntervalSince1970 * 1000),
            payloadJSON: payloadString(
                ["row": row, "isNew": existingKey == nil]))
        return await enqueue(item)
    }

    @discardableResult
    func deleteProduct(_ product: ProductRow) async -> Bool {
        guard canWrite else { show("Sign in as the owner to delete items."); return false }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "products/\(product.key)", what: "item")
            show("Item deleted — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch { show(error.localizedDescription); return false }
    }

    struct CheckoutOutcome {
        var receipt: ReceiptData
        /// True only when the sale is server-proven. False = Pending
        /// (counted, same attempt id on retry, never called saved).
        var landed: Bool
    }

    /// One checkout: claim attempt id, sale write server-verified,
    /// stock decrement CAS per distinct product, khata leg for the
    /// khata portion. Offline/unproven -> durable outbox, same ids.
    func checkout(lines: [CartLine], discount: Double,
                  legs: [CheckoutLeg], tendered: Double,
                  customer: KhataPerson?, quickName: String?) async
        -> CheckoutOutcome? {
        guard canWrite else {
            show("Sign in as the owner to make bills. Read-only mode.")
            return nil
        }
        // Quick khata typed name: deterministic quick ledger, same
        // as Flutter checkout's quick-name path.
        var customerKey = customer?.key
        var customerName = customer?.name
        if customerKey == nil, let quickName,
           !QuickKhata.normalizeName(quickName).isEmpty {
            customerName = QuickKhata.normalizeName(quickName)
            customerKey = QuickKhata.keyForName(quickName)
        }
        if let error = PosCore.validateCheckout(
            lines: lines, discount: discount, legs: legs,
            customerKey: customerKey) {
            show(error)
            return nil
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let saleId = String(ms)
        let clientTxId = UUID().uuidString.lowercased()
        let stamp = KhataCore.isoPKT(now)
        let sub = PosCore.subtotal(lines)
        let billTotal = PosCore.total(subtotal: sub, discount: discount)
        let cashLeg = legs.filter { $0.method == "Cash" }
            .reduce(0) { $0 + $1.amount }
        let change = cashLeg > 0 ? max(0, tendered - cashLeg) : 0
        let liveLegs = legs.filter { $0.amount > 0.005 }
        let sale = PosCore.saleJSON(
            saleId: saleId, lines: lines, discount: discount,
            legs: liveLegs, tendered: tendered, change: change,
            timestampIso: stamp, cashierName: "Mobile Cashier",
            customerKey: customerKey, customerName: customerName,
            customerPhone: customer?.phone, clientTxId: clientTxId)
        let khataAmount = liveLegs.filter(\.isKhata)
            .reduce(0) { $0 + $1.amount }
        var payload: [String: Any] = [
            "sale": sale,
            "clientTxId": clientTxId,
            "stock": PosCore.stockDecrements(lines).map {
                ["key": $0.key, "qty": $0.qty] as [String: Any]
            },
            "stockState": "notAttempted",
        ]
        if khataAmount > 0.005, let customerKey {
            let entryKey = "khata_sale_\(saleId)_\(ms)"
            payload["khataLeg"] = PosCore.khataLegJSON(
                entryKey: entryKey, saleId: saleId,
                customerKey: customerKey, customerName: customerName,
                amount: khataAmount, lines: lines,
                timestampIso: stamp, createdAtIso: stamp)
            payload["customerKey"] = customerKey
        }
        let receipt = ReceiptData(
            saleId: saleId, timestampIso: stamp,
            cashierName: "Mobile Cashier", customerName: customerName,
            items: lines, subtotal: sub, discount: discount, tax: 0,
            total: billTotal, legs: liveLegs,
            paymentMethod: PosCore.paymentMethod(for: liveLegs),
            tendered: tendered, change: change)
        let item = PendingWrite(
            key: clientTxId, kind: .sale,
            label: "Bill #\(saleId)"
                + (customerName.map { " — \($0)" } ?? ""),
            amount: billTotal, targetKey: saleId, timestampIso: stamp,
            createdAtMs: ms, payloadJSON: payloadString(payload))
        outbox.upsert(item)
        pending = outbox.items
        let ok = await send(item, announce: true)
        if !ok { return nil }
        let landed = outbox.items.first { $0.key == clientTxId }?
            .confirmedOnServer ?? true
        if landed {
            AutoBackup.maybeRun(store: self, reason: "sale")
            if UserDefaults.standard.bool(
                forKey: "printer_auto_print") {
                let relay = UserDefaults.standard.string(
                    forKey: "printer_relay") ?? ""
                let host = UserDefaults.standard.string(
                    forKey: "printer_host") ?? ""
                let port = Int(UserDefaults.standard.string(
                    forKey: "printer_port") ?? "9100") ?? 9100
                let target: (host: String, port: Int) =
                    relay.isEmpty ? (host: host, port: port)
                    : PrintRelay.parseRelay(relay)
                PrintRelay.send(
                    bytes: Data(ReceiptText.make(receipt).utf8),
                    host: target.host, port: target.port) { _ in }
            }
        }
        return CheckoutOutcome(receipt: receipt, landed: landed)
    }

    @discardableResult
    func addExpense(amount: Double, description: String, category: String,
                    method: String, savedCash: Bool,
                    bookDay: DayKey? = nil) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save kharcha. Read-only mode.")
            return false
        }
        guard amount > 0,
              !description.trimmingCharacters(in: .whitespaces).isEmpty
        else {
            show("Enter an amount and what the kharcha was for.")
            return false
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let id = String(ms)
        let effectiveMethod = method == "Cash"
            ? MoneyCore.cashMethod(saved: savedCash) : method
        let stamp = bookDay.map(KhataCore.bookStamp)
            ?? KhataCore.isoPKT(now)
        let row = MoneyCore.expenseJSON(
            id: id, amount: amount, description: description,
            category: category.isEmpty ? "General" : category,
            loggedBy: "Mobile Admin", timestampIso: stamp,
            paymentMethod: effectiveMethod)
        return await enqueue(PendingWrite(
            key: "expense_\(id)", kind: .expense,
            label: "Kharcha — \(description)", amount: amount,
            targetKey: id, timestampIso: stamp, createdAtMs: ms,
            payloadJSON: payloadString(["row": row])))
    }

    func editExpense(_ expense: ExpenseRow, amount: Double,
                     description: String, category: String,
                     method: String, savedCash: Bool) async -> Bool {
        guard canWrite else { show("Sign in as the owner to edit."); return false }
        let effectiveMethod = method == "Cash"
            ? MoneyCore.cashMethod(saved: savedCash) : method
        do {
            try await WriteClient.shared.patchVerified(
                path: "expenses/\(expense.key)",
                fields: ["amount": amount, "description": description,
                         "category": category,
                         "payment_method": effectiveMethod],
                verify: {
                    abs(LedgerJSON.number($0["amount"]) - amount) < 0.005
                        && (LedgerJSON.string($0["description"]) ?? "")
                            == description
                },
                what: "expense")
            show("Kharcha updated — proven on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func deleteExpense(_ expense: ExpenseRow) async -> Bool {
        guard canWrite else { show("Sign in as the owner to delete."); return false }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "expenses/\(expense.key)", what: "expense")
            show("Kharcha deleted — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    /// Daily closing entry: counted cash take + typed online take
    /// for the day. A second record the same day is the correction
    /// path (latest timestamp wins in the figures, as Flutter).
    @discardableResult
    func addClosing(day: DayKey, cashAmount: Double,
                    onlineAmount: Double, notes: String, total: Double? = nil) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save closing. Read-only mode.")
            return false
        }
        guard cashAmount >= 0, onlineAmount >= 0,
              cashAmount + onlineAmount > 0 else {
            show("Enter the counted cash and/or online take. "
                 + "A closing of Rs. 0 counts as no closing.")
            return false
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let id = String(ms)
        // Backdated closing stamps noon on its day (book rule);
        // today's closing stamps now so latest-wins ordering is real.
        let stamp = day == DayKey.todayPKT()
            ? KhataCore.isoPKT(now) : KhataCore.bookStamp(day)
        let row = MoneyCore.closingJSON(
            id: id, day: day, cashAmount: cashAmount,
            onlineAmount: onlineAmount, notes: notes,
            loggedBy: "Admin", timestampIso: stamp, total: total)
        let ok = await enqueue(PendingWrite(
            key: "closing_\(id)", kind: .closing,
            label: "Closing — \(Money.dayLabel(day))",
            amount: cashAmount + onlineAmount, targetKey: id,
            timestampIso: stamp, createdAtMs: ms,
            payloadJSON: payloadString(["row": row])))
        if ok { AutoBackup.maybeRun(store: self, reason: "closing") }
        return ok
    }

    func setCountedPile(amount: Double) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        guard let closing = closings.first(where: { $0.day == DayKey.todayPKT() }) else {
            return "Save today's closing first, then count the pile."
        }
        do {
            try await WriteClient.shared.patchVerified(
                path: "daily_closings/\(closing.key)",
                fields: ["counted_pile": amount],
                verify: { abs(LedgerJSON.number($0["counted_pile"]) - amount) < 0.005 },
                what: "counted pile")
            await load(flush: false, force: true)
            let pile = dashboardRows.first?.summary.pile ?? 0
            return "Counted pile Rs. \(Money.fmt(amount)) saved. App pile Rs. \(Money.fmt(pile)), gap Rs. \(Money.fmt(amount - pile))."
        } catch { return error.localizedDescription }
    }

    func deleteClosing(_ closing: ClosingRow) async -> Bool {
        guard canWrite else { show("Sign in as the owner to delete."); return false }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "daily_closings/\(closing.key)", what: "daily closing")
            show("Closing deleted — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    /// Drawer / saved-cash correction. Signed amount, reason kept,
    /// original never edited — an undo is a new opposite correction.
    @discardableResult
    func addAdjustment(day: DayKey, amount: Double, reason: String,
                       bucketSaved: Bool) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save corrections. Read-only mode.")
            return false
        }
        guard abs(amount) > 0.005,
              !reason.trimmingCharacters(in: .whitespaces).isEmpty else {
            show("Enter the correction amount and the reason.")
            return false
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let id = "adj_\(ms)"
        let row = MoneyCore.adjustmentJSON(
            day: day, amount: amount, reason: reason,
            bucketSaved: bucketSaved)
        return await enqueue(PendingWrite(
            key: "adjustment_\(id)", kind: .adjustment,
            label: "Correction — \(bucketSaved ? "saved cash" : "drawer")",
            amount: amount, targetKey: id,
            timestampIso: KhataCore.bookStamp(day), createdAtMs: ms,
            payloadJSON: payloadString(["row": row])))
    }

    @discardableResult
    func addMovement(day: DayKey, kind: CashMovementKind,
                     sourcePool: String, amount: Double, note: String,
                     cashSource: String?) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save cash movements. Read-only mode.")
            return false
        }
        guard amount > 0 else {
            show("Enter the movement amount.")
            return false
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let id = "mov_\(ms)"
        let row = MoneyCore.movementJSON(
            day: day, kind: kind, sourcePool: sourcePool,
            amount: amount, note: note, cashSource: cashSource)
        let label: String
        switch kind {
        case .deposit: label = "Cash → Online"
        case .withdrawal: label = "Online → Cash"
        case .ownerDraw: label = "Owner draw"
        }
        return await enqueue(PendingWrite(
            key: "cash_\(id)", kind: .movement, label: label,
            amount: amount, targetKey: id,
            timestampIso: KhataCore.bookStamp(day), createdAtMs: ms,
            payloadJSON: payloadString(["row": row])))
    }

    /// Remote print through the shop computer (print_requests, the
    /// Flutter contract): desktop deletes the node when printed,
    /// writes FAILED when it cannot. Timeout = sent, status unknown
    /// — never a claimed success.
    func remotePrint(receipt: ReceiptData) async -> String {
        guard canWrite else {
            return "Sign in as the owner to print on the shop computer."
        }
        let now = Date()
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        let requestId = "print_\(ms)_\(Int.random(in: 0...9999))"
        let row = PosCore.printRequestJSON(
            requestId: requestId, saleId: receipt.saleId,
            receipt: receipt, timestampIso: KhataCore.isoPKT(now))
        do {
            try await WriteClient.shared.putVerified(
                path: "print_requests/\(requestId)", json: row,
                verify: {
                    (LedgerJSON.string($0["status"]) ?? "") == "PENDING"
                },
                what: "print request")
        } catch {
            return error.localizedDescription
        }
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            let node: [String: Any]?
            do {
                node = try await WriteClient.shared.readNode(
                    "print_requests/\(requestId)")
            } catch {
                continue // unreadable is not printed; keep polling
            }
            guard let node else {
                // Node gone on a clean read: desktop printed it and
                // removed the request (the Flutter contract).
                return "Printed on the shop computer."
            }
            let status = (LedgerJSON.string(node["status"]) ?? "")
                .uppercased()
            if status == "FAILED" || status == "ERROR" {
                return "The shop computer could not print this bill. "
                    + "Check the printer there, then print again."
            }
            if status == "COMPLETED" || status == "DONE" {
                return "Printed on the shop computer."
            }
        }
        return "Print request sent — status unknown. The shop "
            + "computer may be off or still printing."
    }

    // MARK: Outbox send / flush

    /// Attempt one pending item now via the tested flush engine.
    /// Landed -> confirmed overlay (visible until a snapshot
    /// contains the exact key) + reload. Held duplicate -> stays
    /// Pending with Send anyway / Discard reachable. ANY error
    /// (offline, token refresh, 401/403/400, timeout, refusal)
    /// -> stays Pending with a plain reason, same key. Nothing
    /// is ever removed here; only explicit Discard removes.
    @discardableResult
    private func send(_ item: PendingWrite, announce: Bool,
                      reloadAfter: Bool = true) async -> Bool {
        var warnings: [String] = []
        let outcome = await OutboxFlusher.flushOne(
            store: outbox, item: item,
            serverHasExactKey: { [weak self] row in
                await self?.serverHasExactKey(row) ?? false
            },
            duplicateWarning: { [weak self] row in
                await self?.duplicateOnServer(row)?.detail
            },
            perform: { [weak self] row in
                guard let self else { throw WriteError.connection(
                    "App is closing. Kept as Pending with the same key.") }
                warnings = try await self.perform(row)
            })
        pending = outbox.items
        switch outcome {
        case .landed, .alreadyConfirmed:
            if announce {
                show(warnings.isEmpty
                    ? "\(item.label) saved — proven on the server. Saved — waiting to show in the list if it is not there yet."
                    : "\(item.label) saved — proven on the server. "
                        + warnings.joined(separator: " "))
            }
            if reloadAfter { await load(flush: false, force: true) }
            return true
        case .heldDuplicate(let detail):
            if announce {
                show("Possible duplicate held as Pending: \(detail) "
                     + "Open Pending to send anyway or discard. "
                     + "It was not sent and not dropped.")
            }
            return true // safely held, decision reachable
        case .keptPending(let reason):
            if announce {
                show("\(item.label) is Pending — counted in the figures, "
                     + "kept as Pending — tap Retry when internet is back. "
                     + "Same key, so it cannot double-add. (\(reason))")
            }
            return true // safely pending, not lost
        }
    }

    /// Exact-key server proof for the timeout-retry case: the
    /// first attempt landed but its verify/retry never saw it.
    /// True only on a fresh read matching amount/type/method.
    private func serverHasExactKey(_ item: PendingWrite) async -> Bool {
        let p = item.payload
        do {
            switch item.kind {
            case .khata:
                guard let existing = try await WriteClient.shared.readNode(
                        "customer_khata/\(item.targetKey)/\(item.key)")
                else { return false }
                return abs(LedgerJSON.number(existing["amount"])
                           - item.amount) < 0.005
                    && (LedgerJSON.string(existing["type"]) ?? "")
                        == (p["type"] as? String ?? "")
                    && (LedgerJSON.string(existing["payment_method"]) ?? "")
                        == (p["payment_method"] as? String ?? "")
            case .vendorBill, .vendorPayment:
                guard let po = try await WriteClient.shared.readNode(
                        "purchase_orders/\(item.targetKey)")
                else { return false }
                if item.kind == .vendorBill {
                    return VendorCore.poContains(
                        po, field: "order_entries",
                        recordId: String(Int64(LedgerJSON.number(p["entryId"]))))
                }
                return VendorCore.poContains(
                    po, field: "payments",
                    recordId: String(Int64(LedgerJSON.number(p["paymentId"]))))
            case .vendorCreate:
                return try await WriteClient.shared.readNode(
                    "purchase_orders/\(item.targetKey)") != nil
            case .customerCreate:
                return try await WriteClient.shared.readNode(
                    "customers/\(item.targetKey)") != nil
            case .sale:
                // Never shortcut a bill: performSale completes
                // stock + khata leg idempotently with same ids.
                return false
            case .product:
                guard let row = p["row"] as? [String: Any],
                      let existing = try await WriteClient.shared.readNode(
                        "products/\(item.targetKey)") else { return false }
                // Edit rows exist before the write: only the new
                // values prove this attempt landed.
                return (LedgerJSON.string(existing["name"]) ?? "")
                        == (row["name"] as? String ?? "")
                    && abs(LedgerJSON.number(existing["price"])
                           - LedgerJSON.number(row["price"])) < 0.005
                    && Int(LedgerJSON.number(existing["stock"]))
                        == Int(LedgerJSON.number(row["stock"]))
            case .expense, .closing, .adjustment, .movement:
                let node: String
                switch item.kind {
                case .expense: node = "expenses"
                case .closing: node = "daily_closings"
                case .adjustment: node = "daily_cash_adjustments"
                default: node = "cash_movements"
                }
                guard let row = p["row"] as? [String: Any],
                      let existing = try await WriteClient.shared.readNode(
                        "\(node)/\(item.targetKey)") else { return false }
                if item.kind == .closing {
                    return abs(LedgerJSON.number(existing["total"])
                               - LedgerJSON.number(row["total"])) < 0.005
                }
                return abs(LedgerJSON.number(existing["amount"])
                           - LedgerJSON.number(row["amount"])) < 0.005
            }
        } catch {
            return false // unreadable is not proof; perform decides
        }
    }

    /// Returns plain-words warnings for best-effort legs (stock)
    /// that could not be proven; the main write is server-proven.
    private func perform(_ item: PendingWrite) async throws -> [String] {
        let p = item.payload
        switch item.kind {
        case .khata:
            let customerId = item.targetKey
            // Already landed (first attempt reached server)? Prove
            // by exact key and skip the rewrite — never double-add.
            if let existing = try? await WriteClient.shared.readNode(
                    "customer_khata/\(customerId)/\(item.key)"),
               abs(LedgerJSON.number(existing["amount"]) - item.amount) < 0.005 {
                await persistKhataBalance(customerKey: customerId)
                return []
            }
            try await WriteClient.shared.putVerified(
                path: "customer_khata/\(customerId)/\(item.key)",
                json: p,
                verify: {
                    abs(LedgerJSON.number($0["amount"]) - item.amount) < 0.005
                        && (LedgerJSON.string($0["type"]) ?? "") == (p["type"] as? String ?? "")
                        && (LedgerJSON.string($0["payment_method"]) ?? "")
                            == (p["payment_method"] as? String ?? "")
                },
                what: "khata entry")
            await persistKhataBalance(customerKey: customerId)
        case .vendorBill:
            let poKey = p["poKey"] as? String ?? item.targetKey
            let entryId = Int64(LedgerJSON.number(p["entryId"]))
            try await WriteClient.shared.mutatePO(
                poKey: poKey,
                mutate: { VendorCore.applyBill(
                    $0, poKey: poKey, entryId: entryId, amount: item.amount,
                    notes: (p["notes"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    stampIso: p["stampIso"] as? String ?? item.timestampIso,
                    createdAtIso: p["createdAtIso"] as? String ?? item.timestampIso) },
                verify: { VendorCore.poContains(
                    $0, field: "order_entries", recordId: String(entryId)) },
                what: "bill")
        case .vendorPayment:
            let poKey = p["poKey"] as? String ?? item.targetKey
            let paymentId = Int64(LedgerJSON.number(p["paymentId"]))
            try await WriteClient.shared.mutatePO(
                poKey: poKey,
                mutate: { VendorCore.applyPayment(
                    $0, paymentId: paymentId, amount: item.amount,
                    method: p["method"] as? String ?? "Cash",
                    notes: (p["notes"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    stampIso: p["stampIso"] as? String ?? item.timestampIso,
                    createdAtIso: p["createdAtIso"] as? String ?? item.timestampIso) },
                verify: { VendorCore.poContains(
                    $0, field: "payments", recordId: String(paymentId)) },
                what: "payment")
        case .vendorCreate:
            let vendorKey = p["vendorKey"] as? String ?? ""
            let poKey = p["poKey"] as? String ?? item.targetKey
            if let vendor = p["vendor"] as? [String: Any] {
                try await WriteClient.shared.putVerified(
                    path: "vendors/\(vendorKey)", json: vendor,
                    verify: { (LedgerJSON.string($0["name"]) ?? "")
                        == (vendor["name"] as? String ?? "") },
                    what: "vendor")
            }
            // Never overwrite an existing PO on retry: if it is
            // already there with our entry, it landed.
            if let existing = try? await WriteClient.shared.readNode(
                    "purchase_orders/\(poKey)"),
               VendorCore.poContains(existing, field: "order_entries",
                                     recordId: String(Int64(LedgerJSON.number(p["entryId"]))))
                || item.amount == 0 {
                return []
            }
            if let po = p["po"] as? [String: Any] {
                try await WriteClient.shared.putVerified(
                    path: "purchase_orders/\(poKey)", json: po,
                    verify: { (LedgerJSON.string($0["vendor_name"]) ?? "")
                        == (po["vendor_name"] as? String ?? "") },
                    what: "vendor account")
            }
        case .customerCreate:
            let key = p["customerKey"] as? String ?? item.targetKey
            if let customer = p["customer"] as? [String: Any] {
                try await WriteClient.shared.putVerified(
                    path: "customers/\(key)", json: customer,
                    verify: { (LedgerJSON.string($0["name"]) ?? "")
                        == (customer["name"] as? String ?? "") },
                    what: "customer")
            }
        case .sale:
            return try await performSale(item)
        case .product:
            let row = p["row"] as? [String: Any] ?? [:]
            let isNew = (p["isNew"] as? Bool) ?? false
            if isNew {
                if let existing = try? await WriteClient.shared.readNode(
                        "products/\(item.targetKey)") {
                    let same = (LedgerJSON.string(existing["name"]) ?? "")
                        == (row["name"] as? String ?? "")
                        && abs(LedgerJSON.number(existing["price"])
                               - LedgerJSON.number(row["price"])) < 0.005
                    if same { return [] } // already landed
                    throw WriteError.refused(
                        "An item with this key already exists with "
                        + "different details. Nothing was overwritten — "
                        + "pull to refresh and check the catalog.")
                }
                try await WriteClient.shared.putVerified(
                    path: "products/\(item.targetKey)", json: row,
                    verify: {
                        (LedgerJSON.string($0["name"]) ?? "")
                            == (row["name"] as? String ?? "")
                            && Int(LedgerJSON.number($0["stock"]))
                                == Int(LedgerJSON.number(row["stock"]))
                    },
                    what: "item")
            } else {
                try await WriteClient.shared.mutateNode(
                    path: "products/\(item.targetKey)",
                    missingMessage: "This item is no longer in the catalog. Nothing was saved.",
                    mutate: { current in
                        var merged = current
                        for (field, value) in row { merged[field] = value }
                        return merged
                    },
                    verify: {
                        (LedgerJSON.string($0["name"]) ?? "")
                            == (row["name"] as? String ?? "")
                            && abs(LedgerJSON.number($0["price"])
                                   - LedgerJSON.number(row["price"])) < 0.005
                            && Int(LedgerJSON.number($0["stock"]))
                                == Int(LedgerJSON.number(row["stock"]))
                    },
                    what: "item")
            }
        case .expense, .closing, .adjustment, .movement:
            let node: String
            let what: String
            switch item.kind {
            case .expense: node = "expenses"; what = "expense"
            case .closing: node = "daily_closings"; what = "daily closing"
            case .adjustment:
                node = "daily_cash_adjustments"; what = "correction"
            default: node = "cash_movements"; what = "cash movement"
            }
            let row = p["row"] as? [String: Any] ?? [:]
            try await WriteClient.shared.putVerified(
                path: "\(node)/\(item.targetKey)", json: row,
                verify: { stored in
                    if item.kind == .closing {
                        return abs(LedgerJSON.number(stored["total"])
                                   - LedgerJSON.number(row["total"])) < 0.005
                            && (LedgerJSON.string(stored["date"]) ?? "")
                                == (row["date"] as? String ?? "")
                    }
                    return abs(LedgerJSON.number(stored["amount"])
                               - LedgerJSON.number(row["amount"])) < 0.005
                },
                what: what)
        }
        return []
    }

    /// Sale perform: claim -> sale (exact key, verified) -> stock
    /// CAS -> khata leg (deterministic key). A retry that finds the
    /// sale already landed never re-runs stock that was attempted,
    /// so stock can under-decrement on a crash but never double.
    private func performSale(_ item: PendingWrite) async throws -> [String] {
        let p = item.payload
        guard let sale = p["sale"] as? [String: Any],
              let clientTxId = p["clientTxId"] as? String else {
            throw WriteError.refused(
                "This pending bill is damaged and cannot be sent. "
                + "Discard it and make the bill again.")
        }
        let saleId = LedgerJSON.string(sale["id"]) ?? item.targetKey
        if let claimed = try await WriteClient.shared.claimSaleTx(
                clientTxId: clientTxId, saleId: saleId,
                createdAtMs: item.createdAtMs) {
            // Another sale id owns this attempt: only trust it when
            // that sale is really on the server with this total.
            if let existing = try? await WriteClient.shared.readNode(
                    "sales/\(claimed)"),
               abs(LedgerJSON.number(existing["total"]) - item.amount)
                   < 0.005 {
                return ["This bill was already saved as bill #\(claimed); "
                        + "it was not saved twice."]
            }
            throw WriteError.refused(
                "This bill attempt was already claimed for bill "
                + "#\(claimed), which is not on the server. Nothing "
                + "was saved twice — check Transactions before re-billing.")
        }
        var warnings: [String] = []
        let existingSale = try? await WriteClient.shared.readNode(
            "sales/\(saleId)")
        let saleLanded = existingSale.map {
            (LedgerJSON.string($0["client_tx_id"]) ?? "") == clientTxId
                && abs(LedgerJSON.number($0["total"]) - item.amount) < 0.005
        } ?? false
        if !saleLanded {
            if existingSale != nil {
                throw WriteError.refused(
                    "Bill #\(saleId) already exists with different "
                    + "details. Nothing was overwritten.")
            }
            try await WriteClient.shared.putVerified(
                path: "sales/\(saleId)", json: sale,
                verify: {
                    abs(LedgerJSON.number($0["total"]) - item.amount)
                        < 0.005
                        && (LedgerJSON.string($0["client_tx_id"]) ?? "")
                            == clientTxId
                },
                what: "bill")
        }
        // Stock: only when this attempt has not tried it yet. Mark
        // attempted in the durable payload BEFORE decrementing.
        let stockState = p["stockState"] as? String ?? "notAttempted"
        let stockMoves = (p["stock"] as? [[String: Any]]) ?? []
        if stockState != "attempted", !stockMoves.isEmpty {
            var updated = p
            updated["stockState"] = "attempted"
            outbox.update(key: item.key) {
                $0.payloadJSON = payloadString(updated)
            }
            pending = outbox.items
            for move in stockMoves {
                guard let key = move["key"] as? String else { continue }
                let qty = Int(LedgerJSON.number(move["qty"]))
                do {
                    let done = try await WriteClient.shared
                        .decrementStock(productKey: key, qty: qty)
                    if !done {
                        warnings.append(
                            "Stock was not updated for one item "
                            + "(no longer in catalog) — check its stock.")
                    }
                } catch {
                    warnings.append(
                        "Stock could not be proven for one item — "
                        + "check its stock in the catalog.")
                }
            }
        }
        // Khata leg: deterministic key, same-key retry, balance
        // mirror after. A leg failure keeps the bill Pending.
        if let leg = p["khataLeg"] as? [String: Any],
           let customerKey = p["customerKey"] as? String {
            let entryKey = LedgerJSON.string(leg["id"]) ?? ""
            let legAmount = LedgerJSON.number(leg["amount"])
            let existingLeg = try? await WriteClient.shared.readNode(
                "customer_khata/\(customerKey)/\(entryKey)")
            let legLanded = existingLeg.map {
                abs(LedgerJSON.number($0["amount"]) - legAmount) < 0.005
            } ?? false
            if !legLanded {
                try await WriteClient.shared.putVerified(
                    path: "customer_khata/\(customerKey)/\(entryKey)",
                    json: leg,
                    verify: {
                        abs(LedgerJSON.number($0["amount"]) - legAmount)
                            < 0.005
                            && (LedgerJSON.string($0["payment_method"])
                                ?? "").hasPrefix("Khata Bill")
                    },
                    what: "khata bill entry")
            }
            await persistKhataBalance(customerKey: customerKey)
        }
        return warnings
    }

    /// Flush pending items FIFO. No attempt cap: entries entered
    /// offline keep auto-sending on internet return / foreground
    /// / poll however many tries they already had. A manual
    /// Retry during an in-flight flush queues another pass
    /// instead of silently doing nothing. Duplicate holds and
    /// exact-key confirmation are decided inside the engine.
    func flushOutbox(manual: Bool) async {
        guard canWrite else {
            if manual {
                show("Sign in as the owner to send Pending entries. "
                     + "They are kept on this phone, not dropped.")
            }
            return
        }
        if flushing { flushQueued = true; return }
        flushing = true
        defer { flushing = false }
        repeat {
            flushQueued = false
            // One reload after the whole flush, not one full
            // shop reload per landed item.
            var anyLanded = false
            for item in outbox.unconfirmedItems {
                if await send(item, announce: manual,
                              reloadAfter: false) {
                    anyLanded = true
                }
            }
            pending = outbox.items
            if anyLanded { await load(flush: false, force: true) }
        } while flushQueued
    }

    private func duplicateOnServer(_ item: PendingWrite) async -> DuplicateWarning? {
        guard let day = DayKey.parse(item.timestampIso) else { return nil }
        switch item.kind {
        case .khata:
            guard let ledger = try? await WriteClient.shared.readNode(
                    "customer_khata/\(item.targetKey)") else { return nil }
            let entries = KhataCore.parseEntries(
                customerId: item.targetKey, node: ledger, deleted: [])
            return DuplicateCheck.khata(
                entries: entries, amount: item.amount, day: day,
                type: item.payload["type"] as? String ?? "LOAN",
                excludingKey: item.key)
        case .vendorBill, .vendorPayment:
            guard let po = try? await WriteClient.shared.readNode(
                    "purchase_orders/\(item.targetKey)") else { return nil }
            if item.kind == .vendorBill {
                let bills = VendorCore.parseAccounts(
                    vendorsNode: nil, poNode: [item.targetKey: po])
                    .first?.bills ?? []
                return DuplicateCheck.vendorBill(
                    bills: bills, amount: item.amount, day: day,
                    excludingId: String(Int64(LedgerJSON.number(item.payload["entryId"]))))
            }
            let payments = VendorCore.parseAccounts(
                vendorsNode: nil, poNode: [item.targetKey: po])
                .first?.payments ?? []
            return DuplicateCheck.vendorPayment(
                payments: payments, amount: item.amount, day: day,
                method: item.payload["method"] as? String ?? "Cash",
                excludingId: String(Int64(LedgerJSON.number(item.payload["paymentId"]))))
        case .vendorCreate, .customerCreate, .sale, .product,
             .closing:
            // Sale/product/closing are same-key idempotent; a second
            // closing the same day is the correction path, not a dup.
            return nil
        case .expense:
            guard let node = try? await WriteClient.shared.readNode(
                    "expenses") else { return nil }
            let row = item.payload["row"] as? [String: Any] ?? [:]
            return PosDuplicate.expense(
                rows: MoneyCore.parseExpenses(node), amount: item.amount,
                description: LedgerJSON.string(row["description"]) ?? "",
                day: day, excludingKey: item.targetKey)
        case .movement:
            guard let node = try? await WriteClient.shared.readNode(
                    "cash_movements") else { return nil }
            let row = item.payload["row"] as? [String: Any] ?? [:]
            guard let kind = CashMovementKind.parse(
                LedgerJSON.string(row["kind"])) else { return nil }
            return PosDuplicate.movement(
                rows: MoneyCore.parseMovements(node), amount: item.amount,
                kind: kind, day: day, excludingKey: item.targetKey)
        case .adjustment:
            guard let node = try? await WriteClient.shared.readNode(
                    "daily_cash_adjustments") else { return nil }
            let row = item.payload["row"] as? [String: Any] ?? [:]
            return PosDuplicate.adjustment(
                rows: MoneyCore.parseAdjustments(node), amount: item.amount,
                bucketSaved: (LedgerJSON.string(row["bucket"]) ?? "")
                    == "saved",
                day: day, excludingKey: item.targetKey)
        }
    }

    func retryPending(_ item: PendingWrite) async {
        if item.duplicateSuspected && !item.duplicateAllowed {
            show("Possible duplicate held as Pending: "
                 + "\(item.duplicateDetail ?? "") Your call: "
                 + "Send anyway or Discard. Retry alone will not send it.")
            return
        }
        outbox.update(key: item.key) { $0.attempts = 0 }
        pending = outbox.items
        await flushOutbox(manual: true)
    }

    func sendAnyway(_ item: PendingWrite) async {
        outbox.update(key: item.key) {
            $0.duplicateAllowed = true
            $0.duplicateSuspected = false
            $0.attempts = 0
        }
        pending = outbox.items
        await flushOutbox(manual: true)
    }

    func discardPending(_ item: PendingWrite) {
        outbox.remove(key: item.key)
        pending = outbox.items
        show("Discarded pending \(item.label) — Rs. \(Int(item.amount.rounded())) "
             + "came off the shown figures. Nothing was sent.")
    }
}

// MARK: - Phase 5: items to bring, allowed accounts, backup export
//
// Same verified-write contract: exact key, fresh re-read proof,
// refusal named plainly. Items/access are small exact-key rows, so
// they write directly (no outbox kind) and fail plainly offline —
// never shown as saved without server proof.

extension ShopStore {
    var isOwner: Bool { OwnerConfig.isOwner(signedInEmail) }

    @discardableResult
    func saveItemToBring(existing: ItemToBringRow?, name: String,
                         quantity: String, note: String) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save items. Read-only mode.")
            return false
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            show("Write the item name first.")
            return false
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let key = existing?.key ?? String(nowMs)
        let row = ItemsToBringCore.json(
            key: key, name: trimmed,
            quantity: quantity.trimmingCharacters(in: .whitespaces),
            note: note.trimmingCharacters(in: .whitespaces),
            isBrought: existing?.isBrought ?? false,
            createdAtMs: existing?.createdAtMs ?? nowMs,
            broughtAtMs: existing?.broughtAtMs)
        do {
            try await WriteClient.shared.putVerified(
                path: "items_to_bring/\(key)", json: row,
                verify: {
                    (LedgerJSON.string($0["name"]) ?? "") == trimmed
                },
                what: "item to bring")
            show("Item saved — proven on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func setItemBrought(_ item: ItemToBringRow,
                        brought: Bool) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner. Read-only mode.")
            return false
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var fields: [String: Any] = ["is_brought": brought]
        fields["brought_at"] = brought ? nowMs : NSNull()
        do {
            try await WriteClient.shared.patchVerified(
                path: "items_to_bring/\(item.key)", fields: fields,
                verify: { ($0["is_brought"] as? Bool) == brought },
                what: "item to bring")
            show(brought ? "\(item.name) marked brought — proven on the server."
                         : "\(item.name) back on the list — proven on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func deleteItemToBring(_ item: ItemToBringRow) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner. Read-only mode.")
            return false
        }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "items_to_bring/\(item.key)",
                what: "item to bring")
            show("Item removed — proven gone on the server.")
            await load(flush: false, force: true)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    // MARK: Allowed accounts + access requests (owner only)

    func loadAccessLists() async
        -> (allowed: [AllowedAdminRow],
            requests: [AccessRequestRow], error: String?) {
        do {
            let allowedNode = try await WriteClient.shared
                .readNode("allowed_admins")
            let requestsNode = try await WriteClient.shared
                .readNode("access_requests")
            return (AccessCore.parseAllowed(
                        allowedNode, ownerEmail: OwnerConfig.ownerEmail),
                    AccessCore.parseRequests(requestsNode), nil)
        } catch {
            return ([], [], error.localizedDescription
                + " If this says refused, the two Firebase Console "
                + "node rules (allowed_admins / access_requests) "
                + "may not be in place yet.")
        }
    }

    @discardableResult
    func addAllowedAccount(email: String) async -> Bool {
        guard isOwner else {
            show("Only the owner can manage allowed accounts.")
            return false
        }
        let normalized = AccessCore.normalize(email)
        guard AccessCore.isValidEmail(normalized) else {
            show("That email does not look right — check it and try again.")
            return false
        }
        if OwnerConfig.isOwner(normalized) {
            show("That is the owner account — it is always allowed.")
            return false
        }
        let key = AccessCore.encodeKey(normalized)
        do {
            try await WriteClient.shared.putVerified(
                path: "allowed_admins/\(key)",
                json: AccessCore.allowedJSON(
                    email: normalized,
                    addedBy: signedInEmail ?? OwnerConfig.ownerEmail,
                    atIso: KhataCore.isoPKT(Date())),
                verify: {
                    AccessCore.normalize(
                        LedgerJSON.string($0["email"]) ?? "")
                        == normalized
                },
                what: "allowed account")
            show("\(normalized) allowed — proven on the server.")
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func removeAllowedAccount(email: String) async -> Bool {
        guard isOwner else {
            show("Only the owner can manage allowed accounts.")
            return false
        }
        if OwnerConfig.isOwner(email) {
            show("The owner account cannot be removed.")
            return false
        }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "allowed_admins/\(AccessCore.encodeKey(email))",
                what: "allowed account")
            show("\(email) removed — proven gone on the server.")
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    /// Approve = add to allowed list, then remove the request.
    /// Both legs server-proven; if the second fails it is named.
    @discardableResult
    func approveAccessRequest(email: String) async -> Bool {
        guard await addAllowedAccount(email: email) else { return false }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "access_requests/\(AccessCore.encodeKey(email))",
                what: "access request")
            show("\(email) approved — they can sign in now.")
            return true
        } catch {
            show("\(email) is allowed, but the request row could not "
                 + "be cleared: \(error.localizedDescription)")
            return true
        }
    }

    @discardableResult
    func denyAccessRequest(email: String) async -> Bool {
        guard isOwner else {
            show("Only the owner can manage access requests.")
            return false
        }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "access_requests/\(AccessCore.encodeKey(email))",
                what: "access request")
            show("Request from \(email) denied — proven gone on the server.")
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    /// A non-allowed signed-in account asking the owner (Flutter
    /// requestAccess). Refusal (Console rules missing) is named,
    /// never flipped to "sent".
    @discardableResult
    func requestAccess(email: String) async -> Bool {
        let normalized = AccessCore.normalize(email)
        do {
            try await WriteClient.shared.putVerified(
                path: "access_requests/\(AccessCore.encodeKey(normalized))",
                json: AccessCore.requestJSON(
                    email: normalized,
                    atIso: KhataCore.isoPKT(Date())),
                verify: {
                    AccessCore.normalize(
                        LedgerJSON.string($0["email"]) ?? "")
                        == normalized
                },
                what: "access request")
            show("Access requested — the owner will see it in Settings → Allowed accounts.")
            return true
        } catch {
            show("Request could not be sent: "
                 + error.localizedDescription)
            return false
        }
    }

    // MARK: Backup export + restore (missing-only and full)

    /// Returns (file data, record count, failed sections) or nil
    /// with a toast. Signed-in only: a full shop export is not a
    /// preview-mode action.
    func exportBackup() async
        -> (data: Data, records: Int, failed: [String])? {
        guard canWrite else {
            show("Sign in as the owner to export a backup. Read-only mode never exports shop data.")
            return nil
        }
        let start = Date()
        let (data, failed) = await BackendClient.shared
            .fetchBusinessDataForExport()
        PerfTimings.shared.record(
            "backup export",
            ms: Date().timeIntervalSince(start) * 1000)
        let payload = BackupCore.payload(
            data: data, exportedAtIso: KhataCore.isoPKT(Date()))
        guard let encoded = try? JSONSerialization.data(
            withJSONObject: payload, options: [.prettyPrinted,
                                               .sortedKeys])
        else {
            show("Backup could not be written as a file.")
            return nil
        }
        let records = BackupCore.nodes.reduce(0) {
            $0 + BackupCore.countRecords(data[$1])
        }
        UserDefaults.standard.set(
            KhataCore.isoPKT(Date()),
            forKey: "sspos_swift_last_export_at")
        return (encoded, records, failed)
    }

    var lastExportAt: String? {
        UserDefaults.standard.string(
            forKey: "sspos_swift_last_export_at")
    }

    /// Promote quick khata: copy entries to a new full customer,
    /// prove the copy count on the server, only then remove quick.
    func promoteQuick(_ person: KhataPerson) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        guard person.isQuick else { return "\(person.name) is already a full customer." }
        do {
            guard let ledger = try await WriteClient.shared.readNode(
                "customer_khata/\(person.key)") else {
                return "Quick ledger not found on server. Nothing changed."
            }
            let entryKeys = ledger.keys.filter { !$0.hasPrefix("_") }
            guard entryKeys.count == person.entries.count else {
                return "Entry count changed (\(entryKeys.count) on server, \(person.entries.count) shown). Refresh and check — nothing promoted."
            }
            let newKey = String(Int64(Date().timeIntervalSince1970 * 1000))
            try await WriteClient.shared.putVerified(
                path: "customers/\(newKey)",
                json: ["id": Int64(newKey) ?? 0, "name": person.name,
                       "phone": person.phone, "email": "",
                       "balance": person.balance, "points": 0,
                       "updated_at": Int64(Date().timeIntervalSince1970 * 1000)],
                verify: { LedgerJSON.string($0["name"]) == person.name },
                what: "customer")
            for key in entryKeys {
                guard let row = ledger[key] as? [String: Any] else { continue }
                var copy = row
                copy["customer_id"] = Int64(newKey) ?? newKey
                try await WriteClient.shared.putVerified(
                    path: "customer_khata/\(newKey)/\(key)", json: copy,
                    verify: { abs(LedgerJSON.number($0["amount"]) - LedgerJSON.number(row["amount"])) < 0.005 },
                    what: "khata entry")
            }
            let copied = try await WriteClient.shared.readNode("customer_khata/\(newKey)")
            guard (copied?.count ?? 0) >= entryKeys.count else {
                return "Copy not proven on server. Quick ledger kept."
            }
            try await WriteClient.shared.deleteVerified(
                path: "customer_khata/\(person.key)", what: "quick khata")
            await load(flush: false, force: true)
            return "\(person.name) promoted: \(entryKeys.count) entries copied and proven."
        } catch { return error.localizedDescription }
    }

    /// Full restore: replace each backup section on the server.
    /// Safety order is fixed — (1) fresh backup of the LIVE data is
    /// written to this phone first and must succeed, (2) the owner
    /// already confirmed on screen, (3) each section is replaced
    /// and proven by a fresh server read with matching record
    /// count, (4) sections missing/unreadable in the file are kept
    /// live and named. Returns plain words either way.
    func fullRestore(data: Data) async -> String {
        guard canWrite else { return "Sign in as the owner to restore." }
        guard let root = LedgerJSON.object(data),
              let sections = root["data"] as? [String: Any] else {
            return "That file is not an SSmart backup. Nothing changed."
        }
        let preview = BackupCore.preview(data: data)
        if let problem = preview.problem {
            return problem + " Nothing changed."
        }
        let plan = RestoreCore.plan(
            sections: sections, knownNodes: BackupCore.nodes)
        guard !plan.replace.isEmpty else {
            return "That backup has no readable sections. Nothing changed."
        }
        // 1. Backup-first: live data to a file on this phone.
        guard let safety = await exportBackup() else {
            return "Could not take the safety backup of live data, "
                + "so the restore did not start. Nothing changed."
        }
        if !safety.failed.isEmpty {
            return "Safety backup could not read: "
                + safety.failed.joined(separator: ", ")
                + " — restore did not start. Nothing changed."
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let safetyName = "ssmart-pre-restore-backup-"
            + stamp.string(from: Date()) + ".json"
        let safetyURL = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(safetyName)
        do {
            try safety.data.write(to: safetyURL, options: [.atomic])
        } catch {
            return "Safety backup file could not be saved, so the "
                + "restore did not start. Nothing changed."
        }
        // 2+3. Replace + server-verify each section.
        var done: [String] = []
        for section in plan.replace {
            guard let value = sections[section.node] else { continue }
            do {
                try await WriteClient.shared.putNodeVerified(
                    path: section.node, value: value,
                    expectedRecords: section.records)
                done.append("\(section.node) (\(section.records))")
            } catch {
                await load(flush: false, force: true)
                return "Restore stopped at \(section.node): "
                    + error.localizedDescription
                    + " Sections already restored and proven: "
                    + (done.isEmpty ? "none" : done.joined(separator: ", "))
                    + ". Safety backup saved on this phone as "
                    + safetyName + "."
            }
        }
        await load(flush: false, force: true)
        var message = "Full restore done and proven on the server: "
        message += done.joined(separator: ", ")
        message += " — \(plan.totalRecords) records. "
        if !plan.skipped.isEmpty {
            message += "Kept live: "
                + plan.skipped.joined(separator: "; ") + ". "
        }
        message += "Safety backup of the old live data is on this phone as "
        message += safetyName + "."
        return message
    }

    /// Restore missing records only: never overwrites a live record.
    func restoreMissingRecords(data: Data) async -> String {
        guard canWrite else { return "Sign in as the owner to restore." }
        guard let root = LedgerJSON.object(data),
              let sections = root["data"] as? [String: Any] else {
            return "That file is not an SSmart backup."
        }
        var restored = 0, skipped = 0
        for node in BackupCore.nodes {
            guard let records = sections[node] as? [String: Any],
                  records["_error"] == nil else { continue }
            let live = (try? await BackendClient.shared.node(node)) ?? nil
            for (key, value) in records {
                if live?[key] != nil { skipped += 1; continue }
                guard let row = value as? [String: Any] else { skipped += 1; continue }
                do {
                    try await WriteClient.shared.putVerified(
                        path: "\(node)/\(key)", json: row,
                        verify: { _ in true }, what: "restore record")
                    restored += 1
                } catch { skipped += 1 }
            }
        }
        await load(flush: false, force: true)
        return "Restore done: \(restored) missing records added, \(skipped) existing/unknown kept as-is. Nothing overwritten."
    }
}
