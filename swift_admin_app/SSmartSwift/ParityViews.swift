import SwiftUI
import UIKit
import PhotosUI

/// Flutter parity surfaces (v1.6.0): every gesture/feature the
/// Flutter app had that Swift lacked — swipe-to-delete rows,
/// long-press cash detail with day swipe, Daily Cash page,
/// Day Udhaar page, expanded Shop Brain modules, vendor
/// payment/order ledgers, license manager, copy summaries.
/// Money figures always show workings; writes go through the
/// same server-verified store paths as everywhere else.

// MARK: - Swipe to delete (Flutter SwipeToDelete)

struct SwipeDeleteRow<Content: View>: View {
    var label: String = "Delete"
    var enabled: Bool = true
    var onDelete: () -> Void
    @ViewBuilder var content: Content
    @State private var offset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 8) {
                Spacer()
                Image(systemName: "trash.fill")
                Text(label).font(.subheadline.bold())
            }
            .foregroundColor(.white)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.red.opacity(0.9))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .opacity(offset < -8 ? 1 : 0)
            content
                .offset(x: offset)
                .gesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            guard enabled else { return }
                            let dx = value.translation.width
                            if dx < 0, abs(dx) > abs(value.translation.height) {
                                offset = max(dx, -140)
                            }
                        }
                        .onEnded { value in
                            guard enabled else { offset = 0; return }
                            if value.translation.width < -72 {
                                UIImpactFeedbackGenerator(style: .medium)
                                    .impactOccurred()
                                onDelete()
                            }
                            withAnimation(.easeOut(duration: 0.18)) {
                                offset = 0
                            }
                        })
        }
        .accessibilityHint(enabled ? "Swipe left to delete" : "")
    }
}

// MARK: - Cash detail sheet (Flutter cash_detail_sheet)

