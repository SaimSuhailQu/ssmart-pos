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
            let (data, response) = try await URLSession.shared.data(for: req)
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
        req.timeoutInterval = isBig ? 90 : 15
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch let error as URLError where error.code == .timedOut || isBig {
            throw error // never retry a timeout or the big node
        } catch {
            (data, response) = try await URLSession.shared.data(for: req)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "SSmartSwift", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey:
                              "Read failed (\(http.statusCode)) for \(path)"])
        }
        if data == Data("null".utf8) { return nil }
        let body = stripHugeStrings
            ? HugeStringStripper.strip(data) : data
        if stripHugeStrings { Self.diskSave(path, body) }
        return try JSONSerialization.jsonObject(with: body) as? [String: Any]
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
        let (data, response) = try await URLSession.shared.data(for: req)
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
    private static func diskSave(_ path: String, _ data: Data) {
        let name = path.replacingOccurrences(of: "/", with: "_")
        try? data.write(to: diskDir.appendingPathComponent(name),
                        options: .atomic)
    }
    private static func diskLoad(_ path: String) -> [String: Any]? {
        let name = path.replacingOccurrences(of: "/", with: "_")
        guard let data = try? Data(contentsOf:
            diskDir.appendingPathComponent(name)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
            as? [String: Any]
    }

    struct LoadResult {
        var inputs: ShopInputs
        /// Nodes that failed to load — figures may be incomplete and
        /// the dashboard says so, never silently zeroes them.
        var failedNodes: [String]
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
        return Self.makeResult(nodes: nodes, failed: [])
    }

    static let shopPaths = ["sales", "expenses", "purchase_orders",
        "customer_khata", "deleted_khata_entries", "daily_closings",
        "daily_cash_adjustments", "cash_movements", "customers",
        "vendors", "products", "items_to_bring"]

    func loadShopInputs(
        force: Bool = false,
        onEssential: (@Sendable (LoadResult) -> Void)? = nil
    ) async -> LoadResult {
        let paths = Self.shopPaths
        var nodes: [String: [String: Any]?] = [:]
        var failed: [String] = []
        // All small nodes concurrently (the old batches-of-3 made
        // four sequential network rounds). purchase_orders comes
        // from the 5-minute cache unless forced — it is ~32 MB
        // of bill photos and must not ride every poll/SSE reload.
        var toFetch = paths
        if !force, let hit = nodeCache["purchase_orders"],
           Date().timeIntervalSince(hit.at) < 300 {
            nodes["purchase_orders"] = hit.value
            toFetch.removeAll { $0 == "purchase_orders" }
        }
        // Essential phase: everything except the 32 MB vendor
        // node publishes first, so figures appear in seconds
        // even on first run / slow internet. Vendor payments
        // ride the disk/memory PO copy until the fresh one lands.
        let essential = toFetch.filter { $0 != "purchase_orders" }
        let big = toFetch.filter { $0 == "purchase_orders" }
        func fetch(_ list: [String]) async {
            await withTaskGroup(of: (String, [String: Any]?, Bool).self) { group in
                for path in list {
                    group.addTask {
                        do { return (path, try await self.node(path), true) }
                        catch { return (path, nil, false) }
                    }
                }
                for await (path, value, ok) in group {
                    nodes[path] = value
                    if ok {
                        nodeCache[path] = (Date(), value)
                    } else {
                        failed.append(path)
                        if let hit = nodeCache[path] {
                            nodes[path] = hit.value
                        } else if let disk = Self.diskLoad(path) {
                            nodes[path] = disk
                        }
                    }
                }
            }
        }
        await fetch(essential)
        if !big.isEmpty, let onEssential {
            var partial = nodes
            if partial["purchase_orders"] == nil {
                partial["purchase_orders"] =
                    nodeCache["purchase_orders"]?.value
                    ?? Self.diskLoad("purchase_orders")
            }
            onEssential(Self.makeResult(nodes: partial,
                                        failed: failed.sorted()))
        }
        await fetch(big)
        return Self.makeResult(nodes: nodes, failed: failed.sorted())
    }

    private static func makeResult(
        nodes: [String: [String: Any]?], failed: [String]
    ) -> LoadResult {
        var inputs = ShopInputs()
        inputs.sales = ShopData.parseSales(nodes["sales"] ?? nil)
        inputs.expenses = ShopData.parseExpenses(nodes["expenses"] ?? nil)
        inputs.vendorPayments = ShopData.parseVendorPayments(nodes["purchase_orders"] ?? nil)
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
