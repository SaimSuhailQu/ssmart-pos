import Foundation

// MARK: - POS + money core (Phase 4)
//
// Pure Foundation port of the Flutter Phase 4 schemas and rules:
//   flutter_admin_app/lib/models/product.dart / sale.dart /
//     expense.dart / daily_closing.dart / daily_cash.dart
//   flutter_admin_app/lib/services/firebase_service.dart
//     (saveProduct, processMobileSale, khataSaleEntryJson,
//      addExpense, saveDailyClosing, addDailyCashAdjustment,
//      addCashMovement, _writePrintRequest)
//   flutter_admin_app/lib/core/utils/checkout_tx.dart (attempt ids)
//   flutter_admin_app/lib/core/utils/stock_decrements.dart
//   flutter_admin_app/lib/core/utils/receipt_printer_helper.dart
//     (text receipt — header/footer text copied exactly, bill logo
//      text unchanged)
//   flutter_admin_app/lib/core/printing/usb_receipt_builder.dart
//     (ESC/POS bytes, same layout/commands as the laptop bill)
//
// No SwiftUI, no networking: CI runs Tests/PosCoreTests with
// `swift test` against mocks only — nothing here touches live data.
//
// Split legs (Phase 4 addition, same schema): a sale's `payments`
// list may hold Cash + online-method + 'Khata (Udhaar)' legs summing
// to the total; `payment_method` is the single method, or 'Split'
// (the value Flutter's manual closing sale already writes for a
// cash+online split). The khata leg writes ONE sale-linked ledger
// entry for the khata portion only, customer stamped on the sale, so
// DayEngine counts cash/online legs as bills and the khata portion
// once as udhaar — never the whole total twice.

// MARK: - Catalog

public struct ProductRow: Identifiable {
    /// Exact RTDB node key under products/ (Product.syncKey).
    public var key: String
    public var id: Int64
    public var name: String
    public var barcode: String
    public var price: Double
    public var stock: Int
    public var category: String
    public var costPrice: Double
    public var id2: String { key }
    public var searchableText: String {
        ("\(name) \(barcode.trimmingCharacters(in: .whitespaces)) "
            + "\(category.trimmingCharacters(in: .whitespaces)) "
            + "\(Int(price.rounded()))").lowercased()
    }
}