struct CashDetailSheet: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var startDay: DayKey
    var online: Bool
    @State private var day: DayKey?

    private var currentDay: DayKey { day ?? startDay }
    private var row: DashboardHistoryRow? {
        store.dashboardRows.first { $0.day == currentDay }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(online ? "ONLINE DETAIL" : "OFFLINE CASH DETAIL")
                                .font(.caption.bold()).tracking(2)
                                .foregroundColor(Graphite.slate)
                            Text(Money.dayLabel(currentDay))
                                .font(.system(size: 24, weight: .heavy))
                                .foregroundColor(Graphite.ink)
                            Text("Swipe left or right to change day")
                                .font(.caption).foregroundColor(Graphite.slateDim)
                        }
                        Spacer()
                        Button("Close") { dismiss() }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                    }
                    HStack(spacing: 10) {
                        Button("Previous day") {
                            day = currentDay.adding(days: -1)
                        }.font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                        Spacer()
                        Button("Next day") {
                            day = currentDay.adding(days: 1)
                        }.font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                    }
                    if let row {
                        let s = row.summary, t = row.totals
                        detailCard(title: online ? "Online workings" : "Cash workings",
                                   lines: online ? [
                                    ("Opening online", s.openingOnline),
                                    ("Online in (today)", s.effectiveOnlineIn),
                                    ("Older wasool online", s.onlineKhataReceivedOlder),
                                    ("Online out", -t.accounting.onlineOut),
                                    ("Pool transfers", s.movementOnlineNet),
                                    ("Closing online", s.closingOnlineBalance),
                                   ] : [
                                    ("Opening cash", s.openingCash),
                                    ("Cash in (today)", s.effectiveCashIn),
                                    ("Older wasool to pile", s.khataReceivedOlder),
                                    ("Cash out (drawer)", -t.accounting.todayCashOut),
                                    ("Cash out (saved)", -t.accounting.savedCashOut),
                                    ("Pool transfers", s.movementCashNet),
                                    ("Drawer", s.drawer),
                                    ("Pile", s.pile),
                                    ("Closing cash", s.closingCashBalance),
                                   ])
                        Text("Total sale \(Money.rs(t.totalSale)) = \(t.breakdownLine { Money.fmt($0) })")
                            .font(.subheadline).foregroundColor(Graphite.slate)
                    } else {
                        Text("No figures for this day yet.")
                            .foregroundColor(Graphite.slate)
                            .padding(14).graphiteCard()
                    }
                    Color.clear.frame(height: 30)
                }.padding(16)
            }
        }
        .gesture(DragGesture(minimumDistance: 40)
            .onEnded { value in
                guard abs(value.translation.width)
                        > abs(value.translation.height) else { return }
                if value.translation.width < -40 {
                    day = currentDay.adding(days: 1)
                } else if value.translation.width > 40 {
                    day = currentDay.adding(days: -1)
                }
            })
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func detailCard(title: String,
                            lines: [(String, Double)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundColor(Graphite.ink)
            ForEach(lines, id: \.0) { line in
                HStack {
                    Text(line.0).foregroundColor(Graphite.slate)
                    Spacer()
                    Text(Money.rs(line.1)).foregroundColor(Graphite.ink)
                        .bold()
                }.font(.subheadline)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
}

// MARK: - Daily Cash page (Flutter daily_cash_screen)

struct DailyCashView: View {
    @EnvironmentObject var store: ShopStore
    @State private var day = DayKey.todayPKT()
    @State private var undoing: AdjustmentRow?

    private var row: DashboardHistoryRow? {
        store.dashboardRows.first { $0.day == day }
    }
    private var dayExpenses: [ExpenseRow] {
        store.expenses.filter { $0.day == day }
    }
    private var dayMovements: [MovementRow] {
        store.movements.filter { $0.day == day }
    }
    private var dayAdjustments: [AdjustmentRow] {
        store.adjustments.filter { $0.day == day }
    }
    private var daySales: [TransactionRow] {
        store.shownTransactions.filter { $0.day == day }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Daily Cash")
                    HStack(spacing: 10) {
                        Button("Previous day") { day = day.adding(days: -1) }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                        Spacer()
                        Text(Money.dayLabel(day)).font(.headline)
                            .foregroundColor(Graphite.ink)
                        Spacer()
                        Button("Next day") { day = day.adding(days: 1) }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                    }
                    DatePicker("Pick a date", selection: Binding(
                        get: { day.dateValue },
                        set: { day = DayKey.from($0) }),
                        displayedComponents: .date)
                        .foregroundColor(Graphite.platinum)
                    if let row {
                        let s = row.summary, t = row.totals
                        summaryCard(lines: [
                            ("Opening cash", s.openingCash),
                            ("Opening online", s.openingOnline),
                            ("Total sale", t.totalSale),
                            ("Cash in", s.effectiveCashIn),
                            ("Online in", s.effectiveOnlineIn),
                            ("Cash out (drawer)", -t.accounting.todayCashOut),
                            ("Cash out (saved)", -t.accounting.savedCashOut),
                            ("Online out", -t.accounting.onlineOut),
                            ("Drawer", s.drawer),
                            ("Pile", s.pile),
                            ("Closing cash", s.closingCashBalance),
                            ("Closing online", s.closingOnlineBalance),
                        ])
                        Button("Copy daily summary") {
                            UIPasteboard.general.string =
                                ParityText.dailySummary(day: day, row: row)
                            store.toast = "Daily summary copied."
                        }.font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                    } else {
                        Text("No figures for this day yet.")
                            .foregroundColor(Graphite.slate)
                            .padding(14).graphiteCard()
                    }
                    sectionTitle("Bills (\(daySales.count))")
                    ForEach(daySales.prefix(30)) { sale in
                        rowLine(sale.receipt.customerName ?? "Walk-in bill",
                                Money.rs(sale.receipt.total),
                                sale.receipt.paymentMethod)
                    }
                    sectionTitle("Kharcha (\(dayExpenses.count))")
                    ForEach(dayExpenses) { expense in
                        rowLine(expense.description,
                                Money.rs(expense.amount),
                                "\(expense.category) · \(expense.paymentMethod)")
                    }
                    sectionTitle("Pool transfers (\(dayMovements.count))")
                    ForEach(dayMovements) { movement in
                        rowLine(movement.kindLabel,
                                Money.rs(movement.amount), movement.note)
                    }
                    sectionTitle("Corrections (\(dayAdjustments.count))")
                    ForEach(dayAdjustments) { adjustment in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(adjustment.reason.isEmpty
                                     ? "Correction" : adjustment.reason)
                                    .font(.subheadline.bold())
                                    .foregroundColor(Graphite.ink)
                                Text(adjustment.bucketSaved
                                     ? "Yesterday's saved cash" : "Drawer")
                                    .font(.caption)
                                    .foregroundColor(Graphite.slate)
                            }
                            Spacer()
                            Text(Money.rs(adjustment.amount))
                                .foregroundColor(adjustment.amount >= 0
                                                 ? Graphite.success
                                                 : Graphite.danger).bold()
                            Button("Undo") { undoing = adjustment }
                                .font(.caption.bold())
                                .foregroundColor(Graphite.danger)
                        }
                        .padding(12).graphiteCard(radius: 12)
                    }
                    Color.clear.frame(height: 94)
                }.padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        .confirmationDialog("Undo this correction?",
                            isPresented: Binding(
                                get: { undoing != nil },
                                set: { if !$0 { undoing = nil } }),
                            titleVisibility: .visible) {
            Button("Undo correction", role: .destructive) {
                if let undoing {
                    Task { await store.deleteAdjustment(undoing) }
                }
                undoing = nil
            }
            Button("Cancel", role: .cancel) { undoing = nil }
        } message: {
            Text("The correction is removed and figures recompute. "
                 + "Nothing else is deleted.")
        }
    }

    private func summaryCard(lines: [(String, Double)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines, id: \.0) { line in
                HStack {
                    Text(line.0).foregroundColor(Graphite.slate)
                    Spacer()
                    Text(Money.rs(line.1)).foregroundColor(Graphite.ink)
                        .bold()
                }.font(.subheadline)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption.bold()).tracking(2)
            .foregroundColor(Graphite.slate)
    }
    private func rowLine(_ title: String, _ amount: String,
                         _ subtitle: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                    .foregroundColor(Graphite.ink).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption)
                        .foregroundColor(Graphite.slate).lineLimit(1)
                }
            }
            Spacer()
            Text(amount).foregroundColor(Graphite.ink).bold()
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard(radius: 12)
    }
}

