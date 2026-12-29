import SwiftUI
import UIKit

/// Kharcha tab (Phase 4): expenses, daily closing + corrections,
/// cash movements, and bills history — one money screen, four
/// sections, same Noir Graphite design.
struct MoneyView: View {
    @EnvironmentObject var store: ShopStore
    @State private var section = "kharcha"

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Expense Counter")
                    ReadOnlyNote()
                    PendingSection()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([("kharcha","Kharcha"),("closing","Closing"),
                                     ("cash","Cash"),("bills","Bills")],
                                    id: \.0) { item in
                                FilterChip(title: item.1,
                                           selected: section == item.0) {
                                    section = item.0
                                }
                            }
                        }.padding(.vertical, 2)
                    }
                    switch section {
                    case "closing": ClosingSection()
                    case "cash": MovementsSection()
                    case "bills": TransactionsSection()
                    default: ExpensesSection()
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
    }
}

// MARK: - Expenses

struct ExpensesSection: View {
    @EnvironmentObject var store: ShopStore
    @State private var query = ""
    @State private var showAdd = false
    @State private var editingKey: String?
    @State private var categoryFilter = "All"
    @State private var limit = 100
    @State private var deleting: ExpenseRow?

    private var categories: [String] {
        ["All"] + Array(Set(store.expenses.map(\.category))).sorted()
    }
    private var filtered: [ExpenseRow] {
        let tokens = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return store.expenses.filter { expense in
            if categoryFilter != "All",
               expense.category != categoryFilter { return false }
            if tokens.isEmpty { return true }
            let hay = "\(expense.description) \(expense.category) "
                + "\(expense.paymentMethod) \(expense.loggedBy) "
                + "\(Int(expense.amount.rounded()))"
            return tokens.allSatisfy {
                hay.lowercased().contains($0)
            }
        }
    }
    private var shown: [ExpenseRow] { Array(filtered.prefix(limit)) }
    private var filteredTotal: Double {
        filtered.reduce(0) { $0 + $1.amount }
    }
    private var todayTotal: Double {
        let today = DayKey.todayPKT()
        return store.expenses.filter { $0.day == today }
            .reduce(0) { $0 + $1.amount }
            + store.visiblePending.filter {
                $0.kind == .expense
                    && DayKey.parse($0.timestampIso) == today
            }.reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TOTAL EXPENSES").font(Graphite.eyebrow()).tracking(2.8)
                    .foregroundColor(Graphite.slate)
                HStack {
                    Text(Money.rs(filteredTotal))
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundColor(Graphite.redBright)
                    Spacer()
                    Image(systemName: "dollarsign.circle.fill")
                        .font(.system(size: 28)).foregroundColor(Graphite.redBright)
                }
                Text("Kharcha today \(Money.rs(todayTotal)) · showing \(filtered.count) of \(store.expenses.count)")
                    .font(Graphite.body(12)).foregroundColor(Graphite.slate)
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard(radius: Graphite.heroRadius)
            HStack {
                Spacer()
                Button { showAdd = true } label: {
                    Label("Log Expense", systemImage: "plus")
                        .font(Graphite.body(13).bold())
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .frostedSurface(radius: 14)
                        .foregroundColor(Graphite.platinum)
                }.buttonStyle(.plain)
            }
            SearchField(placeholder: "Search description, category, amount, who", text: $query)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categories, id: \.self) { category in
                        FilterChip(title: category,
                                   selected: categoryFilter == category) {
                            categoryFilter = category
                        }
                    }
                }.padding(.vertical, 2)
            }
            if shown.isEmpty {
                Text("No kharcha matches.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(shown) { expense in
                SwipeDeleteRow(onDelete: { deleting = expense }) {
                Button { editingKey = expense.key } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(expense.description.isEmpty
                                     ? "Expense" : expense.description)
                                    .font(.headline)
                                    .foregroundColor(Graphite.ink)
                                if store.pendingKeys(.expense)
                                    .contains(expense.key) {
                                    PendingChip()
                                }
                            }
                            Text("\(Money.stampLabel(expense.timestamp)) · "
                                 + "\(expense.category) · "
                                 + "\(expense.paymentMethod)")
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                        Spacer()
                        Text("-\(Money.rs(expense.amount))")
                            .font(.headline)
                            .foregroundColor(Graphite.danger)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
                .buttonStyle(.plain)
                }
            }
            if filtered.count > shown.count {
                Button("Show more (\(filtered.count - shown.count) older)") {
                    limit += 100
                }.font(.subheadline.bold())
                    .foregroundColor(Graphite.platinum)
            }
        }
        .confirmationDialog("Delete this kharcha?",
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete kharcha", role: .destructive) {
                if let deleting {
                    Task { _ = await store.deleteExpense(deleting) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .sheet(isPresented: $showAdd) {
            ExpenseEditView(existing: nil).environmentObject(store).graphiteSheet()
        }
        .sheet(item: Binding(
            get: { editingKey.map { SheetKey(id: $0) } },
            set: { editingKey = $0?.id })) { sheet in
            if let expense = store.expenses.first(
                where: { $0.key == sheet.id }) {
                ExpenseEditView(existing: expense)
                    .environmentObject(store).graphiteSheet()
            }
        }
    }
}

struct ExpenseEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var existing: ExpenseRow?
    @State private var amountText = ""
    @State private var description = ""
    @State private var category = "General"
    @State private var method: String? = "Cash"
    @State private var cashSource: String? = nil
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var seeded = false

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: existing == nil ? "Add kharcha" : "Edit kharcha",
                        subtitle: "Every outflow asks: today's cash or yesterday's?")
                    AmountField(text: $amountText)
                    NoteField(label: "What was it for?", text: $description)
                    NoteField(label: "Category (e.g. Rent, Utilities)",
                              text: $category)
                    ChoiceRow(label: "Paid via", options: [
                        ("Cash", "Cash"), ("EasyPaisa", "EasyPaisa"),
                        ("JazzCash", "JazzCash"),
                    ], selection: $method)
                    ChoiceRow(label: "Or", options: [
                        ("Bank Transfer", "Bank"),
                        ("Card", "Card"), ("Cheque", "Cheque"),
                    ], selection: $method)
                    if existing == nil,
                       store.closings.contains(where: {
                           $0.day == DayKey.todayPKT()
                       }) {
                        Text("Today is already closed — new kharcha defaults to yesterday's saved cash so the closing does not move.")
                            .font(.subheadline)
                            .foregroundColor(Graphite.amber)
                            .padding(12).graphiteCard(radius: 12)
                    }
                    if method == "Cash" {
                        ChoiceRow(label: "Which cash?", options: [
                            ("today", "Today's drawer"),
                            ("saved", "Yesterday's saved"),
                        ], selection: $cashSource)
                        if cashSource == "saved" {
                            if (Double(amountText) ?? 0)
                                > DayEngine.summarize(
                                    day: DayKey.todayPKT(),
                                    inputs: store.inputsWithPending).pile {
                                Text("Warning: this is more than the saved pile — the pile will go negative.")
                                    .font(.subheadline.bold())
                                    .foregroundColor(Graphite.danger)
                            }
                            Text("Paid from previous days' cash — deducts from the Cash Pool, never today's sale.")
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                    }
                    PrimaryButton(
                        title: saving ? "Saving…"
                            : (existing == nil
                               ? "Record kharcha" : "Save changes"),
                        disabled: saving || !store.canWrite
                            || (Double(amountText) ?? 0) <= 0
                            || description.trimmingCharacters(
                                in: .whitespaces).isEmpty
                            || (method == "Cash" && cashSource == nil)) {
                        save()
                    }
                    if existing != nil {
                        Button(confirmDelete
                               ? "Tap again to delete for sure"
                               : "Delete this kharcha") {
                            if confirmDelete {
                                Task {
                                    if await store.deleteExpense(existing!) {
                                        dismiss()
                                    }
                                }
                            } else {
                                confirmDelete = true
                            }
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.danger)
                        .frame(maxWidth: .infinity).padding(8)
                    }
                    Button("Cancel") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            if existing == nil,
               store.closings.contains(where: {
                   $0.day == DayKey.todayPKT()
               }) {
                cashSource = "saved"
            }
            if let existing {
                amountText = plain(existing.amount)
                description = existing.description
                category = existing.category
                if DayEngine.isPreviousDayCashMethod(
                    existing.paymentMethod) {
                    method = "Cash"
                    cashSource = "saved"
                } else if MoneyCore.expenseMethods.contains(
                    existing.paymentMethod) {
                    method = existing.paymentMethod
                    cashSource = existing.paymentMethod == "Cash"
                        ? "today" : nil
                } else {
                    method = "Cash"
                    cashSource = "today"
                }
            }
        }
    }

    private func plain(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value))
            : String(format: "%.2f", value)
    }

    private func save() {
        saving = true
        Task {
            let ok: Bool
            if let existing {
                ok = await store.editExpense(
                    existing, amount: Double(amountText) ?? 0,
                    description: description, category: category,
                    method: method ?? "Cash",
                    savedCash: cashSource == "saved")
            } else {
                ok = await store.addExpense(
                    amount: Double(amountText) ?? 0,
                    description: description, category: category,
                    method: method ?? "Cash",
                    savedCash: cashSource == "saved")
            }
            saving = false
            if ok { dismiss() }
        }
    }
}

