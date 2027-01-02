import SwiftUI

/// Khata (Phase 3): customer + quick-khata list/search/detail,
/// add udhaar / cash loan / wasool with the owner's prompts —
/// wasool asks Cash/Online + today's/older credit (never a silent
/// default), a cash loan asks today's vs previous cash.
struct KhataListView: View {
    @EnvironmentObject var store: ShopStore
    @State private var query = ""
    @State private var filter = "all" // all / owes / cleared / quick
    @State private var selectedKey: String?
    @State private var showNew = false
    @State private var showBatch = false
    @State private var showPhoto = false
    @State private var overdueOnly = false

    private var shown: [KhataPerson] {
        let filtered = store.people.filter { person in
            let balance = store.shownBalance(person)
            switch filter {
            case "owes": if balance <= 0.005 { return false }
            case "cleared": if balance > 0.005 { return false }
            case "quick": if !person.isQuick { return false }
            default: break
            }
            if overdueOnly && !isOverdue(person) { return false }
            if query.isEmpty { return true }
            let hay = (person.name + " " + person.phone).lowercased()
            return query.lowercased().split(separator: " ")
                .allSatisfy { hay.contains($0) }
        }
        if overdueOnly {
            return filtered.sorted {
                (overdueDays($0) ?? 0) > (overdueDays($1) ?? 0)
            }
        }
        return filtered
    }
    /// Flutter aging: balance > 0 and last PAYMENT 30+ days ago.
    private func overdueDays(_ person: KhataPerson) -> Int? {
        guard store.shownBalance(person) > 0.005,
              let last = person.entries.first(where: { $0.type == "PAYMENT" }),
              let day = DayKey.parse(last.timestamp) else { return nil }
        let days = DayKey.todayPKT().daysSince(day)
        return days >= 30 ? days : nil
    }
    private func isOverdue(_ person: KhataPerson) -> Bool {
        overdueDays(person) != nil
    }
    private var overdueCount: Int { store.people.filter(isOverdue).count }
    private var totalOwed: Double {
        store.people.reduce(0) { $0 + max(0, store.shownBalance($1)) }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    khataHeader
                    FreshnessLabel()
                    totalCard
                    SearchField(
                        placeholder: "Search name, phone or quick khata...",
                        text: $query)
                    Button { showBatch = true } label: {
                        Label("Batch khata paste — add many at once",
                              systemImage: "doc.on.clipboard")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(Graphite.success)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(Graphite.success.opacity(0.5), lineWidth: 1))
                    }.buttonStyle(.plain)
                    .accessibilityLabel("Batch khata paste — add many at once")
                    HStack(spacing: 8) {
                        Button { overdueOnly.toggle() } label: {
                            Text("Overdue (30d+)" + (overdueCount > 0 ? " · \(overdueCount)" : ""))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(overdueOnly ? Graphite.errorRed : Graphite.slate)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(overdueOnly
                                            ? Graphite.errorRed.opacity(0.2)
                                            : Graphite.cardStart.opacity(Graphite.chipAlpha))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(
                                    overdueOnly ? Graphite.errorRed.opacity(0.5)
                                                : Color.white.opacity(0.10),
                                    lineWidth: 1))
                        }.buttonStyle(.plain)
                        .accessibilityLabel("Overdue 30 days or more filter")
                        if overdueOnly {
                            Text("Longest waiting first")
                                .font(.system(size: 11))
                                .foregroundColor(Graphite.slate)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach([("all", "All"), ("owes", "Owes"),
                                 ("cleared", "Cleared"),
                                 ("quick", "Quick")], id: \.0) { item in
                            Button(item.1) { filter = item.0 }
                                .font(.caption.bold())
                                .foregroundColor(filter == item.0
                                                 ? Color.black
                                                 : Graphite.slate)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(filter == item.0
                                            ? Graphite.platinum
                                            : Graphite.cardStart)
                                .clipShape(Capsule())
                        }
                    }
                    ReadOnlyNote()
                    PendingSection()
                    if store.loading && store.people.isEmpty {
                        Text("Loading khata…").foregroundColor(Graphite.slate)
                    } else if shown.isEmpty {
                        Text(overdueOnly ? "No Overdue Customers"
                             : "No Matching Customers")
                            .foregroundColor(Graphite.slate)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    ForEach(shown) { person in
                        Button { selectedKey = person.key } label: {
                            personRow(person)
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        .task { await store.refreshIfStale() }
        .overlay(alignment: .bottomTrailing) {
            Button { showNew = true } label: {
                Label("Add Customer", systemImage: "plus.square.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Graphite.platinum)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frostedSurface(radius: 999)
            }.buttonStyle(.plain)
            .accessibilityLabel("Add Customer")
            .padding(.trailing, 16).padding(.bottom, 86)
        }
        .sheet(isPresented: $showPhoto) {
            PhotoKhataView().environmentObject(store).graphiteSheet()
        }
        .sheet(item: Binding(
            get: { selectedKey.map { SheetKey(id: $0) } },
            set: { selectedKey = $0?.id })) { sheet in
            KhataDetailView(personKey: sheet.id)
                .environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showNew) {
            NewPersonView { key in selectedKey = key }
                .environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showBatch) {
            BatchPasteView().environmentObject(store).graphiteSheet()
        }
    }

    /// AppBar: "Customer Khata" (edge-swipe goes back), camera / bolt /
    /// add-person / overflow — word labels in accessibility.
    private var khataHeader: some View {
        HStack(spacing: 0) {
            Text("Customer Khata").font(Graphite.title()).tracking(-0.4)
                .foregroundColor(Graphite.ink).lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            headerIcon("camera.fill", "Photograph khata page") { showPhoto = true }
            headerIcon("bolt.fill", "Quick khata (name only)") { showNew = true }
            headerIcon("person.fill.badge.plus", "Add New Customer") { showNew = true }
            Menu {
                Button("Batch khata paste", systemImage: "doc.on.clipboard") {
                    showBatch = true
                }
                Button("Photograph khata page", systemImage: "camera") {
                    showPhoto = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .bold))
                    .rotationEffect(.degrees(90))
                    .foregroundColor(Graphite.slate)
                    .frame(width: 36, height: 44)
            }.accessibilityLabel("More khata actions")
        }
    }
    private func headerIcon(_ icon: String, _ label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 21))
                .foregroundColor(Graphite.platinum)
                .frame(width: 40, height: 44)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    /// Flutter TOTAL UDHAAR (LOAN) hero card.
    private var totalCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TOTAL UDHAAR (LOAN)")
                    .font(Graphite.eyebrow()).tracking(3.2)
                    .foregroundColor(Graphite.slate).lineLimit(2)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Rs.").font(.system(size: 13, weight: .bold)).tracking(2)
                        .foregroundColor(Graphite.slate)
                    Text(Money.fmt(totalOwed))
                        .font(.system(size: 36, weight: .heavy)).tracking(-1)
                        .foregroundColor(totalOwed > 0 ? Graphite.errorRed : Graphite.slate)
                        .lineLimit(1).minimumScaleFactor(0.55)
                }
                if store.hasUnconfirmedPending {
                    Text("Includes \(store.pendingCount) pending \(store.pendingCount == 1 ? "entry" : "entries") — not yet on the server")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Graphite.amber)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "book.fill")
                .font(.system(size: 28)).foregroundColor(Graphite.platinum)
                .padding(12)
                .background(Color.white.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard(radius: Graphite.heroRadius,
                      border: Graphite.platinum.opacity(0.13))
    }

    /// Flutter customer card, literal: red avatar when due,
    /// name/phone/loyalty, red amount + Udhaar Due / OVERDUE
    /// badges, divider, WhatsApp / Loan Entry / Edit / trash.
    private func personRow(_ person: KhataPerson) -> some View {
        let balance = store.shownBalance(person)
        let hasDebt = balance > 0.005
        let hasCredit = balance < -0.005
        let pendingCount = store.pendingForPerson(person.key)
            .filter { !$0.confirmedOnServer }.count
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: "person.fill")
                    .font(.system(size: 20))
                    .foregroundColor(hasDebt ? Graphite.redAccent : Graphite.platinum)
                    .frame(width: 40, height: 40)
                    .background(hasDebt ? Graphite.redAccent.opacity(0.12)
                                        : Color.white.opacity(0.05))
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(person.name).font(Graphite.bodyStrong())
                            .foregroundColor(Graphite.ink).lineLimit(1)
                        if person.isQuick {
                            Text("Quick").font(.system(size: 10, weight: .bold))
                                .foregroundColor(Graphite.platinum)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.white.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.white.opacity(0.10), lineWidth: 1))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Graphite.slateDim)
                    }
                    Text(person.isQuick ? "Quick khata · No customer record"
                         : (person.phone.isEmpty || person.phone == "0"
                            ? "No Phone Listed" : person.phone))
                        .font(Graphite.body(12)).foregroundColor(Graphite.slate)
                        .lineLimit(1)
                    Text(person.isQuick
                         ? "\(person.entries.count) entries · Tap for statement"
                         : "Loyalty Points: 0")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Graphite.platinum)
                }
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Money.rs(balance))
                        .font(.system(size: 18, weight: .heavy)).tracking(-0.5)
                        .foregroundColor(hasDebt ? Graphite.redAccent
                                         : hasCredit ? Graphite.slate
                                         : Graphite.platinum)
                        .lineLimit(1).minimumScaleFactor(0.65)
                    badge(hasDebt ? "Udhaar Due"
                          : hasCredit ? "Advance / Credit" : "Cleared",
                          color: hasDebt ? Graphite.redAccent : Graphite.slate)
                    if pendingCount > 0 {
                        badge("Pending", color: Graphite.amber)
                    }
                    if let days = overdueDays(person) {
                        badge("OVERDUE \(days)d+", color: Graphite.errorRed)
                    }
                }
            }
            Divider().background(Color.white.opacity(0.08))
                .padding(.vertical, 8)
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                if !person.isQuick, !person.phone.isEmpty, person.phone != "0" {
                    Button {
                        WhatsAppReceipt.open(
                            text: "Assalamualaikum \(person.name), your SS Mart khata balance is \(Money.rs(balance)).",
                            phone: person.phone)
                    } label: {
                        actionLabel("message.fill", "WhatsApp",
                                    Color(red: 0x25/255, green: 0xD3/255, blue: 0x66/255))
                    }.buttonStyle(.plain)
                }
                Button { selectedKey = person.key } label: {
                    actionLabel("dollarsign.circle", "Loan Entry",
                                Graphite.platinum)
                }.buttonStyle(.plain)
                Button { selectedKey = person.key } label: {
                    if person.isQuick {
                        actionLabel("person.crop.circle.badge.plus",
                                    "Make customer", Graphite.platinum)
                    } else {
                        actionLabel("pencil", "Edit", Graphite.slate)
                    }
                }.buttonStyle(.plain)
                Button { selectedKey = person.key } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundColor(Graphite.errorRed)
                        .frame(width: 30, height: 30)
                }.buttonStyle(.plain)
                    .accessibilityLabel("Delete — open statement to delete")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    private func actionLabel(_ icon: String, _ title: String,
                             _ color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(color)
            .padding(.horizontal, 6).padding(.vertical, 6)
    }
}

