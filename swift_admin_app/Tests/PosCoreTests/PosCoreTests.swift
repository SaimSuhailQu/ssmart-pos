import XCTest
@testable import SSmartDayEngine

/// Phase 4 core tests — mocks only, never live shop data.
final class PosCoreTests: XCTestCase {

    private func line(_ key: String, _ id: Int64, _ name: String,
                      _ price: Double, _ qty: Int) -> CartLine {
        CartLine(productKey: key, productId: id, name: name,
                 barcode: "", category: "General", price: price, qty: qty)
    }

    // MARK: Catalog

    func testParseProductsFlutterFieldRules() {
        let node: [String: Any] = [
            "42": ["id": 42, "name": " Sugar 1kg ", "barcode": "111",
                   "price": 180, "stock": 9, "category": "Grocery",
                   "cost_price": 160],
            "abc": ["name": "", "product_name": "Tea",
                    "product_barcode": "222", "price": "250",
                    "stock": "3", "costPrice": 200],
            "7": ["id": 7, "price": 10, "stock": 0],
        ]
        let products = CatalogCore.parseProducts(node)
        XCTAssertEqual(products.count, 3)
        let sugar = products.first { $0.key == "42" }!
        XCTAssertEqual(sugar.name, "Sugar 1kg")
        XCTAssertEqual(sugar.stock, 9)
        XCTAssertEqual(sugar.costPrice, 160)
        let tea = products.first { $0.key == "abc" }!
        XCTAssertEqual(tea.name, "Tea")
        XCTAssertEqual(tea.barcode, "222")
        XCTAssertEqual(tea.price, 250)
        XCTAssertEqual(tea.category, "General")
        XCTAssertEqual(tea.costPrice, 200)
        let unnamed = products.first { $0.key == "7" }!
        XCTAssertEqual(unnamed.name, "Product 7")
    }

    func testCatalogSearchEveryTokenMustMatch() {
        let products = CatalogCore.parseProducts([
            "1": ["id": 1, "name": "Sugar 1kg", "barcode": "111",
                  "price": 180, "stock": 9, "category": "Grocery"],
            "2": ["id": 2, "name": "Sugar 5kg", "barcode": "112",
                  "price": 850, "stock": 2, "category": "Grocery"],
            "3": ["id": 3, "name": "Tea", "barcode": "222",
                  "price": 250, "stock": 3, "category": "Grocery"],
        ])
        XCTAssertEqual(CatalogCore.search(products, query: "sugar 1kg")
            .map(\.key), ["1"])
        XCTAssertEqual(CatalogCore.search(products, query: "111")
            .map(\.key), ["1"])
        XCTAssertEqual(CatalogCore.search(products, query: "grocery")
            .count, 3)
        XCTAssertEqual(CatalogCore.search(products, query: "").count, 3)
        XCTAssertTrue(CatalogCore.search(products, query: "sugar tea")
            .isEmpty)
    }

    func testProductJSONAndNameFormatting() {
        XCTAssertEqual(CatalogCore.formattedName("sugar 1kg pack"),
                       "Sugar 1kg Pack")
        let json = CatalogCore.productJSON(
            key: "123", name: "atta 10kg", barcode: "999", price: 1400,
            costPrice: 1300, stock: 4, category: "Grocery")
        XCTAssertEqual(json["id"] as? Int64, 123)
        XCTAssertEqual(json["name"] as? String, "Atta 10kg")
        XCTAssertEqual(json["cost_price"] as? Double, 1300)
        XCTAssertEqual(json["stock"] as? Int, 4)
        XCTAssertNotNil(CatalogCore.validateProduct(
            name: " ", price: 1, costPrice: 0, stock: 0))
        XCTAssertNotNil(CatalogCore.validateProduct(
            name: "X", price: -1, costPrice: 0, stock: 0))
        XCTAssertNil(CatalogCore.validateProduct(
            name: "X", price: 0, costPrice: 0, stock: 0))
    }

    // MARK: Checkout legs

