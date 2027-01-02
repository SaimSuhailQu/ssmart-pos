import XCTest
@testable import SSmartDayEngine

/// Golden fixtures ported from the Dart tests
/// (cash_source_test.dart Dec 7 fixture, daily_cash_test.dart Dec 8
/// restated end-to-end). Locked figures — if these move, the port is
/// wrong, never the fixture.
final class DayEngineTests: XCTestCase {
    private func dec7Inputs() -> ShopInputs {
        var inputs = ShopInputs()
        inputs.sales = [
            SaleInput(id: "s1", total: 300, paymentMethod: "Cash",
                      timestamp: "2026-12-07T10:00:00"),
            SaleInput(id: "s2", total: 4250, paymentMethod: "Khata (Udhaar)",
                      timestamp: "2026-12-07T10:30:00"),
        ]
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 4450, paymentMethod: "Cash",
                               timestamp: "2026-12-07T11:00:00"),
            VendorPaymentInput(amount: 2000, paymentMethod: "Cash (Previous Day)",
                               timestamp: "2026-12-07T19:55:00"),
        ]
        inputs.khata = [
            // 6,000 repayment matches the 6,000 loan (same customer/day/
            // amount) = same-day; 3,820 unmatched = older.
            KhataEntryInput(customerId: "1", key: "w1", type: "PAYMENT",
                            amount: 6000, paymentMethod: "Cash",
                            timestamp: "2026-12-07T12:00:00"),
            KhataEntryInput(customerId: "1", key: "w2", type: "PAYMENT",
                            amount: 3820, paymentMethod: "Cash",
                            timestamp: "2026-12-07T12:30:00"),
            KhataEntryInput(customerId: "1", key: "l1", type: "LOAN",
                            amount: 6000, paymentMethod: "Cash",
                            timestamp: "2026-12-07T13:00:00"),
        ]
        inputs.closings = [
            ClosingInput(id: "c6", date: "2026-12-06", total: 9694 + 2880,
                         cashAmount: 9694, onlineAmount: 2880,
                         timestamp: "2026-12-06T21:00:00"),
            ClosingInput(id: "c7", date: "2026-12-07", total: 12320 + 2130,
                         cashAmount: 12320, onlineAmount: 2130,
                         timestamp: "2026-12-07T21:00:00"),
        ]
        inputs.movements = [
            CashMovementInput(id: "m1", kind: .deposit, amount: 3000,
                              timestamp: "2026-12-07T12:00:00", cashSource: "today"),
            CashMovementInput(id: "m2", kind: .deposit, amount: 6390,
                              timestamp: "2026-12-07T12:00:00", cashSource: "today"),
            CashMovementInput(id: "m3", kind: .ownerDraw, amount: 200,
                              timestamp: "2026-12-07T12:00:00", cashSource: "saved"),
        ]
        inputs.adjustments = [
            AdjustmentInput(id: "a1", amount: 6390,
                            timestamp: "2026-12-07T15:00:00"),
            AdjustmentInput(id: "a2", amount: -4,
                            timestamp: "2026-12-07T16:00:00"),
        ]
        return inputs
    }

    func testDec7Golden() {
        let inputs = dec7Inputs()
        let day = DayKey(2026, 12, 7)
        let summary = DayEngine.summarize(day: day, inputs: inputs)
        let totals = DayEngine.dashboardTotals(
            day: day, inputs: inputs,
            openingCash: summary.openingCash, openingOnline: summary.openingOnline)
        let a = totals.accounting
        XCTAssertEqual(a.cashBills, 300)
        XCTAssertEqual(a.udhaarBills, 4250)
        XCTAssertEqual(a.khataWasoolCash, 9820)
        XCTAssertEqual(a.khataWasoolSameDayCash, 6000)
        XCTAssertEqual(a.khataWasoolOlderCash, 3820)
        XCTAssertEqual(a.todayDepositOut, 3000) // 9,390 − 6,390 paired
        XCTAssertEqual(a.todayCashOut, 13450)
        XCTAssertEqual(a.savedCashOut, 2000)
        XCTAssertEqual(a.extraCashSales, 21650)
        XCTAssertEqual(a.extraOnlineSales, 2130)
        XCTAssertEqual(a.effectiveCashIn, 21950)
        XCTAssertEqual(totals.totalSale, 28330) // LOCKED
        XCTAssertEqual(summary.openingCash, 9694)
        XCTAssertEqual(summary.closingCashBalance, 16810) // LOCKED
        XCTAssertEqual(summary.closingOnlineBalance, 14400) // LOCKED
        XCTAssertEqual(summary.drawer, 12320)
        XCTAssertEqual(summary.pile, 4490)
        XCTAssertTrue(a.cashTillIdentityHolds)
        XCTAssertTrue(a.onlineTillIdentityHolds)
    }

    func testDec8Golden() {
        var inputs = ShopInputs()
        inputs.sales = [
            SaleInput(id: "s8", total: 7790, paymentMethod: "Khata (Udhaar)",
                      timestamp: "2026-12-08T10:00:00"),
        ]
        inputs.khata = [500.0, 4500, 1060, 40].enumerated().map { i, amount in
            KhataEntryInput(customerId: "1", key: "w8-\(i)", type: "PAYMENT",
                            amount: amount, paymentMethod: "Cash",
                            timestamp: "2026-12-08T11:00:00", wasoolFor: "older")
        }
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 17570, paymentMethod: "Cash (Previous Day)",
                               timestamp: "2026-12-08T13:00:00"),
        ]
        inputs.movements = [
            CashMovementInput(id: "d1", kind: .deposit, amount: 500,
                              timestamp: "2026-12-08T12:00:00", cashSource: "saved"),
            CashMovementInput(id: "d2", kind: .deposit, amount: 2500,
                              timestamp: "2026-12-08T12:00:00", cashSource: "saved"),
        ]
        inputs.closings = [
            ClosingInput(id: "c7", date: "2026-12-07", total: 16810 + 14400,
                         cashAmount: 16810, onlineAmount: 14400,
                         timestamp: "2026-12-07T21:00:00"),
            ClosingInput(id: "c8", date: "2026-12-08", total: 19980,
                         cashAmount: 19980, onlineAmount: 0,
                         timestamp: "2026-12-08T23:33:00"),
        ]
        let day = DayKey(2026, 12, 8)
        let summary = DayEngine.summarize(day: day, inputs: inputs)
        let totals = DayEngine.dashboardTotals(
            day: day, inputs: inputs,
            openingCash: summary.openingCash, openingOnline: summary.openingOnline)
        let a = totals.accounting
        XCTAssertEqual(summary.openingCash, 16810)
        XCTAssertEqual(summary.openingOnline, 14400)
        XCTAssertEqual(a.udhaarBills, 7790)
        XCTAssertEqual(a.khataWasoolOlderCash, 6100)
        XCTAssertEqual(a.extraCashSales, 19980) // drawer pure today's cash
        XCTAssertEqual(a.effectiveCashIn, 19980)
        XCTAssertEqual(a.todayCashOut, 0)
        XCTAssertEqual(a.savedCashOut, 17570)
        XCTAssertEqual(totals.totalSale, 27770) // LOCKED
        XCTAssertEqual(summary.closingCashBalance, 22320) // LOCKED
        XCTAssertEqual(summary.closingOnlineBalance, 17400) // LOCKED
        XCTAssertEqual(summary.pile, 2340)
        XCTAssertTrue(a.cashTillIdentityHolds)
        XCTAssertTrue(a.onlineTillIdentityHolds)

        // Dec 9 opens at Dec 8's closing (older Wasool stays in chain).
        let dec9 = DayEngine.summarize(day: DayKey(2026, 12, 9), inputs: inputs)
        XCTAssertEqual(dec9.openingCash, 22320)
        XCTAssertEqual(dec9.openingOnline, 17400)
    }

    func testNoClosingBillsOnlyNeverVendorOnTop() {
        var inputs = ShopInputs()
        inputs.sales = [
            SaleInput(id: "a", total: 5100, paymentMethod: "Khata (Udhaar)",
                      timestamp: "2026-12-02T10:00:00"),
            SaleInput(id: "b", total: 5100, paymentMethod: "Khata (Udhaar)",
                      timestamp: "2026-12-02T11:00:00"),
        ]
        inputs.khata = [
            KhataEntryInput(customerId: "1", key: "k1", type: "LOAN", amount: 5100,
                            paymentMethod: "Khata Bill #1",
                            timestamp: "2026-12-02T10:00:00"),
            KhataEntryInput(customerId: "1", key: "k2", type: "LOAN", amount: 5100,
                            paymentMethod: "Khata Bill #2",
                            timestamp: "2026-12-02T11:00:00"),
        ]
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 2000, paymentMethod: "Cash",
                               timestamp: "2026-12-02T15:00:00"),
        ]
        let totals = DayEngine.dashboardTotals(day: DayKey(2026, 12, 2), inputs: inputs)
        XCTAssertEqual(totals.totalSale, 10200)
        XCTAssertEqual(totals.saleLinkedUdhaar, 10200)
        XCTAssertFalse(totals.usedClosingRecord)
    }

    func testWasoolTodayVsOlderBuckets() {
        var inputs = ShopInputs()
        inputs.khata = [
            KhataEntryInput(customerId: "1", key: "t1", type: "PAYMENT", amount: 250,
                            paymentMethod: "JazzCash", timestamp: "2026-12-02T12:00:00",
                            wasoolFor: "today"),
            KhataEntryInput(customerId: "1", key: "t2", type: "PAYMENT", amount: 100,
                            paymentMethod: "Cash", timestamp: "2026-12-02T12:00:00",
                            wasoolFor: "today"),
            KhataEntryInput(customerId: "1", key: "o1", type: "PAYMENT", amount: 250,
                            paymentMethod: "JazzCash", timestamp: "2026-12-02T13:00:00"),
            KhataEntryInput(customerId: "1", key: "o2", type: "PAYMENT", amount: 100,
                            paymentMethod: "Cash", timestamp: "2026-12-02T13:00:00",
                            wasoolFor: "older"),
        ]
        let totals = DayEngine.dashboardTotals(day: DayKey(2026, 12, 2), inputs: inputs)
        XCTAssertEqual(totals.totalOnline, 250)
        XCTAssertEqual(totals.totalOffline, 100)
    }

    func testOnlineOlderWasoolStaysOnline() {
        var inputs = ShopInputs()
        inputs.khata = [
            KhataEntryInput(customerId: "1", key: "o1", type: "PAYMENT", amount: 500,
                            paymentMethod: "JazzCash", timestamp: "2026-12-08T11:00:00",
                            wasoolFor: "older"),
        ]
        inputs.closings = [
            ClosingInput(id: "c", date: "2026-12-08", total: 500, cashAmount: 0,
                         onlineAmount: 500, timestamp: "2026-12-08T21:00:00"),
        ]
        let a = DayEngine.dashboardTotals(day: DayKey(2026, 12, 8), inputs: inputs).accounting
        XCTAssertEqual(a.khataWasoolOlderOnline, 500)
        XCTAssertEqual(a.extraOnlineSales, 0)
        XCTAssertEqual(a.effectiveOnlineIn, 0)
        XCTAssertEqual(a.closingOnlineBalance, 500)
        XCTAssertEqual(a.effectiveCashIn, 0)
        XCTAssertEqual(a.closingCashBalance, 0)
    }

    func testSavedCashOutflowNeverShiftsDay() {
        var inputs = ShopInputs()
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 500, paymentMethod: "Cash (Previous Day)",
                               timestamp: "2026-12-03T09:00:00"),
            VendorPaymentInput(amount: 700, paymentMethod: "Cash (Previous Day)",
                               timestamp: "2026-12-02T09:00:00"),
        ]
        let dec2 = DayEngine.dashboardTotals(day: DayKey(2026, 12, 2), inputs: inputs)
        XCTAssertEqual(dec2.vendorPaymentsTotal, 700)
        XCTAssertEqual(dec2.accounting.savedCashOut, 700)
        XCTAssertEqual(dec2.accounting.todayCashOut, 0)
    }

    func testManualLoanNotUdhaarSaleLinkedOnly() {
        var inputs = ShopInputs()
        inputs.khata = [
            KhataEntryInput(customerId: "1", key: "m", type: "LOAN", amount: 5000,
                            paymentMethod: "Cash", timestamp: "2026-12-02T12:00:00"),
            KhataEntryInput(customerId: "1", key: "s", type: "LOAN", amount: 1200,
                            paymentMethod: "Credit / Loan",
                            timestamp: "2026-12-02T12:00:00", saleId: "991"),
            KhataEntryInput(customerId: "1", key: "b", type: "LOAN", amount: 800,
                            paymentMethod: "Khata Bill #3",
                            timestamp: "2026-12-02T12:00:00"),
        ]
        let totals = DayEngine.dashboardTotals(day: DayKey(2026, 12, 2), inputs: inputs)
        XCTAssertEqual(totals.saleLinkedUdhaar, 2000)
    }

    func testMonthlyResetOpening() {
        var inputs = ShopInputs()
        inputs.sales = [
            SaleInput(id: "n", total: 9000, paymentMethod: "Cash",
                      timestamp: "2026-11-30T10:00:00"),
        ]
        inputs.closings = [
            ClosingInput(id: "cn", date: "2026-11-30", total: 9000, cashAmount: 9000,
                         onlineAmount: 0, timestamp: "2026-11-30T21:00:00"),
        ]
        let dec1 = DayEngine.summarize(day: DayKey(2026, 12, 1), inputs: inputs)
        XCTAssertEqual(dec1.openingCash, 0)
    }

    func testDayKeyParsing() {
        XCTAssertEqual(DayKey.parse("2026-12-07T23:30:00"), DayKey(2026, 12, 7))
        XCTAssertEqual(DayKey.parse("2026-12-07 23:30:00"), DayKey(2026, 12, 7))
        // 20:30 UTC = 01:30 PKT next day.
        XCTAssertEqual(DayKey.parse("2026-12-07T20:30:00Z"), DayKey(2026, 12, 8))
        XCTAssertNil(DayKey.parse("garbage"))
        XCTAssertNil(DayKey.parse(nil))
    }
}

