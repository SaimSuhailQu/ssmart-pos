import SwiftUI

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

    private var shown: [VendorAccount] {
        store.vendors.filter { account in
            switch filter {
            case "payable": if store.shownDue(account) <= 0.005 { return false }
            case "cleared":
                if !(store.shownDue(account) <= 0.005
                     && store.shownBilled(account) > 0) { return false }
            default: break
            }
            if query.isEmpty { return true }
            return account.name.lowercased().contains(query.lowercased())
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
                VStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Vendors & Purchase Orders")
                    Text("Shop owes \(Money.rs(totalDue)) · paid \(Money.rs(totalPaid))")
                        .font(Graphite.body(12)).foregroundColor(Graphite.slate)
                    ReadOnlyNote()
                    PendingSection()
                    SearchField(placeholder: "Search vendor", text: $query)
                    HStack(spacing: 18) {
                        ForEach([("all","Purchase Orders"),("payable","Vendors Directory"),
                                 ("cleared","Payments")], id: \.0) { item in
                            Button(item.1) { filter = item.0 }
                                .font(Graphite.body(12).bold())
                                .foregroundColor(filter == item.0
                                                 ? Graphite.platinum : Graphite.slate)
                                .padding(.bottom, 7)
                                .overlay(alignment: .bottom) {
                                    if filter == item.0 {
                                        Rectangle().fill(Graphite.platinum)
                                            .frame(height: 2)
                                    }
                                }
                        }
                        Spacer()
                    }
                    Button { showNew = true } label: {
                        Label("New Purchase Order", systemImage: "plus")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(12)
                            .background(Graphite.platinum).foregroundColor(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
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
                        Button { selectedId = account.id } label: {
                            accountRow(account)
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await store.load() }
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

    private func accountRow(_ account: VendorAccount) -> some View {
        let billed = store.shownBilled(account)
        let paid = store.shownPaid(account)
        let due = store.shownDue(account)
        let pendingCount = store.pendingForPO(account.poKey).count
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

    private var account: VendorAccount? {
        store.vendors.first { $0.id == accountId }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                        if !store.pendingForPO(account.poKey).isEmpty {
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
                            PendingChip()
                        }
                        Text("\(Money.stampLabel(item.timestampIso)) · counted, not saved yet")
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
            ForEach(records) { record in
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
                    if store.canWrite {
                        if record.pastGrace() {
                            Text("Older than 30 min — unlock admin in Settings → More tools")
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
                VStack(alignment: .leading, spacing: 16) {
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
                    Button("Cancel") { dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
    }

    private func save(duplicateAllowed: Bool) async {
        busy = true
        defer { busy = false }
        let trimmedNote = note.trimmingCharacters(in: .whitespaces)
        let ok: Bool
        if kind == "bill" {
            ok = await store.addVendorBill(
                account: account, amount: amount,
                notes: trimmedNote.isEmpty ? nil : trimmedNote,
                bookDay: day == DayKey.todayPKT() ? nil : day,
                duplicateAllowed: duplicateAllowed)
        } else {
            ok = await store.addVendorPayment(
                account: account, amount: amount, method: method ?? "Cash",
                notes: trimmedNote.isEmpty ? nil : trimmedNote,
                bookDay: day == DayKey.todayPKT() ? nil : day,
                duplicateAllowed: duplicateAllowed)
        }
        if ok { dismiss() }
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
                VStack(alignment: .leading, spacing: 16) {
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
                VStack(alignment: .leading, spacing: 16) {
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