public enum CatalogCore {
    /// Product.fromJson, field for field.
    public static func parseProducts(_ node: [String: Any]?) -> [ProductRow] {
        LedgerJSON.rows(node).map { key, row in
            let parsedId = Int64(LedgerJSON.number(row["id"])) != 0
                ? Int64(LedgerJSON.number(row["id"]))
                : (Int64(key) ?? 0)
            let rawName = (LedgerJSON.string(row["name"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            let altName = (LedgerJSON.string(row["product_name"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            let category = (LedgerJSON.string(row["category"]) ?? "")
                .trimmingCharacters(in: .whitespaces)
            return ProductRow(
                key: key, id: parsedId,
                name: !rawName.isEmpty ? rawName
                    : (!altName.isEmpty ? altName : "Product \(parsedId)"),
                barcode: (LedgerJSON.string(row["barcode"])
                    ?? LedgerJSON.string(row["product_barcode"]) ?? "")
                    .trimmingCharacters(in: .whitespaces),
                price: LedgerJSON.number(row["price"]),
                stock: Int(LedgerJSON.number(row["stock"])),
                category: category.isEmpty ? "General" : category,
                costPrice: row["cost_price"] != nil
                    ? LedgerJSON.number(row["cost_price"])
                    : LedgerJSON.number(row["costPrice"]))
        }.map { (key: $0.name.lowercased(), row: $0) }
            .sorted { $0.key < $1.key }.map(\.row)
    }

    /// POS search: every typed word must match name/barcode/category/
    /// price (mobile_checkout_screen token rule).
    public static func search(_ products: [ProductRow],
                              query: String) -> [ProductRow] {
        let tokens = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty { return products }
        return products.filter { product in
            let hay = product.searchableText
            return tokens.allSatisfy { hay.contains($0) }
        }
    }

    /// saveProduct name formatting: capitalise each word-start letter
    /// (Dart RegExp r'\b[a-z]'), nothing else touched.
    public static func formattedName(_ raw: String) -> String {
        var out = ""
        var wordStart = true
        for ch in raw.trimmingCharacters(in: .whitespaces) {
            if wordStart, ch.isLowercase, ch.isLetter {
                out += ch.uppercased()
            } else {
                out.append(ch)
            }
            wordStart = !(ch.isLetter || ch.isNumber || ch == "_")
        }
        return out
    }

    /// The exact row saveProduct writes.
    public static func productJSON(key: String, name: String,
                                   barcode: String, price: Double,
                                   costPrice: Double, stock: Int,
                                   category: String) -> [String: Any] {
        [
            "id": Int64(key).map { $0 as Any } ?? key,
            "name": formattedName(name),
            "barcode": barcode,
            "price": price,
            "cost_price": costPrice,
            "stock": stock,
            "category": category,
        ]
    }

    public static func validateProduct(name: String, price: Double,
                                       costPrice: Double,
                                       stock: Int) -> String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            return "Give the item a name first."
        }
        if price < 0 { return "Selling price cannot be negative." }
        if costPrice < 0 { return "Cost price cannot be negative." }
        if stock < 0 { return "Stock cannot be negative." }
        return nil
    }
}

// MARK: - Cart + checkout

public struct CartLine: Identifiable {
    /// Product node key, or a unique manual key (productId 0 =
    /// general item, excluded from stock moves by construction).
    public var productKey: String
    public var productId: Int64
    public var name: String
    public var barcode: String
    public var category: String
    public var price: Double
    public var qty: Int
    public var id: String { productKey }
    public var total: Double { price * Double(qty) }
    public init(productKey: String, productId: Int64, name: String,
                barcode: String, category: String, price: Double,
                qty: Int) {
        self.productKey = productKey; self.productId = productId
        self.name = name; self.barcode = barcode
        self.category = category; self.price = price; self.qty = qty
    }
    public init(product: ProductRow, qty: Int = 1) {
        self.init(productKey: product.key, productId: product.id,
                  name: product.name, barcode: product.barcode,
                  category: product.category, price: product.price,
                  qty: qty)
    }
}

public struct CheckoutLeg {
    public var method: String
    public var amount: Double
    public init(method: String, amount: Double) {
        self.method = method; self.amount = amount
    }
    public var isKhata: Bool { PosCore.isKhataMethod(method) }
}

public enum PosCore {
    public static let khataMethod = "Khata (Udhaar)"
    /// Flutter checkout online methods, same stored strings.
    public static let onlineMethods = ["EasyPaisa", "JazzCash",
                                       "Bank Transfer", "Card"]

    public static func isKhataMethod(_ method: String) -> Bool {
        let m = method.lowercased()
        return m.contains("khata") || m.contains("udhaar")
            || m.contains("loan")
    }

    public static func subtotal(_ lines: [CartLine]) -> Double {
        lines.reduce(0) { $0 + $1.total }
    }
    /// total = clamp(subtotal - discount + tax, 0...), checkout rule.
    public static func total(subtotal: Double, discount: Double,
                             tax: Double = 0) -> Double {
        max(0, subtotal - discount + tax)
    }

    /// Checkout validation, plain words. Nil = safe to save.
    public static func validateCheckout(
        lines: [CartLine], discount: Double, legs: [CheckoutLeg],
        customerKey: String?) -> String? {
        if lines.isEmpty { return "Add at least one item to the bill." }
        if lines.contains(where: { $0.qty <= 0 }) {
            return "Every item needs a quantity of at least 1."
        }
        if lines.contains(where: { $0.price < 0 }) {
            return "An item price cannot be negative."
        }
        let sub = subtotal(lines)
        if discount < 0 { return "Discount cannot be negative." }
        if discount > sub {
            return "Discount is more than the bill subtotal."
        }
        let billTotal = total(subtotal: sub, discount: discount)
        let paid = legs.reduce(0) { $0 + $1.amount }
        if legs.contains(where: { $0.amount < -0.005 }) {
            return "A payment leg cannot be negative."
        }
        if abs(paid - billTotal) > 0.005 {
            return "Payment legs add to Rs. \(Int(paid.rounded())) but "
                + "the bill is Rs. \(Int(billTotal.rounded())). "
                + "Make the legs add up to the bill."
        }
        let khata = legs.filter(\.isKhata).reduce(0) { $0 + $1.amount }
        if khata > 0.005, (customerKey ?? "").isEmpty {
            return "Required for Khata: pick the customer, or the debt "
                + "has no name in the ledger."
        }
        return nil
    }

    /// Single leg keeps its method; more than one leg is 'Split'
    /// (Flutter manual-closing split value). Zero legs never stored.
    public static func paymentMethod(for legs: [CheckoutLeg]) -> String {
        let live = legs.filter { $0.amount > 0.005 }
        if live.count == 1 { return live[0].method }
        if live.isEmpty { return "Cash" }
        return "Split"
    }

    /// groupStockDecrements, keyed by exact product node key:
    /// one decrement per distinct catalog product, manual lines
    /// (productId 0) excluded.
    public static func stockDecrements(
        _ lines: [CartLine]) -> [(key: String, qty: Int)] {
        var grouped: [String: Int] = [:]
        var order: [String] = []
        for line in lines where line.productId > 0 {
            if grouped[line.productKey] == nil { order.append(line.productKey) }
            grouped[line.productKey, default: 0] += line.qty
        }
        return order.map { (key: $0, qty: grouped[$0] ?? 0) }
    }

    /// The exact sale row processMobileSale writes (Sale.toJson),
    /// with the customer stamped (schema fields) so a split khata
    /// leg is matched to this sale by the day engine, and payments
    /// holding the real legs.
    public static func saleJSON(
        saleId: String, lines: [CartLine], discount: Double,
        legs: [CheckoutLeg], tendered: Double, change: Double,
        timestampIso: String, cashierName: String,
        customerKey: String?, customerName: String?,
        customerPhone: String?, clientTxId: String) -> [String: Any] {
        let sub = subtotal(lines)
        let billTotal = total(subtotal: sub, discount: discount)
        var json: [String: Any] = [
            "id": saleId,
            "subtotal": sub,
            "tax": 0.0,
            "discount": discount,
            "total": billTotal,
            "payment_method": paymentMethod(for: legs),
            "amount_tendered": tendered,
            "change_given": change,
            "timestamp": timestampIso,
            "store_branch": "Mobile POS App",
            "user_name": cashierName.isEmpty ? "Mobile Cashier" : cashierName,
            "items": lines.map { line -> [String: Any] in
                var item: [String: Any] = [
                    "product_id": line.productId,
                    "product_name": line.name,
                    "qty": line.qty,
                    "price": line.price,
                ]
                if !line.barcode.isEmpty {
                    item["product_barcode"] = line.barcode
                }
                if !line.category.isEmpty {
                    item["product_category"] = line.category
                }
                return item
            },
            "payments": legs.filter { $0.amount > 0.005 }.map {
                ["method": $0.method, "amount": $0.amount] as [String: Any]
            },
            "client_tx_id": clientTxId,
        ]
        if let stamp = KhataCore.parseStamp(timestampIso) {
            json["ts"] = Int64(stamp.timeIntervalSince1970 * 1000)
        }
        if let customerKey, !customerKey.isEmpty {
            json["customer_id"] = customerKey
            if let customerName, !customerName.isEmpty {
                json["customer_name"] = customerName
            }
            if let customerPhone, !customerPhone.isEmpty {
                json["customer_phone"] = customerPhone
            }
        }
        return json
    }

    /// khataSaleEntryJson for the khata portion of a bill: same key
    /// shape (khata_sale_<saleId>_<ms>), same 'Khata Bill #…' marker,
    /// same notes wording. Amount is the khata leg, which for a
    /// full-khata bill equals the total, exactly as Flutter writes.
    public static func khataLegJSON(
        entryKey: String, saleId: String, customerKey: String,
        customerName: String?, amount: Double, lines: [CartLine],
        timestampIso: String, createdAtIso: String) -> [String: Any] {
        let itemsText = lines.map { "\($0.qty)x \($0.name)" }
            .joined(separator: ", ")
        var json: [String: Any] = [
            "id": entryKey,
            "sync_id": entryKey,
            "customer_id": Int64(customerKey).map { $0 as Any } ?? customerKey,
            "type": "LOAN",
            "amount": amount,
            "payment_method": "Khata Bill #\(saleId)",
            "notes": "Mobile POS Checkout: \(itemsText)",
            "timestamp": timestampIso,
            "created_at": createdAtIso,
        ]
        if QuickKhata.isQuickKey(customerKey) {
            json["quick"] = true
            if QuickKhata.isUsableQuickName(customerName) {
                json["quick_name"] = customerName
            }
        }
        return json
    }

    /// _writePrintRequest payload, with the real payment legs (the
    /// desktop printer already prints a payments list). Desktop
    /// deletes the node on success, writes status FAILED on failure.
    public static func printRequestJSON(
        requestId: String, saleId: String, receipt: ReceiptData,
        timestampIso: String) -> [String: Any] {
        [
            "id": requestId,
            "sale_id": saleId,
            "timestamp": timestampIso,
            "status": "PENDING",
            "items": receipt.items.map {
                ["name": $0.name, "price": $0.price, "qty": $0.qty,
                 "total": $0.total] as [String: Any]
            },
            "payment": [
                "subtotal": receipt.subtotal,
                "discount": receipt.discount,
                "tax": receipt.tax,
                "total": receipt.total,
                "change": receipt.change,
                "cashierName": receipt.cashierName,
                "customerName": receipt.customerName ?? "",
                "payments": receipt.legs.map {
                    ["method": $0.method, "amount": $0.amount]
                        as [String: Any]
                },
            ] as [String: Any],
        ]
    }
}

// MARK: - Receipt data / text / ESC-POS

public struct ReceiptData {
    public var saleId: String
    public var timestampIso: String
    public var cashierName: String
    public var customerName: String?
    public var items: [CartLine]
    public var subtotal: Double
    public var discount: Double
    public var tax: Double
    public var total: Double
    public var legs: [CheckoutLeg]
    public var paymentMethod: String
    public var tendered: Double
    public var change: Double

    public init(saleId: String, timestampIso: String,
                cashierName: String, customerName: String?,
                items: [CartLine], subtotal: Double, discount: Double,
                tax: Double, total: Double, legs: [CheckoutLeg],
                paymentMethod: String, tendered: Double, change: Double) {
        self.saleId = saleId; self.timestampIso = timestampIso
        self.cashierName = cashierName; self.customerName = customerName
        self.items = items; self.subtotal = subtotal
        self.discount = discount; self.tax = tax; self.total = total
        self.legs = legs; self.paymentMethod = paymentMethod
        self.tendered = tendered; self.change = change
    }

    /// Parse a stored sale row back into a receipt (transactions
    /// history reprint/share).
    public static func parse(saleId: String, row: [String: Any]) -> ReceiptData {
        let items = LedgerJSON.rows(row["items"]).map { _, item in
            CartLine(
                productKey: "\(Int64(LedgerJSON.number(item["product_id"])))",
                productId: Int64(LedgerJSON.number(
                    item["product_id"] ?? item["productId"])),
                name: LedgerJSON.string(item["product_name"])
                    ?? LedgerJSON.string(item["name"]) ?? "Unknown Item",
                barcode: LedgerJSON.string(item["product_barcode"])
                    ?? LedgerJSON.string(item["barcode"]) ?? "",
                category: LedgerJSON.string(item["product_category"])
                    ?? LedgerJSON.string(item["category"]) ?? "",
                price: LedgerJSON.number(item["price"]),
                qty: max(1, Int(LedgerJSON.number(
                    item["qty"] ?? item["quantity"]))))
        }
        let legs = LedgerJSON.rows(row["payments"]).map { _, leg in
            CheckoutLeg(
                method: LedgerJSON.string(leg["method"])
                    ?? LedgerJSON.string(leg["payment_method"]) ?? "Cash",
                amount: LedgerJSON.number(leg["amount"]))
        }
        return ReceiptData(
            saleId: saleId,
            timestampIso: LedgerJSON.string(row["timestamp"]) ?? "",
            cashierName: LedgerJSON.string(row["user_name"]) ?? "Cashier",
            customerName: LedgerJSON.string(row["customer_name"]),
            items: items,
            subtotal: LedgerJSON.number(row["subtotal"]),
            discount: LedgerJSON.number(row["discount"]),
            tax: LedgerJSON.number(row["tax"]),
            total: LedgerJSON.number(row["total"]),
            legs: legs,
            paymentMethod: LedgerJSON.string(row["payment_method"]) ?? "Cash",
            tendered: LedgerJSON.number(row["amount_tendered"]),
            change: LedgerJSON.number(row["change_given"]))
    }
}

/// Bill header/footer text — copied exactly from the Flutter bill
/// (receipt_printer_helper / usb_receipt_builder). Logo unchanged:
/// the exact ss_mart_logo.png asset ships in the app bundle and the
/// printed header text stays 'SS MART' with the same address/phones.
public enum BillBrand {
    public static let storeName = "SS MART"
    public static let address1 = "Old Lakar Mandi"
    public static let address2 = "Opposite Railway Station, Havelian"
    public static let phone = "0316-5915787"
    public static let phone2 = "0310-8868690"
    public static let thanks = "THANKS FOR YOUR VISIT"
    public static let developedBy = "Software Developed By: SSQ"
}

public enum ReceiptText {
    /// generateTextReceipt (38 cols), with split legs listed when
    /// the bill has more than one — a split bill must show its legs.
    public static func make(_ r: ReceiptData) -> String {
        let width = 38
        func center(_ text: String) -> String {
            if text.count >= width { return text }
            return String(repeating: " ", count: (width - text.count) / 2)
                + text
        }
        func row(_ left: String, _ right: String) -> String {
            let spaces = width - left.count - right.count
            return spaces < 1 ? "\(left) \(right)"
                : left + String(repeating: " ", count: spaces) + right
        }
        func money0(_ v: Double) -> String { "PKR \(Int(v.rounded()))" }
        var lines: [String] = []
        lines.append(center(BillBrand.storeName))
        lines.append(center(BillBrand.address1))
        lines.append(center(BillBrand.address2))
        lines.append(center("Ph: \(BillBrand.phone)"))
        lines.append(center("Ph: \(BillBrand.phone2)"))
        lines.append(String(repeating: "━", count: width))
        lines.append(row("Inv #: \(r.saleId)", ""))
        lines.append(row("Date: \(String(r.timestampIso.prefix(16)))", ""))
        if !r.cashierName.isEmpty {
            lines.append(row("User: \(r.cashierName)", ""))
        }
        if let customer = r.customerName, !customer.isEmpty {
            lines.append(row("Customer: \(customer)", ""))
        }
        lines.append(String(repeating: "-", count: width))
        lines.append(row("ITEM", "QTY  PRICE  TOTAL"))
        lines.append(String(repeating: "-", count: width))
        for item in r.items {
            lines.append(item.name)
            lines.append(row("", "\(item.qty)x @ \(Int(item.price.rounded()))  \(money0(item.total))"))
        }
        lines.append(String(repeating: "-", count: width))
        lines.append(row("Subtotal:", money0(r.subtotal)))
        if r.discount > 0 {
            lines.append(row("Discount:", "-\(money0(r.discount))"))
        }
        if r.tax > 0 { lines.append(row("Tax:", money0(r.tax))) }
        lines.append(String(repeating: "━", count: width))
        lines.append(row("TOTAL BILL:", money0(r.total)))
        lines.append(String(repeating: "━", count: width))
        if r.legs.count > 1 {
            for leg in r.legs {
                lines.append(row("Paid via \(leg.method):", money0(leg.amount)))
            }
        } else {
            lines.append(row("Payment Method:", r.paymentMethod))
        }
        if r.tendered > 0 {
            lines.append(row("Amount Paid:", money0(r.tendered)))
            if r.change > 0 {
                lines.append(row("Change Returned:", money0(r.change)))
            }
        }
        lines.append(String(repeating: "-", count: width))
        lines.append(center(BillBrand.thanks))
        lines.append(center(BillBrand.developedBy))
        return lines.joined(separator: "\n") + "\n"
    }
}

/// ESC/POS bytes — port of usb_receipt_builder buildSaleReceipt
/// (same commands/layout/barcode as the laptop bill). 80mm = 48
/// cols (the shop printer), 58mm = 32 cols.
public enum EscPosReceipt {
    public static func foldAscii(_ input: String) -> String {
        var out = ""
        for scalar in input.unicodeScalars {
            switch scalar.value {
            case 0x0300...0x036F: continue
            case 0x2013, 0x2014, 0x2010, 0x2011: out += "-"
            case 0x2018, 0x2019: out += "'"
            case 0x201C, 0x201D: out += "\""
            case 0x2022: out += "*"
            case 0x00A0: out += " "
            case 0x20...0x7E: out.unicodeScalars.append(scalar)
            default: out += "?"
            }
        }
        return out
    }

    static func money(_ v: Double) -> String {
        String(format: "Rs. %.2f", v)
    }

    public static func make(_ r: ReceiptData, columns: Int = 48) -> Data {
        let esc: UInt8 = 0x1B, gs: UInt8 = 0x1D
        var out = Data()
        func cmd(_ bytes: [UInt8]) { out.append(contentsOf: bytes) }
        func text(_ s: String) {
            out.append(contentsOf: Array(foldAscii(s).utf8))
            out.append(0x0A)
        }
        func divider(_ ch: String = "-") {
            text(String(repeating: ch, count: columns))
        }
        func row(_ left: String, _ right: String) {
            let l = foldAscii(left), rr = foldAscii(right)
            let spaces = columns - l.count - rr.count
            text(l + String(repeating: " ", count: max(1, spaces)) + rr)
        }
        cmd([esc, 0x40])                 // init
        cmd([esc, 0x61, 0x01])           // center
        cmd([gs, 0x21, 0x11])            // double size
        text(BillBrand.storeName)
        cmd([gs, 0x21, 0x00])
        text(BillBrand.address1)
        text(BillBrand.address2)
        text("Ph: \(BillBrand.phone)")
        text("Ph: \(BillBrand.phone2)")
        divider()
        cmd([esc, 0x61, 0x00])           // left
        let (date, time) = dateAndTime(r.timestampIso)
        row("Inv #: \(r.saleId)", "Date: \(date)")
        row("Cashier: \(r.cashierName.isEmpty ? "Cashier" : r.cashierName)",
            "Time: \(time)")
        if let customer = r.customerName, !customer.isEmpty {
            row("Customer:", customer)
        }
        divider()
        for item in r.items {
            let name = foldAscii(item.name).uppercased()
            cmd([esc, 0x45, 0x01])       // bold on
            text(String(name.prefix(columns)))
            cmd([esc, 0x45, 0x00])       // bold off
            row(String(format: "%.2f x %d", item.price, item.qty),
                String(format: "%.2f", item.total))
        }
        divider()
        row("Subtotal:", money(r.subtotal))
        if r.discount > 0 { row("Discount:", "-\(money(r.discount))") }
        if r.tax > 0 { row("Tax:", money(r.tax)) }
        divider("=")
        cmd([esc, 0x45, 0x01])
        cmd([gs, 0x21, 0x11])
        cmd([esc, 0x61, 0x01])
        text("TOTAL: \(money(r.total))")
        cmd([gs, 0x21, 0x00])
        cmd([esc, 0x45, 0x00])
        cmd([esc, 0x61, 0x00])
        divider("=")
        if !r.legs.isEmpty {
            for leg in r.legs {
                row("Paid via \(leg.method):", money(leg.amount))
            }
        } else {
            row("Payment:", r.paymentMethod)
        }
        row("Tendered:", money(r.tendered))
        if r.change > 0 { row("Change:", money(r.change)) }
        divider()
        cmd([esc, 0x61, 0x01])
        if !r.saleId.isEmpty, r.saleId.allSatisfy(\.isNumber) {
            let padded = String(repeating: "0",
                                count: max(0, 8 - r.saleId.count)) + r.saleId
            let data = Array(foldAscii("SSM\(padded)").utf8)
            cmd([gs, 0x68, 80, gs, 0x77, 2, gs, 0x6B, 73,
                 UInt8(data.count)] + data)
            text("")
        }
        text(BillBrand.thanks)
        text(BillBrand.developedBy)
        cmd([esc, 0x64, 4])              // feed
        cmd([gs, 0x56, 0x01])            // partial cut
        return out
    }

    static func dateAndTime(_ iso: String) -> (String, String) {
        guard let date = KhataCore.parseStamp(iso) else {
            return (String(iso.prefix(10)), "")
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let c = cal.dateComponents([.day, .month, .year, .hour, .minute],
                                   from: date)
        let hour = c.hour ?? 0
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        return (String(format: "%02d/%02d/%04d", c.day ?? 0, c.month ?? 0,
                       c.year ?? 0),
                String(format: "%02d:%02d %@",
                       hour12, c.minute ?? 0, hour < 12 ? "AM" : "PM"))
    }
}

// MARK: - Expenses / closings / corrections / movements rows

public struct ExpenseRow: Identifiable {
    public var key: String
    public var amount: Double
    public var description: String
    public var category: String
    public var loggedBy: String
    public var timestamp: String
    public var paymentMethod: String
    public var id: String { key }
    public var day: DayKey? { DayKey.parse(timestamp) }
}

public struct ClosingRow: Identifiable {
    public var key: String
    public var date: String
    public var total: Double
    public var cashAmount: Double
    public var onlineAmount: Double
    public var notes: String
    public var loggedBy: String
    public var timestamp: String
    public var countedPile: Double?
    public var id: String { key }
    public var day: DayKey? { DayKey.parse(date) }
}

public struct AdjustmentRow: Identifiable {
    public var key: String
    public var amount: Double // signed
    public var reason: String
    public var timestamp: String
    public var bucketSaved: Bool
    public var id: String { key }
    public var day: DayKey? { DayKey.parse(timestamp) }
}

public struct MovementRow: Identifiable {
    public var key: String
    public var kind: CashMovementKind
    public var sourcePool: String
    public var amount: Double
    public var note: String
    public var timestamp: String
    public var cashSource: String?
    public var id: String { key }
    public var day: DayKey? { DayKey.parse(timestamp) }
    public var kindLabel: String {
        switch kind {
        case .deposit: return "Cash → Online (deposit)"
        case .withdrawal: return "Online → Cash (withdrawal)"
        case .ownerDraw:
            return sourcePool == "online"
                ? "Owner draw (online)" : "Owner draw (cash)"
        }
    }
}

public enum MoneyCore {
    public static let expenseMethods = ["Cash", "Bank Transfer",
                                        "JazzCash", "EasyPaisa",
                                        "Card", "Cheque"]
    /// cashMethodForSource: saved cash stores its own method string.
    public static func cashMethod(saved: Bool) -> String {
        saved ? "Cash (Previous Day)" : "Cash"
    }

    public static func parseExpenses(_ node: [String: Any]?) -> [ExpenseRow] {
        LedgerJSON.rows(node).map { key, row in
            ExpenseRow(
                key: key, amount: LedgerJSON.number(row["amount"]),
                description: LedgerJSON.string(row["description"]) ?? "",
                category: LedgerJSON.string(row["category"]) ?? "Others",
                loggedBy: LedgerJSON.string(row["logged_by"])
                    ?? LedgerJSON.string(row["loggedBy"]) ?? "Staff",
                timestamp: LedgerJSON.string(row["timestamp"]) ?? "",
                paymentMethod: LedgerJSON.string(row["payment_method"])
                    ?? LedgerJSON.string(row["paymentMethod"]) ?? "Cash")
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// addExpense row, exact fields.
    public static func expenseJSON(id: String, amount: Double,
                                   description: String, category: String,
                                   loggedBy: String, timestampIso: String,
                                   paymentMethod: String) -> [String: Any] {
        [
            "id": Int64(id).map { $0 as Any } ?? id,
            "amount": amount,
            "description": description,
            "category": category,
            "logged_by": loggedBy,
            "timestamp": timestampIso,
            "payment_method": paymentMethod,
        ]
    }

    public static func parseClosings(_ node: [String: Any]?) -> [ClosingRow] {
        LedgerJSON.rows(node).map { key, row in
            let timestamp = LedgerJSON.string(row["timestamp"]) ?? ""
            var date = LedgerJSON.string(row["date"]) ?? ""
            if date.isEmpty, let day = DayKey.parse(timestamp) {
                date = day.description
            }
            return ClosingRow(
                key: key, date: date,
                total: LedgerJSON.number(row["total"]),
                cashAmount: LedgerJSON.number(row["cash_amount"]),
                onlineAmount: LedgerJSON.number(row["online_amount"]),
                notes: LedgerJSON.string(row["notes"]) ?? "",
                loggedBy: LedgerJSON.string(row["logged_by"]) ?? "Admin",
                timestamp: timestamp,
                countedPile: row["counted_pile"] == nil
                    ? nil : LedgerJSON.number(row["counted_pile"]))
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// DailyClosingModel.toJson, exact fields. counted_pile omitted
    /// when nil so a save never wipes a counted pile.
    public static func closingJSON(id: String, day: DayKey,
                                   cashAmount: Double,
                                   onlineAmount: Double, notes: String,
                                   loggedBy: String,
                                   timestampIso: String,
                                   total: Double? = nil) -> [String: Any] {
        [
            "id": id,
            "date": day.description,
            "total": total ?? (cashAmount + onlineAmount),
            "cash_amount": cashAmount,
            "online_amount": onlineAmount,
            "notes": notes.trimmingCharacters(in: .whitespaces),
            "logged_by": loggedBy,
            "timestamp": timestampIso,
        ]
    }

    public static func parseAdjustments(
        _ node: [String: Any]?) -> [AdjustmentRow] {
        LedgerJSON.rows(node).map { key, row in
            AdjustmentRow(
                key: key, amount: LedgerJSON.number(row["amount"]),
                reason: LedgerJSON.string(row["reason"]) ?? "",
                timestamp: LedgerJSON.string(row["timestamp"]) ?? "",
                bucketSaved: (LedgerJSON.string(row["bucket"]) ?? "")
                    .trimmingCharacters(in: .whitespaces)
                    .lowercased() == "saved")
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// addDailyCashAdjustment row: noon on the book day, signed
    /// amount, bucket drawer/saved.
    public static func adjustmentJSON(day: DayKey, amount: Double,
                                      reason: String,
                                      bucketSaved: Bool) -> [String: Any] {
        [
            "amount": amount,
            "reason": reason,
            "timestamp": KhataCore.bookStamp(day),
            "logged_by": "Mobile Admin",
            "bucket": bucketSaved ? "saved" : "drawer",
        ]
    }

    public static func parseMovements(
        _ node: [String: Any]?) -> [MovementRow] {
        LedgerJSON.rows(node).compactMap { key, row in
            guard let kind = CashMovementKind.parse(
                    LedgerJSON.string(row["kind"])
                        ?? LedgerJSON.string(row["type"])),
                  LedgerJSON.number(row["amount"]) > 0 else { return nil }
            let pool = (LedgerJSON.string(row["source_pool"])
                ?? LedgerJSON.string(row["pool"]) ?? "cash")
                .trimmingCharacters(in: .whitespaces).lowercased()
            let rawSource = (LedgerJSON.string(row["cash_source"]) ?? "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            return MovementRow(
                key: key, kind: kind,
                sourcePool: pool == "online" ? "online" : "cash",
                amount: LedgerJSON.number(row["amount"]),
                note: LedgerJSON.string(row["note"]) ?? "",
                timestamp: LedgerJSON.string(row["timestamp"]) ?? "",
                cashSource: (rawSource == "today" || rawSource == "saved")
                    ? rawSource : nil)
        }.sorted { $0.timestamp > $1.timestamp }
    }

    /// addCashMovement row: noon on the book day; kind stored as
    /// Dart enum name (deposit / withdrawal / ownerDraw).
    public static func movementJSON(day: DayKey, kind: CashMovementKind,
                                    sourcePool: String, amount: Double,
                                    note: String,
                                    cashSource: String?) -> [String: Any] {
        var json: [String: Any] = [
            "kind": kind.rawValue,
            "source_pool": sourcePool,
            "amount": amount,
            "note": note,
            "timestamp": KhataCore.bookStamp(day),
            "logged_by": "Mobile Admin",
        ]
        if let cashSource { json["cash_source"] = cashSource }
        return json
    }
}

// MARK: - Transactions history

public struct TransactionRow: Identifiable {
    public var saleId: String
    public var receipt: ReceiptData
    public var id: String { saleId }
    public var day: DayKey? { DayKey.parse(receipt.timestampIso) }
    public var searchableText: String {
        let items = receipt.items.map(\.name).joined(separator: " ")
        return ("\(saleId) \(receipt.customerName ?? "") "
            + "\(receipt.paymentMethod) \(items) "
            + "\(Int(receipt.total.rounded()))").lowercased()
    }
}

public enum TransactionCore {
    public static func parseSales(_ node: [String: Any]?) -> [TransactionRow] {
        LedgerJSON.rows(node).map { key, row in
            TransactionRow(saleId: key,
                           receipt: ReceiptData.parse(saleId: key, row: row))
        }.sorted { $0.receipt.timestampIso > $1.receipt.timestampIso }
    }

    public static func search(_ rows: [TransactionRow],
                              query: String) -> [TransactionRow] {
        let tokens = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.isEmpty { return rows }
        return rows.filter { row in
            let hay = row.searchableText
            return tokens.allSatisfy { hay.contains($0) }
        }
    }
}

// MARK: - Duplicate warnings (check, never just skip)

public enum PosDuplicate {
    static func same(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) < 0.005
    }
    public static func expense(rows: [ExpenseRow], amount: Double,
                               description: String, day: DayKey,
                               excludingKey: String) -> DuplicateWarning? {
        let needle = description.trimmingCharacters(in: .whitespaces)
            .lowercased()
        for row in rows where row.key != excludingKey
            && row.day == day && same(row.amount, amount)
            && row.description.trimmingCharacters(in: .whitespaces)
                .lowercased() == needle {
            return DuplicateWarning(
                amount: amount, day: day,
                detail: "An expense '\(row.description)' of Rs. "
                    + "\(Int(amount.rounded())) is already saved that day.")
        }
        return nil
    }
    public static func movement(rows: [MovementRow], amount: Double,
                                kind: CashMovementKind, day: DayKey,
                                excludingKey: String) -> DuplicateWarning? {
        for row in rows where row.key != excludingKey
            && row.day == day && row.kind == kind
            && same(row.amount, amount) {
            return DuplicateWarning(
                amount: amount, day: day,
                detail: "A \(row.kindLabel) of Rs. "
                    + "\(Int(amount.rounded())) is already saved that day.")
        }
        return nil
    }
    public static func adjustment(rows: [AdjustmentRow], amount: Double,
                                  bucketSaved: Bool, day: DayKey,
                                  excludingKey: String) -> DuplicateWarning? {
        for row in rows where row.key != excludingKey
            && row.day == day && row.bucketSaved == bucketSaved
            && same(row.amount, amount) {
            return DuplicateWarning(
                amount: amount, day: day,
                detail: "A correction of Rs. \(Int(amount.rounded())) "
                    + "to \(bucketSaved ? "yesterday's saved cash" : "the drawer") "
                    + "is already saved that day.")
        }
        return nil
    }
}
