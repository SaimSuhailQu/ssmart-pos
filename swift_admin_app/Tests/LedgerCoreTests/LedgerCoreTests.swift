import XCTest
@testable import SSmartDayEngine

/// Phase 3 core tests — mocks only, never live shop data.
final class LedgerCoreTests: XCTestCase {

    // MARK: Quick khata identity

    func testQuickKeyDeterministicAndNormalized() {
        XCTAssertEqual(QuickKhata.keyForName("  Ali   Khan "),
                       QuickKhata.keyForName("ali khan"))
        XCTAssertTrue(QuickKhata.keyForName("Mamu").hasPrefix("quick_"))
        XCTAssertEqual(QuickKhata.keyForName("Mamu").count, 22)
        XCTAssertNotEqual(QuickKhata.keyForName("Mamu"),
                          QuickKhata.keyForName("Mamu Bhai"))
    }

    func testQuickKeyMatchesDartFnv1a() {
        // FNV-1a 64 over UTF-16 units of "mamu", computed by hand
        // from the Dart loop in quick_khata.dart.
        var hash: UInt64 = 0xcbf29ce484222325
        for unit in "mamu".utf16 {
            hash ^= UInt64(unit)
            hash = hash &* 0x100000001b3
        }
        XCTAssertEqual(QuickKhata.keyForName("Mamu"),
                       "quick_" + String(format: "%016llx", hash))
    }

    // MARK: People parsing / balances

    func testParsePeopleBalancesTombstonesDedupeQuickMerge() {
        let quickKey = QuickKhata.keyForName("Ramzan")
        let customers: [String: Any] = [
            "101": ["id": 101, "name": "MQ", "phone": "0300", "balance": 999],
            "102": ["id": 102, "name": "", "phone": "0", "balance": 0],
            quickKey: ["id": quickKey, "name": "", "phone": "", "balance": 5],
        ]
        let khata: [String: Any] = [
            "101": [
                "k1": ["id": "k1", "sync_id": "k1", "type": "LOAN",
                       "amount": 1000, "payment_method": "Khata (Udhaar)",
                       "timestamp": "2026-12-20T10:00:00"],
                // duplicate sync_id under another raw key: counted once
                "k1copy": ["id": "k1", "sync_id": "k1", "type": "LOAN",
                           "amount": 1000, "payment_method": "Khata (Udhaar)",
                           "timestamp": "2026-12-20T10:00:00"],
                "k2": ["id": "k2", "type": "PAYMENT", "amount": "250",
                       "payment_method": "Cash", "wasool_for": "older",
                       "timestamp": "2026-12-21T10:00:00"],
                "k3": ["id": "k3", "type": "LOAN", "amount": 500,
                       "payment_method": "Cash",
                       "timestamp": "2026-12-21T11:00:00"],
            ],
            quickKey: [
                "q1": ["id": "q1", "type": "LOAN", "amount": 300,
                       "payment_method": "Khata (Udhaar)", "quick": true,
                       "quick_name": "Ramzan",
                       "timestamp": "2026-12-19T10:00:00"],
                "q2": ["id": "q2", "type": "LOAN", "amount": 60,
                       "payment_method": "Khata (Udhaar)", "quick": true,
                       "quick_name": "Customer",
                       "timestamp": "2026-12-22T10:00:00"],
            ],
        ]
        let deleted: [String: Any] = ["101": ["k3": true]]
        let people = KhataCore.parsePeople(
            customersNode: customers, khataNode: khata, deletedNode: deleted)
        // MQ, Unnamed, Ramzan quick — stray quick customer merged away.
        XCTAssertEqual(people.count, 3)
        let mq = people.first { $0.key == "101" }!
        XCTAssertEqual(mq.balance, 750) // 1000 - 250, tombstone + dedupe
        XCTAssertEqual(mq.entries.count, 2)
        let unnamed = people.first { $0.key == "102" }!
        XCTAssertEqual(unnamed.name, "Unnamed")
        let ramzan = people.first { $0.key == quickKey }!
        XCTAssertEqual(ramzan.name, "Ramzan") // poison stamp never wins
        XCTAssertTrue(ramzan.isQuick)
        XCTAssertEqual(ramzan.balance, 360)
    }