    func testCheckoutValidationSplitLegs() {
        let lines = [line("1", 1, "Sugar", 180, 2),
                     line("manual_1", 0, "General items", 40, 1)]
        // subtotal 400, discount 50 -> total 350
        XCTAssertNil(PosCore.validateCheckout(
            lines: lines, discount: 50,
            legs: [CheckoutLeg(method: "Cash", amount: 200),
                   CheckoutLeg(method: "EasyPaisa", amount: 100),
                   CheckoutLeg(method: "Khata (Udhaar)", amount: 50)],
            customerKey: "101"))
        // legs must add up
        XCTAssertNotNil(PosCore.validateCheckout(
            lines: lines, discount: 50,
            legs: [CheckoutLeg(method: "Cash", amount: 300)],
            customerKey: nil))
        // khata leg needs a customer
        XCTAssertNotNil(PosCore.validateCheckout(
            lines: lines, discount: 50,
            legs: [CheckoutLeg(method: "Cash", amount: 300),
                   CheckoutLeg(method: "Khata (Udhaar)", amount: 50)],
            customerKey: nil))
        XCTAssertNotNil(PosCore.validateCheckout(
            lines: lines, discount: 500,
            legs: [CheckoutLeg(method: "Cash", amount: 0)],
            customerKey: nil))
        XCTAssertNotNil(PosCore.validateCheckout(
            lines: [], discount: 0,
            legs: [CheckoutLeg(method: "Cash", amount: 0)],
            customerKey: nil))
    }

    func testPaymentMethodSingleVsSplit() {
        XCTAssertEqual(PosCore.paymentMethod(
            for: [CheckoutLeg(method: "Cash", amount: 100)]), "Cash")
        XCTAssertEqual(PosCore.paymentMethod(
            for: [CheckoutLeg(method: "Khata (Udhaar)", amount: 100)]),
            "Khata (Udhaar)")
        XCTAssertEqual(PosCore.paymentMethod(
            for: [CheckoutLeg(method: "Cash", amount: 60),
                  CheckoutLeg(method: "EasyPaisa", amount: 40)]), "Split")
    }

    func testStockDecrementsGroupedManualExcluded() {
        let lines = [line("42", 42, "Sugar", 180, 2),
                     line("42", 42, "Sugar", 180, 1),
                     line("manual_9", 0, "General items", 40, 5),
                     line("7", 7, "Tea", 250, 1)]
        let moves = PosCore.stockDecrements(lines)
        XCTAssertEqual(moves.count, 2)
        XCTAssertEqual(moves.first { $0.key == "42" }?.qty, 3)
        XCTAssertEqual(moves.first { $0.key == "7" }?.qty, 1)
    }

    func testSaleJSONSchemaSplitWithCustomer() {
        let lines = [line("42", 42, "Sugar 1kg", 180, 2)]
        let json = PosCore.saleJSON(
            saleId: "1797000000000", lines: lines, discount: 10,
            legs: [CheckoutLeg(method: "Cash", amount: 200),
                   CheckoutLeg(method: "Khata (Udhaar)", amount: 150)],
            tendered: 500, change: 300,
            timestampIso: "2026-12-26T15:00:00.000",
            cashierName: "Mobile Cashier", customerKey: "101",
            customerName: "MQ", customerPhone: "0300",
            clientTxId: "tx-1")
        XCTAssertEqual(json["total"] as? Double, 350)
        XCTAssertEqual(json["subtotal"] as? Double, 360)
        XCTAssertEqual(json["payment_method"] as? String, "Split")
        XCTAssertEqual(json["store_branch"] as? String, "Mobile POS App")
        XCTAssertEqual(json["customer_id"] as? String, "101")
        XCTAssertEqual(json["client_tx_id"] as? String, "tx-1")
        XCTAssertNotNil(json["ts"])
        let payments = json["payments"] as? [[String: Any]]
        XCTAssertEqual(payments?.count, 2)
        XCTAssertEqual(payments?[1]["method"] as? String, "Khata (Udhaar)")
        XCTAssertEqual(payments?[1]["amount"] as? Double, 150)
        let items = json["items"] as? [[String: Any]]
        XCTAssertEqual(items?[0]["product_id"] as? Int64, 42)
        XCTAssertEqual(items?[0]["qty"] as? Int, 2)
    }

    func testKhataLegJSONExactShape() {
        let lines = [line("42", 42, "Sugar 1kg", 180, 2)]
        let json = PosCore.khataLegJSON(
            entryKey: "khata_sale_999_111", saleId: "999",
            customerKey: "101", customerName: "MQ", amount: 150,
            lines: lines, timestampIso: "2026-12-26T15:00:00.000",
            createdAtIso: "2026-12-26T15:00:00.000")
        XCTAssertEqual(json["payment_method"] as? String, "Khata Bill #999")
        XCTAssertEqual(json["type"] as? String, "LOAN")
        XCTAssertEqual(json["amount"] as? Double, 150)
        XCTAssertEqual(json["notes"] as? String,
                       "Mobile POS Checkout: 2x Sugar 1kg")
        XCTAssertEqual(json["customer_id"] as? Int64, 101)
        XCTAssertNil(json["quick"])
        let quickKey = QuickKhata.keyForName("Ramzan")
        let quick = PosCore.khataLegJSON(
            entryKey: "khata_sale_999_111", saleId: "999",
            customerKey: quickKey, customerName: "Ramzan", amount: 150,
            lines: lines, timestampIso: "2026-12-26T15:00:00.000",
            createdAtIso: "2026-12-26T15:00:00.000")
        XCTAssertEqual(quick["quick"] as? Bool, true)
        XCTAssertEqual(quick["quick_name"] as? String, "Ramzan")
    }