// MARK: - Closing + corrections

struct ClosingSection: View {
    @EnvironmentObject var store: ShopStore
    @State private var showAdd = false
    @State private var showCorrection = false
    @State private var deletingKey: String?
    @State private var rangeFilter = "all"
    @State private var closingQuery = ""
    @State private var closingLimit = 30

    private var shownClosings: [ClosingRow] {
        let today = DayKey.todayPKT()
        return store.closings.filter { closing in
            guard let day = closing.day else { return false }
            switch rangeFilter {
            case "today": if day != today { return false }
            case "month":
                if day.year != today.year || day.month != today.month {
                    return false
                }
            default: break
            }
            if closingQuery.isEmpty { return true }
            let hay = "\(closing.date) \(closing.notes) "
                + "\(Int(closing.total.rounded()))"
            return hay.lowercased()
                .contains(closingQuery.lowercased())
        }
    }

    private var todaySummary: DaySummary {
        DayEngine.summarize(day: DayKey.todayPKT(),
                            inputs: store.inputsWithPending)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let s = todaySummary
            VStack(alignment: .leading, spacing: 6) {
                Text("TODAY BEFORE COUNT")
                    .font(.caption.bold()).tracking(1.5)
                    .foregroundColor(Graphite.slate)
                moneyRow("Opening cash", s.openingCash)
                moneyRow("Cash in (today)", s.effectiveCashIn)
                moneyRow("Online in (today)", s.effectiveOnlineIn)
                moneyRow("Drawer expected", s.drawer, bold: true)
                moneyRow("Pile (saved cash)", s.pile)
                if s.hasClosingRecord {
                    moneyRow("Counted drawer take", s.closingCashTake)
                    moneyRow("Typed online take", s.closingOnlineTake)
                } else {
                    Text("No closing saved for today yet. Count the drawer, then save the closing — unbilled stays 0 until the count is entered.")
                        .font(.subheadline).foregroundColor(Graphite.slate)
                }
            }
            .padding(14).graphiteCard()
            HStack(spacing: 10) {
                Button { showAdd = true } label: {
                    Label("Save closing", systemImage: "lock.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity).padding(12)
                        .background(Graphite.platinum).foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                Button { showCorrection = true } label: {
                    Label("Correction", systemImage: "plusminus")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity).padding(12)
                        .graphiteCard().foregroundColor(Graphite.ink)
                }
                .buttonStyle(.plain)
            }
            Text("CLOSINGS").font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            HStack(spacing: 8) {
                ForEach([("today","Daily"),("month","This Month"),
                         ("all","All History")], id: \.0) { item in
                    FilterChip(title: item.1,
                               selected: rangeFilter == item.0) {
                        rangeFilter = item.0
                    }
                }
            }
            SearchField(placeholder: "Search closing date, note, amount",
                        text: $closingQuery)
            Text("Selected total: \(shownClosings.map { Money.fmt($0.total) }.joined(separator: " + ")) = \(Money.rs(shownClosings.reduce(0) { $0 + $1.total }))")
                .font(.caption).foregroundColor(Graphite.slate)
            if store.closings.isEmpty {
                Text("No closings saved yet.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(Array(shownClosings.prefix(closingLimit))) { closing in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(closing.day.map(Money.dayLabel)
                             ?? closing.date)
                            .font(.headline).foregroundColor(Graphite.ink)
                        if store.pendingKeys(.closing)
                            .contains(closing.key) {
                            PendingChip()
                        }
                        Spacer()
                        Text(Money.rs(closing.total))
                            .font(.headline).foregroundColor(Graphite.ink)
                    }
                    Text("Cash \(Money.rs(closing.cashAmount)) · "
                         + "Online \(Money.rs(closing.onlineAmount))"
                         + (closing.notes.isEmpty
                            ? "" : " · \(closing.notes)"))
                        .font(.caption).foregroundColor(Graphite.slate)
                    HStack(spacing: 14) {
                    Button("Copy summary") {
                        UIPasteboard.general.string =
                            ParityText.closingSummary(closing)
                        store.toast = "Closing summary copied."
                    }
                    .font(.caption.bold())
                    .foregroundColor(Graphite.success)
                    Button(deletingKey == closing.key
                           ? "Tap again to delete for sure"
                           : "Delete") {
                        if deletingKey == closing.key {
                            Task {
                                _ = await store.deleteClosing(closing)
                                deletingKey = nil
                            }
                        } else {
                            deletingKey = closing.key
                        }
                    }
                    .font(.caption.bold())
                    .foregroundColor(Graphite.danger)
                    }
                }
                .padding(14).graphiteCard()
            }
            if shownClosings.count > closingLimit {
                Button("Show more closings") { closingLimit += 30 }
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.platinum)
            }
            Text("CORRECTIONS").font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            if store.adjustments.isEmpty {
                Text("No drawer/saved-cash corrections yet.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(Array(store.adjustments.prefix(30))) { adjustment in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(adjustment.reason.isEmpty
                                 ? "Correction" : adjustment.reason)
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            if store.pendingKeys(.adjustment)
                                .contains(adjustment.key) {
                                PendingChip()
                            }
                        }
                        Text("\(Money.stampLabel(adjustment.timestamp)) · "
                             + (adjustment.bucketSaved
                                ? "Yesterday's saved cash" : "Drawer"))
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Text("\(adjustment.amount >= 0 ? "+" : "-")"
                         + Money.rs(abs(adjustment.amount)))
                        .font(.headline)
                        .foregroundColor(adjustment.amount >= 0
                                         ? Graphite.success
                                         : Graphite.danger)
                }
                .padding(14).graphiteCard()
            }
        }
        .sheet(isPresented: $showAdd) {
            ClosingEditView().environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showCorrection) {
            CorrectionEditView().environmentObject(store).graphiteSheet()
        }
    }

    private func moneyRow(_ label: String, _ value: Double,
                          bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .foregroundColor(bold ? Graphite.ink : Graphite.slate)
                .fontWeight(bold ? .bold : .regular)
            Spacer()
            Text(Money.rs(value)).foregroundColor(Graphite.ink)
                .fontWeight(bold ? .bold : .regular)
        }
        .font(.subheadline)
    }
}

