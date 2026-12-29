import SwiftUI
import UIKit

/// Flutter parity write paths (v1.6.0). Every write is exact-key
/// and server-verified through WriteClient, same contract as the
/// rest of the app. Nothing here guesses a person or a figure.
extension ShopStore {

    // MARK: Transactions

    func deleteSale(_ sale: TransactionRow) async -> Bool {
        guard canWrite else {
            toast = "Sign in as the owner to delete a bill."
            return false
        }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "sales/\(sale.saleId)", what: "bill delete")
            toast = "Bill \(sale.saleId) deleted and proven gone."
            await load(force: true)
            return true
        } catch {
            toast = (error as? WriteError)?.errorDescription
                ?? "Bill delete could not be proven."
            return false
        }
    }

    /// Move a bill to a person's khata: stamps the customer on
    /// the sale and writes one sale-linked ledger entry for the
    /// bill total (same schema as checkout's khata leg), so the
    /// day engine counts it once as udhaar.
    func linkSaleToKhata(_ sale: TransactionRow,
                         person: KhataPerson) async {
        guard canWrite else {
            toast = "Sign in as the owner to link a bill."
            return
        }
        let entryKey = "khata_sale_\(sale.saleId)_link"
        do {
            if try await WriteClient.shared.readNode(
                "customer_khata/\(person.key)/\(entryKey)") != nil {
                toast = "This bill is already linked to \(person.name)."
                return
            }
            try await WriteClient.shared.patchVerified(
                path: "sales/\(sale.saleId)",
                fields: ["customer_id": person.key,
                         "customer_name": person.name,
                         "payment_method": "Khata (Udhaar)"],
                verify: {
                    LedgerJSON.string($0["customer_name"]) == person.name
                }, what: "bill link")
            let json: [String: Any] = [
                "id": entryKey,
                "sync_id": entryKey,
                "type": "LOAN",
                "amount": sale.receipt.total,
                "payment_method": "Khata (Udhaar)",
                "timestamp": sale.receipt.timestampIso,
                "created_at": KhataCore.isoPKT(Date()),
                "notes": "Bill \(sale.saleId) linked to khata",
                "sale_id": sale.saleId,
            ]
            try await WriteClient.shared.putVerified(
                path: "customer_khata/\(person.key)/\(entryKey)",
                json: json,
                verify: {
                    abs(LedgerJSON.number($0["amount"])
                        - sale.receipt.total) < 0.005
                }, what: "khata link entry")
            toast = "Bill linked to \(person.name): "
                + "\(Money.rs(sale.receipt.total)) udhaar added."
            await load(force: true)
        } catch {
            toast = (error as? WriteError)?.errorDescription
                ?? "Bill link could not be proven."
        }
    }

    // MARK: Corrections undo

    func deleteAdjustment(_ adjustment: AdjustmentRow) async {
        guard canWrite else {
            toast = "Sign in as the owner to undo a correction."
            return
        }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "daily_cash_adjustments/\(adjustment.key)",
                what: "correction undo")
            toast = "Correction undone and proven gone."
            await load(force: true)
        } catch {
            toast = (error as? WriteError)?.errorDescription
                ?? "Correction undo could not be proven."
        }
    }

    // MARK: Catalog bulk edit

    /// Bulk edit selected products: only fields the owner typed
    /// change; every product is an ETag compare-and-swap merge so
    /// no other field can be wiped by a stale copy.
    func bulkEditProducts(keys: [String], price: Double?,
                          cost: Double?, stock: Int?,
                          category: String?) async -> String {
        guard canWrite else {
            return "Sign in as the owner to bulk edit."
        }
        var done = 0, failed: [String] = []
        for key in keys {
            do {
                try await WriteClient.shared.mutateNode(
                    path: "products/\(key)",
                    missingMessage: "That product is no longer there.",
                    mutate: { current in
                        var next = current
                        if let price { next["price"] = price }
                        if let cost { next["cost_price"] = cost }
                        if let stock { next["stock"] = stock }
                        if let category, !category.isEmpty {
                            next["category"] = category
                        }
                        return next
                    },
                    verify: { stored in
                        if let price,
                           abs(LedgerJSON.number(stored["price"])
                               - price) > 0.005 { return false }
                        if let stock,
                           Int(LedgerJSON.number(stored["stock"]))
                               != stock { return false }
                        return true
                    }, what: "bulk edit")
                done += 1
            } catch {
                failed.append(key)
            }
        }
        await load(force: true)
        return failed.isEmpty
            ? "Bulk edit saved on \(done) items and proven."
            : "Bulk edit saved on \(done) items; \(failed.count) could not be proven."
    }

    // MARK: Vendor profile / PO actions

    func updateVendorProfile(_ account: VendorAccount, name: String,
                             contact: String,
                             category: String) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        do {
            if let vendorKey = account.vendorKey {
                try await WriteClient.shared.patchVerified(
                    path: "vendors/\(vendorKey)",
                    fields: ["name": name, "contact": contact,
                             "phone": contact, "category": category],
                    verify: { LedgerJSON.string($0["name"]) == name },
                    what: "vendor profile")
            }
            if let poKey = account.poKey {
                try await WriteClient.shared.patchVerified(
                    path: "purchase_orders/\(poKey)",
                    fields: ["vendor_name": name, "phone": contact],
                    verify: {
                        LedgerJSON.string($0["vendor_name"]) == name
                    }, what: "vendor account name")
            }
            await load(force: true)
            return "Vendor profile saved and proven."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "Vendor profile could not be proven."
        }
    }

    func deleteVendorAccount(_ account: VendorAccount) async -> Bool {
        guard canWrite else {
            toast = "Sign in as the owner to delete a vendor."
            return false
        }
        do {
            if let poKey = account.poKey {
                try await WriteClient.shared.deleteVerified(
                    path: "purchase_orders/\(poKey)",
                    what: "vendor account delete")
            }
            if let vendorKey = account.vendorKey {
                try await WriteClient.shared.deleteVerified(
                    path: "vendors/\(vendorKey)",
                    what: "vendor profile delete")
            }
            toast = "\(account.name) deleted and proven gone."
            await load(force: true)
            return true
        } catch {
            toast = (error as? WriteError)?.errorDescription
                ?? "Vendor delete could not be proven."
            return false
        }
    }

    func setPOStatus(_ account: VendorAccount,
                     received: Bool) async -> String {
        guard canWrite, let poKey = account.poKey else {
            return "Sign in as the owner first."
        }
        let status = received ? "Received" : "Pending"
        do {
            try await WriteClient.shared.patchVerified(
                path: "purchase_orders/\(poKey)",
                fields: ["status": status],
                verify: { LedgerJSON.string($0["status"]) == status },
                what: "order status")
            await load(force: true)
            return "Order marked \(status) and proven."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "Order status could not be proven."
        }
    }

    /// Attach a bill/receipt photo (camera or gallery) to the PO,
    /// stored the same way Flutter stores it: base64 data string
    /// in bill_url. Downsampled first so the node stays lean.
    func attachVendorPhoto(_ account: VendorAccount,
                           imageData: Data) async -> String {
        guard canWrite, let poKey = account.poKey else {
            return "Sign in as the owner first."
        }
        guard let image = UIImage(data: imageData),
              let small = image.parityDownsampled(maxSide: 1400),
              let jpeg = small.jpegData(compressionQuality: 0.72)
        else { return "That photo could not be read." }
        let encoded = "data:image/jpeg;base64,"
            + jpeg.base64EncodedString()
        do {
            try await WriteClient.shared.patchVerified(
                path: "purchase_orders/\(poKey)",
                fields: ["bill_url": encoded],
                verify: {
                    (LedgerJSON.string($0["bill_url"]) ?? "").count
                        == encoded.count
                }, what: "bill photo")
            await load(force: true)
            return "Bill photo attached and proven on the server."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "Bill photo could not be proven."
        }
    }

    /// Cost & margin check: push a vendor item's cost onto the
    /// matching catalog product (exact name match only).
    func updateProductCost(name: String, cost: Double) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        let matches = products.filter {
            $0.name.lowercased() == name.lowercased()
        }
        guard matches.count == 1, let product = matches.first else {
            return matches.isEmpty
                ? "No catalog item named '\(name)' — cost not changed."
                : "\(matches.count) catalog items named '\(name)' — pick one in Catalog, cost not guessed."
        }
        do {
            try await WriteClient.shared.mutateNode(
                path: "products/\(product.key)",
                missingMessage: "That product is no longer there.",
                mutate: { current in
                    var next = current
                    next["cost_price"] = cost
                    return next
                },
                verify: {
                    abs(LedgerJSON.number($0["cost_price"]) - cost)
                        < 0.005
                }, what: "cost update")
            await load(force: true)
            let margin = product.price - cost
            return "Cost updated: \(product.name) sells \(Money.rs(product.price)) − cost \(Money.rs(cost)) = margin \(Money.rs(margin))."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "Cost update could not be proven."
        }
    }

    // MARK: Vendor CSV bulk import

    /// Flutter CSV format: date,kind,amount,method,note — one PO,
    /// previewed by the caller, duplicate-flagged, each row an
    /// exact-key verified write inside the PO via CAS merge.
    func importVendorCSV(_ account: VendorAccount,
                         rows: [VendorCSVRow]) async -> String {
        guard canWrite, let poKey = account.poKey else {
            return "Sign in as the owner first."
        }
        var added = 0, skipped = 0
        for row in rows {
            let field = row.isPayment ? "payments" : "order_entries"
            let stamp = KhataCore.bookStamp(row.day)
            let rowId = "csv_\(Int64(Date().timeIntervalSince1970 * 1000))_\(added + skipped)"
            do {
                var wasDuplicate = false
                try await WriteClient.shared.mutatePO(
                    poKey: poKey,
                    mutate: { current in
                        var next = current
                        var bucket = (next[field] as? [String: Any]) ?? [:]
                        let duplicate = bucket.values.contains { value in
                            guard let map = value as? [String: Any]
                            else { return false }
                            return abs(LedgerJSON.number(map["amount"])
                                       - row.amount) < 0.005
                                && (LedgerJSON.string(map["timestamp"]) ?? "")
                                    .hasPrefix(row.day.description)
                        }
                        if duplicate {
                            wasDuplicate = true
                            return next
                        }
                        bucket[rowId] = [
                            "id": rowId,
                            "amount": row.amount,
                            "payment_method": row.method,
                            "notes": row.note,
                            "timestamp": stamp,
                            "created_at": KhataCore.isoPKT(Date()),
                        ] as [String: Any]
                        next[field] = bucket
                        return next
                    },
                    verify: { stored in
                        if wasDuplicate { return true }
                        let bucket = stored[field] as? [String: Any]
                        return bucket?[rowId] != nil
                    }, what: "CSV import row")
                if wasDuplicate { skipped += 1 } else { added += 1 }
            } catch {
                skipped += 1
            }
        }
        await load(force: true)
        return "CSV import: \(added) rows added and proven, "
            + "\(skipped) duplicates/failures skipped (checked, never guessed)."
    }

    // MARK: License manager (licenses/<fingerprint>)

    func loadLicenses() async -> [LicenseRow] {
        guard let raw = try? await WriteClient.shared
            .readRaw("licenses"),
              let map = raw as? [String: Any] else { return [] }
        return map.compactMap { key, value in
            guard let row = value as? [String: Any] else { return nil }
            return LicenseRow(
                fingerprint: key,
                status: LedgerJSON.string(row["status"]) ?? "unknown",
                tier: LedgerJSON.string(row["tier"]) ?? "",
                deviceName: LedgerJSON.string(row["device_name"])
                    ?? LedgerJSON.string(row["device"]) ?? "",
                expiresAt: LedgerJSON.string(row["expires_at"]) ?? "",
                updatedAt: LedgerJSON.string(row["updated_at"]) ?? "")
        }.sorted { $0.fingerprint < $1.fingerprint }
    }

    func setLicenseStatus(_ row: LicenseRow,
                          status: String) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        do {
            try await WriteClient.shared.patchVerified(
                path: "licenses/\(row.fingerprint)",
                fields: ["status": status,
                         "updated_at": KhataCore.isoPKT(Date())],
                verify: { LedgerJSON.string($0["status"]) == status },
                what: "license status")
            return "License \(status) and proven."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "License change could not be proven."
        }
    }

    func extendLicense(_ row: LicenseRow, days: Int) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        let base = DayKey.parse(row.expiresAt) ?? DayKey.todayPKT()
        let next = base.adding(days: days)
        do {
            try await WriteClient.shared.patchVerified(
                path: "licenses/\(row.fingerprint)",
                fields: ["expires_at": next.description,
                         "status": "active",
                         "updated_at": KhataCore.isoPKT(Date())],
                verify: {
                    LedgerJSON.string($0["expires_at"])
                        == next.description
                }, what: "license extend")
            return "License extended to \(Money.dayLabel(next)) and proven."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "License extend could not be proven."
        }
    }

    func deleteLicense(_ row: LicenseRow) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        do {
            try await WriteClient.shared.deleteVerified(
                path: "licenses/\(row.fingerprint)",
                what: "license delete")
            return "License deleted and proven gone."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "License delete could not be proven."
        }
    }

    func createLicense(code: String, tier: String,
                       days: Int) async -> String {
        guard canWrite else { return "Sign in as the owner first." }
        let key = code.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return "Type the device code first." }
        let expires = DayKey.todayPKT().adding(days: days)
        let json: [String: Any] = [
            "status": "active", "tier": tier,
            "expires_at": expires.description,
            "created_at": KhataCore.isoPKT(Date()),
            "updated_at": KhataCore.isoPKT(Date()),
        ]
        do {
            try await WriteClient.shared.putVerified(
                path: "licenses/\(key)", json: json,
                verify: { LedgerJSON.string($0["status"]) == "active" },
                what: "license create")
            return "License created to \(Money.dayLabel(expires)) and proven."
        } catch {
            return (error as? WriteError)?.errorDescription
                ?? "License create could not be proven."
        }
    }
}

struct LicenseRow: Identifiable {
    var fingerprint: String
    var status: String
    var tier: String
    var deviceName: String
    var expiresAt: String
    var updatedAt: String
    var id: String { fingerprint }
}

struct VendorCSVRow: Identifiable {
    var day: DayKey
    var isPayment: Bool
    var amount: Double
    var method: String
    var note: String
    var id: String {
        "\(day)-\(isPayment)-\(amount)-\(method)-\(note)"
    }
    static func parse(_ text: String) -> [VendorCSVRow] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: ",",
                                   omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3,
                  let day = DayKey.parse(parts[0]),
                  let amount = Double(parts[2]), amount > 0
            else { return nil }
            let kind = parts[1].lowercased()
            return VendorCSVRow(
                day: day,
                isPayment: kind.contains("pay")
                    || kind.contains("payment"),
                amount: amount,
                method: parts.count > 3 && !parts[3].isEmpty
                    ? parts[3] : "Cash",
                note: parts.count > 4 ? parts[4] : "")
        }
    }
}

extension UIImage {
    func parityDownsampled(maxSide: CGFloat) -> UIImage? {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: size.width * scale,
                            height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