extension DayEngineTests {
    /// Dec 28 opening regression: vendor payments are part of the
    /// opening chain. Without them opening inflated by every
    /// saved/online vendor payment that month (Rs. 250,371 shown
    /// vs Rs. 11,750 correct on device, v1.5.2).
    func testOpeningChainIncludesVendorPayments() {
        var inputs = ShopInputs()
        inputs.closings = [
            ClosingInput(id: "c1", date: "2026-12-01", total: 30000,
                         cashAmount: 20000, onlineAmount: 10000,
                         timestamp: "2026-12-01T21:00:00"),
        ]
        inputs.vendorPayments = [
            VendorPaymentInput(amount: 8000,
                               paymentMethod: "Cash (Previous Day)",
                               timestamp: "2026-12-02T10:00:00"),
            VendorPaymentInput(amount: 3000, paymentMethod: "Bank Transfer",
                               timestamp: "2026-12-02T11:00:00"),
        ]
        let day = DayKey(2026, 12, 3)
        let withVendor = DayEngine.summarize(day: day, inputs: inputs)
        XCTAssertEqual(withVendor.openingCash, 12000)
        XCTAssertEqual(withVendor.openingOnline, 7000)
        inputs.vendorPayments = []
        let without = DayEngine.summarize(day: day, inputs: inputs)
        XCTAssertEqual(without.openingCash, 20000)
        XCTAssertEqual(without.openingOnline, 10000)
    }

