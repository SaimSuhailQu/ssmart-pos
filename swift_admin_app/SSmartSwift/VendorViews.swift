import SwiftUI
import UIKit
import ImageIO
import PhotosUI

/// Vendor (Phase 3): list/detail with billed / paid / due, add
/// bill, add payment (today's cash / previous cash / online —
/// every outflow asks its source), edit/delete inside the
/// 30-minute grace window.
struct VendorListView: View {
    @EnvironmentObject var store: ShopStore
    @State private var query = ""
    @State private var filter = "all" // all / payable / cleared
    @State private var selectedId: String?
    @State private var showNew = false
    @State private var vendorTab = 0
    @State private var statusFilter = "all"
    @State private var deletingAccount: VendorAccount?

    private var shown: [VendorAccount] {
        store.vendors.filter { account in
            switch filter {
            case "payable": if store.shownDue(account) <= 0.005 { return false }
            case "cleared":
                if !(store.shownDue(account) <= 0.005
                     && store.shownBilled(account) > 0) { return false }
            default: break
            }
            if statusFilter == "pending",
               account.status.lowercased() != "pending" { return false }
            if statusFilter == "received",
               account.status.lowercased() != "received" { return false }
            if query.isEmpty { return true }
            let hay = "\(account.name) \(account.contact) "
                + "\(account.category) \(account.notes) "
                + "\(account.poKey ?? "") "
                + account.items.map(\.name).joined(separator: " ")
            return query.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .allSatisfy { hay.lowercased().contains($0) }
        }
    }
    private var totalDue: Double {
        store.vendors.reduce(0) { $0 + store.shownDue($1) }
    }
    private var totalPaid: Double {
        store.vendors.reduce(0) { $0 + store.shownPaid($1) }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Vendors & Purchase Orders")
                    Text("Shop owes \(Money.rs(totalDue)) · paid \(Money.rs(totalPaid))")
                        .font(Graphite.body(12)).foregroundColor(Graphite.slate)
                    ReadOnlyNote()
                    PendingSection()
                    SearchField(placeholder: "Search vendor", text: $query)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 18) {
                            ForEach(Array(["Purchase Orders",
                                           "Vendors Directory",
                                           "Payment Ledger",
                                           "Order Entries"].enumerated()),
                                    id: \.offset) { index, title in
                                Button(title) {
                                    withAnimation { vendorTab = index }
                                }
                                .font(Graphite.body(12).bold())
                                .foregroundColor(vendorTab == index
                                                 ? Graphite.platinum : Graphite.slate)
                                .padding(.bottom, 7)
                                .overlay(alignment: .bottom) {
                                    if vendorTab == index {
                                        Rectangle().fill(Graphite.platinum)
                                            .frame(height: 2)
                                    }
                                }
                            }
                        }
                    }
                    Text("Swipe left or right to change vendor tab")
                        .font(.caption).foregroundColor(Graphite.slateDim)
                    if vendorTab == 0 {
                        // Six chips are wider than the screen:
                        // scroll sideways instead of squeezing
                        // each label into vertical text.
                        ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([("all","All"),("payable","Payable"),
                                     ("cleared","Cleared")], id: \.0) { item in
                                FilterChip(title: item.1,
                                           selected: filter == item.0) {
                                    filter = item.0
                                }
                            }
                            ForEach([("all","Any status"),
                                     ("pending","Pending"),
                                     ("received","Received")], id: \.0) { item in
                                FilterChip(title: item.1,
                                           selected: statusFilter == item.0) {
                                    statusFilter = item.0
                                }
                            }
                        }
                        }
                    }
                    if vendorTab == 2 {
                        vendorLedger(payments: true)
                    } else if vendorTab == 3 {
                        vendorLedger(payments: false)
                    } else {
                    Button { showNew = true } label: {
                        Label(vendorTab == 1 ? "Add New Vendor"
                              : "New Purchase Order", systemImage: "plus")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(12)
                            .frostedSurface(radius: 14).foregroundColor(Graphite.platinum)
                    }
                    if store.loading && store.vendors.isEmpty {
                        Text("Loading vendors…").foregroundColor(Graphite.slate)
                    } else if shown.isEmpty {
                        Text("No vendor matches. Try another search or filter.")
                            .foregroundColor(Graphite.slate)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    ForEach(shown) { account in
                        SwipeDeleteRow(onDelete: {
                            deletingAccount = account
                        }) {
                            Button { selectedId = account.id } label: {
                                accountRow(account)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open account",
                                       systemImage: "doc.text") {
                                    selectedId = account.id
                                }
                                if !account.contact.isEmpty {
                                    Button("Call vendor",
                                           systemImage: "phone") {
                                        ParityLinks.call(account.contact)
                                    }
                                    Button("WhatsApp vendor",
                                           systemImage: "message") {
                                        WhatsAppReceipt.open(
                                            text: "Assalam-o-Alaikum \(account.name)",
                                            phone: account.contact)
                                    }
                                }
                                Button("Delete vendor",
                                       systemImage: "trash",
                                       role: .destructive) {
                                    deletingAccount = account
                                }
                            }
                        }
                    }
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
            .simultaneousGesture(DragGesture(minimumDistance: 60)
                .onEnded { value in
                    guard abs(value.translation.width)
                            > abs(value.translation.height) * 2
                    else { return }
                    if value.translation.width < -60, vendorTab < 3 {
                        vendorTab += 1
                    } else if value.translation.width > 60,
                              vendorTab > 0 {
                        vendorTab -= 1
                    }
                })
        }
        .confirmationDialog("Delete this vendor account?",
                            isPresented: Binding(
                                get: { deletingAccount != nil },
                                set: { if !$0 { deletingAccount = nil } }),
                            titleVisibility: .visible) {
            Button("Delete vendor", role: .destructive) {
                if let deletingAccount {
                    Task {
                        _ = await store.deleteVendorAccount(
                            deletingAccount)
                    }
                }
                deletingAccount = nil
            }
            Button("Cancel", role: .cancel) { deletingAccount = nil }
        } message: {
            Text("Bills and payments on this account are deleted too. This cannot be undone.")
        }
        .sheet(item: Binding(
            get: { selectedId.map { SheetKey(id: $0) } },
            set: { selectedId = $0?.id })) { sheet in
            VendorDetailView(accountId: sheet.id).environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showNew) {
            NewVendorView().environmentObject(store).graphiteSheet()
        }
    }

    private func vendorLedger(payments: Bool) -> some View {
        let rows: [(account: VendorAccount, record: VendorRecordRow)] =
            store.vendors.flatMap { account in
                (payments ? account.payments : account.bills)
                    .map { (account: account, record: $0) }
            }.sorted { $0.record.timestamp > $1.record.timestamp }
        let total = rows.reduce(0) { $0 + $1.record.amount }
        return VStack(alignment: .leading, spacing: 10) {
            Text(payments ? "PAYMENT LEDGER — ALL VENDORS"
                          : "ORDER ENTRIES — ALL VENDORS")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text("Total: \(rows.prefix(8).map { Money.fmt($0.record.amount) }.joined(separator: " + "))\(rows.count > 8 ? " + …" : "") = \(Money.rs(total))")
                .font(.caption).foregroundColor(Graphite.slate)
            if rows.isEmpty {
                Text(payments ? "No payments yet." : "No order entries yet.")
                    .foregroundColor(Graphite.slate)
                    .padding(14).graphiteCard()
            }
            ForEach(Array(rows.prefix(80)), id: \.record.id) { row in
                Button { selectedId = row.account.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.account.name)
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            Text("\(Money.stampLabel(row.record.timestamp))"
                                 + (row.record.method.isEmpty
                                    ? "" : " · \(row.record.method)")
                                 + (row.record.notes.isEmpty
                                    ? "" : " · \(row.record.notes)"))
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                        Spacer()
                        Text(Money.rs(row.record.amount))
                            .foregroundColor(payments
                                             ? Graphite.success
                                             : Graphite.danger).bold()
                    }
                    .padding(12).frame(maxWidth: .infinity,
                                       alignment: .leading)
                    .graphiteCard(radius: 12)
                }.buttonStyle(.plain)
            }
        }
    }

    private func accountRow(_ account: VendorAccount) -> some View {
        let billed = store.shownBilled(account)
        let paid = store.shownPaid(account)
        let due = store.shownDue(account)
        let pendingCount = store.pendingForPO(account.poKey)
            .filter { !$0.confirmedOnServer }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(account.name).font(.headline).foregroundColor(Graphite.ink)
                if pendingCount > 0 { PendingChip() }
                Spacer()
                Text(due > 0.005 ? "PAYABLE"
                     : (billed > 0 ? "CLEARED" : "NO BILL YET"))
                    .font(.caption2.bold())
                    .foregroundColor(due > 0.005 ? Graphite.danger : Graphite.success)
            }
            HStack {
                amountColumn("Billed", billed, Graphite.ink)
                amountColumn("Paid", paid, Graphite.success)
                amountColumn("Balance due", due,
                             due > 0.005 ? Graphite.danger : Graphite.success)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func amountColumn(_ label: String, _ value: Double,
                              _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundColor(Graphite.slate)
            Text(Money.rs(value)).font(.subheadline.bold()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct VendorDetailView: View {
    @EnvironmentObject var store: ShopStore
    var accountId: String
    @State private var sheetKind: String? // bill / payment
    @State private var editing: (field: String, record: VendorRecordRow)?
    @State private var deleting: (field: String, record: VendorRecordRow)?
    @State private var showFirstBill = false
    @State private var photoRequest: VendorBillPhotoRequest?
    @State private var billLimit = 30
    @State private var paymentLimit = 30
    @State private var showProfile = false
    @State private var showCSV = false
    @State private var photoItem: PhotosPickerItem?
    @State private var actionNote = ""
    @State private var shareText: String?

    private var account: VendorAccount? {
        store.vendors.first { $0.id == accountId }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let account {
                        ScreenHeader(title: account.name,
                                     subtitle: account.category
                                        + (account.contact.isEmpty
                                           ? "" : " · \(account.contact)"))
                        HStack {
                            totalColumn("BILLED", store.shownBilled(account), Graphite.ink)
                            totalColumn("PAID", store.shownPaid(account), Graphite.success)
                            totalColumn("DUE", store.shownDue(account),
                                        store.shownDue(account) > 0.005
                                            ? Graphite.danger : Graphite.success)
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                        vendorActions(account)
                        if !actionNote.isEmpty {
                            Text(actionNote).font(.subheadline)
                                .foregroundColor(Graphite.success)
                                .padding(12).graphiteCard(radius: 12)
                        }
                        if !account.items.isEmpty || !account.notes.isEmpty
                            || account.hasBillPhoto {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("BILL DETAILS").font(.caption.bold())
                                    .tracking(1.5).foregroundColor(Graphite.slate)
                                ForEach(account.items) { item in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.subheadline.bold())
                                                .foregroundColor(Graphite.ink)
                                            Text("\(Money.fmt(item.qty)) units @ \(Money.rs(item.cost))")
                                                .font(.caption)
                                                .foregroundColor(Graphite.slate)
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text(Money.rs(item.total))
                                                .font(.subheadline.bold())
                                                .foregroundColor(Graphite.ink)
                                            Button("Cost & Margin check") {
                                                Task {
                                                    actionNote = await store
                                                        .updateProductCost(
                                                            name: item.name,
                                                            cost: item.cost)
                                                }
                                            }.font(.caption.bold())
                                                .foregroundColor(Graphite.success)
                                        }
                                    }
                                }
                                if !account.notes.isEmpty {
                                    Text(account.notes).font(.caption)
                                        .foregroundColor(Graphite.slate)
                                }
                                if account.hasBillPhoto, let poKey = account.poKey {
                                    Button {
                                        photoRequest = VendorBillPhotoRequest(
                                            title: "\(account.name) bill photo",
                                            poKey: poKey, field: nil,
                                            sourceKey: nil)
                                    } label: {
                                        Label("View bill photo",
                                              systemImage: "photo.fill")
                                            .font(.subheadline.bold())
                                    }
                                    .foregroundColor(Graphite.platinum)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                        }
                        if store.pendingForPO(account.poKey)
                            .contains(where: { !$0.confirmedOnServer }) {
                            HStack(spacing: 6) {
                                PendingChip(text: "includes Pending")
                                Text("Pending rows are counted, not saved yet.")
                                    .font(.caption).foregroundColor(Graphite.slate)
                            }
                        }
                        ReadOnlyNote()
                        if account.poKey == nil {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("This vendor has no bill account yet. Open it with the first bill — the same vendor record is kept, no duplicate is made.")
                                    .font(.subheadline).foregroundColor(Graphite.slate)
                                Button { showFirstBill = true } label: {
                                    Label("Open first bill account", systemImage: "doc.text.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity).padding(14)
                                        .background(Graphite.platinum)
                                        .foregroundColor(.black)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .disabled(!store.canWrite)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                        } else {
                            HStack(spacing: 10) {
                                Button { sheetKind = "bill" } label: {
                                    Label("Add bill", systemImage: "doc.text.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity).padding(14)
                                        .background(Graphite.redAccent)
                                        .foregroundColor(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                Button { sheetKind = "payment" } label: {
                                    Label("Add payment", systemImage: "dollarsign.circle.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity).padding(14)
                                        .background(Graphite.platinum)
                                        .foregroundColor(.black)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                            .disabled(!store.canWrite)
                            .opacity(store.canWrite ? 1 : 0.45)
                        }
                        recordSection(title: "BILLS — NEWEST FIRST",
                                      field: "order_entries",
                                      records: account.bills, account: account)
                        recordSection(title: "PAYMENTS — NEWEST FIRST",
                                      field: "payments",
                                      records: account.payments, account: account)
                    } else {
                        Text("This vendor is not loaded. Pull to refresh on the list.")
                            .foregroundColor(Graphite.slate)
                    }
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showProfile) {
            if let account {
                VendorProfileEditView(account: account)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .sheet(isPresented: $showCSV) {
            if let account {
                VendorCSVImportView(account: account)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .sheet(item: Binding(
            get: { shareText.map { SheetKey(id: $0) } },
            set: { shareText = $0?.id })) { sheet in
            ShareSheet(items: [sheet.id])
        }
        .onChange(of: photoItem) { _, item in
            guard let item, let account else { return }
            Task {
                if let data = try? await item.loadTransferable(
                    type: Data.self) {
                    actionNote = await store.attachVendorPhoto(
                        account, imageData: data)
                } else {
                    actionNote = "That photo could not be read."
                }
                photoItem = nil
            }
        }
        .sheet(item: $photoRequest) { request in
            VendorBillPhotoView(request: request).graphiteSheet()
        }
        .sheet(isPresented: $showFirstBill) {
            if let account {
                NewVendorView(prefillName: account.name,
                              prefillContact: account.contact,
                              prefillCategory: account.category)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .sheet(item: Binding(
            get: { sheetKind.map { SheetKey(id: $0) } },
            set: { sheetKind = $0?.id })) { sheet in
            if let account {
                VendorEntrySheet(account: account, kind: sheet.id)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .sheet(item: Binding(
            get: { editing.map { SheetKey(id: $0.field + ":" + $0.record.id) } },
            set: { if $0 == nil { editing = nil } })) { _ in
            if let editing, let account {
                VendorEditSheet(account: account, field: editing.field,
                                record: editing.record)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .confirmationDialog(
            "Delete this record?",
            isPresented: Binding(get: { deleting != nil },
                                 set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible) {
            Button("Delete record", role: .destructive) {
                if let deleting, let account {
                    Task {
                        await store.deleteVendorRecord(
                            account: account, field: deleting.field,
                            record: deleting.record)
                    }
                }
                deleting = nil
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("Billed/paid totals are recomputed from the remaining rows and proven on the server.")
        }
    }

    private func totalColumn(_ label: String, _ value: Double,
                             _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text(Money.rs(value)).font(.title3.bold()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func recordSection(title: String, field: String,
                               records: [VendorRecordRow],
                               account: VendorAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            ForEach(store.pendingForPO(account.poKey).filter {
                (field == "payments") == ($0.kind == .vendorPayment)
            }) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.label).font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            if item.confirmedOnServer {
                                Text("Saved").font(.caption2.bold())
                                    .foregroundColor(Graphite.success)
                            } else {
                                PendingChip()
                            }
                        }
                        Text(item.confirmedOnServer
                             ? "\(Money.stampLabel(item.timestampIso)) · Saved — proven on the server"
                             : "\(Money.stampLabel(item.timestampIso)) · counted, not saved yet")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Text(Money.rs(item.amount)).font(.headline.bold())
                        .foregroundColor(Graphite.ink)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
            if records.isEmpty {
                Text(field == "payments" ? "No payments yet." : "No bills yet.")
                    .foregroundColor(Graphite.slate)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(Array(records.prefix(
                field == "payments" ? paymentLimit : billLimit))) { record in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(field == "payments" ? "Payment" : "Bill")
                            .font(.subheadline.bold()).foregroundColor(Graphite.ink)
                        Spacer()
                        Text(Money.rs(record.amount)).font(.headline.bold())
                            .foregroundColor(field == "payments"
                                ? Graphite.success : Graphite.danger)
                    }
                    Text("\(Money.stampLabel(record.timestamp))"
                         + (record.method.isEmpty ? "" : " · \(record.method)"))
                        .font(.caption).foregroundColor(Graphite.slate)
                    if !record.notes.isEmpty {
                        Text(record.notes).font(.caption)
                            .foregroundColor(Graphite.slate)
                    }
                    if record.hasBillPhoto, let poKey = account.poKey {
                        Button {
                            photoRequest = VendorBillPhotoRequest(
                                title: field == "payments"
                                    ? "Payment receipt photo"
                                    : "Bill photo — \(Money.rs(record.amount))",
                                poKey: poKey, field: field,
                                sourceKey: record.sourceKey)
                        } label: {
                            Label(field == "payments"
                                  ? "View receipt photo" : "View bill photo",
                                  systemImage: "photo.fill")
                                .font(.subheadline.bold())
                        }
                        .foregroundColor(Graphite.platinum)
                    }
                    if store.canWrite {
                        if record.pastGrace() {
                            Text("Older than 30 min — unlock admin in Settings → Admin password")
                                .font(.caption).foregroundColor(Graphite.slate)
                        } else {
                            HStack(spacing: 14) {
                                Button("Edit") {
                                    editing = (field, record)
                                }
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.success)
                                Button("Delete") {
                                    deleting = (field, record)
                                }
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.danger)
                            }
                        }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
            let limit = field == "payments" ? paymentLimit : billLimit
            if records.count > limit {
                Button("Show more (\(records.count - limit) older)") {
                    if field == "payments" { paymentLimit += 50 }
                    else { billLimit += 50 }
                }
                .font(.subheadline.bold())
                .foregroundColor(Graphite.platinum)
                .frame(maxWidth: .infinity).padding(12)
                .graphiteCard()
            }
        }
    }
}


/// Add bill / add payment. Payment asks its source every time:
/// today's cash, previous cash, or online (method picked).
struct VendorEntrySheet: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var account: VendorAccount
    var kind: String // bill / payment
    @State private var amountText = ""
    @State private var note = ""
    @State private var day = DayKey.todayPKT()
    @State private var source: String? // today / previous / online
    @State private var onlineMethod: String? = "Bank Transfer"
    @State private var duplicateWarning: DuplicateWarning?
    @State private var busy = false
    @State private var errorText: String?

    private var amount: Double {
        Double(amountText.trimmingCharacters(in: .whitespaces)) ?? 0
    }
    private var method: String? {
        guard let source else { return nil }
        switch source {
        case "today": return "Cash"
        case "previous": return "Cash (Previous Day)"
        default: return onlineMethod
        }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(
                        title: kind == "bill" ? "Add bill" : "Add payment",
                        subtitle: "\(account.name) · due now \(Money.rs(store.shownDue(account)))")
                    AmountField(text: $amountText)
                    NoteField(text: $note)
                    BookDateField(day: $day)
                    if kind == "payment" {
                        ChoiceRow(label: "Paid from", options: [
                            ("today", "Today's cash"),
                            ("previous", "Previous cash"),
                            ("online", "Online"),
                        ], selection: $source)
                        if source == "previous" {
                            Text("Previous cash comes out of the saved pile, never today's drawer or sale.")
                                .font(.caption).foregroundColor(Graphite.slate)
                        }
                        if source == "online" {
                            ChoiceRow(label: "Online method", options: [
                                ("Bank Transfer", "Bank"),
                                ("JazzCash", "JazzCash"),
                                ("EasyPaisa", "EasyPaisa"),
                                ("Cheque", "Cheque"),
                            ], selection: $onlineMethod)
                        }
                    }
                    if let warning = duplicateWarning {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Possible duplicate")
                                .font(.headline).foregroundColor(Graphite.danger)
                            Text(warning.detail
                                 + " It is flagged, never skipped for you. Add it only if it is a genuine second record.")
                                .font(.subheadline).foregroundColor(Graphite.ink)
                            HStack(spacing: 10) {
                                Button("Add anyway") {
                                    Task { await save(duplicateAllowed: true) }
                                }
                                .font(.headline).foregroundColor(.black)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Graphite.platinum)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                Button("Cancel") { duplicateWarning = nil }
                                    .font(.headline).foregroundColor(Graphite.ink)
                            }
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                    }
                    if let errorText {
                        Text(errorText).font(.subheadline)
                            .foregroundColor(Graphite.danger)
                    }
                    PrimaryButton(title: busy ? "Saving…" : "Save",
                                  disabled: busy) {
                        guard amount > 0 else {
                            errorText = "Enter an amount more than Rs. 0."
                            return
                        }
                        if kind == "payment" {
                            guard source != nil else {
                                errorText = "Pick today's cash, previous cash, or online."
                                return
                            }
                            guard method != nil else {
                                errorText = "Pick the online method."
                                return
                            }
                        }
                        errorText = nil
                        let warning = kind == "bill"
                            ? DuplicateCheck.vendorBill(
                                bills: account.bills, amount: amount, day: day)
                            : DuplicateCheck.vendorPayment(
                                payments: account.payments, amount: amount,
                                day: day, method: method ?? "Cash")
                        if let warning {
                            duplicateWarning = warning
                            return
                        }
                        Task { await save(duplicateAllowed: false) }
                    }
                    Button("Cancel") { dismissKeyboard(); dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func save(duplicateAllowed: Bool) async {
        dismissKeyboard()
        busy = true
        defer { busy = false }
        let trimmedNote = note.trimmingCharacters(in: .whitespaces)
        let ok: Bool
        if kind == "bill" {
            ok = await store.addVendorBill(
                account: account, amount: amount,
                notes: trimmedNote.isEmpty ? nil : trimmedNote,
                bookDay: day == DayKey.todayPKT() ? nil : day,
                duplicateAllowed: duplicateAllowed, instant: true)
        } else {
            ok = await store.addVendorPayment(
                account: account, amount: amount, method: method ?? "Cash",
                notes: trimmedNote.isEmpty ? nil : trimmedNote,
                bookDay: day == DayKey.todayPKT() ? nil : day,
                duplicateAllowed: duplicateAllowed, instant: true)
        }
        if ok { dismissKeyboard(); dismiss() }
    }
}

struct VendorEditSheet: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var account: VendorAccount
    var field: String
    var record: VendorRecordRow
    @State private var amountText = ""
    @State private var note = ""
    @State private var method: String?
    @State private var busy = false

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(
                        title: field == "payments" ? "Edit payment" : "Edit bill",
                        subtitle: "\(account.name) · \(Money.stampLabel(record.timestamp))")
                    AmountField(text: $amountText)
                    if field == "payments" {
                        ChoiceRow(label: "Paid from", options: [
                            ("Cash", "Today's cash"),
                            ("Cash (Previous Day)", "Previous cash"),
                            ("Bank Transfer", "Bank"),
                            ("JazzCash", "JazzCash"),
                            ("EasyPaisa", "EasyPaisa"),
                        ], selection: $method)
                    }
                    NoteField(text: $note)
                    PrimaryButton(title: busy ? "Saving…" : "Save change",
                                  disabled: busy) {
                        let amount = Double(amountText) ?? 0
                        guard amount > 0 else { return }
                        busy = true
                        Task {
                            let ok = await store.editVendorRecord(
                                account: account, field: field, record: record,
                                newAmount: amount,
                                newMethod: field == "payments" ? method : nil,
                                newNotes: note)
                            busy = false
                            if ok { dismiss() }
                        }
                    }
                    Button("Cancel") { dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .onAppear {
            amountText = Money.fmt(record.amount)
                .replacingOccurrences(of: ",", with: "")
            note = record.notes
            method = record.method.isEmpty ? "Cash" : record.method
        }
    }
}

/// New vendor + first bill (+ optional first payment with source).
struct NewVendorView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var prefillName: String = ""
    var prefillContact: String = ""
    var prefillCategory: String = ""
    @State private var name = ""
    @State private var contact = ""
    @State private var category = ""
    @State private var billText = ""
    @State private var paymentText = ""
    @State private var day = DayKey.todayPKT()
    @State private var source: String?
    @State private var onlineMethod: String? = "Bank Transfer"
    @State private var busy = false
    @State private var errorText: String?

    private var bill: Double { Double(billText) ?? 0 }
    private var payment: Double { Double(paymentText) ?? 0 }
    private var method: String? {
        guard let source else { return nil }
        switch source {
        case "today": return "Cash"
        case "previous": return "Cash (Previous Day)"
        default: return onlineMethod
        }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "New vendor",
                                 subtitle: "First bill opens the account. Due = billed − paid.")
                    textField("Vendor name", $name)
                    textField("Contact / phone (optional)", $contact)
                    textField("Category (optional)", $category)
                    AmountField(label: "First bill (Rs.)", text: $billText)
                    AmountField(label: "Paid now (Rs., optional)", text: $paymentText)
                    BookDateField(day: $day)
                    if payment > 0 {
                        ChoiceRow(label: "Paid from", options: [
                            ("today", "Today's cash"),
                            ("previous", "Previous cash"),
                            ("online", "Online"),
                        ], selection: $source)
                        if source == "online" {
                            ChoiceRow(label: "Online method", options: [
                                ("Bank Transfer", "Bank"),
                                ("JazzCash", "JazzCash"),
                                ("EasyPaisa", "EasyPaisa"),
                                ("Cheque", "Cheque"),
                            ], selection: $onlineMethod)
                        }
                    }
                    if let errorText {
                        Text(errorText).font(.subheadline)
                            .foregroundColor(Graphite.danger)
                    }
                    PrimaryButton(title: busy ? "Saving…" : "Save vendor",
                                  disabled: busy || !store.canWrite) {
                        Task { await save() }
                    }
                    if !store.canWrite {
                        Text("Sign in as the owner first — read-only.")
                            .font(.subheadline).foregroundColor(Graphite.slate)
                    }
                    Button("Cancel") { dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .onAppear {
            if name.isEmpty { name = prefillName }
            if contact.isEmpty { contact = prefillContact }
            if category.isEmpty { category = prefillCategory }
        }
    }

    private func textField(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold()).foregroundColor(Graphite.ink)
            TextField(label, text: text)
                .foregroundColor(Graphite.ink).padding(12)
                .background(Graphite.cardStart)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func save() async {
        guard !QuickKhata.normalizeName(name).isEmpty else {
            errorText = "Write the vendor name first."
            return
        }
        guard bill > 0 else {
            errorText = "First bill must be more than Rs. 0."
            return
        }
        if payment > 0 && method == nil {
            errorText = "Pick today's cash, previous cash, or online for the payment."
            return
        }
        busy = true
        defer { busy = false }
        let ok = await store.addVendor(
            name: name, contact: contact, category: category,
            firstBill: bill, firstPayment: payment,
            paymentMethod: method ?? "Cash",
            bookDay: day == DayKey.todayPKT() ? nil : day)
        if ok { dismiss() }
    }
}


/// One bill photo, loaded only when tapped. The shop load strips
/// photo megabytes to a marker; this fetches exactly one stored
/// string, decodes + downsamples off the main thread, and caches
/// the result so re-opening is instant.
struct VendorBillPhotoRequest: Identifiable {
    var title: String
    var poKey: String
    var field: String?
    var sourceKey: String?
    var id: String { "\(poKey)/\(field ?? "po")/\(sourceKey ?? "")" }
}

struct VendorBillPhotoView: View {
    var request: VendorBillPhotoRequest
    @Environment(\.dismiss) var dismiss
    @State private var image: UIImage?
    @State private var errorText: String?
    @State private var loading = true
    @State private var scale: CGFloat = 1

    var body: some View {
        ZStack {
            AsciiBackground()
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader(title: request.title,
                             subtitle: "Loaded on tap — pinch to zoom")
                if loading {
                    VStack(spacing: 10) {
                        ProgressView().tint(Graphite.platinum)
                        Text("Loading bill photo…")
                            .foregroundColor(Graphite.slate)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let image {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .scaleEffect(scale)
                            .gesture(MagnificationGesture()
                                .onChanged { scale = max(1, min(4, $0)) })
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .graphiteCard()
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(errorText ?? "No photo is stored on this bill.")
                            .foregroundColor(Graphite.slate)
                        Button("Retry") { Task { await load() } }
                            .font(.headline).foregroundColor(Graphite.platinum)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                    Spacer()
                }
                Button("Close") { dismiss() }
                    .font(.headline).foregroundColor(Graphite.platinum)
                    .frame(maxWidth: .infinity).padding(12)
                    .graphiteCard()
            }
            .padding(16)
        }
        .task { await load() }
    }

    private func load() async {
        loading = true; errorText = nil
        if let hit = VendorBillPhotoCache.shared.image(for: request.id) {
            image = hit; loading = false; return
        }
        do {
            guard let stored = try await BackendClient.shared.billPhoto(
                poKey: request.poKey, field: request.field,
                sourceKey: request.sourceKey), !stored.isEmpty else {
                errorText = "No photo is stored on this bill."
                loading = false; return
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                VendorBillPhotoDecoder.decode(stored)
            }.value
            guard let decoded else {
                errorText = "This bill photo could not be opened. "
                    + "It may be stored in a shape the phone cannot read."
                loading = false; return
            }
            VendorBillPhotoCache.shared.store(decoded, for: request.id)
            image = decoded
        } catch {
            errorText = (error as NSError).localizedDescription
        }
        loading = false
    }
}

final class VendorBillPhotoCache {
    static let shared = VendorBillPhotoCache()
    private let cache = NSCache<NSString, UIImage>()
    init() {
        cache.countLimit = 8
        cache.totalCostLimit = 48 * 1024 * 1024
    }
    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }
    func store(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height
            * image.scale * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
}

enum VendorBillPhotoDecoder {
    /// Stored shape: base64 data URL (Flutter/desktop) or a plain
    /// https URL. Downsampled to 1800px so a multi-MB photo never
    /// spikes memory on device.
    static func decode(_ stored: String) -> UIImage? {
        let data: Data?
        if stored.hasPrefix("data:"),
           let comma = stored.firstIndex(of: ",") {
            data = Data(base64Encoded: String(stored[stored.index(after: comma)...]),
                        options: [.ignoreUnknownCharacters])
        } else if stored.hasPrefix("http"),
                  let url = URL(string: stored) {
            data = try? Data(contentsOf: url)
        } else {
            data = Data(base64Encoded: stored,
                        options: [.ignoreUnknownCharacters])
        }
        guard let data,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceThumbnailMaxPixelSize: 1800,
                 kCGImageSourceCreateThumbnailWithTransform: true]
                    as CFDictionary)
        else { return nil }
        return UIImage(cgImage: thumb)
    }
}


extension VendorDetailView {
    fileprivate func vendorActions(_ account: VendorAccount) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vendor actions · Order status: \(account.status)")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)],
                      spacing: 8) {
                actionButton("Edit vendor profile", "pencil") {
                    showProfile = true
                }
                if !account.contact.isEmpty {
                    actionButton("Call vendor", "phone") {
                        ParityLinks.call(account.contact)
                    }
                    actionButton("WhatsApp vendor", "message") {
                        WhatsAppReceipt.open(
                            text: ParityText.vendorStatement(
                                account,
                                billed: store.shownBilled(account),
                                paid: store.shownPaid(account),
                                due: store.shownDue(account)),
                            phone: account.contact)
                    }
                }
                actionButton("Share account statement", "square.and.arrow.up") {
                    shareText = ParityText.vendorStatement(
                        account, billed: store.shownBilled(account),
                        paid: store.shownPaid(account),
                        due: store.shownDue(account))
                }
                actionButton(account.status.lowercased() == "received"
                             ? "Mark order Pending"
                             : "Mark order Received",
                             "shippingbox") {
                    Task {
                        actionNote = await store.setPOStatus(
                            account,
                            received: account.status.lowercased()
                                != "received")
                    }
                }
                actionButton("Import CSV rows", "tablecells") {
                    showCSV = true
                }
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Attach bill / receipt photo", systemImage: "photo")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity).padding(12)
                    .graphiteCard().foregroundColor(Graphite.platinum)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
    fileprivate func actionButton(_ title: String, _ icon: String,
                                  action: @escaping () -> Void)
        -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
                .graphiteCard(radius: 12)
                .foregroundColor(Graphite.platinum)
        }.buttonStyle(.plain)
    }
}

struct VendorProfileEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var account: VendorAccount
    @State private var name = ""
    @State private var contact = ""
    @State private var category = ""
    @State private var note = ""
    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Edit vendor profile",
                                 subtitle: "Name, phone and category — saved and proven.")
                    NoteField(label: "Vendor name", text: $name)
                    NoteField(label: "Phone / contact", text: $contact)
                    NoteField(label: "Category", text: $category)
                    if !note.isEmpty {
                        Text(note).foregroundColor(Graphite.success)
                    }
                    PrimaryButton(title: "Save vendor profile",
                                  disabled: name.isEmpty) {
                        Task {
                            note = await store.updateVendorProfile(
                                account, name: name, contact: contact,
                                category: category)
                        }
                    }
                    Button("Close") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                }.padding(16)
            }
        }
        .onAppear {
            name = account.name
            contact = account.contact
            category = account.category
        }
    }
}

struct VendorCSVImportView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var account: VendorAccount
    @State private var text = ""
    @State private var note = ""
    @State private var saving = false
    private var rows: [VendorCSVRow] { VendorCSVRow.parse(text) }
    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Import CSV · \(account.name)",
                        subtitle: "One row per line: date,kind,amount,method,note — kind bill or payment. Duplicates are checked and skipped, never guessed.")
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .padding(10)
                        .background(Graphite.cardStart)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .foregroundColor(Graphite.ink)
                    if !rows.isEmpty {
                        let bills = rows.filter { !$0.isPayment }
                            .reduce(0) { $0 + $1.amount }
                        let payments = rows.filter(\.isPayment)
                            .reduce(0) { $0 + $1.amount }
                        Text("Preview: \(rows.count) rows · bills \(Money.rs(bills)) · payments \(Money.rs(payments)) · due after ≈ \(Money.rs(store.shownDue(account) + bills - payments))")
                            .font(.subheadline)
                            .foregroundColor(Graphite.platinum)
                        ForEach(rows) { row in
                            Text("\(Money.dayLabel(row.day)) · \(row.isPayment ? "Payment" : "Bill") · \(Money.rs(row.amount)) · \(row.method)")
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                    }
                    if !note.isEmpty {
                        Text(note).foregroundColor(Graphite.success)
                    }
                    PrimaryButton(
                        title: saving ? "Importing…"
                            : "Import \(rows.count) rows",
                        disabled: saving || rows.isEmpty
                            || !store.canWrite) {
                        saving = true
                        Task {
                            note = await store.importVendorCSV(
                                account, rows: rows)
                            saving = false
                        }
                    }
                    Button("Close") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                }.padding(16)
            }
        }
    }
}