struct ClosingEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var day = DayKey.todayPKT()
    @State private var cashText = ""
    @State private var onlineText = ""
    @State private var totalText = ""
    @State private var notes = ""
    @State private var saving = false

    private var existingForDay: ClosingRow? {
        store.closings.first { $0.day == day }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Daily closing",
                        subtitle: "Counted cash take + typed online take. "
                            + "After-closing payouts never edit this.")
                    BookDateField(day: $day)
                    if let existingForDay {
                        Text("A closing is already saved for this day "
                             + "(cash \(Money.rs(existingForDay.cashAmount)), "
                             + "online \(Money.rs(existingForDay.onlineAmount))). "
                             + "Saving again replaces it in the figures — "
                             + "the newest record wins.")
                            .font(.subheadline)
                            .foregroundColor(Graphite.slate)
                            .padding(12).graphiteCard()
                    }
                    AmountField(label: "Counted cash in drawer (Rs.)",
                                text: $cashText)
                    AmountField(label: "Online received today (Rs.)",
                                text: $onlineText)
                    AmountField(label: "Manual closing total (optional, must be cash + online or more)",
                                text: $totalText)
                    NoteField(label: "Note (optional)", text: $notes)
                    HStack {
                        Text("Workings: cash \(Money.fmt(Double(cashText) ?? 0)) + online \(Money.fmt(Double(onlineText) ?? 0)) = closing total").font(.headline)
                            .foregroundColor(Graphite.ink)
                        Spacer()
                        Text(Money.rs((Double(cashText) ?? 0)
                                      + (Double(onlineText) ?? 0)))
                            .font(.title3.bold())
                            .foregroundColor(Graphite.success)
                    }
                    .padding(14).graphiteCard()
                    PrimaryButton(
                        title: saving ? "Saving…" : "Save closing",
                        disabled: saving || !store.canWrite
                            || (Double(cashText) ?? 0)
                                + (Double(onlineText) ?? 0) <= 0) {
                        saving = true
                        Task {
                            let ok = await store.addClosing(
                                day: day,
                                cashAmount: Double(cashText) ?? 0,
                                onlineAmount: Double(onlineText) ?? 0,
                                notes: notes, total: Double(totalText))
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    Button("Cancel") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
    }
}

