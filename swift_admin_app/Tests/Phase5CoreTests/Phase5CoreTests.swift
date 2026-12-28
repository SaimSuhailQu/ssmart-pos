import XCTest
@testable import SSmartDayEngine

/// Phase 5 core tests — mocks only, never live shop data.
final class Phase5CoreTests: XCTestCase {
    let today = DayKey(2026, 12, 26)
    let customers = [
        AskName(key: "c1", name: "Jamshad Mamu"),
        AskName(key: "c2", name: "MQ"),
        AskName(key: "c3", name: "Shoaib Ries"),
    ]
    let vendors = [
        AskName(key: "po1", name: "Falak Naz"),
        AskName(key: "po2", name: "Hafiz Bilal"),
    ]
    let products = [
        AskProduct(key: "p1", id: 1, name: "Atta 10kg",
                   price: 1450, stock: 9),
        AskProduct(key: "p2", id: 2, name: "Lays", price: 50, stock: 40),
    ]

    private func parse(_ text: String) -> AskEntry {
        AskParser.parse(text, customers: customers, vendors: vendors,
                        products: products, today: today)
    }

    // MARK: Ask parser

    func testAskKhataLoanRomanUrdu() {
        let e = parse("jamshad mamu loan 700")
        XCTAssertEqual(e.action, .khataLoan)
        XCTAssertEqual(e.entityKey, "c1")
        XCTAssertEqual(e.amount, 700)
        XCTAssertTrue(e.confident)
        let k = parse("jamshad ko 2.5k udhaar")
        XCTAssertEqual(k.action, .khataLoan)
        XCTAssertEqual(k.amount, 2500)
        XCTAssertEqual(k.entityKey, "c1")
    }

    func testAskWasoolMethodNeverSilent() {
        let e = parse("wasool jamshad mamu 700")
        XCTAssertEqual(e.action, .khataWasool)
        XCTAssertNil(e.method) // card must ask Cash/Online
        let cash = parse("jamshad se 500rs wapas cash")
        XCTAssertEqual(cash.action, .khataWasool)
        XCTAssertEqual(cash.amount, 500)
        XCTAssertEqual(cash.method, "Cash")
    }

    func testAskVendorBillPayAndGot() {
        let bill = parse("falak naz bill 8520")
        XCTAssertEqual(bill.action, .vendorBill)
        XCTAssertEqual(bill.entityKey, "po1")
        let pay = parse("falak naz pay 3000 cash")
        XCTAssertEqual(pay.action, .vendorPayment)
        XCTAssertEqual(pay.method, "Cash")
        let gotVendor = parse("falak got 5000")
        XCTAssertEqual(gotVendor.action, .vendorPayment)
        let gotCustomer = parse("jamshad got 500")
        XCTAssertEqual(gotCustomer.action, .khataLoan)
    }

    func testAskExpenseAndDates() {
        let e = parse("bijli 2500")
        XCTAssertEqual(e.action, .expense)
        XCTAssertEqual(e.amount, 2500)
        let y = parse("mq udhaar 100 yesterday")
        XCTAssertEqual(y.day, DayKey(2026, 12, 25))
        let future = parse("mq udhaar 100 01-01-2027")
        XCTAssertFalse(future.confident)
        XCTAssertNotNil(future.problem)
        let bad = parse("mq udhaar 100 30-02-2026")
        XCTAssertFalse(bad.confident)
    }

    func testAskUnknownNameNeverGuessed() {
        let e = parse("zorro loan 500")
        XCTAssertFalse(e.confident)
        XCTAssertNotNil(e.problem)
        let noAmount = parse("jamshad loan")
        XCTAssertFalse(noAmount.confident)
    }

