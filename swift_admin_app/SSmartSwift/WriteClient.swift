import Foundation

/// Server-verified REST writes (Phase 3).
///
/// Rules, same as Flutter's verified_sync_writes contract:
/// - Writes need a signed-in owner/allowed token. The anonymous
///   preview session NEVER writes live shop data.
/// - Every write addresses an exact key and is proven by a fresh
///   REST re-read of that exact key (amount/type/method must match)
///   before success is reported. A PUT resolving is not proof.
/// - Vendor PO mutations are compare-and-swap: GET with ETag, PUT
///   with if-match, re-read on 412 — a stale copy can never wipe
///   billing/payment history (the 2026-10-05 lost-update class).
/// - NO error ever drops a queued write: offline, token-refresh
///   failure, 401/403/400 and unproven verify all keep the entry
///   Pending with a plain reason and the same key (2026-12-29
///   incident class). Only the shopkeeper's Discard removes it.
enum WriteError: Error, LocalizedError {
    case refused(String)
    case connection(String)
    case unconfirmed(String)
    var errorDescription: String? {
        switch self {
        case .refused(let m), .connection(let m), .unconfirmed(let m): return m
        }
    }
    var isRefused: Bool { if case .refused = self { return true }; return false }
}

actor WriteClient {
    static let shared = WriteClient()

    private func signedInToken() async throws -> String {
        guard let token = await AuthSession.shared.validIdToken() else {
            // Token refresh fails offline too — that is NOT a
            // refusal and must never discard a pending entry.
            throw WriteError.connection(
                "Sign-in could not refresh (no internet, or sign in "
                + "again). Kept as Pending with the same key — "
                + "tap Retry when internet is back.")
        }
        return token
    }

    private func url(_ path: String, token: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-_~"))
        let encoded = path.split(separator: "/")
            .map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "\(BackendConfig.databaseURL)/\(encoded).json?auth=\(token)")!
    }

    private struct Response {
        var status: Int
        var data: Data
        var etag: String?
    }

    private func request(method: String, path: String, body: Data?,
                         etag: String? = nil,
                         wantETag: Bool = false) async throws -> Response {
        let token = try await signedInToken()
        var req = URLRequest(url: url(path, token: token))
        req.httpMethod = method
        req.timeoutInterval = 12
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let etag { req.setValue(etag, forHTTPHeaderField: "if-match") }
        if wantETag { req.setValue("true", forHTTPHeaderField: "X-Firebase-ETag") }
        do {
            var (data, response) = try await URLSession.shared.data(for: req)
            var http = response as? HTTPURLResponse
            if http?.statusCode == 401 {
                // Stale cached token: force one refresh + retry
                // with the same key/path before giving up.
                await AuthSession.shared.invalidateIdToken()
                if let fresh = try? await signedInToken() {
                    var retry = URLRequest(url: url(path, token: fresh))
                    retry.httpMethod = method
                    retry.timeoutInterval = 12
                    retry.httpBody = body
                    if body != nil {
                        retry.setValue("application/json",
                                       forHTTPHeaderField: "Content-Type")
                    }
                    if let etag {
                        retry.setValue(etag, forHTTPHeaderField: "if-match")
                    }
                    if wantETag {
                        retry.setValue("true",
                                       forHTTPHeaderField: "X-Firebase-ETag")
                    }
                    (data, response) = try await URLSession.shared.data(for: retry)
                    http = response as? HTTPURLResponse
                }
            }
            return Response(status: http?.statusCode ?? 0, data: data,
                            etag: http?.value(forHTTPHeaderField: "ETag"))
        } catch let error as WriteError {
            throw error
        } catch {
            throw WriteError.connection(
                "No connection to the shop database. "
                + "The entry is kept as Pending and will send with the same key.")
        }
    }

    private func check(_ resp: Response, what: String) throws {
        switch resp.status {
        case 200...299: return
        case 401, 403:
            throw WriteError.connection(
                "The shop database refused this \(what) (sign-in "
                + "expired or not allowed). Kept as Pending — "
                + "sign in again, then tap Retry. Same key.")
        case 400:
            throw WriteError.connection(
                "The shop database rejected this \(what) as invalid. "
                + "Kept as Pending so you can see it — Retry, or "
                + "Discard it from Pending if it is wrong.")
        default:
            throw WriteError.connection(
                "The shop database answered \(resp.status) for this \(what). "
                + "Kept as Pending; it will retry with the same key.")
        }
    }

    /// Fresh server read of one exact node (signed-in). Nil = absent.
    func readNode(_ path: String) async throws -> [String: Any]? {
        let resp = try await request(method: "GET", path: path, body: nil)
        try check(resp, what: "read")
        if resp.data == Data("null".utf8) { return nil }
        return LedgerJSON.object(resp.data)
    }

    /// PUT an exact key, then re-read that exact key and prove the
    /// stored row matches before reporting saved.
    func putVerified(path: String, json: [String: Any],
                     verify: ([String: Any]) -> Bool,
                     what: String) async throws {
        let resp = try await request(method: "PUT", path: path,
                                     body: LedgerJSON.data(json))
        try check(resp, what: what)
        guard let stored = try await readNode(path), verify(stored) else {
            throw WriteError.unconfirmed(
                "This \(what) could not be proven on the server yet. "
                + "Kept as Pending; retry uses the same key, so it cannot double-add.")
        }
    }

    /// PATCH fields of an exact key, then prove them on a re-read.
    func patchVerified(path: String, fields: [String: Any],
                       verify: ([String: Any]) -> Bool,
                       what: String) async throws {
        let resp = try await request(method: "PATCH", path: path,
                                     body: LedgerJSON.data(fields))
        try check(resp, what: what)
        guard let stored = try await readNode(path), verify(stored) else {
            throw WriteError.unconfirmed(
                "This \(what) change could not be proven on the server yet.")
        }
    }

    /// DELETE an exact key, then prove it is gone on a re-read.
    func deleteVerified(path: String, what: String) async throws {
        let resp = try await request(method: "DELETE", path: path, body: nil)
        try check(resp, what: what)
        if try await readNode(path) != nil {
            throw WriteError.unconfirmed(
                "This \(what) is still on the server; the delete is not proven.")
        }
    }

    /// Raw server read of one node (any JSON shape). Nil = absent.
    func readRaw(_ path: String) async throws -> Any? {
        let resp = try await request(method: "GET", path: path, body: nil)
        try check(resp, what: "read")
        if resp.data == Data("null".utf8) { return nil }
        return try? JSONSerialization.jsonObject(with: resp.data)
    }

    /// Replace one whole node (full restore), then prove the stored
    /// record count matches on a fresh server read. An empty backup
    /// section deletes the node and proves it is gone.
    func putNodeVerified(path: String, value: Any,
                         expectedRecords: Int) async throws {
        if expectedRecords == 0 {
            try await deleteVerified(path: path, what: "restore section")
            return
        }
        let body = try JSONSerialization.data(withJSONObject: value)
        let resp = try await request(method: "PUT", path: path, body: body)
        try check(resp, what: "restore section")
        let stored = try await readRaw(path)
        let count: Int
        if let map = stored as? [String: Any] {
            count = map.count
        } else if let list = stored as? [Any] {
            count = list.filter { !($0 is NSNull) }.count
        } else {
            count = -1
        }
        guard count == expectedRecords else {
            throw WriteError.unconfirmed(
                "Restore of \(path) could not be proven "
                + "(\(count) records on server, \(expectedRecords) in backup). "
                + "Your pre-restore backup file is saved on this phone.")
        }
    }

    /// Atomic node mutation via ETag compare-and-swap, proven by an
    /// exact-key re-read. `mutate` returns nil to refuse (record
    /// absent) — nothing is written then. A stale copy can never
    /// wipe fields another device just wrote.
    func mutateNode(path: String, missingMessage: String,
                    mutate: ([String: Any]) -> [String: Any]?,
                    verify: ([String: Any]) -> Bool,
                    what: String) async throws {
        for _ in 1...3 {
            let get = try await request(method: "GET", path: path,
                                        body: nil, wantETag: true)
            try check(get, what: what)
            guard get.data != Data("null".utf8),
                  let current = LedgerJSON.object(get.data) else {
                throw WriteError.refused(missingMessage)
            }
            guard let mutated = mutate(current) else {
                throw WriteError.refused(
                    "That record is no longer there. "
                    + "Nothing was changed — pull to refresh and check.")
            }
            let put = try await request(method: "PUT", path: path,
                                        body: LedgerJSON.data(mutated),
                                        etag: get.etag)
            if put.status == 412 { continue } // changed under us: re-read, retry
            try check(put, what: what)
            guard let stored = try await readNode(path), verify(stored) else {
                throw WriteError.unconfirmed(
                    "This \(what) could not be proven on the server yet. "
                    + "Kept as Pending; retry uses the same id, so it cannot double-add.")
            }
            return
        }
        throw WriteError.connection(
            "This \(what) kept changing during the save. "
            + "Kept as Pending; it will retry with the same id.")
    }

    /// Atomic vendor PO mutation (Phase 3 entry point).
    func mutatePO(poKey: String,
                  mutate: ([String: Any]) -> [String: Any]?,
                  verify: ([String: Any]) -> Bool,
                  what: String) async throws {
        try await mutateNode(
            path: "purchase_orders/\(poKey)",
            missingMessage: "This vendor account is no longer on the server. Nothing was saved.",
            mutate: mutate, verify: verify, what: what)
    }

    /// Checkout-attempt claim (sale_tx/<clientTxId> = {sale_id,
    /// created_at}, the Flutter RtdbCheckoutTxStore contract).
    /// Returns the sale id a previous claim recorded, or nil when
    /// this call made the claim. ETag CAS: two claims racing for
    /// one attempt id cannot both win with different sale ids.
    func claimSaleTx(clientTxId: String, saleId: String,
                     createdAtMs: Int64) async throws -> String? {
        let path = "sale_tx/\(clientTxId)"
        for _ in 1...3 {
            let get = try await request(method: "GET", path: path,
                                        body: nil, wantETag: true)
            try check(get, what: "bill")
            if get.data != Data("null".utf8),
               let current = LedgerJSON.object(get.data),
               let existing = LedgerJSON.string(current["sale_id"]),
               !existing.isEmpty {
                return existing == saleId ? nil : existing
            }
            let put = try await request(
                method: "PUT", path: path,
                body: LedgerJSON.data([
                    "sale_id": saleId, "created_at": createdAtMs,
                ]),
                etag: get.etag)
            if put.status == 412 { continue }
            try check(put, what: "bill")
            return nil
        }
        throw WriteError.connection(
            "This bill kept changing during the save. "
            + "Kept as Pending; it will retry with the same attempt id.")
    }

    /// Stock decrement for one product: ETag CAS on the product
    /// node, stock = max(0, current - qty), every other field
    /// preserved — never an absolute set from a stale copy, never a
    /// get-then-update. Returns false when the product node is gone
    /// (named by the caller, never silently invented).
    func decrementStock(productKey: String, qty: Int) async throws -> Bool {
        let path = "products/\(productKey)"
        for _ in 1...3 {
            let get = try await request(method: "GET", path: path,
                                        body: nil, wantETag: true)
            try check(get, what: "stock update")
            guard get.data != Data("null".utf8),
                  var current = LedgerJSON.object(get.data) else {
                return false
            }
            let stock = Int(LedgerJSON.number(current["stock"]))
            let newStock = min(999_999, max(0, stock - qty))
            current["stock"] = newStock
            let put = try await request(method: "PUT", path: path,
                                        body: LedgerJSON.data(current),
                                        etag: get.etag)
            if put.status == 412 { continue }
            try check(put, what: "stock update")
            guard let stored = try await readNode(path),
                  Int(LedgerJSON.number(stored["stock"])) == newStock else {
                throw WriteError.unconfirmed(
                    "Stock for one item could not be proven yet.")
            }
            return true
        }
        throw WriteError.connection(
            "Stock kept changing during the save.")
    }
}