struct CorrectionEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var day = DayKey.todayPKT()
    @State private var amountText = ""
    @State private var direction: String? = nil
    @State private var bucket: String? = nil
    @State private var reason = ""
    @State private var saving = false

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Cash correction",
                        subtitle: "Fix a counted difference. The correction "
                            + "carries forward; history keeps both sides.")
                    BookDateField(day: $day)
                    ChoiceRow(label: "Direction", options: [
                        ("add", "Add cash"), ("remove", "Remove cash"),
                    ], selection: $direction)
                    ChoiceRow(label: "Which cash?", options: [
                        ("drawer", "Drawer"),
                        ("saved", "Yesterday's saved"),
                    ], selection: $bucket)
                    AmountField(text: $amountText)
                    NoteField(label: "Reason (kept in history)",
                              text: $reason)
                    PrimaryButton(
                        title: saving ? "Saving…" : "Save correction",
                        disabled: saving || !store.canWrite
                            || direction == nil || bucket == nil
                            || (Double(amountText) ?? 0) <= 0
                            || reason.trimmingCharacters(
                                in: .whitespaces).isEmpty) {
                        saving = true
                        Task {
                            let signed = (direction == "add" ? 1.0 : -1.0)
                                * (Double(amountText) ?? 0)
                            let ok = await store.addAdjustment(
                                day: day, amount: signed, reason: reason,
                                bucketSaved: bucket == "saved")
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    Button("Cancel") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
    }
}