// MARK: - Day Udhaar page (Flutter day_udhaar_screen)

struct DayUdhaarView: View {
    @EnvironmentObject var store: ShopStore
    @State private var day = DayKey.todayPKT()
    @State private var linking: TransactionRow?
    @State private var linkQuery = ""

    private var entries: [(person: KhataPerson, entry: KhataEntryRow)] {
        store.people.flatMap { person in
            person.entries
                .filter { DayKey.parse($0.timestamp) == day && !$0.isPayment }
                .map { (person: person, entry: $0) }
        }.sorted { $0.entry.timestamp > $1.entry.timestamp }
    }
    private var unlinkedBills: [TransactionRow] {
        store.shownTransactions.filter {
            $0.day == day
                && ($0.receipt.customerName ?? "").isEmpty
                && $0.receipt.paymentMethod.lowercased().contains("khata")
        }
    }
    private var total: Double { entries.reduce(0) { $0 + $1.entry.amount } }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    TopBar(title: "Day Udhaar")
                    HStack(spacing: 10) {
                        Button("Previous day") { day = day.adding(days: -1) }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                        Spacer()
                        Text(Money.dayLabel(day)).font(.headline)
                            .foregroundColor(Graphite.ink)
                        Spacer()
                        Button("Next day") { day = day.adding(days: 1) }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.platinum)
                    }
                    Text("Udhaar given: \(entries.map { Money.fmt($0.entry.amount) }.joined(separator: " + ")) = \(Money.rs(total))")
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.danger)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                    if entries.isEmpty {
                        Text("No udhaar given this day.")
                            .foregroundColor(Graphite.slate)
                            .padding(14).graphiteCard()
                    }
                    ForEach(entries, id: \.entry.key) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.person.name)
                                    .font(.subheadline.bold())
                                    .foregroundColor(Graphite.ink)
                                Text(item.entry.kindLabel
                                     + (item.entry.notes.isEmpty
                                        ? "" : " · \(item.entry.notes)"))
                                    .font(.caption)
                                    .foregroundColor(Graphite.slate)
                            }
                            Spacer()
                            Text(Money.rs(item.entry.amount))
                                .foregroundColor(Graphite.danger).bold()
                        }
                        .padding(12).graphiteCard(radius: 12)
                    }
                    if !unlinkedBills.isEmpty {
                        Text("UNLINKED KHATA BILLS").font(.caption.bold())
                            .tracking(2).foregroundColor(Graphite.slate)
                        ForEach(unlinkedBills) { bill in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Bill \(bill.saleId)")
                                        .font(.subheadline.bold())
                                        .foregroundColor(Graphite.ink)
                                    Text(Money.rs(bill.receipt.total))
                                        .font(.caption)
                                        .foregroundColor(Graphite.slate)
                                }
                                Spacer()
                                Button("Link customer") { linking = bill }
                                    .font(.caption.bold())
                                    .foregroundColor(Graphite.success)
                            }
                            .padding(12).graphiteCard(radius: 12)
                        }
                    }
                    Color.clear.frame(height: 94)
                }.padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        .sheet(item: $linking) { bill in
            VStack(alignment: .leading, spacing: 12) {
                Text("Link bill to customer").font(.headline)
                    .foregroundColor(Graphite.ink)
                Text("Bill \(bill.saleId) · \(Money.rs(bill.receipt.total)). "
                     + "Pick the person — never guessed.")
                    .font(.subheadline).foregroundColor(Graphite.slate)
                SearchField(placeholder: "Search khata name",
                            text: $linkQuery)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(store.people.filter {
                            linkQuery.isEmpty
                                || $0.name.lowercased()
                                    .contains(linkQuery.lowercased())
                        }) { person in
                            Button {
                                Task {
                                    await store.linkSaleToKhata(
                                        bill, person: person)
                                    linking = nil
                                }
                            } label: {
                                HStack {
                                    Text(person.name)
                                        .foregroundColor(Graphite.ink).bold()
                                    Spacer()
                                    Text(Money.rs(store.shownBalance(person)))
                                        .foregroundColor(Graphite.slate)
                                }
                                .padding(12).graphiteCard(radius: 12)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Button("Cancel") { linking = nil }
                    .foregroundColor(Graphite.danger).bold()
            }
            .padding(16).graphiteSheet()
        }
    }
}

