import Foundation
import SwiftUI

/// Shared shop state (Phase 3): server inputs + khata people +
/// vendor accounts + the durable pending outbox.
///
/// Pending-counts honesty: a pending entry counts in shown
/// balances/totals at once, always with an amber Pending marker,
/// and is never called saved until the exact-key server re-read
/// proves it. Discard drops the delta and says so.
@MainActor
final class ShopStore: ObservableObject {
    @Published var loading = true
    @Published var failedNodes: [String] = []
    @Published var people: [KhataPerson] = []
    @Published var vendors: [VendorAccount] = []
    @Published var pending: [PendingWrite] = []
    @Published var toast: String?
    @Published var loadedAt: Date?
    @Published var signedInEmail: String?

    private(set) var inputs = ShopInputs()
    private let outbox = OutboxStore.appDefault()
    private var flushing = false

    var canWrite: Bool { signedInEmail != nil }

    init() { pending = outbox.items }

    func setSignedIn(_ email: String?) {
        signedInEmail = email
        if email != nil { Task { await flushOutbox(manual: false) } }
    }

    // MARK: Load

    func load(flush: Bool = true) async {
        loading = true
        defer { loading = false }
        let result = await BackendClient.shared.loadShopInputs()
        inputs = result.inputs
        failedNodes = result.failedNodes
        people = result.people
        vendors = result.vendors
        loadedAt = Date()
        pending = outbox.items
        objectWillChange.send()
        if flush && canWrite && !pending.isEmpty {
            await flushOutbox(manual: false)
        }
    }