    /// The split-khata day math: cash leg = cash bill, khata portion
    /// counted once as udhaar, total sale = bill total. No double.
    func testSplitSaleDayEngineCountsOnce() {
        let day = DayKey(2026, 12, 26)
        var inputs = ShopInputs()
        inputs.sales = [SaleInput(
            id: "999", total: 350, paymentMethod: "Split",
            timestamp: "2026-12-26T15:00:00.000", customerId: "101",
            customerName: "MQ",
            legs: [(method: "Cash", amount: 200),
                   (method: "Khata (Udhaar)", amount: 150)])]
        inputs.khata = [KhataEntryInput(
            customerId: "101", key: "khata_sale_999_111", type: "LOAN",
            amount: 150, paymentMethod: "Khata Bill #999",
            timestamp: "2026-12-26T15:00:00.000")]
        let breakdown = DayEngine.dayUdhaarBreakdown(
            day: day, sales: inputs.sales, khata: inputs.khata)
        XCTAssertEqual(breakdown.total, 150, accuracy: 0.005)
        let totals = DayEngine.dashboardTotals(
            day: day, inputs: inputs, openingCash: 0, openingOnline: 0)
        XCTAssertEqual(totals.accounting.cashBills, 200, accuracy: 0.005)
        XCTAssertEqual(totals.accounting.udhaarBills, 150, accuracy: 0.005)
        XCTAssertEqual(totals.totalSale, 350, accuracy: 0.005)
    }

    func testPrintRequestJSONLegs() {
        let receipt = ReceiptData(
            saleId: "999", timestampIso: "2026-12-26T15:00:00.000",
            cashierName: "Mobile Cashier", customerName: "MQ",
            items: [line("42", 42, "Sugar", 180, 2)],
            subtotal: 360, discount: 10, tax: 0, total: 350,
            legs: [CheckoutLeg(method: "Cash", amount: 200),
                   CheckoutLeg(method: "Khata (Udhaar)", amount: 150)],
            paymentMethod: "Split", tendered: 500, change: 300)
        let json = PosCore.printRequestJSON(
            requestId: "print_1_2", saleId: "999", receipt: receipt,
            timestampIso: "2026-12-26T15:01:00.000")
        XCTAssertEqual(json["status"] as? String, "PENDING")
        let payment = json["payment"] as? [String: Any]
        let payments = payment?["payments"] as? [[String: Any]]
        XCTAssertEqual(payments?.count, 2)
        XCTAssertEqual(payment?["customerName"] as? String, "MQ")
    }

    // MARK: Receipt text / ESC-POS (logo text unchanged)

    private var sampleReceipt: ReceiptData {
        ReceiptData(
            saleId: "1797000000000",
            timestampIso: "2026-12-26T15:04:00.000",
            cashierName: "Mobile Cashier", customerName: "MQ",
            items: [line("42", 42, "Sugar 1kg", 180, 2)],
            subtotal: 360, discount: 10, tax: 0, total: 350,
            legs: [CheckoutLeg(method: "Cash", amount: 200),
                   CheckoutLeg(method: "Khata (Udhaar)", amount: 150)],
            paymentMethod: "Split", tendered: 500, change: 300)
    }

    func testReceiptTextExactHeaderFooterAndLegs() {
        let text = ReceiptText.make(sampleReceipt)
        XCTAssertTrue(text.contains("SS MART"))
        XCTAssertTrue(text.contains("Old Lakar Mandi"))
        XCTAssertTrue(text.contains("Opposite Railway Station, Havelian"))
        XCTAssertTrue(text.contains("Ph: 0316-5915787"))
        XCTAssertTrue(text.contains("Ph: 0310-8868690"))
        XCTAssertTrue(text.contains("TOTAL BILL:"))
        XCTAssertTrue(text.contains("PKR 350"))
        XCTAssertTrue(text.contains("Paid via Cash:"))
        XCTAssertTrue(text.contains("Paid via Khata (Udhaar):"))
        XCTAssertTrue(text.contains("THANKS FOR YOUR VISIT"))
        XCTAssertTrue(text.contains("Software Developed By: SSQ"))
    }

