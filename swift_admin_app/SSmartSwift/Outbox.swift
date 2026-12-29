import Foundation

// MARK: - Durable offline outbox (Phase 3)
//
// Same contract as Flutter's pending_outbox.dart: a write that could
// not be server-verified is stored locally as PENDING — visibly
// distinct from saved, counted in shown balances with an amber
// Pending marker, flushed with its SAME key/id when back online so
// it can never double-add. A flush that finds a look-alike entry
// already on the server flags Possible duplicate and stops: the
// entry is never sent or dropped silently; the shopkeeper picks
// Send anyway or Discard. Storage is one JSON file written
// atomically (temp + rename). A landed entry is NOT removed on
// flush success: it stays as a confirmed overlay until a server
// snapshot actually contains its exact key, so a reload race
// (stale/in-flight snapshot applied after the write landed) can
// never make a saved entry vanish from the screen — the
// 2026-12-29 Nayar Anti Rs. 1,000 incident, where the entry was
// on the server exactly once but nowhere in the app. No error
// (offline, token refresh failure, 401/403/400, timeout) ever
// removes a pending entry; only the shopkeeper's explicit
// Discard tap does. A corrupt file is moved aside as a backup,
// never overwritten, and readable rows are salvaged.

public enum PendingKind: String, Codable {
    case khata          // payload: entry JSON + customerId/name
    case vendorBill     // payload: poKey, entryId, amount, notes, stamps
    case vendorPayment  // payload: poKey, paymentId, amount, method, notes, stamps
    case vendorCreate   // payload: vendor JSON + PO JSON + keys
    case customerCreate // payload: customer JSON + key
    case sale           // payload: sale JSON + khata leg + stock moves
    case product        // payload: product JSON + key + isNew
    case expense        // payload: expense JSON + key
    case closing        // payload: closing JSON + key
    case adjustment     // payload: correction JSON + key
    case movement       // payload: cash movement JSON + key
}

public struct PendingWrite: Codable, Identifiable {
    /// Idempotency key, minted once, never re-minted on retry.
    public var key: String
    public var kind: PendingKind
    /// Plain-words row label, e.g. "Wasool — MQ".
    public var label: String
    public var amount: Double
    /// khata customer key, or vendor PO key.
    public var targetKey: String
    /// Book timestamp ISO, for display + duplicate day checks.
    public var timestampIso: String
    public var createdAtMs: Int64
    public var attempts: Int
    /// Kind-specific args as a JSON string (the exact write payload).
    public var payloadJSON: String
    public var duplicateSuspected: Bool
    public var duplicateDetail: String?
    /// Set only by the explicit Send anyway tap.
    public var duplicateAllowed: Bool
    public var lastError: String?
    /// True once the exact key is proven on the server. The row
    /// stays visible (counted once) until a loaded snapshot
    /// contains the key, then it is pruned. Never re-sent.
    public var confirmedOnServer: Bool
    public var id: String { key }

    public init(key: String, kind: PendingKind, label: String,
                amount: Double, targetKey: String, timestampIso: String,
                createdAtMs: Int64, attempts: Int = 0, payloadJSON: String,
                duplicateSuspected: Bool = false, duplicateDetail: String? = nil,
                duplicateAllowed: Bool = false, lastError: String? = nil,
                confirmedOnServer: Bool = false) {
        self.key = key; self.kind = kind; self.label = label
        self.amount = amount; self.targetKey = targetKey
        self.timestampIso = timestampIso; self.createdAtMs = createdAtMs
        self.attempts = attempts; self.payloadJSON = payloadJSON
        self.duplicateSuspected = duplicateSuspected
        self.duplicateDetail = duplicateDetail
        self.duplicateAllowed = duplicateAllowed
        self.lastError = lastError
        self.confirmedOnServer = confirmedOnServer
    }