// MARK: - Cash movements

struct MovementsSection: View {
    @EnvironmentObject var store: ShopStore
    @State private var showAdd = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Cash movements").font(.headline)
                    .foregroundColor(Graphite.ink)
                Spacer()
                Button { showAdd = true } label: {
                    Label("Add movement", systemImage: "plus")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Graphite.platinum).foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            Text("Deposits, withdrawals and owner draws between the cash pile and online.")
                .font(.caption).foregroundColor(Graphite.slate)
            if store.movements.isEmpty {
                Text("No cash movements yet.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(Array(store.movements.prefix(50))) { movement in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(movement.kindLabel)
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            if store.pendingKeys(.movement)
                                .contains(movement.key) {
                                PendingChip()
                            }
                        }
                        Text("\(Money.stampLabel(movement.timestamp))"
                             + (movement.cashSource.map {
                                 " · \($0 == "saved" ? "yesterday's cash" : "today's cash")"
                               } ?? "")
                             + (movement.note.isEmpty
                                ? "" : " · \(movement.note)"))
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Text(Money.rs(movement.amount))
                        .font(.headline).foregroundColor(Graphite.ink)
                }
                .padding(14).graphiteCard()
            }
        }
        .sheet(isPresented: $showAdd) {
            MovementEditView().environmentObject(store).graphiteSheet()
        }
    }
}

