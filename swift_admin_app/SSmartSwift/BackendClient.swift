import Foundation

/// RTDB REST reads of the same nodes the Flutter app uses.
/// Signed-in owner/allowed token when present, else the anonymous
/// session (read-only mode). Writes live in WriteClient and
/// require the signed-in token — preview never writes.
actor BackendClient {
    static let shared = BackendClient()
    private var anonymousToken: String?
    private var tokenTask: Task<String, Error>?
    /// Parsed-node cache. purchase_orders is ~32 MB on the wire
    /// (bill photos); re-downloading + stripping it on every
    /// 60s poll and every SSE change was the main slowness.
    /// It is reused for 5 minutes unless forced (pull-refresh /
    /// after this phone's own write).
    private var nodeCache: [String: (at: Date, value: [String: Any]?)] = [:]
    private var paymentsCache: (at: Date, value: [VendorPaymentInput])?
    private var vendorRefreshInFlight = false
    /// Bounded session: URLSession.shared waits for connectivity
    /// and trickles on weak shop signal for minutes, which read
    /// as Updating forever. Fail fast; retry policy recovers.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 100
        config.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: config)
    }()

    private func token() async throws -> String {
        if let signedIn = await AuthSession.shared.validIdToken() {
            return signedIn
        }
        if let anonymousToken { return anonymousToken }
        if let tokenTask { return try await tokenTask.value }
        let task = Task<String, Error> {
            var req = URLRequest(url: URL(string:
                "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(BackendConfig.apiKey)")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 10
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(#"{"returnSecureToken":true}"#.utf8)
            let (data, response) = try await Self.session.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw NSError(domain: "SSmartSwift", code: 401, userInfo: [
                    NSLocalizedDescriptionKey: "Shop sign-in for reading failed. Check internet and tap Retry."])
            }
            struct Resp: Decodable { let idToken: String }
            return try JSONDecoder().decode(Resp.self, from: data).idToken
        }
        tokenTask = task
        defer { tokenTask = nil }
        let value = try await task.value
        anonymousToken = value
        return value
    }

    /// Current auth token for the live SSE streams (signed-in when
    /// present, else the anonymous read session).
    func currentToken() async -> String? {
        try? await token()
    }

    /// GET one RTDB node as raw JSON object (nil when empty).
    /// Shop loads strip huge embedded strings (base64 bill
    /// photos in purchase_orders, ~32 MB live) before parsing;
    /// backup export passes stripHugeStrings: false so a backup
    /// keeps every bill photo.
    func node(_ path: String,
              stripHugeStrings: Bool = true) async throws -> [String: Any]? {
        let auth = try await token()
        let encoded = path.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? path
        let url = URL(string: "\(BackendConfig.databaseURL)/\(encoded).json?auth=\(auth)")!
        var req = URLRequest(url: url)
        // purchase_orders is ~32 MB: on shop internet it can
        // legitimately take over a minute. The old 25s timeout
        // + unconditional retry re-downloaded it forever and
        // the dashboard never left "Loading shop figures".
        let isBig = path == "purchase_orders"
        // customer_khata is ~410 KB live: 15s is generous and a
        // dead connection fails into the sequential retry fast
        // instead of holding Updating for 30s+ per round.
        req.timeoutInterval = isBig ? 90
            : (path.hasSuffix("/payments") ? 20 : 15)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await Self.session.data(for: req)
        } catch let error as URLError where error.code == .timedOut || isBig {
            throw error // never retry a timeout or the big node
        } catch {
            (data, response) = try await Self.session.data(for: req)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "SSmartSwift", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey:
                              "Read failed (\(http.statusCode)) for \(path)"])
        }
        if data == Data("null".utf8) { return nil }
        let body = stripHugeStrings
            ? HugeStringStripper.strip(data) : data
        // Only top-level shop nodes are ever read back from disk;
        // subnode saves (per-PO payments) leaked files + sync I/O.
        if stripHugeStrings, Self.shopPaths.contains(path) {
            Self.diskSave(path, body)
        }
        // Array-shaped nodes (vendor payments lists) wrap to
        // index-keyed objects instead of vanishing as nil.
        return ShopData.nodeObject(body)
    }

    /// Fetch ONE stored string (a single bill photo) — never the
    /// whole purchase_orders node. Returns nil when absent.
    func rawString(_ path: String) async throws -> String? {
        let auth = try await token()
        let encoded = path.split(separator: "/").map {
            String($0).addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
        let url = URL(string: "\(BackendConfig.databaseURL)/\(encoded).json?auth=\(auth)")!
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await Self.session.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "SSmartSwift", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey:
                              "Photo read failed (\(http.statusCode)). Check internet and tap Retry."])
        }
        if data == Data("null".utf8) { return nil }
        return try JSONSerialization.jsonObject(
            with: data, options: [.allowFragments]) as? String
    }

    /// One vendor bill/receipt photo, fetched only on tap:
    /// purchase_orders/<po>/<field>/<row>/bill_url (or the PO's
    /// own bill_url when field is nil). A receipt_url fallback
    /// covers payment rows stored under that name.
    func billPhoto(poKey: String, field: String?,
                   sourceKey: String?) async throws -> String? {
        if let field, let sourceKey, !sourceKey.isEmpty {
            if let v = try await rawString(
                "purchase_orders/\(poKey)/\(field)/\(sourceKey)/bill_url"),
               !v.isEmpty { return v }
            return try await rawString(
                "purchase_orders/\(poKey)/\(field)/\(sourceKey)/receipt_url")
        }
        return try await rawString("purchase_orders/\(poKey)/bill_url")
    }

    // MARK: Disk cache (instant figures on open)
    // Stripped node JSON on disk: last good shop data shows
    // immediately on launch while the network refresh runs.
    private static var diskDir: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("node-cache")
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }
    private static let diskQueue = DispatchQueue(
        label: "ssmart.nodecache", qos: .utility)
    private static var diskHashes: [String: Int] = [:]
    private static let diskHashLock = NSLock()
    private static func diskSave(_ path: String, _ data: Data) {
        // Hash-skip + background write: reading the whole cached
        // file back and atomic-writing on the actor per load
        // serialized every concurrent fetch behind disk I/O.
        var hasher = Hasher()
        hasher.combine(data.count)
        hasher.combine(data.prefix(4096))
        hasher.combine(data.suffix(4096))
        let hash = hasher.finalize()
        diskHashLock.lock()
        let unchanged = diskHashes[path] == hash
        if !unchanged { diskHashes[path] = hash }
        diskHashLock.unlock()
        if unchanged { return }
        let name = path.replacingOccurrences(of: "/", with: "_")
        let url = diskDir.appendingPathComponent(name)
        diskQueue.async {
            try? data.write(to: url, options: .atomic)
        }
    }
    private static func diskLoad(_ path: String) -> [String: Any]? {
        let name = path.replacingOccurrences(of: "/", with: "_")
        guard let data = try? Data(contentsOf:
            diskDir.appendingPathComponent(name)) else { return nil }
        return ShopData.nodeObject(data)
    }

    struct LoadResult {
        var inputs: ShopInputs
        /// Nodes that failed to load — figures may be incomplete and
        /// the dashboard says so, never silently zeroes them.
        var failedNodes: [String]
        /// Nodes served from cache after a failed refresh.
        /// Figures are complete; this is NOT an error banner.
        var degradedNodes: [String] = []
        /// False only when vendor payments (or another figure
        /// node) are missing with no cache to fall back on.
        /// Opening/closing balances must never publish then:
        /// without vendor payments the Dec 28 opening read
        /// Rs. 250,371 instead of Rs. 11,750.
        var figuresComplete: Bool = true
        var people: [KhataPerson] = []
        var vendors: [VendorAccount] = []
        var products: [ProductRow] = []
        var expenses: [ExpenseRow] = []
        var closings: [ClosingRow] = []
        var adjustments: [AdjustmentRow] = []
        var movements: [MovementRow] = []
        var transactions: [TransactionRow] = []
        var itemsToBring: [ItemToBringRow] = []
    }

    /// All dashboard nodes, concurrently. A refused optional node
    /// (adjustments/movements rules) degrades to empty + named in
    /// failedNodes, exactly like Flutter's stream degrade.
    /// Last good figures from disk, nil on first ever run.
    func cachedShopInputs() -> LoadResult? {
        var nodes: [String: [String: Any]?] = [:]
        for path in Self.shopPaths { nodes[path] = Self.diskLoad(path) }
        guard nodes["sales"] != nil || nodes["customer_khata"] != nil
        else { return nil }
        return Self.makeResult(nodes: nodes, failed: [],
                               vendorPayments: Self.diskLoadVendorPayments())
    }

    static let shopPaths = ["sales", "expenses", "purchase_orders",
        "customer_khata", "deleted_khata_entries", "daily_closings",
        "daily_cash_adjustments", "cash_movements", "customers",
        "vendors", "products", "items_to_bring"]

    /// Vendor payments WITHOUT the 32 MB purchase_orders node:
    /// shallow PO keys, then each PO's payments subnode only
    /// (~8 MB with photos, stripped before parse), concurrently.
    /// These payments are figure-critical (saved/online vendor
    /// outflows build the opening chain), so they are essential
    /// — the old essential-first publish skipped them and the
    /// opening inflated by every December vendor payment.
    /// Extracted payments are disk-cached (small JSON) so the
    /// first publish is instant and a failed refresh keeps the
    /// last good chain instead of wrong figures.
    private static func vendorNameMap(
        _ vendorsNode: [String: Any]?) -> [String: String] {
        var map: [String: String] = [:]
        for (key, row) in ShopData.rows(vendorsNode) {
            if let name = ShopData.string(row["name"]) {
                map[key] = name
            }
        }
        return map
    }

    private func fetchVendorPayments() async -> [VendorPaymentInput]? {
        do {
            let auth = try await token()
            var req = URLRequest(url: URL(string:
                "\(BackendConfig.databaseURL)/purchase_orders.json?auth=\(auth)&shallow=true")!)
            req.timeoutInterval = 30
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await Self.session.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let keys = try JSONSerialization.jsonObject(with: data)
                    as? [String: Any] else { return nil }
            let poKeys = Array(keys.keys)
            var payments: [VendorPaymentInput] = []
            var failedKeys: [String] = []
            // Bounded concurrency (6): unbounded N+1 held every
            // PO's payment photos in memory at once. Vendor name
            // comes from the cached vendors node, not a second
            // request per PO.
            let vendorNames = Self.vendorNameMap(
                nodeCache["vendors"]?.value
                    ?? Self.diskLoad("vendors"))
            var index = 0
            await withTaskGroup(
                of: (String, [String: Any]?, Bool).self) { group in
                func enqueueNext() {
                    guard index < poKeys.count else { return }
                    let poKey = poKeys[index]
                    index += 1
                    group.addTask {
                        do {
                            let node = try await self.node(
                                "purchase_orders/\(poKey)/payments")
                            return (poKey, node, true)
                        } catch {
                            return (poKey, nil, false)
                        }
                    }
                }
                for _ in 0..<min(4, poKeys.count) { enqueueNext() }
                for await (poKey, node, ok) in group {
                    enqueueNext()
                    if !ok { failedKeys.append(poKey); continue }
                    for (_, pay) in ShopData.rows(node) {
                        payments.append(VendorPaymentInput(
                            amount: ShopData.number(pay["amount"]),
                            paymentMethod: ShopData.string(
                                pay["payment_method"]),
                            timestamp: ShopData.string(
                                pay["timestamp"]) ?? "",
                            vendorName: vendorNames[poKey] ?? ""))
                    }
                }
            }
            // One slow PO on shop internet used to fail the
            // whole payments list (all-or-nothing) and put the
            // "Vendor payments could not load" warning on every
            // page. Retry only the failed POs once, gently.
            for poKey in failedKeys {
                do {
                    let node = try await self.node(
                        "purchase_orders/\(poKey)/payments")
                    for (_, pay) in ShopData.rows(node) {
                        payments.append(VendorPaymentInput(
                            amount: ShopData.number(pay["amount"]),
                            paymentMethod: ShopData.string(
                                pay["payment_method"]),
                            timestamp: ShopData.string(
                                pay["timestamp"]) ?? "",
                            vendorName: vendorNames[poKey] ?? ""))
                    }
                } catch {
                    // A partial payments list would silently
                    // corrupt the opening chain — only a
                    // complete list is usable.
                    return nil
                }
            }
            Self.diskSaveVendorPayments(payments)
            paymentsCache = (Date(), payments)
            return payments
        } catch {
            return nil
        }
    }

    private static func diskSaveVendorPayments(
        _ payments: [VendorPaymentInput]) {
        let rows: [[String: Any]] = payments.map {
            ["amount": $0.amount,
             "payment_method": $0.paymentMethod ?? "",
             "timestamp": $0.timestamp,
             "vendor_name": $0.vendorName]
        }
        if let data = try? JSONSerialization.data(withJSONObject: rows) {
            try? data.write(
                to: diskDir.appendingPathComponent("vendor_payments"),
                options: .atomic)
        }
    }

    private static func diskLoadVendorPayments()
        -> [VendorPaymentInput]? {
        guard let data = try? Data(contentsOf:
                diskDir.appendingPathComponent("vendor_payments")),
              let rows = try? JSONSerialization.jsonObject(with: data)
                as? [[String: Any]], !rows.isEmpty else { return nil }
        return rows.map {
            VendorPaymentInput(
                amount: ShopData.number($0["amount"]),
                paymentMethod: ShopData.string($0["payment_method"]),
                timestamp: ShopData.string($0["timestamp"]) ?? "",
                vendorName: ShopData.string($0["vendor_name"]) ?? "")
        }
    }

    func loadShopInputs(
        force: Bool = false,
        onEssential: (@Sendable (LoadResult) -> Void)? = nil
    ) async -> LoadResult {
        let paths = Self.shopPaths
        var nodes: [String: [String: Any]?] = [:]
        var failed: [String] = []
        var degraded: [String] = []
        // Full purchase_orders (vendor bills/photos) is NOT
        // figure-critical and is ~32 MB: 5-minute cache, and a
        // pull-refresh does not re-download it while fresh.
        // Vendor PAYMENTS are figure-critical and ride the
        // lightweight payments fetch below on every load.
        var toFetch = paths
        if let hit = nodeCache["purchase_orders"],
           Date().timeIntervalSince(hit.at) < 900 {
            nodes["purchase_orders"] = hit.value
            toFetch.removeAll { $0 == "purchase_orders" }
        }
        let essential = toFetch.filter { $0 != "purchase_orders" }
        func fetch(_ list: [String], concurrency: Int = 4) async {
            // Bounded concurrency: 11 essential nodes + the
            // payments fetch all at once on shop internet made
            // single nodes (customer_khata, 400 KB) fail and
            // degrade the whole load to a saved copy.
            await withTaskGroup(of: (String, [String: Any]?, Bool).self) { group in
                var index = 0
                func enqueueNext() {
                    guard index < list.count else { return }
                    let path = list[index]; index += 1
                    group.addTask {
                        do { return (path, try await self.node(path), true) }
                        catch { return (path, nil, false) }
                    }
                }
                for _ in 0..<min(concurrency, list.count) { enqueueNext() }
                for await (path, value, ok) in group {
                    enqueueNext()
                    if ok {
                        nodes[path] = value
                        nodeCache[path] = (Date(), value)
                        degraded.removeAll { $0 == path }
                        failed.removeAll { $0 == path }
                    } else if let hit = nodeCache[path] {
                        nodes[path] = hit.value
                        if !degraded.contains(path) { degraded.append(path) }
                    } else if let disk = Self.diskLoad(path) {
                        nodes[path] = disk
                        if !degraded.contains(path) { degraded.append(path) }
                    } else {
                        nodes[path] = nil
                        if !failed.contains(path) { failed.append(path) }
                    }
                }
            }
        }
        // Retry failed essential nodes sequentially, khata
        // first, before declaring a saved-copy degrade. A
        // timeout previously got NO retry at all, and the
        // immediate in-node retry ran in the same congestion.
        func retryEssential() async {
            for round in 0..<RefreshRetryPolicy.maxRounds {
                let order = RefreshRetryPolicy.retryOrder(
                    failed: failed, degraded: degraded)
                    .filter { essential.contains($0) }
                if order.isEmpty { return }
                try? await Task.sleep(nanoseconds: UInt64(
                    RefreshRetryPolicy.backoffSeconds(round: round)
                        * 1_000_000_000))
                for path in order {
                    if let value = try? await node(path) {
                        nodes[path] = value
                        nodeCache[path] = (Date(), value)
                        degraded.removeAll { $0 == path }
                        failed.removeAll { $0 == path }
                    }
                }
            }
        }
        // Essential nodes first, alone: the payments fetch
        // (shallow + per-PO photo-heavy subnodes) used to run
        // beside them and starve customer_khata on shop
        // internet. Cached payments still publish figures
        // early below; fresh payments follow.
        _ = force
        let priority = RefreshRetryPolicy.priorityNodes
            .filter { essential.contains($0) }
        let rest = essential.filter { !priority.contains($0) }
        await fetch(priority)
        await fetch(rest)
        await retryEssential()
        let cachedPayments = paymentsCache?.value
            ?? Self.diskLoadVendorPayments()
        if nodes["purchase_orders"] == nil {
            nodes["purchase_orders"] =
                nodeCache["purchase_orders"]?.value
                ?? Self.diskLoad("purchase_orders")
        }
        // Essential result returns NOW. Vendor payments
        // (~8.5 MB of photo-heavy subnodes live) and the full
        // purchase_orders node (~32 MB) refresh in the
        // background and publish through the same callback —
        // waiting for them before returning kept "Updating
        // from server / saved copy" on Khata for minutes on
        // shop internet and queued every retry behind them
        // (2 Jan screenshot), even though customer_khata
        // itself is ~410 KB and reads in under a second.
        let essentialResult = Self.makeResult(
            nodes: nodes, failed: failed.sorted(),
            degraded: degraded.sorted(),
            vendorPayments: cachedPayments)
        onEssential?(essentialResult)
        let paymentsAge = paymentsCache.map {
            Date().timeIntervalSince($0.at) }
        let poAge = nodeCache["purchase_orders"].map {
            Date().timeIntervalSince($0.at) }
        if RefreshRetryPolicy.vendorRefreshDue(
            paymentsAge: paymentsAge, purchaseOrdersAge: poAge),
           !vendorRefreshInFlight {
            vendorRefreshInFlight = true
            let snapshotNodes = nodes
            let snapshotFailed = failed
            let snapshotDegraded = degraded
            Task {
                await self.refreshVendorPhase(
                    nodes: snapshotNodes, failed: snapshotFailed,
                    degraded: snapshotDegraded,
                    onUpdate: onEssential)
            }
        }
        return essentialResult
    }

    /// Background vendor phase: fresh payments + full PO node,
    /// merged over the essential snapshot that spawned it and
    /// published via callback. Caches update either way, so
    /// the next essential load starts from fresh vendor data.
    private func refreshVendorPhase(
        nodes: [String: [String: Any]?], failed: [String],
        degraded: [String],
        onUpdate: (@Sendable (LoadResult) -> Void)?
    ) async {
        defer { vendorRefreshInFlight = false }
        var nodes = nodes
        var degraded = degraded
        let cachedPayments = paymentsCache?.value
            ?? Self.diskLoadVendorPayments()
        var payments = cachedPayments
        let paymentsAge = paymentsCache.map {
            Date().timeIntervalSince($0.at) }
        if (paymentsAge ?? .infinity)
            > RefreshRetryPolicy.paymentsRefreshSeconds {
            if let fresh = await fetchVendorPayments() {
                payments = fresh
            } else if cachedPayments != nil,
                      !degraded.contains("vendor payments") {
                degraded.append("vendor payments")
            }
        }
        let poAge = nodeCache["purchase_orders"].map {
            Date().timeIntervalSince($0.at) }
        if (poAge ?? .infinity)
            > RefreshRetryPolicy.purchaseOrdersRefreshSeconds {
            if let po = try? await node("purchase_orders") {
                nodes["purchase_orders"] = po
                nodeCache["purchase_orders"] = (Date(), po)
            }
        }
        if payments == nil,
           let poNode = nodes["purchase_orders"] ?? nil {
            let derived = ShopData.parseVendorPayments(poNode)
            if !derived.isEmpty {
                Self.diskSaveVendorPayments(derived)
                paymentsCache = (Date(), derived)
                payments = derived
            }
        }
        onUpdate?(Self.makeResult(
            nodes: nodes, failed: failed.sorted(),
            degraded: degraded.sorted(), vendorPayments: payments))
    }

    private static func makeResult(
        nodes: [String: [String: Any]?], failed: [String],
        degraded: [String] = [],
        vendorPayments: [VendorPaymentInput]? = nil
    ) -> LoadResult {
        var inputs = ShopInputs()
        inputs.sales = ShopData.parseSales(nodes["sales"] ?? nil)
        inputs.expenses = ShopData.parseExpenses(nodes["expenses"] ?? nil)
        // Fresh/cached payments list wins; full PO is the fallback.
        inputs.vendorPayments = vendorPayments
            ?? ShopData.parseVendorPayments(nodes["purchase_orders"] ?? nil)
        let figuresComplete = !inputs.vendorPayments.isEmpty
            && nodes["sales"] != nil && nodes["customer_khata"] != nil
            && nodes["daily_closings"] != nil
        var failed = failed
        // Name only what is actually missing: blaming vendor
        // payments when sales/khata/closings timed out sent
        // the warning to the wrong place.
        if inputs.vendorPayments.isEmpty,
           !failed.contains("vendor payments") {
            failed.append("vendor payments")
        }
        for path in ["sales", "customer_khata", "daily_closings"]
        where nodes[path] == nil && !failed.contains(path) {
            failed.append(path)
        }
        inputs.khata = ShopData.parseKhata(nodes["customer_khata"] ?? nil,
                                           deletedNode: nodes["deleted_khata_entries"] ?? nil)
        inputs.closings = ShopData.parseClosings(nodes["daily_closings"] ?? nil)
        inputs.adjustments = ShopData.parseAdjustments(nodes["daily_cash_adjustments"] ?? nil)
        inputs.movements = ShopData.parseMovements(nodes["cash_movements"] ?? nil)
        let people = KhataCore.parsePeople(
            customersNode: nodes["customers"] ?? nil,
            khataNode: nodes["customer_khata"] ?? nil,
            deletedNode: nodes["deleted_khata_entries"] ?? nil)
        let vendors = VendorCore.parseAccounts(
            vendorsNode: nodes["vendors"] ?? nil,
            poNode: nodes["purchase_orders"] ?? nil)
        return LoadResult(
            inputs: inputs, failedNodes: failed,
            degradedNodes: degraded, figuresComplete: figuresComplete,
            people: people, vendors: vendors,
            products: CatalogCore.parseProducts(nodes["products"] ?? nil),
            expenses: MoneyCore.parseExpenses(nodes["expenses"] ?? nil),
            closings: MoneyCore.parseClosings(nodes["daily_closings"] ?? nil),
            adjustments: MoneyCore.parseAdjustments(
                nodes["daily_cash_adjustments"] ?? nil),
            movements: MoneyCore.parseMovements(
                nodes["cash_movements"] ?? nil),
            transactions: TransactionCore.parseSales(nodes["sales"] ?? nil),
            itemsToBring: ItemsToBringCore.parse(
                nodes["items_to_bring"] ?? nil))
    }
}


extension BackendClient.LoadResult: @unchecked Sendable {}

extension BackendClient {
    /// Whole-dataset export fetch (Phase 5): the same 13 business
    /// nodes as Flutter fetchBusinessDataForExport, concurrently.
    /// A refused node degrades to an `_error` entry, never a hang.
    /// Licensing/user/session nodes are never included.
    func fetchBusinessDataForExport()
        async -> (data: [String: Any], failed: [String]) {
        var data: [String: Any] = [:]
        var failed: [String] = []
        await withTaskGroup(of: (String, Any?, Bool).self) { group in
            for path in BackupCore.nodes {
                group.addTask {
                    do { return (path, try await self.node(path, stripHugeStrings: false), true) }
                    catch { return (path, nil, false) }
                }
            }
            for await (path, value, ok) in group {
                if ok {
                    data[path] = value ?? NSNull()
                } else {
                    data[path] = ["_error": "read failed"]
                    failed.append(path)
                }
            }
        }
        return (data, failed.sorted())
    }
}