    /// Dashboard inputs with pending khata/vendor rows counted in
    /// (marked Pending on screen; never reported as saved).
    var inputsWithPending: ShopInputs {
        var merged = inputs
        for item in pending {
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
            case .vendorBill, .vendorCreate, .customerCreate:
                break
            }
        }
        return merged
    }

    func person(key: String) -> KhataPerson? { people.first { $0.key == key } }
    func pendingForPerson(_ key: String) -> [PendingWrite] {
        pending.filter { $0.kind == .khata && $0.targetKey == key }
    }
    /// Shown balance = server ledger + pending delta.
    func shownBalance(_ person: KhataPerson) -> Double {
        person.balance + pendingForPerson(person.key).reduce(0) { $0 + $1.khataDelta }
    }
    func pendingForPO(_ poKey: String?) -> [PendingWrite] {
        guard let poKey else { return [] }
        return pending.filter {
            ($0.kind == .vendorBill || $0.kind == .vendorPayment)
                && $0.targetKey == poKey
        }
    }
    func shownBilled(_ account: VendorAccount) -> Double {
        account.billed + pendingForPO(account.poKey)
            .filter { $0.kind == .vendorBill }.reduce(0) { $0 + $1.amount }
    }
    func shownPaid(_ account: VendorAccount) -> Double {
        account.paid + pendingForPO(account.poKey)
            .filter { $0.kind == .vendorPayment }.reduce(0) { $0 + $1.amount }
    }
    func shownDue(_ account: VendorAccount) -> Double {
        max(0, shownBilled(account) - shownPaid(account))
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if toast == message { toast = nil }
        }
    }

    // MARK: Khata writes

    /// One khata entry, instant-pending then server-verified.
    /// Returns true when landed or safely pending; false on refusal.
    @discardableResult
    func addKhataEntry(personKey: String, personName: String, type: String,
                       amount: Double, method: String, notes: String?,
                       bookDay: DayKey?, wasoolFor: String?,
                       entryKey: String? = nil,
                       duplicateAllowed: Bool = false) async -> Bool {
        guard canWrite else {
            show("Sign in as the owner to save entries. Preview is read-only.")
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
        return await send(item, announce: true)
    }

    func editKhataEntry(_ entry: KhataEntryRow, newAmount: Double,
                        newMethod: String?, newNotes: String?) async -> Bool {
        guard canWrite else { show("Sign in as the owner to edit. Preview is read-only."); return false }
        if entry.isSaleLinked {
            show("This entry belongs to a bill — edit it in the Flutter app so the bill and khata stay in step.")
            return false
        }
        if KhataCore.pastEditWindow(entry) {
            show("Entries older than 30 minutes need the admin password — use the Flutter app for this edit.")
            return false
        }
        var fields: [String: Any] = ["amount": newAmount]
        if let newMethod { fields["payment_method"] = newMethod }
        if let newNotes { fields["notes"] = newNotes }
        do {
            try await WriteClient.shared.patchVerified(
                path: "customer_khata/\(entry.customerId)/\(entry.rawKey)",
                fields: fields,
                verify: { abs(LedgerJSON.number($0["amount"]) - newAmount) < 0.005 },
                what: "khata entry")
            await persistKhataBalance(customerKey: entry.customerId)
            show("Khata entry updated — proven on the server.")
            await load(flush: false)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func deleteKhataEntry(_ entry: KhataEntryRow) async -> Bool {
        guard canWrite else { show("Sign in as the owner to delete. Preview is read-only."); return false }
        if entry.isSaleLinked {
            show("This entry belongs to a bill — delete it in the Flutter app so the bill and khata stay in step.")
            return false
        }
        if KhataCore.pastEditWindow(entry) {
            show("Entries older than 30 minutes need the admin password — use the Flutter app for this delete.")
            return false
        }
        do {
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
            await load(flush: false)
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
            await load(flush: false)
            return person(key: key)
        }
        return nil
    }

    // MARK: Vendor writes

    @discardableResult
    func addVendorBill(account: VendorAccount, amount: Double,
                       notes: String?, bookDay: DayKey?,
                       entryId: Int64? = nil,
                       duplicateAllowed: Bool = false) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Preview is read-only."); return false }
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
        return await send(item, announce: true)
    }

    @discardableResult
    func addVendorPayment(account: VendorAccount, amount: Double,
                          method: String, notes: String?, bookDay: DayKey?,
                          paymentId: Int64? = nil,
                          duplicateAllowed: Bool = false) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Preview is read-only."); return false }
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
        return await send(item, announce: true)
    }

    @discardableResult
    func addVendor(name: String, contact: String, category: String,
                   firstBill: Double, firstPayment: Double,
                   paymentMethod: String, bookDay: DayKey?) async -> Bool {
        guard canWrite else { show("Sign in as the owner to save. Preview is read-only."); return false }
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
            show("Sign in as the owner to edit. Preview is read-only."); return false
        }
        if record.pastGrace() {
            show("Records older than 30 minutes need the admin password — use the Flutter app for this edit.")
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
            await load(flush: false)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func deleteVendorRecord(account: VendorAccount, field: String,
                            record: VendorRecordRow) async -> Bool {
        guard canWrite, let poKey = account.poKey else {
            show("Sign in as the owner to delete. Preview is read-only."); return false
        }
        if record.pastGrace() {
            show("Records older than 30 minutes need the admin password — use the Flutter app for this delete.")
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
            await load(flush: false)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    // MARK: Outbox send / flush

    /// Attempt one pending item now. Landed → removed + reload.
    /// Refused → removed (never queued) + plain error. Connection /
    /// unconfirmed → stays Pending with the same key.
    @discardableResult
    private func send(_ item: PendingWrite, announce: Bool) async -> Bool {
        do {
            try await perform(item)
            outbox.remove(key: item.key)
            pending = outbox.items
            if announce { show("\(item.label) saved — proven on the server.") }
            await load(flush: false)
            return true
        } catch let error as WriteError where error.isRefused {
            outbox.remove(key: item.key)
            pending = outbox.items
            if announce { show(error.localizedDescription) }
            return false
        } catch {
            outbox.update(key: item.key) {
                $0.attempts += 1
                $0.lastError = error.localizedDescription
            }
            pending = outbox.items
            if announce {
                show("\(item.label) is Pending — counted in the figures, "
                     + "will send with the same key when connection is back.")
            }
            return true // safely pending, not lost
        }
    }

    private func perform(_ item: PendingWrite) async throws {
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
                return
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
                return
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
        }
    }

    /// Flush pending items FIFO. Before sending, a look-alike
    /// already on the server (entered on another device while
    /// offline) flags Possible duplicate and stops that item —
    /// never sent, never dropped, until Send anyway / Discard.
    func flushOutbox(manual: Bool) async {
        guard canWrite, !flushing else { return }
        flushing = true
        defer { flushing = false }
        for item in outbox.items {
            if item.duplicateSuspected && !item.duplicateAllowed { continue }
            if !manual && item.attempts >= 5 { continue }
            if !item.duplicateAllowed, let warning = await duplicateOnServer(item) {
                outbox.update(key: item.key) {
                    $0.duplicateSuspected = true
                    $0.duplicateDetail = warning.detail
                }
                pending = outbox.items
                show("Possible duplicate held as Pending: \(warning.detail) "
                     + "Open Pending to send anyway or discard.")
                continue
            }
            await send(item, announce: manual)
        }
        pending = outbox.items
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
        case .vendorCreate, .customerCreate:
            return nil
        }
    }

    func retryPending(_ item: PendingWrite) async {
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