// MARK: - Copy summaries

enum ParityText {
    static func dailySummary(day: DayKey,
                             row: DashboardHistoryRow) -> String {
        let s = row.summary, t = row.totals
        return """
        SS Mart — \(Money.dayLabel(day))
        Total sale: \(Money.rs(t.totalSale)) (\(t.breakdownLine { Money.fmt($0) }))
        Opening cash \(Money.fmt(s.openingCash)) + online \(Money.fmt(s.openingOnline)) = \(Money.fmt(s.openingCash + s.openingOnline))
        Cash in \(Money.fmt(s.effectiveCashIn)) · Online in \(Money.fmt(s.effectiveOnlineIn))
        Cash out drawer \(Money.fmt(t.accounting.todayCashOut)) · saved \(Money.fmt(t.accounting.savedCashOut)) · online \(Money.fmt(t.accounting.onlineOut))
        Drawer \(Money.fmt(s.drawer)) + Pile \(Money.fmt(s.pile)) = Closing cash \(Money.fmt(s.closingCashBalance))
        Closing online \(Money.fmt(s.closingOnlineBalance))
        """
    }
    static func closingSummary(_ closing: ClosingRow) -> String {
        "SS Mart closing \(closing.date): cash \(Money.fmt(closing.cashAmount)) "
            + "+ online \(Money.fmt(closing.onlineAmount)) = \(Money.fmt(closing.total))"
            + (closing.notes.isEmpty ? "" : " · \(closing.notes)")
    }
    static func vendorStatement(_ account: VendorAccount,
                                billed: Double, paid: Double,
                                due: Double) -> String {
        var lines = ["SS Mart — \(account.name) account",
                     "Billed \(Money.fmt(billed)) − Paid \(Money.fmt(paid)) = Due \(Money.fmt(due))"]
        for bill in account.bills {
            lines.append("Bill \(Money.stampLabel(bill.timestamp)): \(Money.rs(bill.amount))"
                         + (bill.notes.isEmpty ? "" : " · \(bill.notes)"))
        }
        for payment in account.payments {
            lines.append("Payment \(Money.stampLabel(payment.timestamp)): \(Money.rs(payment.amount))"
                         + (payment.method.isEmpty ? "" : " · \(payment.method)"))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - DayKey date bridge

extension DayKey {
    var dateValue: Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        return cal.date(from: DateComponents(
            year: year, month: month, day: day, hour: 12)) ?? Date()
    }
    static func from(_ date: Date) -> DayKey {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return DayKey(c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }
}

enum ParityLinks {
    static func call(_ phone: String) {
        let digits = phone.filter { $0.isNumber || $0 == "+" }
        if let url = URL(string: "tel://\(digits)") {
            UIApplication.shared.open(url)
        }
    }
    static func email(_ address: String, subject: String,
                      body: String) {
        let encoded = body.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? ""
        let subjectEncoded = subject.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let url = URL(
            string: "mailto:\(address)?subject=\(subjectEncoded)&body=\(encoded)") {
            UIApplication.shared.open(url)
        }
    }
}