    func testEscPosBytesLayoutAndCut() {
        let data = EscPosReceipt.make(sampleReceipt, columns: 48)
        let bytes = [UInt8](data)
        XCTAssertEqual(Array(bytes.prefix(2)), [0x1B, 0x40]) // init
        XCTAssertEqual(Array(bytes.suffix(3)), [0x1D, 0x56, 0x01]) // cut
        let text = String(bytes: bytes, encoding: .ascii) ?? ""
        XCTAssertTrue(text.contains("SS MART"))
        XCTAssertTrue(text.contains("TOTAL: Rs. 350.00"))
        XCTAssertTrue(text.contains("Paid via Khata (Udhaar):"))
        XCTAssertTrue(text.contains("THANKS FOR YOUR VISIT"))
        // CODE128 barcode of SSM + padded sale id
        XCTAssertTrue(text.contains("SSM1797000000000"))
        let narrow = EscPosReceipt.make(sampleReceipt, columns: 32)
        XCTAssertTrue(narrow.count < data.count)
    }

    func testReceiptParseRoundTrip() {
        let row: [String: Any] = [
            "total": 350, "subtotal": 360, "discount": 10, "tax": 0,
            "payment_method": "Split", "amount_tendered": 500,
            "change_given": 300, "timestamp": "2026-12-26T15:04:00.000",
            "user_name": "Mobile Cashier", "customer_name": "MQ",
            "items": [["product_id": 42, "product_name": "Sugar 1kg",
                       "qty": 2, "price": 180]],
            "payments": [["method": "Cash", "amount": 200],
                         ["method": "Khata (Udhaar)", "amount": 150]],
        ]
        let receipt = ReceiptData.parse(saleId: "999", row: row)
        XCTAssertEqual(receipt.total, 350)
        XCTAssertEqual(receipt.items.first?.qty, 2)
        XCTAssertEqual(receipt.legs.count, 2)
        XCTAssertEqual(receipt.customerName, "MQ")
    }

    // MARK: Money rows

    func testExpenseJSONAndParse() {
        let json = MoneyCore.expenseJSON(
            id: "555", amount: 300, description: "Rickshaw",
            category: "Transport", loggedBy: "Mobile Admin",
            timestampIso: "2026-12-26T10:00:00.000",
            paymentMethod: MoneyCore.cashMethod(saved: true))
        XCTAssertEqual(json["payment_method"] as? String,
                       "Cash (Previous Day)")
        XCTAssertEqual(json["id"] as? Int64, 555)
        let rows = MoneyCore.parseExpenses(["555": json])
        XCTAssertEqual(rows.first?.description, "Rickshaw")
        XCTAssertEqual(rows.first?.day, DayKey(2026, 12, 26))
        // legacy row without method reads Cash
        let legacy = MoneyCore.parseExpenses([
            "1": ["amount": 50, "description": "Old",
                  "timestamp": "2026-12-20T10:00:00"],
        ])
        XCTAssertEqual(legacy.first?.paymentMethod, "Cash")
        XCTAssertEqual(legacy.first?.category, "Others")
    }

    func testClosingJSONTotalAndNoCountedPile() {
        let json = MoneyCore.closingJSON(
            id: "777", day: DayKey(2026, 12, 26), cashAmount: 16810,
            onlineAmount: 14400, notes: " ok ", loggedBy: "Admin",
            timestampIso: "2026-12-26T23:00:00.000")
        XCTAssertEqual(json["total"] as? Double, 31210)
        XCTAssertEqual(json["date"] as? String, "2026-12-26")
        XCTAssertEqual(json["notes"] as? String, "ok")
        XCTAssertNil(json["counted_pile"])
        let rows = MoneyCore.parseClosings(["777": json])
        XCTAssertEqual(rows.first?.cashAmount, 16810)
        XCTAssertNil(rows.first?.countedPile)
    }