struct MovementEditView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var day = DayKey.todayPKT()
    @State private var kind: String? = nil
    @State private var pool: String? = nil
    @State private var cashSource: String? = nil
    @State private var amountText = ""
    @State private var note = ""
    @State private var saving = false

    private var needsPool: Bool { kind == "ownerDraw" }
    private var needsCashSource: Bool {
        kind == "deposit" || (kind == "ownerDraw" && pool == "cash")
    }
    private var valid: Bool {
        guard kind != nil, (Double(amountText) ?? 0) > 0 else {
            return false
        }
        if needsPool && pool == nil { return false }
        if needsCashSource && cashSource == nil { return false }
        return true
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(title: "Cash movement",
                                 subtitle: "Direction is never guessed — pick it.")
                    BookDateField(day: $day)
                    ChoiceRow(label: "Movement", options: [
                        ("deposit", "Cash → Online"),
                        ("withdrawal", "Online → Cash"),
                    ], selection: $kind)
                    ChoiceRow(label: "Or", options: [
                        ("ownerDraw", "Owner draw"),
                    ], selection: $kind)
                    if needsPool {
                        ChoiceRow(label: "Drawn from", options: [
                            ("cash", "Cash pile"),
                            ("online", "Online"),
                        ], selection: $pool)
                    }
                    if needsCashSource {
                        ChoiceRow(label: "Which cash?", options: [
                            ("today", "Today's drawer"),
                            ("saved", "Yesterday's saved"),
                        ], selection: $cashSource)
                    }
                    AmountField(text: $amountText)
                    NoteField(label: "Note (optional)", text: $note)
                    PrimaryButton(
                        title: saving ? "Saving…" : "Save movement",
                        disabled: saving || !store.canWrite || !valid) {
                        saving = true
                        Task {
                            let parsedKind = CashMovementKind.parse(kind)
                                ?? .deposit
                            let ok = await store.addMovement(
                                day: day, kind: parsedKind,
                                sourcePool: pool ?? "cash",
                                amount: Double(amountText) ?? 0,
                                note: note,
                                cashSource: needsCashSource
                                    ? cashSource : nil)
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    Button("Cancel") { dismiss() }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(8)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
    }
}

// MARK: - Transactions history

struct TransactionsSection: View {
    @EnvironmentObject var store: ShopStore
    @State private var query = ""
    @State private var selectedId: String?
    @State private var limit = 100
    @State private var deleting: TransactionRow?
    @State private var moving: TransactionRow?
    @State private var moveQuery = ""
    @State private var whatsappPhone = ""
    @State private var whatsappRow: TransactionRow?

    private var filtered: [TransactionRow] {
        TransactionCore.search(store.shownTransactions, query: query)
    }
    private var shown: [TransactionRow] {
        Array(filtered.prefix(limit))
    }
    private var todayTotal: Double {
        let today = DayKey.todayPKT()
        return store.shownTransactions
            .filter { $0.day == today }
            .reduce(0) { $0 + $1.receipt.total }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bills today \(Money.rs(todayTotal)) · "
                 + "\(store.shownTransactions.count) bills loaded")
                .font(.headline).foregroundColor(Graphite.ink)
            SearchField(placeholder: "Search bill #, customer, item",
                        text: $query)
            if shown.isEmpty {
                Text("No bill matches.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(shown) { row in
                Button { selectedId = row.saleId } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Bill #\(row.saleId)")
                                    .font(.headline)
                                    .foregroundColor(Graphite.ink)
                                if store.pending.contains(where: {
                                    $0.kind == .sale
                                        && $0.targetKey == row.saleId
                                        && !$0.confirmedOnServer
                                }) {
                                    PendingChip()
                                }
                            }
                            Text("\(Money.stampLabel(row.receipt.timestampIso)) · "
                                 + "\(row.receipt.paymentMethod)"
                                 + (row.receipt.customerName.map {
                                     " · \($0)"
                                   } ?? "")
                                 + " · \(row.receipt.items.count) items")
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                        Spacer()
                        Text(Money.rs(row.receipt.total))
                            .font(.headline)
                            .foregroundColor(Graphite.success)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
                .buttonStyle(.plain)
                .onLongPressGesture { selectedId = row.saleId }
                .contextMenu {
                    Button("Bill details", systemImage: "doc.text") {
                        selectedId = row.saleId
                    }
                    Button("Move to Khata", systemImage: "book") {
                        moving = row
                    }
                    Button("WhatsApp receipt",
                           systemImage: "message") {
                        whatsappRow = row
                    }
                    Button("Delete bill", systemImage: "trash",
                           role: .destructive) {
                        deleting = row
                    }
                }
            }
            if filtered.count > shown.count {
                Button("Show more bills (\(filtered.count - shown.count) older)") {
                    limit += 100
                }.font(.subheadline.bold())
                    .foregroundColor(Graphite.platinum)
            }
        }
        .confirmationDialog("Delete this bill?",
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete bill", role: .destructive) {
                if let deleting {
                    Task { _ = await store.deleteSale(deleting) }
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("The bill leaves the sale figures. Khata entries linked to it stay — check khata after.")
        }
        .sheet(item: $moving) { bill in
            VStack(alignment: .leading, spacing: 12) {
                Text("Move bill to khata").font(.headline)
                    .foregroundColor(Graphite.ink)
                Text("Bill \(bill.saleId) · \(Money.rs(bill.receipt.total)). Pick the person — never guessed.")
                    .font(.subheadline).foregroundColor(Graphite.slate)
                SearchField(placeholder: "Search khata name",
                            text: $moveQuery)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(store.people.filter {
                            moveQuery.isEmpty
                                || $0.name.lowercased()
                                    .contains(moveQuery.lowercased())
                        }) { person in
                            Button {
                                Task {
                                    await store.linkSaleToKhata(
                                        bill, person: person)
                                    moving = nil
                                }
                            } label: {
                                HStack {
                                    Text(person.name).bold()
                                        .foregroundColor(Graphite.ink)
                                    Spacer()
                                    Text(Money.rs(store.shownBalance(person)))
                                        .foregroundColor(Graphite.slate)
                                }.padding(12).graphiteCard(radius: 12)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Button("Cancel") { moving = nil }
                    .foregroundColor(Graphite.danger).bold()
            }.padding(16).graphiteSheet()
        }
        .alert("WhatsApp receipt",
               isPresented: Binding(
                   get: { whatsappRow != nil },
                   set: { if !$0 { whatsappRow = nil } })) {
            TextField("Phone (03xx…)", text: $whatsappPhone)
                .keyboardType(.phonePad)
            Button("Open WhatsApp") {
                if let row = whatsappRow {
                    WhatsAppReceipt.open(
                        text: ReceiptText.make(row.receipt),
                        phone: whatsappPhone)
                }
                whatsappRow = nil
            }
            Button("Cancel", role: .cancel) { whatsappRow = nil }
        } message: {
            Text("Type the customer's WhatsApp number.")
        }
        .sheet(item: Binding(
            get: { selectedId.map { SheetKey(id: $0) } },
            set: { selectedId = $0?.id })) { sheet in
            if let row = store.shownTransactions.first(
                where: { $0.saleId == sheet.id }) {
                ReceiptView(
                    receipt: row.receipt,
                    landed: !store.pending.contains {
                        $0.kind == .sale && $0.targetKey == row.saleId
                            && !$0.confirmedOnServer
                    })
                    .environmentObject(store).graphiteSheet()
            }
        }
    }
}