    // Tolerant decode: files written by older builds (no
    // confirmedOnServer / newer fields) must still load — a
    // decode failure must never wipe the pending queue on update.
    private enum CodingKeys: String, CodingKey {
        case key, kind, label, amount, targetKey, timestampIso
        case createdAtMs, attempts, payloadJSON, duplicateSuspected
        case duplicateDetail, duplicateAllowed, lastError
        case confirmedOnServer
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        kind = try c.decode(PendingKind.self, forKey: .kind)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? key
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? 0
        targetKey = try c.decodeIfPresent(String.self, forKey: .targetKey) ?? ""
        timestampIso = try c.decodeIfPresent(String.self, forKey: .timestampIso) ?? ""
        createdAtMs = try c.decodeIfPresent(Int64.self, forKey: .createdAtMs) ?? 0
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        payloadJSON = try c.decodeIfPresent(String.self, forKey: .payloadJSON) ?? "{}"
        duplicateSuspected = try c.decodeIfPresent(Bool.self, forKey: .duplicateSuspected) ?? false
        duplicateDetail = try c.decodeIfPresent(String.self, forKey: .duplicateDetail)
        duplicateAllowed = try c.decodeIfPresent(Bool.self, forKey: .duplicateAllowed) ?? false
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        confirmedOnServer = try c.decodeIfPresent(Bool.self, forKey: .confirmedOnServer) ?? false
    }

    public var payload: [String: Any] {
        LedgerJSON.object(Data(payloadJSON.utf8)) ?? [:]
    }
    /// Identity this row has inside a loaded server snapshot,
    /// used to prune the confirmed overlay exactly once.
    public var snapshotKey: String {
        switch kind {
        case .khata: return key
        case .vendorBill:
            return "bill:\(targetKey):\(Int64(LedgerJSON.number(payload["entryId"])))"
        case .vendorPayment:
            return "payment:\(targetKey):\(Int64(LedgerJSON.number(payload["paymentId"])))"
        case .vendorCreate, .customerCreate, .sale, .product,
             .expense, .closing, .adjustment, .movement:
            return targetKey
        }
    }
    /// Signed balance effect for khata pending rows (+owes / −wasool).
    public var khataDelta: Double {
        guard kind == .khata else { return 0 }
        let type = (payload["type"] as? String) ?? "LOAN"
        return type == "LOAN" ? amount : -amount
    }
}

public final class OutboxStore {
    private let fileURL: URL
    private let lock = NSLock()
    public private(set) var items: [PendingWrite] = []

    public init(fileURL: URL) {
        self.fileURL = fileURL
        items = Self.load(from: fileURL)
    }

    /// App-support location used by the app; tests pass a temp file.
    public static func appDefault() -> OutboxStore {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("SSmartSwift", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return OutboxStore(fileURL: dir.appendingPathComponent("pending_outbox.json"))
    }

    static func load(from url: URL) -> [PendingWrite] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty
        else { return [] }
        // Salvage row by row: one damaged row must not wipe the
        // rest of the queue.
        if let rows = try? JSONSerialization.jsonObject(with: data)
            as? [Any] {
            var decoded: [PendingWrite] = []
            for row in rows {
                guard let rowData = try? JSONSerialization.data(
                        withJSONObject: row),
                      let item = try? JSONDecoder().decode(
                        PendingWrite.self, from: rowData)
                else { continue }
                decoded.append(item)
            }
            if !decoded.isEmpty || rows.isEmpty {
                var seen: Set<String> = []
                return decoded
                    .sorted { $0.createdAtMs < $1.createdAtMs }
                    .filter { seen.insert($0.key).inserted }
            }
        }
        // Wholly unreadable: move it aside, never overwrite it —
        // the entries may still be recoverable from the backup.
        let backup = url.appendingPathExtension(
            "corrupt-\(Int64(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: url, to: backup)
        return []
    }

    @discardableResult
    private func persist() -> Bool {
        guard let data = try? JSONEncoder().encode(items) else {
            return false
        }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: fileURL, options: [.atomic])
            // Flush to disk so a force-close / crash right after
            // entry cannot lose the pending row.
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                try? handle.synchronize()
                try? handle.close()
            }
            return true
        } catch {
            return false
        }
    }

    /// Insert or replace by key (same-key retry never duplicates).
    /// Returns false when the row could not be stored on disk.
    @discardableResult
    public func upsert(_ item: PendingWrite) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let index = items.firstIndex(where: { $0.key == item.key }) {
            items[index] = item
        } else {
            items.append(item)
        }
        items.sort { $0.createdAtMs < $1.createdAtMs }
        return persist()
    }

    public func remove(key: String) {
        lock.lock(); defer { lock.unlock() }
        items.removeAll { $0.key == key }
        persist()
    }

    public func update(key: String, _ change: (inout PendingWrite) -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard let index = items.firstIndex(where: { $0.key == key }) else { return }
        change(&items[index])
        persist()
    }

    public func item(key: String) -> PendingWrite? {
        items.first { $0.key == key }
    }
}

