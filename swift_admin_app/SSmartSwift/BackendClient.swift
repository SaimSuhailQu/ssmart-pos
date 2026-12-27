import Foundation

/// RTDB REST reads of the same nodes the Flutter app uses.
/// Signed-in owner/allowed token when present, else the anonymous
/// session (read-only mode). Writes live in WriteClient and
/// require the signed-in token — preview never writes.
actor BackendClient {
    static let shared = BackendClient()
    private var anonymousToken: String?
    private var tokenTask: Task<String, Error>?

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
            req.timeoutInterval = 20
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
        req.timeoutInterval = 25
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            // One retry for a dropped connection; never retry a
            // permission refusal (handled by status below).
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
        return try JSONSerialization.jsonObject(with: body) as? [String: Any]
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
    func loadShopInputs() async -> LoadResult {
        let paths = ["sales", "expenses", "purchase_orders", "customer_khata",
                     "deleted_khata_entries", "daily_closings",
                     "daily_cash_adjustments", "cash_movements",
                     "customers", "vendors", "products",
                     "items_to_bring"]
        var nodes: [String: [String: Any]?] = [:]
        var failed: [String] = []
        // Batches of 3, not all 12 at once: sales/khata/PO JSON
        // trees held simultaneously spiked memory on device
        // (simulator fixture never showed it).
        for start in stride(from: 0, to: paths.count, by: 3) {
            let batch = Array(paths[start..<min(start + 3, paths.count)])
            await withTaskGroup(of: (String, [String: Any]?, Bool).self) { group in
                for path in batch {
                    group.addTask {
                        do { return (path, try await self.node(path), true) }
                        catch { return (path, nil, false) }
                    }
                }
                for await (path, value, ok) in group {
                    nodes[path] = value
                    if !ok { failed.append(path) }
                }
            }
        }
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
            inputs: inputs, failedNodes: failed.sorted(),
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