    func testAskSaleCashAndKhata() {
        let sale = parse("sold 2 lays 100 cash")
        XCTAssertEqual(sale.action, .sale)
        XCTAssertEqual(sale.saleQty, 2)
        XCTAssertEqual(sale.amount, 100)
        XCTAssertEqual(sale.method, "Cash")
        XCTAssertTrue(sale.confident)
        let credit = parse("sold 1 atta udhaar to jamshad 1450")
        XCTAssertEqual(credit.action, .sale)
        XCTAssertEqual(credit.method, "Khata (Udhaar)")
        XCTAssertEqual(credit.saleCustomerKey, "c1")
        let catalogPrice = parse("sold 3 lays cash")
        XCTAssertEqual(catalogPrice.amount, 150)
    }

    func testNameMatchRules() {
        XCTAssertEqual(NameMatch.score(query: "", name: "MQ"), 0)
        XCTAssertEqual(NameMatch.score(query: "mq", name: "MQ"), 1)
        XCTAssertEqual(NameMatch.score(query: "jamshad",
                                       name: "Jamshad Mamu"), 0.85)
        XCTAssertLessThan(NameMatch.score(query: "zorro",
                                          name: "Jamshad Mamu"), 0.55)
    }

    // MARK: Reports + search

    private func inputs() -> ShopInputs {
        var inputs = ShopInputs()
        inputs.sales = [
            SaleInput(id: "1", total: 10000, paymentMethod: "Cash",
                      timestamp: "2026-12-26T10:00:00+05:00"),
            SaleInput(id: "2", total: 5000, paymentMethod: "Cash",
                      timestamp: "2026-12-25T10:00:00+05:00"),
        ]
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 3000, paymentMethod: "Cash",
                               timestamp: "2026-12-26T11:00:00+05:00",
                               vendorName: "Falak Naz"),
        ]
        inputs.expenses = [
            ExpenseInput(amount: 800, paymentMethod: "Cash",
                         timestamp: "2026-12-26T12:00:00+05:00",
                         label: "Bijli"),
        ]
        return inputs
    }

    func testReportsSaleDebtorVendor() {
        let debtors = [(name: "Jamshad Mamu", balance: 56455.0),
                       (name: "MQ", balance: 13503.0)]
        let vendorRows = [(name: "Falak Naz", billed: 14550.0,
                           paid: 14550.0)]
        let sale = ShopReports.answer(
            question: "how much did I sell last week?",
            inputs: inputs(), debtors: debtors, vendors: vendorRows,
            today: today)
        XCTAssertNotNil(sale)
        XCTAssertTrue(sale!.body.contains("last 7 days"))
        let debtor = ShopReports.answer(
            question: "who is my biggest debtor?",
            inputs: inputs(), debtors: debtors, vendors: vendorRows,
            today: today)
        XCTAssertTrue(debtor!.body.contains("Jamshad Mamu"))
        let paid = ShopReports.answer(
            question: "how much did I pay to Falak?",
            inputs: inputs(), debtors: debtors, vendors: vendorRows,
            today: today)
        XCTAssertTrue(paid!.body.contains("Falak Naz"))
        XCTAssertNil(ShopReports.answer(
            question: "what is the weather?",
            inputs: inputs(), debtors: debtors, vendors: vendorRows,
            today: today))
    }

    func testSearchFiltersAreHardGates() {
        let records = [
            SearchRecord(kind: "sale", title: "Bill #123",
                         names: "Lays", amount: 100,
                         day: today, method: "Cash"),
            SearchRecord(kind: "khata", title: "Wasool — Jamshad Mamu",
                         names: "Jamshad Mamu", amount: 5000,
                         day: today, method: "Cash"),
            SearchRecord(kind: "vendor", title: "Bill — Falak Naz",
                         names: "Falak Naz", amount: 5050,
                         day: today.adding(days: -3), method: "Cash"),
        ]
        XCTAssertEqual(ShopSearch.search(
            query: "find the lays bill", records: records,
            today: today)?.count, 1)
        XCTAssertEqual(ShopSearch.search(
            query: "find jamshad 5000", records: records,
            today: today)?.first?.kind, "khata")
        XCTAssertEqual(ShopSearch.search(
            query: "where is the falak order", records: records,
            today: today)?.count, 1)
        XCTAssertEqual(ShopSearch.search(
            query: "find jamshad 9999", records: records,
            today: today)?.count, 0)
        XCTAssertNil(ShopSearch.search(
            query: "jamshad loan 500", records: records, today: today))
    }

    // MARK: ASCII catalogue

    func testAsciiCatalogueParity() {
        let catalogue = AsciiCatalogue.catalogue
        XCTAssertGreaterThanOrEqual(catalogue.count, 100)
        XCTAssertEqual(Set(catalogue.map(\.id)).count, catalogue.count)
        XCTAssertEqual(AsciiCatalogue.byId("great_wave").label,
                       "Great Wave")
        XCTAssertEqual(AsciiCatalogue.byId("nope").id, "waves")
        XCTAssertEqual(AsciiCatalogue.byId(nil).id, "waves")
        let off = AsciiCatalogue.lines(
            entry: AsciiCatalogue.byId("off"), cols: 10, rows: 3)
        XCTAssertEqual(off, ["          ", "          ", "          "])
        let waves = AsciiCatalogue.lines(
            entry: AsciiCatalogue.byId("waves"), cols: 20, rows: 5)
        XCTAssertEqual(waves.count, 5)
        XCTAssertTrue(waves.allSatisfy { $0.count == 20 })
        // Deterministic: same grid every time.
        XCTAssertEqual(waves, AsciiCatalogue.lines(
            entry: AsciiCatalogue.byId("waves"), cols: 20, rows: 5))
        let art = AsciiCatalogue.lines(
            entry: AsciiCatalogue.byId("monogram"), cols: 20, rows: 5)
        XCTAssertEqual(art, AsciiCatalogue.monogramArt)
        for entry in catalogue {
            let b = AsciiCatalogue.brightness(
                fieldId: entry.fieldId, x: 0.5, y: 0.5, col: 3, row: 3)
            XCTAssertTrue(b >= -0.001 && b <= 1.001, entry.id)
        }
    }

    // MARK: Items / backup / timings / checklist / access

    func testItemsToBringParseAndJSON() {
        let node: [String: Any] = [
            "2": ["id": "2", "name": "Sugar", "quantity": "5 kg",
                  "note": "", "is_brought": true,
                  "created_at": 2000, "brought_at": 3000],
            "1": ["id": "1", "name": "Tea", "quantity": "2 packets",
                  "note": "urgent", "is_brought": false,
                  "created_at": 1000],
        ]
        let rows = ItemsToBringCore.parse(node)
        XCTAssertEqual(rows.map(\.name), ["Tea", "Sugar"]) // open first
        let json = ItemsToBringCore.json(
            key: "1", name: "Tea", quantity: "2 packets", note: "urgent",
            isBrought: false, createdAtMs: 1000, broughtAtMs: nil)
        XCTAssertEqual(json["is_brought"] as? Bool, false)
        XCTAssertTrue(json["brought_at"] is NSNull)
    }

    func testBackupPreviewCountsAndRefuses() {
        let payload: [String: Any] = [
            "app": "SSmart POS", "format": 1,
            "exported_at": "2026-12-26T10:00:00Z",
            "data": [
                "sales": ["1": ["total": 100], "2": ["total": 200]],
                "products": ["1": ["name": "Tea"]],
                "expenses": ["_error": "denied"],
                "mystery_node": ["x": 1],
            ] as [String: Any],
        ]
        let data = try! JSONSerialization.data(withJSONObject: payload)
        let preview = BackupCore.preview(data: data)
        XCTAssertEqual(preview.totalRecords, 3)
        XCTAssertEqual(preview.failedSections, ["expenses"])
        XCTAssertEqual(preview.unknownSections, ["mystery_node"])
        XCTAssertNil(preview.problem)
        let junk = BackupCore.preview(data: Data("hello".utf8))
        XCTAssertNotNil(junk.problem)
        XCTAssertEqual(BackupCore.nodes.count, 13)
    }

    func testPerfTimingsAndChecklist() {
        let perf = PerfTimings()
        perf.record("load", ms: 120)
        perf.record("load", ms: 80)
        perf.record("save", ms: 30)
        XCTAssertEqual(perf.snapshot().first?.name, "load")
        XCTAssertTrue(perf.slowestLine().contains("120ms"))
        let steps = SetupChecklist.steps(
            productCount: 5, customerCount: 2, vendorCount: 1,
            saleCount: 3, adminPasswordSet: nil, hasBackup: nil)
        XCTAssertEqual(steps.filter { $0.done }.count, 4)
        XCTAssertNotNil(steps[4].note)
        XCTAssertTrue(SetupChecklist.summaryLine(steps)
            .contains("4 of 6"))
    }

    func testAccessParseAndValidate() {
        XCTAssertEqual(AccessCore.encodeKey(" A.B@Example.COM "),
                       "a,b@example,com")
        XCTAssertTrue(AccessCore.isValidEmail("a@b.com"))
        XCTAssertFalse(AccessCore.isValidEmail("not-an-email"))
        let allowed = AccessCore.parseAllowed([
            "brother@example,com": [
                "email": "brother@example.com",
                "addedAt": "2026-12-26T10:00:00Z",
                "addedBy": "owner@example.com",
            ],
        ], ownerEmail: "owner@example.com")
        XCTAssertEqual(allowed.first?.email, "brother@example.com")
        let requests = AccessCore.parseRequests([
            "x@y,com": ["email": "x@y.com",
                        "requestedAt": "2026-12-26T09:00:00Z"],
        ])
        XCTAssertEqual(requests.first?.email, "x@y.com")
    }

    func testPhotoKhataOCRReviewLines() {
        let text = """
        Jamshad Mamu
        atta 1450 udhaar
        wasool 500
        MQ 40
        unreadable scribble
        """
        let lines = PhotoKhataCore.parse(
            ocrText: text, knownNames: ["Jamshad Mamu", "MQ"],
            today: today)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].personName, "Jamshad Mamu")
        XCTAssertEqual(lines[0].amount, 1450)
        XCTAssertEqual(lines[0].isWasool, false)
        XCTAssertEqual(lines[1].isWasool, true)
        XCTAssertEqual(lines[2].amount, 40)
        XCTAssertEqual(lines[2].personName, "MQ")
        XCTAssertTrue(lines.allSatisfy { $0.uncertain })
    }

    func testLicenseParse() {
        XCTAssertNil(LicenseCore.parse(nil))
        XCTAssertNil(LicenseCore.parse([:]))
        let info = LicenseCore.parse([
            "status": "trial", "tier": "trial",
            "daysRemaining": 9, "inGrace": false,
        ])
        XCTAssertEqual(info?.daysRemaining, 9)
        XCTAssertTrue(info!.summary.contains("trial"))
    }

    // MARK: v1.1.0 completion core

    func testSSEParserPutPatchKeepAlive() {
        var parser = SSEParser()
        let chunk = "event: put\ndata: {\"path\":\"/\",\"data\":{\"a\":1}}\n\n"
            + "event: keep-alive\ndata: null\n\n"
            + "event: patch\ndata: {\"path\":\"/x\",\"data\":2}\n\n"
        let events = parser.feed(chunk)
        XCTAssertEqual(events.count, 3)
        XCTAssertTrue(events[0].isDataChange)
        XCTAssertFalse(events[1].isDataChange)
        XCTAssertTrue(events[2].isDataChange)
        // Split across chunks still parses.
        var split = SSEParser()
        XCTAssertTrue(split.feed("event: put\nda").isEmpty)
        let rest = split.feed("ta: {}\n\n")
        XCTAssertEqual(rest.first?.name, "put")
        var revoked = SSEParser()
        let auth = revoked.feed("event: auth_revoked\ndata: \"expired\"\n\n")
        XCTAssertTrue(auth.first?.needsReconnect ?? false)
    }

    func testSSEParserHugeInitialPutIsBounded() {
        // RTDB first put = whole node on one line. Feed 5 MB in
        // small chunks: parser must stay bounded, still emit the
        // put event, then parse the next event normally.
        var parser = SSEParser()
        var events: [SSEParser.Event] = []
        events += parser.feed("event: put\ndata: {\"path\":\"/\",\"data\":{")
        let chunk = String(repeating: "\"k\":1234567890,", count: 256)
        for _ in 0..<1300 { events += parser.feed(chunk) }
        events += parser.feed("}}\n\nevent: patch\ndata: {}\n\n")
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.first?.name, "put")
        XCTAssertLessThanOrEqual(events.first?.data.count ?? 99999, 1024)
        XCTAssertEqual(events.last?.name, "patch")
    }


    func testHugeStringStripperRealPurchaseOrdersScale() {
        // Live purchase_orders is ~32 MB: base64 bill_url strings
        // repeated in order_entries/payments. Stripping must
        // shrink it to a small graph, keep valid JSON, and keep
        // every amount/name byte-identical.
        let photo = String(repeating: "aGVsbG8=", count: 12500) // 100 KB
        var pos: [String] = []
        for i in 0..<200 {
            pos.append(
                "\"po\(i)\":{\"vendor_name\":\"Vendor \(i)\","
                + "\"total_cost\":\(1000 + i),\"bill_url\":\"\(photo)\","
                + "\"order_entries\":[{\"amount\":\(500 + i),"
                + "\"notes\":\"mix \\\"items\\\" \(i)\","
                + "\"bill_url\":\"\(photo)\"}]}")
        }
        let json = "{" + pos.joined(separator: ",") + "}"
        let data = Data(json.utf8)
        XCTAssertGreaterThan(data.count, 20_000_000)
        let stripped = HugeStringStripper.strip(data)
        XCTAssertLessThan(stripped.count, 200_000)
        let parsed = try! JSONSerialization.jsonObject(with: stripped)
            as! [String: Any]
        XCTAssertEqual(parsed.count, 200)
        let po7 = parsed["po7"] as! [String: Any]
        XCTAssertEqual(po7["vendor_name"] as? String, "Vendor 7")
        XCTAssertEqual((po7["total_cost"] as? NSNumber)?.intValue, 1007)
        XCTAssertEqual(po7["bill_url"] as? String, HugeStringStripper.marker)
        let entry = (po7["order_entries"] as! [[String: Any]])[0]
        XCTAssertEqual((entry["amount"] as? NSNumber)?.intValue, 507)
        XCTAssertEqual(entry["notes"] as? String, "mix \"items\" 7")
        // Small bodies and short strings pass through untouched.
        let small = Data("{\"a\":\"hello\"}".utf8)
        XCTAssertEqual(HugeStringStripper.strip(small), small)
        // Escaped quotes inside a huge string must not end it early.
        let tricky = "{\"x\":\"" + String(repeating: "\\\"", count: 9000)
            + "\",\"y\":42}"
        let out = HugeStringStripper.strip(Data(tricky.utf8))
        let reparsed = try! JSONSerialization.jsonObject(with: out)
            as! [String: Any]
        XCTAssertEqual((reparsed["y"] as? NSNumber)?.intValue, 42)
        XCTAssertEqual(reparsed["x"] as? String, HugeStringStripper.marker)
    }

    func testCloudAIEntryCanonicalMapping() {
        XCTAssertEqual(
            CloudAIEntry.canonicalText(json: [
                "kind": "khata_wasool", "name": "MQ",
                "amount": 500, "method": "cash"]),
            "wasool MQ 500 cash")
        XCTAssertEqual(
            CloudAIEntry.canonicalText(json: [
                "kind": "vendor_bill", "name": "Falak Naz",
                "amount": "8,520"]),
            "Falak Naz bill 8520")
        XCTAssertNil(CloudAIEntry.canonicalText(json: [
            "kind": "khata_loan", "name": "", "amount": 100]))
        XCTAssertNil(CloudAIEntry.canonicalText(json: [
            "kind": "question", "amount": 0]))
        // The mapped text must pass the local parser gate.
        let canonical = CloudAIEntry.canonicalText(json: [
            "kind": "khata_loan", "name": "Jamshad Mamu",
            "amount": 700])!
        let entry = parse(canonical)
        XCTAssertEqual(entry.action, .khataLoan)
        XCTAssertEqual(entry.entityKey, "c1")
        XCTAssertTrue(entry.confident)
        let extracted = CloudAIEntry.extractJSON(
            "```json\n{\"kind\":\"expense\",\"name\":\"bijli\",\"amount\":2500}\n```")
        XCTAssertEqual(extracted?["kind"] as? String, "expense")
    }

    func testGoogleOAuthCore() {
        let id = "3113728357-abc123.apps.googleusercontent.com"
        XCTAssertEqual(GoogleOAuthCore.reversedScheme(clientId: id),
                       "com.googleusercontent.apps.3113728357-abc123")
        XCTAssertEqual(GoogleOAuthCore.redirectURI(clientId: id),
                       "com.googleusercontent.apps.3113728357-abc123:/oauth2redirect")
        let url = GoogleOAuthCore.authorizationURL(
            clientId: id, codeChallenge: "challenge", state: "state")
        XCTAssertTrue(url?.absoluteString.contains("drive.appdata") ?? false)
        XCTAssertTrue(GoogleOAuthCore.looksLikeClientId(id))
        XCTAssertFalse(GoogleOAuthCore.looksLikeClientId("not a client"))
        let web = "3113728357-web999.apps.googleusercontent.com"
        XCTAssertTrue(GoogleOAuthCore.isUsableIOSClientId(
            id, webClientId: web))
        XCTAssertFalse(GoogleOAuthCore.isUsableIOSClientId(
            web, webClientId: web))
    }

    func testRestorePlanKeepsMissingAndErrorSectionsLive() {
        let plan = RestoreCore.plan(sections: [
            "sales": ["s1": [:], "s2": [:]],
            "expenses": ["_error": "read failed"],
            "unknown_node": ["x": [:]],
        ], knownNodes: BackupCore.nodes)
        XCTAssertEqual(plan.replace.count, 1)
        XCTAssertEqual(plan.replace.first?.node, "sales")
        XCTAssertEqual(plan.totalRecords, 2)
        XCTAssertTrue(plan.skipped.contains {
            $0.contains("expenses") && $0.contains("kept live")
        })
        XCTAssertTrue(plan.skipped.contains {
            $0.contains("customers") && $0.contains("kept live")
        })
    }

    func testDriveRetention() {
        XCTAssertEqual(
            DriveBackupCore.idsToDelete(
                idsNewestFirst: ["a", "b", "c"], keep: 2), ["c"])
        XCTAssertTrue(DriveBackupCore.idsToDelete(
            idsNewestFirst: ["a"], keep: 10).isEmpty)
        XCTAssertEqual(DriveBackupCore.fileName(stamp: "20261227-0100"),
                       "ssmart-pos-backup-20261227-0100.json")
    }

    func testFirebaseRefreshSnakeCase() throws {
        let json = "{\"id_token\":\"abc\",\"refresh_token\":\"def\",\"expires_in\":\"3600\"}"
        let r = try JSONDecoder().decode(
            FirebaseRefreshResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.idToken, "abc")
        XCTAssertEqual(r.refreshToken, "def")
        XCTAssertEqual(r.expiresIn, "3600")
    }
}