    func testEntryJSONShape() {
        let json = KhataCore.entryJSON(
            key: "khata_1_2", customerId: "101", customerName: "MQ",
            type: "PAYMENT", amount: 250, method: "Cash", notes: nil,
            timestampIso: "2026-12-23T12:00:00.000",
            createdAtIso: "2026-12-23T18:00:00.000", wasoolFor: "older")
        XCTAssertEqual(json["sync_id"] as? String, "khata_1_2")
        XCTAssertEqual(json["wasool_for"] as? String, "older")
        XCTAssertNil(json["quick"])
        let loan = KhataCore.entryJSON(
            key: "khata_1_3", customerId: QuickKhata.keyForName("Ali"),
            customerName: "Ali", type: "LOAN", amount: 100,
            method: "Cash (Previous Day)", notes: "cash loan",
            timestampIso: "2026-12-23T12:00:00.000",
            createdAtIso: "2026-12-23T18:00:00.000", wasoolFor: "today")
        XCTAssertNil(loan["wasool_for"]) // loans carry none
        XCTAssertEqual(loan["quick"] as? Bool, true)
        XCTAssertEqual(loan["quick_name"] as? String, "Ali")
    }

    func testEditWindowFromCreatedAt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var entry = KhataEntryRow(
            customerId: "1", key: "k", rawKey: "k", type: "LOAN",
            amount: 10, method: "Cash", timestamp: "2026-12-01T12:00:00",
            createdAt: KhataCore.isoPKT(now.addingTimeInterval(-10 * 60)),
            notes: "", wasoolFor: nil, saleId: nil, quickName: "")
        XCTAssertFalse(KhataCore.pastEditWindow(entry, now: now))
        entry.createdAt = KhataCore.isoPKT(now.addingTimeInterval(-31 * 60))
        XCTAssertTrue(KhataCore.pastEditWindow(entry, now: now))
    }

    // MARK: Batch paste

    func testBatchParse() {
        let today = DayKey(2026, 12, 23)
        let rows = BatchPaste.parse(
            "Mamu, 500\nMQ, -250\nShoaib, 210, 22-12-2026, eggs\n"
            + "Arshad, 760, atta\nBad, 1,000\nFuture, 10, 24-12-2026\n"
            + "Zero, 0\nNoAmount\n, 100\nDate, 10, 2026-02-30",
            today: today)
        XCTAssertEqual(rows.count, 10)
        XCTAssertTrue(rows[0].isValid && !rows[0].isWasool)
        XCTAssertTrue(rows[1].isValid && rows[1].isWasool)
        XCTAssertEqual(rows[1].type, "PAYMENT")
        XCTAssertEqual(rows[2].date, DayKey(2026, 12, 22))
        XCTAssertEqual(rows[2].note, "eggs")
        XCTAssertEqual(rows[3].note, "atta")
        XCTAssertNil(rows[3].date)
        XCTAssertFalse(rows[4].isValid) // thousand separator
        XCTAssertTrue(rows[4].error!.contains("1000"))
        XCTAssertFalse(rows[5].isValid) // future
        XCTAssertFalse(rows[6].isValid) // zero
        XCTAssertFalse(rows[7].isValid) // missing amount column
        XCTAssertFalse(rows[8].isValid) // missing name
        XCTAssertFalse(rows[9].isValid) // Feb 30
    }

    func testBatchResolveNeverGuesses() {
        let people = [
            KhataPerson(key: "1", name: "Shoaib Ries", phone: "",
                        isQuick: false, storedBalance: 0, entries: []),
            KhataPerson(key: "2", name: "Shoaib Bhai", phone: "",
                        isQuick: false, storedBalance: 0, entries: []),
            KhataPerson(key: "3", name: "MQ", phone: "",
                        isQuick: false, storedBalance: 0, entries: []),
        ]
        let exact = BatchPaste.resolve(name: " mq ", people: people, aliases: [:])
        XCTAssertEqual(exact.person?.key, "3")
        let ambiguous = BatchPaste.resolve(name: "Shoaib", people: people, aliases: [:])
        XCTAssertNil(ambiguous.person)
        XCTAssertFalse(ambiguous.candidates.isEmpty)
        let unknown = BatchPaste.resolve(name: "Zzzqqq", people: people, aliases: [:])
        XCTAssertNil(unknown.person)
        let alias = BatchPaste.resolve(
            name: "Chachu", people: people, aliases: ["chachu": "1"])
        XCTAssertEqual(alias.person?.key, "1")
    }

    // MARK: Duplicates

    func testDuplicateChecks() {
        let entry = KhataEntryRow(
            customerId: "1", key: "k1", rawKey: "k1", type: "LOAN",
            amount: 500, method: "Khata (Udhaar)",
            timestamp: "2026-12-23T10:00:00", createdAt: "",
            notes: "", wasoolFor: nil, saleId: nil, quickName: "")
        XCTAssertNotNil(DuplicateCheck.khata(
            entries: [entry], amount: 500, day: DayKey(2026, 12, 23),
            type: "LOAN"))
        XCTAssertNil(DuplicateCheck.khata(
            entries: [entry], amount: 500, day: DayKey(2026, 12, 23),
            type: "PAYMENT"))
        XCTAssertNil(DuplicateCheck.khata(
            entries: [entry], amount: 500, day: DayKey(2026, 12, 23),
            type: "LOAN", excludingKey: "k1"))
    }

    // MARK: Vendor parse + mutations

    func testVendorParseBilledPaidDue() {
        let vendors: [String: Any] = [
            "7": ["id": 7, "name": "Falak Naz", "contact": "0300",
                  "category": "Drinks"],
            "8": ["id": 8, "name": "No Bill Yet", "contact": "",
                  "category": "General"],
        ]
        let pos: [String: Any] = [
            "900": [
                "id": 900, "vendor_id": 7, "vendor_name": "Falak Naz",
                "total_cost": 7850, "paid_amount": 3050,
                "status": "Pending", "payment_status": "Partially Paid",
                "notes": "Coca-Cola delivery",
                "bill_url": HugeStringStripper.marker,
                "items": [["name": "Coke 1.5L", "quantity": 10,
                           "cost_price": 785]],
                "order_entries": [[
                    "id": 1, "amount": 7850, "notes": "bill",
                    "bill_url": HugeStringStripper.marker,
                    "timestamp": "2026-12-23T10:00:00"]],
                "payments": [
                    "paykey": ["amount": 3050, "payment_method": "Cash",
                               "notes": "paid",
                               "timestamp": "2026-12-23T11:00:00"]],
            ],
        ]
        let accounts = VendorCore.parseAccounts(vendorsNode: vendors, poNode: pos)
        XCTAssertEqual(accounts.count, 2)
        let falak = accounts.first { $0.name == "Falak Naz" }!
        XCTAssertEqual(falak.billed, 7850)
        XCTAssertEqual(falak.paid, 3050)
        XCTAssertEqual(falak.due, 4800)
        XCTAssertEqual(falak.payments.first?.id, "paykey") // keyed-map id
        // Bill details + photo presence survive the strip marker;
        // the photo itself loads lazily by sourceKey on tap.
        XCTAssertTrue(falak.hasBillPhoto)
        XCTAssertEqual(falak.notes, "Coca-Cola delivery")
        XCTAssertEqual(falak.items.first?.name, "Coke 1.5L")
        XCTAssertEqual(falak.items.first?.total, 7850)
        XCTAssertTrue(falak.bills.first?.hasBillPhoto ?? false)
        XCTAssertEqual(falak.bills.first?.sourceKey, "0")
        let noBill = accounts.first { $0.name == "No Bill Yet" }!
        XCTAssertNil(noBill.poKey)
        XCTAssertEqual(noBill.due, 0)
    }

    func testVendorMutationsIdempotentAndRecompute() {
        var po: [String: Any] = [
            "id": 900, "vendor_id": 7, "vendor_name": "Falak Naz",
            "total_cost": 1000, "total_amount": 1000, "paid_amount": 0,
            "order_entries": [["id": 1, "amount": 1000,
                               "timestamp": "2026-12-23T10:00:00"]],
            "payments": [Any](), "notes": "",
        ]
        po = VendorCore.applyBill(
            po, poKey: "900", entryId: 2, amount: 500, notes: "more",
            stampIso: "2026-12-23T12:00:00.000",
            createdAtIso: "2026-12-23T12:00:00.000")
        XCTAssertEqual(LedgerJSON.number(po["total_cost"]), 1500)
        // Same entry id again: no double-add.
        po = VendorCore.applyBill(
            po, poKey: "900", entryId: 2, amount: 500, notes: "more",
            stampIso: "2026-12-23T12:00:00.000",
            createdAtIso: "2026-12-23T12:00:00.000")
        XCTAssertEqual(LedgerJSON.number(po["total_cost"]), 1500)
        XCTAssertEqual(LedgerJSON.poRows(po["order_entries"]).count, 2)

        po = VendorCore.applyPayment(
            po, paymentId: 3, amount: 1500, method: "Cash (Previous Day)",
            notes: nil, stampIso: "2026-12-23T13:00:00.000",
            createdAtIso: "2026-12-23T13:00:00.000")
        XCTAssertEqual(LedgerJSON.number(po["paid_amount"]), 1500)
        XCTAssertEqual(po["payment_status"] as? String, "Paid")
        po = VendorCore.applyPayment(
            po, paymentId: 3, amount: 1500, method: "Cash (Previous Day)",
            notes: nil, stampIso: "2026-12-23T13:00:00.000",
            createdAtIso: "2026-12-23T13:00:00.000")
        XCTAssertEqual(LedgerJSON.poRows(po["payments"]).count, 1)

        // Edit payment down, then delete bill: totals recompute.
        let edited = VendorCore.mutateRecord(
            po, field: "payments", recordId: "3", newAmount: 1000,
            newMethod: "Cash", newNotes: nil, delete: false)!
        XCTAssertEqual(LedgerJSON.number(edited["paid_amount"]), 1000)
        XCTAssertEqual(edited["payment_status"] as? String, "Partially Paid")
        let deleted = VendorCore.mutateRecord(
            edited, field: "order_entries", recordId: "2",
            newAmount: nil, newMethod: nil, newNotes: nil, delete: true)!
        XCTAssertEqual(LedgerJSON.number(deleted["total_cost"]), 1000)
        XCTAssertNil(VendorCore.mutateRecord(
            po, field: "payments", recordId: "missing",
            newAmount: 1, newMethod: nil, newNotes: nil, delete: false))
    }

    // MARK: Outbox durability

    func testOutboxPersistsSameKeyAndDedupes() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let item = PendingWrite(
            key: "khata_123_4", kind: .khata, label: "Wasool — MQ",
            amount: 250, targetKey: "101",
            timestampIso: "2026-12-23T12:00:00.000", createdAtMs: 123,
            payloadJSON: "{\"type\":\"PAYMENT\"}")
        let store = OutboxStore(fileURL: url)
        store.upsert(item)
        store.upsert(item) // same key retry: still one row
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.items[0].khataDelta, -250)
        // Reload from disk: durable across relaunch.
        let reloaded = OutboxStore(fileURL: url)
        XCTAssertEqual(reloaded.items.map(\.key), ["khata_123_4"])
        reloaded.update(key: "khata_123_4") {
            $0.duplicateSuspected = true
            $0.duplicateDetail = "look-alike on server"
        }
        let again = OutboxStore(fileURL: url)
        XCTAssertTrue(again.items[0].duplicateSuspected)
        again.remove(key: "khata_123_4")
        XCTAssertTrue(OutboxStore(fileURL: url).items.isEmpty)
    }

    func testOutboxCorruptFileSettlesEmpty() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-corrupt-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(OutboxStore(fileURL: url).items.isEmpty)
    }
}