// MARK: - Flush engine (pure, injected server calls; unit-tested)
//
// One pending row, one decision. The order matters:
// 1. Already confirmed -> never re-send.
// 2. Duplicate hold (not allowed) -> stay held, decision stays
//    reachable (Send anyway / Discard); never sent, never dropped.
// 3. Server already holds this exact key (first attempt landed,
//    verify/retry timed out) -> confirm and clear as saved,
//    WITHOUT performing again, so it can never double-add.
// 4. Look-alike on server -> hold as Possible duplicate.
// 5. Perform with the SAME key. Success -> confirmed overlay
//    (pruned only when a snapshot contains the key). Any error
//    -> stays Pending with a plain reason; no error class —
//    offline, token refresh, 401/403/400, timeout, refusal —
//    ever removes the row. Only explicit Discard removes it.
// There is no attempt cap: auto-flush keeps trying whenever
// connectivity/foreground/poll triggers it, however many tries
// it already had while offline.

public enum FlushOutcome: Equatable {
    case landed
    case alreadyConfirmed
    case heldDuplicate(String)
    case keptPending(String)
}

public enum OutboxFlusher {
    public static func flushOne(
        store: OutboxStore, item: PendingWrite,
        serverHasExactKey: (PendingWrite) async -> Bool,
        duplicateWarning: (PendingWrite) async -> String?,
        perform: (PendingWrite) async throws -> Void
    ) async -> FlushOutcome {
        guard let current = store.item(key: item.key) else {
            return .alreadyConfirmed
        }
        if current.confirmedOnServer { return .alreadyConfirmed }
        if current.duplicateSuspected && !current.duplicateAllowed {
            return .heldDuplicate(current.duplicateDetail ?? "")
        }
        if await serverHasExactKey(current) {
            store.update(key: current.key) {
                $0.confirmedOnServer = true
                $0.duplicateSuspected = false
                $0.duplicateDetail = nil
                $0.lastError = nil
            }
            return .landed
        }
        if !current.duplicateAllowed,
           let warning = await duplicateWarning(current) {
            store.update(key: current.key) {
                $0.duplicateSuspected = true
                $0.duplicateDetail = warning
            }
            return .heldDuplicate(warning)
        }
        do {
            try await perform(current)
            store.update(key: current.key) {
                $0.confirmedOnServer = true
                $0.duplicateSuspected = false
                $0.duplicateDetail = nil
                $0.lastError = nil
            }
            return .landed
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            store.update(key: current.key) {
                $0.attempts += 1
                $0.lastError = reason
            }
            return .keptPending(reason)
        }
    }
}

public extension OutboxStore {
    /// Rows the screen must show/count against a server snapshot:
    /// every unconfirmed row, plus confirmed rows whose exact key
    /// the snapshot does not contain yet (reload race). A row
    /// whose key IS in the snapshot is counted from the snapshot
    /// alone — never twice.
    func visibleItems(snapshotKeys: Set<String>) -> [PendingWrite] {
        items.filter { !$0.confirmedOnServer
            || !snapshotKeys.contains($0.snapshotKey) }
    }

    /// Drop confirmed rows the snapshot now contains. Unconfirmed
    /// rows are never pruned by a reload/cache refresh.
    func pruneConfirmed(snapshotKeys: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        let before = items.count
        items.removeAll {
            $0.confirmedOnServer && snapshotKeys.contains($0.snapshotKey)
        }
        if items.count != before { persist() }
    }

    var unconfirmedItems: [PendingWrite] {
        items.filter { !$0.confirmedOnServer }
    }
}
