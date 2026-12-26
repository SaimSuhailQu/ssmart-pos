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
// atomically (temp + rename); a corrupt file settles to empty —
// the outbox must never crash the app or block a save.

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
    public var id: String { key }

    public init(key: String, kind: PendingKind, label: String,
                amount: Double, targetKey: String, timestampIso: String,
                createdAtMs: Int64, attempts: Int = 0, payloadJSON: String,
                duplicateSuspected: Bool = false, duplicateDetail: String? = nil,
                duplicateAllowed: Bool = false, lastError: String? = nil) {
        self.key = key; self.kind = kind; self.label = label
        self.amount = amount; self.targetKey = targetKey
        self.timestampIso = timestampIso; self.createdAtMs = createdAtMs
        self.attempts = attempts; self.payloadJSON = payloadJSON
        self.duplicateSuspected = duplicateSuspected
        self.duplicateDetail = duplicateDetail
        self.duplicateAllowed = duplicateAllowed
        self.lastError = lastError
    }

    public var payload: [String: Any] {
        LedgerJSON.object(Data(payloadJSON.utf8)) ?? [:]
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
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let decoded = try? JSONDecoder().decode([PendingWrite].self, from: data)
        else { return [] }
        // Dedupe by key, FIFO by creation.
        var seen: Set<String> = []
        return decoded
            .sorted { $0.createdAtMs < $1.createdAtMs }
            .filter { seen.insert($0.key).inserted }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        let tmp = fileURL.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: [.atomic])
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tmp)
        } catch {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    /// Insert or replace by key (same-key retry never duplicates).
    public func upsert(_ item: PendingWrite) {
        lock.lock(); defer { lock.unlock() }
        if let index = items.firstIndex(where: { $0.key == item.key }) {
            items[index] = item
        } else {
            items.append(item)
        }
        items.sort { $0.createdAtMs < $1.createdAtMs }
        persist()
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
