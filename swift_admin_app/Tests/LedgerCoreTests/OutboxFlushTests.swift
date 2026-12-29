import XCTest
@testable import SSmartDayEngine

/// 2026-12-29 incident regression: Nayar Anti Rs. 1,000 udhaar
/// entered offline, retried when internet returned, then nowhere
/// in the app — while the server held it exactly once. These
/// tests pin: durable pending across relaunch, same-key flush
/// exactly once, confirmed overlay visible through a reload
/// race, duplicate hold decision, timeout-retry confirming
/// without double-add, and no error ever discarding pending.
final class OutboxFlushTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-flush-\(UUID().uuidString).json")
    }
    private func nayarItem() -> PendingWrite {
        PendingWrite(
            key: "khata_1798524635999_622", kind: .khata,
            label: "Udhaar — Nayar Anti", amount: 1000,
            targetKey: "nayar", timestampIso: "2026-12-29T18:00:00",
            createdAtMs: 1798524635999,
            payloadJSON: "{\"type\":\"LOAN\",\"payment_method\":\"Cash (Previous Day)\"}")
    }

    func testOfflineEnqueueRelaunchOnlineFlushSameKeyOnce() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        // Offline: enqueue + failed attempt stays pending.
        let store = OutboxStore(fileURL: url)
        XCTAssertTrue(store.upsert(nayarItem()))
        var server: [String: Double] = [:]
        var performedKeys: [String] = []
        let offline = await OutboxFlusher.flushOne(
            store: store, item: nayarItem(),
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in nil },
            perform: { _ in throw NSError(
                domain: "test", code: -1009, userInfo: [
                    NSLocalizedDescriptionKey: "No connection"]) })
        guard case .keptPending = offline else {
            return XCTFail("offline attempt must keep pending")
        }
        // Force-close / relaunch: same row, same key, from disk.
        let relaunched = OutboxStore(fileURL: url)
        XCTAssertEqual(relaunched.items.map(\.key),
                       ["khata_1798524635999_622"])
        XCTAssertEqual(relaunched.items[0].attempts, 1)
        XCTAssertFalse(relaunched.items[0].confirmedOnServer)
        // Internet back: flush sends the SAME key, exactly once.
        let online = await OutboxFlusher.flushOne(
            store: relaunched, item: relaunched.items[0],
            serverHasExactKey: { server[$0.key] != nil },
            duplicateWarning: { _ in nil },
            perform: { row in
                performedKeys.append(row.key)
                server[row.key] = row.amount
            })
        XCTAssertEqual(online, .landed)
        XCTAssertEqual(performedKeys, ["khata_1798524635999_622"])
        XCTAssertEqual(server.count, 1)
        XCTAssertTrue(relaunched.items[0].confirmedOnServer)
        // A second flush never re-sends a confirmed row.
        let again = await OutboxFlusher.flushOne(
            store: relaunched, item: relaunched.items[0],
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in nil },
            perform: { row in performedKeys.append(row.key) })
        XCTAssertEqual(again, .alreadyConfirmed)
        XCTAssertEqual(performedKeys.count, 1)
    }

    func testFlushSuccessReloadRaceKeepsEntryVisibleOnce() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = OutboxStore(fileURL: url)
        store.upsert(nayarItem())
        _ = await OutboxFlusher.flushOne(
            store: store, item: nayarItem(),
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in nil },
            perform: { _ in })
        // Reload race: stale snapshot without the key — the saved
        // entry stays visible and counted from the overlay.
        let stale = store.visibleItems(snapshotKeys: [])
        XCTAssertEqual(stale.map(\.key), ["khata_1798524635999_622"])
        XCTAssertEqual(stale.reduce(0) { $0 + $1.khataDelta }, 1000)
        store.pruneConfirmed(snapshotKeys: [])
        XCTAssertEqual(store.items.count, 1,
                       "stale reload must not prune a saved entry")
        // Fresh snapshot contains the key: counted from snapshot
        // alone, overlay pruned — never double, never vanished.
        let freshKeys: Set<String> = ["khata_1798524635999_622"]
        XCTAssertTrue(store.visibleItems(snapshotKeys: freshKeys).isEmpty)
        store.pruneConfirmed(snapshotKeys: freshKeys)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(OutboxStore(fileURL: url).items.isEmpty)
    }

    func testDuplicateHoldDecisionSendAnywaySameKey() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = OutboxStore(fileURL: url)
        store.upsert(nayarItem())
        var performed = 0
        let held = await OutboxFlusher.flushOne(
            store: store, item: nayarItem(),
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in "Rs. 1,000 udhaar today already" },
            perform: { _ in performed += 1 })
        guard case .heldDuplicate = held else {
            return XCTFail("look-alike must hold, not send")
        }
        XCTAssertEqual(performed, 0)
        // Hold survives relaunch with the decision reachable.
        let relaunched = OutboxStore(fileURL: url)
        XCTAssertTrue(relaunched.items[0].duplicateSuspected)
        let stillHeld = await OutboxFlusher.flushOne(
            store: relaunched, item: relaunched.items[0],
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in nil },
            perform: { _ in performed += 1 })
        guard case .heldDuplicate = stillHeld else {
            return XCTFail("held row must not auto-send on retry")
        }
        XCTAssertEqual(performed, 0)
        // Send anyway: same key goes through once.
        relaunched.update(key: nayarItem().key) {
            $0.duplicateAllowed = true
            $0.duplicateSuspected = false
        }
        var sentKeys: [String] = []
        let sent = await OutboxFlusher.flushOne(
            store: relaunched, item: relaunched.items[0],
            serverHasExactKey: { _ in false },
            duplicateWarning: { _ in "look-alike" },
            perform: { sentKeys.append($0.key) })
        XCTAssertEqual(sent, .landed)
        XCTAssertEqual(sentKeys, ["khata_1798524635999_622"])
    }

    func testRetryAfterTimeoutServerAlreadyHasKeyNoDoubleAdd() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = OutboxStore(fileURL: url)
        var item = nayarItem()
        item.attempts = 7 // many offline tries: no attempt cap
        store.upsert(item)
        var server: [String: Double] = [item.key: 1000] // landed
        var performed = 0
        let outcome = await OutboxFlusher.flushOne(
            store: store, item: item,
            serverHasExactKey: { server[$0.key] == $0.amount },
            duplicateWarning: { _ in "look-alike" },
            perform: { row in
                performed += 1
                server[row.key] = row.amount
            })
        XCTAssertEqual(outcome, .landed)
        XCTAssertEqual(performed, 0, "exact key on server: never re-send")
        XCTAssertEqual(server.count, 1)
        XCTAssertTrue(store.items[0].confirmedOnServer)
        XCTAssertFalse(store.items[0].duplicateSuspected)
    }

    func testRefusalAndTokenErrorsKeepPendingVisible() async {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let store = OutboxStore(fileURL: url)
        store.upsert(nayarItem())
        for reason in ["Sign-in could not refresh. Kept as Pending.",
                       "The shop database refused this (401). Kept as Pending.",
                       "Rejected as invalid (400). Kept as Pending."] {
            let outcome = await OutboxFlusher.flushOne(
                store: store, item: store.items[0],
                serverHasExactKey: { _ in false },
                duplicateWarning: { _ in nil },
                perform: { _ in throw NSError(
                    domain: "test", code: 401, userInfo: [
                        NSLocalizedDescriptionKey: reason]) })
            guard case .keptPending(let shown) = outcome else {
                return XCTFail("error must keep pending: \(reason)")
            }
            XCTAssertEqual(shown, reason)
            XCTAssertEqual(store.items.count, 1)
            XCTAssertEqual(store.items[0].lastError, reason)
        }
        // Still there, with the plain reason, after relaunch.
        let relaunched = OutboxStore(fileURL: url)
        XCTAssertEqual(relaunched.items.count, 1)
        XCTAssertEqual(relaunched.items[0].attempts, 3)
        XCTAssertNotNil(relaunched.items[0].lastError)
    }

    func testOldFormatFileDecodesAndBadRowSalvaged() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        // Pre-v1.6.1 row: no confirmedOnServer field.
        let old = """
        [{"key":"khata_old_1","kind":"khata","label":"Udhaar — MQ",
          "amount":500,"targetKey":"mq","timestampIso":"2026-12-28T12:00:00",
          "createdAtMs":1,"attempts":2,"payloadJSON":"{}",
          "duplicateSuspected":false,"duplicateAllowed":false},
         {"damaged":true}]
        """
        try Data(old.utf8).write(to: url)
        let store = OutboxStore(fileURL: url)
        XCTAssertEqual(store.items.map(\.key), ["khata_old_1"])
        XCTAssertFalse(store.items[0].confirmedOnServer)
        XCTAssertEqual(store.items[0].attempts, 2)
    }

    func testCorruptFileBackedUpNotOverwritten() throws {
        let url = tempURL()
        try Data("not json".utf8).write(to: url)
        let store = OutboxStore(fileURL: url)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let dir = url.deletingLastPathComponent()
        let backups = (try FileManager.default
            .contentsOfDirectory(atPath: dir.path))
            .filter { $0.hasPrefix(url.lastPathComponent + ".corrupt-") }
        XCTAssertEqual(backups.count, 1)
        for backup in backups {
            try? FileManager.default.removeItem(
                at: dir.appendingPathComponent(backup))
        }
    }
}