    /// Vendor payments lists are JSON arrays in RTDB when keys
    /// are contiguous; casting only to a dictionary dropped
    /// them and warned "Vendor payments could not load".
    func testArrayShapedPaymentsNodeParses() {
        let json = Data(#"[{"amount":500,"payment_method":"Cash","timestamp":"2026-12-27T10:00:00"},{"amount":300,"payment_method":"Bank Transfer","timestamp":"2026-12-27T11:00:00"}]"#.utf8)
        let node = ShopData.nodeObject(json)
        XCTAssertEqual(node?.count, 2)
        let rows = ShopData.rows(node)
        XCTAssertEqual(rows.reduce(0) { $0 + ShopData.number($1.row["amount"]) }, 800)
        let po: [String: Any] = ["po1": ["vendor_name": "Test",
            "payments": [["amount": 500, "payment_method": "Cash",
                          "timestamp": "2026-12-27T10:00:00"]]]]
        XCTAssertEqual(ShopData.parseVendorPayments(po).count, 1)
    }

    /// One failed khata fetch must retry (khata first) before
    /// the load degrades to a saved copy (v1.7.4 screenshot).
    func testRefreshRetryOrderPutsKhataFirst() {
        XCTAssertEqual(
            RefreshRetryPolicy.retryOrder(
                failed: ["products"],
                degraded: ["sales", "customer_khata"]),
            ["customer_khata", "sales", "products"])
        XCTAssertEqual(RefreshRetryPolicy.maxRounds, 2)
    }

    /// 2 Jan: fresh khata sat under "Updating / saved copy"
    /// while 8.5 MB payments + 32 MB purchase_orders loaded
    /// behind it. Vendor phase is background-only and its
    /// state never brands khata stale.
    func testVendorPhaseNeverBrandsKhataStale() {
        XCTAssertNil(KhataFreshnessPolicy.error(
            degraded: ["vendor payments"], failed: []))
        XCTAssertNil(KhataFreshnessPolicy.error(
            degraded: [], failed: ["vendor payments"]))
        XCTAssertNotNil(KhataFreshnessPolicy.error(
            degraded: ["customer_khata"], failed: []))
        XCTAssertFalse(RefreshRetryPolicy.vendorRefreshDue(
            paymentsAge: 60, purchaseOrdersAge: 60))
        XCTAssertTrue(RefreshRetryPolicy.vendorRefreshDue(
            paymentsAge: 181, purchaseOrdersAge: 60))
        XCTAssertTrue(RefreshRetryPolicy.vendorRefreshDue(
            paymentsAge: nil, purchaseOrdersAge: 60))
    }

    /// 31 Dec showed 30 Dec: history dropped a zero-sale today
    /// with no closing, dashboard fell back to yesterday.
    func testHistoryAlwaysIncludesZeroSaleToday() {
        var inputs = ShopInputs()
        inputs.closings = [
            ClosingInput(id: "c30", date: "2026-12-30", total: 13420,
                         cashAmount: 13420, onlineAmount: 0,
                         timestamp: "2026-12-30T21:00:00"),
        ]
        let rows = DayEngine.history(today: DayKey(2026, 12, 31),
                                     inputs: inputs)
        XCTAssertEqual(rows.first?.day, DayKey(2026, 12, 31))
        XCTAssertEqual(rows.first?.totals.totalSale, 0)
        XCTAssertEqual(rows.dropFirst().first?.day, DayKey(2026, 12, 30))
    }
}