    func testAdjustmentAndMovementJSON() {
        let adj = MoneyCore.adjustmentJSON(
            day: DayKey(2026, 12, 26), amount: -500,
            reason: "Count short", bucketSaved: true)
        XCTAssertEqual(adj["bucket"] as? String, "saved")
        XCTAssertEqual(adj["timestamp"] as? String,
                       "2026-12-26T12:00:00.000")
        let mov = MoneyCore.movementJSON(
            day: DayKey(2026, 12, 26), kind: .ownerDraw,
            sourcePool: "cash", amount: 2000, note: "Home",
            cashSource: "saved")
        XCTAssertEqual(mov["kind"] as? String, "ownerDraw")
        XCTAssertEqual(mov["cash_source"] as? String, "saved")
        let rows = MoneyCore.parseMovements(["mov_1": mov])
        XCTAssertEqual(rows.first?.kind, .ownerDraw)
        XCTAssertEqual(rows.first?.kindLabel, "Owner draw (cash)")
        // unrecognised kind is skipped, never guessed
        XCTAssertTrue(MoneyCore.parseMovements([
            "x": ["kind": "sideways", "amount": 10,
                  "timestamp": "2026-12-26T12:00:00.000"],
        ]).isEmpty)
    }

    func testTransactionsSearch() {
        let node: [String: Any] = [
            "999": ["total": 350, "payment_method": "Split",
                    "timestamp": "2026-12-26T15:04:00.000",
                    "customer_name": "MQ",
                    "items": [["product_id": 42,
                               "product_name": "Sugar 1kg",
                               "qty": 2, "price": 180]]],
            "888": ["total": 100, "payment_method": "Cash",
                    "timestamp": "2026-12-25T10:00:00.000",
                    "items": [["product_id": 7, "product_name": "Tea",
                               "qty": 1, "price": 100]]],
        ]
        let rows = TransactionCore.parseSales(node)
        XCTAssertEqual(rows.first?.saleId, "999") // newest first
        XCTAssertEqual(TransactionCore.search(rows, query: "sugar")
            .map(\.saleId), ["999"])
        XCTAssertEqual(TransactionCore.search(rows, query: "mq 350")
            .map(\.saleId), ["999"])
        XCTAssertEqual(TransactionCore.search(rows, query: "tea")
            .map(\.saleId), ["888"])
    }

    func testDuplicateWarnings() {
        let day = DayKey(2026, 12, 26)
        let expenses = MoneyCore.parseExpenses([
            "1": ["amount": 300, "description": "Rickshaw",
                  "timestamp": "2026-12-26T10:00:00.000"],
        ])
        XCTAssertNotNil(PosDuplicate.expense(
            rows: expenses, amount: 300, description: "rickshaw",
            day: day, excludingKey: "2"))
        XCTAssertNil(PosDuplicate.expense(
            rows: expenses, amount: 300, description: "Rickshaw",
            day: day, excludingKey: "1"))
        XCTAssertNil(PosDuplicate.expense(
            rows: expenses, amount: 301, description: "Rickshaw",
            day: day, excludingKey: "2"))
        let movements = MoneyCore.parseMovements([
            "m1": ["kind": "deposit", "source_pool": "cash",
                   "amount": 5000,
                   "timestamp": "2026-12-26T12:00:00.000"],
        ])
        XCTAssertNotNil(PosDuplicate.movement(
            rows: movements, amount: 5000, kind: .deposit, day: day,
            excludingKey: "m2"))
        XCTAssertNil(PosDuplicate.movement(
            rows: movements, amount: 5000, kind: .withdrawal, day: day,
            excludingKey: "m2"))
    }

    func testOutboxNewKindsRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("outbox.json")
        let store = OutboxStore(fileURL: file)
        for (index, kind) in [PendingKind.sale, .product, .expense,
                              .closing, .adjustment, .movement]
            .enumerated() {
            store.upsert(PendingWrite(
                key: "k\(index)", kind: kind, label: "L\(index)",
                amount: Double(index), targetKey: "t\(index)",
                timestampIso: "2026-12-26T10:00:00.000",
                createdAtMs: Int64(index), payloadJSON: "{}"))
        }
        let reloaded = OutboxStore(fileURL: file)
        XCTAssertEqual(reloaded.items.count, 6)
        XCTAssertEqual(reloaded.items.map(\.kind),
                       [.sale, .product, .expense, .closing,
                        .adjustment, .movement])
        // same-key upsert never duplicates
        store.upsert(PendingWrite(
            key: "k0", kind: .sale, label: "retry", amount: 1,
            targetKey: "t0", timestampIso: "2026-12-26T10:00:00.000",
            createdAtMs: 0, payloadJSON: "{}"))
        XCTAssertEqual(OutboxStore(fileURL: file).items.count, 6)
    }
}