struct SheetKey: Identifiable { var id: String }

/// Plain freshness line: a saved copy must never pose as fresh.
struct FreshnessLabel: View {
    @EnvironmentObject var store: ShopStore
    var body: some View {
        HStack(spacing: 6) {
            if store.refreshing {
                ProgressView().scaleEffect(0.7)
                Text("Updating from server…")
            } else if store.loadError != nil {
                // Never "Updated <time>" beside a saved-copy
                // warning — that pair read as fresh + stale.
                Text("Saved copy")
            } else if let at = store.loadedAt {
                Text("Updated \(at.formatted(date: .omitted, time: .shortened))")
            } else {
                Text("Saved copy — updating…")
            }
            if let error = store.loadError {
                Text(error).foregroundColor(Graphite.amber)
            }
        }
        .font(.caption.bold()).foregroundColor(Graphite.slate)
        .accessibilityLabel("Khata freshness essential first v1.7.8")
    }
}

struct KhataDetailView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var personKey: String
    @State private var entryKind: String? // udhaar / loan / wasool
    @State private var editing: KhataEntryRow?
    @State private var deleting: KhataEntryRow?
    @State private var entryLimit = 40

    private var person: KhataPerson? { store.person(key: personKey) }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let person {
                        let balance = store.shownBalance(person)
                        ScreenHeader(
                            title: person.name,
                            subtitle: person.isQuick
                                ? "Quick khata — name only, no customer record"
                                : "Customer khata")
                        VStack(alignment: .leading, spacing: 6) {
                            Text(balance > 0.005 ? "OWES SHOP"
                                 : (balance < -0.005 ? "ADVANCE / OVERPAID" : "CLEARED"))
                                .font(.caption.bold()).tracking(2)
                                .foregroundColor(Graphite.slate)
                            HStack(spacing: 8) {
                                Text(Money.rs(abs(balance)))
                                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                                    .foregroundColor(balance > 0.005
                                        ? Graphite.danger : Graphite.success)
                                if store.pendingForPerson(person.key)
                                    .contains(where: { !$0.confirmedOnServer }) {
                                    PendingChip(text: "includes Pending")
                                }
                            }
                            if !person.phone.isEmpty, person.phone != "0" {
                                Text("Phone \(person.phone)")
                                    .font(.subheadline).foregroundColor(Graphite.slate)
                            }
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                        FreshnessLabel()
                        ReadOnlyNote()
                        HStack(spacing: 8) {
                            actionButton("Udhaar\ngoods", "cart.fill", Graphite.redAccent) {
                                entryKind = "udhaar"
                            }
                            actionButton("Cash loan\ngiven", "arrow.up.circle.fill", Graphite.redAccent) {
                                entryKind = "loan"
                            }
                            actionButton("Wasool\nreceived", "arrow.down.circle.fill", Graphite.success) {
                                entryKind = "wasool"
                            }
                        }
                        .disabled(!store.canWrite)
                        .opacity(store.canWrite ? 1 : 0.45)
                        Text("ENTRIES — NEWEST FIRST")
                            .font(.caption.bold()).tracking(1.5)
                            .foregroundColor(Graphite.slate)
                        ForEach(store.pendingForPerson(person.key)) { item in
                            pendingRow(item)
                        }
                        if person.entries.isEmpty
                            && store.pendingForPerson(person.key).isEmpty {
                            Text("No entries yet. Add udhaar, a cash loan, or wasool above.")
                                .foregroundColor(Graphite.slate)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .graphiteCard()
                        }
                        ForEach(Array(person.entries.prefix(entryLimit))) { entry in
                            SwipeDeleteRow(onDelete: {
                                deleting = entry
                            }) {
                                entryRow(entry)
                            }
                            .contextMenu {
                                Button("Edit entry",
                                       systemImage: "pencil") {
                                    editing = entry
                                }
                                Button("Delete entry",
                                       systemImage: "trash",
                                       role: .destructive) {
                                    deleting = entry
                                }
                            }
                        }
                        if person.entries.count > entryLimit {
                            Button("Show more (\(person.entries.count - entryLimit) older)") {
                                entryLimit += 60
                            }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                            .frame(maxWidth: .infinity).padding(12)
                            .graphiteCard()
                        }
                    } else {
                        Text("This khata is not loaded. Pull to refresh on the list.")
                            .foregroundColor(Graphite.slate)
                    }
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        // Opening a person always re-checks the server: entries
        // added on another device (or by Muse) must show here,
        // never a saved balance posing as current.
        .task { await store.load(flush: false, force: true) }
        .sheet(item: Binding(
            get: { entryKind.map { SheetKey(id: $0) } },
            set: { entryKind = $0?.id })) { sheet in
            if let person {
                KhataEntrySheet(person: person, kind: sheet.id)
                    .environmentObject(store).graphiteSheet()
            }
        }
        .sheet(item: $editing) { entry in
            KhataEditSheet(entry: entry).environmentObject(store).graphiteSheet()
        }
        .confirmationDialog(
            "Delete this entry?",
            isPresented: Binding(get: { deleting != nil },
                                 set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible) {
            Button("Delete entry", role: .destructive) {
                if let entry = deleting {
                    Task { await store.deleteKhataEntry(entry) }
                }
                deleting = nil
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("It is removed from the server and marked deleted so it cannot come back from another device.")
        }
    }

    private func actionButton(_ title: String, _ icon: String,
                              _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).foregroundColor(color)
                Text(title).font(.subheadline.bold())
                    .foregroundColor(Graphite.ink)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .graphiteCard()
        }
    }

    private func pendingRow(_ item: PendingWrite) -> some View {
        VStack(alignment: .leading, spacing: 6) {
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
                    if item.duplicateSuspected && !item.confirmedOnServer {
                        Text("Possible duplicate — \(item.duplicateDetail ?? "") It was not sent and not dropped. Your call:")
                            .font(.caption.bold())
                            .foregroundColor(Graphite.amber)
                    } else if let error = item.lastError,
                              !item.confirmedOnServer {
                        Text(error).font(.caption)
                            .foregroundColor(Graphite.slate)
                    }
                }
                Spacer()
                Text(Money.rs(item.amount)).font(.headline.bold())
                    .foregroundColor(Graphite.ink)
            }
            if !item.confirmedOnServer {
                HStack(spacing: 14) {
                    if item.duplicateSuspected {
                        Button("Send anyway") {
                            Task { await store.sendAnyway(item) }
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.success)
                    } else {
                        Button("Retry") {
                            Task { await store.retryPending(item) }
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.success)
                    }
                    Button("Discard") { store.discardPending(item) }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.danger)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func entryRow(_ entry: KhataEntryRow) -> some View {
        let editable = store.canWrite
            && (store.adminUnlocked || (!entry.isSaleLinked
                && !KhataCore.pastEditWindow(entry)))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.kindLabel).font(.subheadline.bold())
                    .foregroundColor(Graphite.ink)
                Spacer()
                Text((entry.isPayment ? "− " : "+ ") + Money.rs(entry.amount))
                    .font(.headline.bold())
                    .foregroundColor(entry.isPayment ? Graphite.success : Graphite.danger)
            }
            Text("\(Money.stampLabel(entry.timestamp)) · \(entry.method)"
                 + (entry.wasoolFor.map { " · for \($0 == "today" ? "today's" : "older") credit" } ?? ""))
                .font(.caption).foregroundColor(Graphite.slate)
            if !entry.notes.isEmpty {
                Text(entry.notes).font(.caption).foregroundColor(Graphite.slate)
            }
            if store.canWrite {
                HStack(spacing: 14) {
                    if editable {
                        Button("Edit") { editing = entry }
                            .font(.subheadline.bold()).foregroundColor(Graphite.success)
                        Button("Delete") { deleting = entry }
                            .font(.subheadline.bold()).foregroundColor(Graphite.danger)
                    } else {
                        Text(entry.isSaleLinked
                             ? "Bill entry — unlock admin in Settings → Admin password"
                             : "Older than 30 min — unlock admin in Settings → Admin password")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
}


/// Add udhaar (goods, no cash moves) / cash loan (today's vs
/// previous cash, or online) / wasool (Cash/Online + today/older).
struct KhataEntrySheet: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var person: KhataPerson
    var kind: String // udhaar / loan / wasool
    @State private var amountText = ""
    @State private var note = ""
    @State private var day = DayKey.todayPKT()
    @State private var channel: String? // cash / online (wasool + loan)
    @State private var onlineMethod: String? = "Bank Transfer"
    @State private var cashSource: String? // today / previous
    @State private var wasoolFor: String? // today / older
    @State private var duplicateWarning: DuplicateWarning?
    @State private var busy = false
    @State private var errorText: String?

    private var title: String {
        switch kind {
        case "udhaar": return "Udhaar — goods given"
        case "loan": return "Cash loan given"
        default: return "Wasool received"
        }
    }
    private var amount: Double {
        Double(amountText.trimmingCharacters(in: .whitespaces)) ?? 0
    }
    private var method: String? {
        switch kind {
        case "udhaar": return "Khata (Udhaar)"
        case "loan":
            guard let channel else { return nil }
            if channel == "online" { return onlineMethod }
            guard let cashSource else { return nil }
            return cashSource == "previous" ? "Cash (Previous Day)" : "Cash"
        default:
            guard let channel else { return nil }
            return channel == "cash" ? "Cash" : onlineMethod
        }
    }
    private var missingPick: String? {
        if amount <= 0 { return "Enter an amount more than Rs. 0." }
        if kind == "wasool" {
            if channel == nil { return "Pick Cash or Online — wasool is never silently Cash." }
            if channel == "online" && onlineMethod == nil { return "Pick the online method." }
            if wasoolFor == nil { return "Pick today's credit or older credit." }
        }
        if kind == "loan" {
            if channel == nil { return "Pick Cash or Online for this loan." }
            if channel == "cash" && cashSource == nil {
                return "Pick today's cash or previous cash."
            }
            if channel == "online" && onlineMethod == nil { return "Pick the online method." }
        }
        return nil
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: title, subtitle: person.name
                        + " · balance now \(Money.rs(abs(store.shownBalance(person))))")
                    AmountField(text: $amountText)
                    NoteField(text: $note)
                    BookDateField(day: $day)
                    if kind == "udhaar" {
                        Text("Goods on credit — no cash moves. Cash taken by the person goes in as Cash loan given.")
                            .font(.subheadline).foregroundColor(Graphite.slate)
                    }
                    if kind == "loan" || kind == "wasool" {
                        ChoiceRow(
                            label: kind == "wasool" ? "Wasool received as" : "Loan given as",
                            options: [("cash", "Cash"), ("online", "Online")],
                            selection: $channel)
                        if channel == "online" {
                            ChoiceRow(label: "Online method", options: [
                                ("Bank Transfer", "Bank"),
                                ("JazzCash / EasyPaisa", "JazzCash/EasyPaisa"),
                                ("Card", "Card"),
                            ], selection: $onlineMethod)
                        }
                    }
                    if kind == "loan" && channel == "cash" {
                        ChoiceRow(label: "Cash came from", options: [
                            ("today", "Today's cash"),
                            ("previous", "Previous cash"),
                        ], selection: $cashSource)
                        Text("Previous cash comes out of the saved pile, never today's drawer or sale.")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    if kind == "wasool" {
                        ChoiceRow(label: "This wasool is for", options: [
                            ("today", "Today's credit"),
                            ("older", "Older credit"),
                        ], selection: $wasoolFor)
                        Text("Today's credit counts in today's sale. Older credit goes to previous cash and never counts in the sale.")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    if let warning = duplicateWarning {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Possible duplicate")
                                .font(.headline).foregroundColor(Graphite.danger)
                            Text(warning.detail
                                 + " It is flagged, never skipped for you. Add it only if it is a genuine second entry.")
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
                    PrimaryButton(title: busy ? "Saving…" : "Save entry",
                                  disabled: busy) {
                        if let missingPick {
                            errorText = missingPick
                            return
                        }
                        errorText = nil
                        let type = kind == "wasool" ? "PAYMENT" : "LOAN"
                        if let warning = DuplicateCheck.khata(
                            entries: person.entries, amount: amount,
                            day: day, type: type) {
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
        dismissKeyboard()
        guard let method else { return }
        busy = true
        defer { busy = false }
        let ok = await store.addKhataEntry(
            personKey: person.key, personName: person.name,
            type: kind == "wasool" ? "PAYMENT" : "LOAN",
            amount: amount, method: method,
            notes: note.trimmingCharacters(in: .whitespaces).isEmpty
                ? nil : note.trimmingCharacters(in: .whitespaces),
            bookDay: day == DayKey.todayPKT() ? nil : day,
            wasoolFor: kind == "wasool" ? wasoolFor : nil,
            duplicateAllowed: duplicateAllowed, instant: true)
        if ok { dismissKeyboard(); dismiss() }
    }
}

struct KhataEditSheet: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var entry: KhataEntryRow
    @State private var amountText = ""
    @State private var note = ""
    @State private var busy = false

    var body: some View {
        ZStack {
            AsciiBackground()
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: "Edit entry",
                             subtitle: "\(entry.kindLabel) · \(Money.stampLabel(entry.timestamp))")
                AmountField(text: $amountText)
                NoteField(text: $note)
                PrimaryButton(title: busy ? "Saving…" : "Save change",
                              disabled: busy) {
                    let amount = Double(amountText) ?? 0
                    guard amount > 0 else { return }
                    busy = true
                    Task {
                        let ok = await store.editKhataEntry(
                            entry, newAmount: amount, newMethod: nil,
                            newNotes: note)
                        busy = false
                        if ok { dismiss() }
                    }
                }
                Button("Cancel") { dismiss() }
                    .foregroundColor(Graphite.platinum)
                    .frame(maxWidth: .infinity)
                Spacer()
            }
            .padding(16)
        }
        .onAppear {
            amountText = Money.fmt(entry.amount).replacingOccurrences(of: ",", with: "")
            note = entry.notes
        }
    }
}

/// New person: full customer record, or quick khata (name only —
/// the ledger is created by its first entry, no customer record).
struct NewPersonView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var onCreated: (String) -> Void
    @State private var name = ""
    @State private var phone = ""
    @State private var kind: String? = "quick"
    @State private var busy = false
    @State private var errorText: String?
    @State private var quickPerson: KhataPerson?
    @State private var quickKind: String?
    @State private var firstKind: String? = "udhaar"

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ScreenHeader(title: "New person",
                                 subtitle: "Quick khata is name-only. A customer record keeps phone too.")
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Name").font(.subheadline.bold())
                            .foregroundColor(Graphite.ink)
                        TextField("Person's name", text: $name)
                            .foregroundColor(Graphite.ink).padding(12)
                            .background(Graphite.cardStart)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    ChoiceRow(label: "Type", options: [
                        ("quick", "Quick khata"),
                        ("customer", "Customer record"),
                    ], selection: $kind)
                    if kind == "quick" {
                        ChoiceRow(label: "First entry", options: [
                            ("udhaar", "Udhaar"), ("loan", "Cash loan"),
                            ("wasool", "Wasool"),
                        ], selection: $firstKind)
                        Text("The first entry creates the quick ledger. No customer record is made.")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    if kind == "customer" {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Phone (optional)").font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            TextField("Phone number", text: $phone)
                                .keyboardType(.phonePad)
                                .foregroundColor(Graphite.ink).padding(12)
                                .background(Graphite.cardStart)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Text("Phone is never used to match or merge people.")
                                .font(.caption).foregroundColor(Graphite.slate)
                        }
                    }
                    if let errorText {
                        Text(errorText).font(.subheadline)
                            .foregroundColor(Graphite.danger)
                    }
                    PrimaryButton(title: busy ? "Saving…" : "Continue",
                                  disabled: busy || !store.canWrite) {
                        Task { await create() }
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
        .sheet(item: Binding(
            get: { quickKind.map { SheetKey(id: $0) } },
            set: { quickKind = $0?.id }),
            onDismiss: {
                if let quickPerson, store.person(key: quickPerson.key) != nil {
                    dismiss()
                    onCreated(quickPerson.key)
                }
            }) { sheet in
            if let quickPerson {
                KhataEntrySheet(person: quickPerson, kind: sheet.id)
                    .environmentObject(store).graphiteSheet()
            }
        }
    }

    private func create() async {
        let trimmed = QuickKhata.normalizeName(name)
        guard !trimmed.isEmpty else {
            errorText = "Write the person's name first."
            return
        }
        if kind == "quick" {
            let key = QuickKhata.keyForName(trimmed)
            if store.person(key: key) != nil {
                errorText = "\(trimmed) already has a quick khata — open it from the list."
                return
            }
            // No customer record is written: the first entry
            // creates the quick ledger. Go straight to that entry.
            quickPerson = KhataPerson(
                key: key, name: trimmed, phone: "", isQuick: true,
                storedBalance: 0, entries: [])
            quickKind = firstKind ?? "udhaar"
            return
        }
        busy = true
        defer { busy = false }
        if let person = await store.addCustomer(name: trimmed, phone: phone) {
            dismiss()
            onCreated(person.key)
        }
    }
}
