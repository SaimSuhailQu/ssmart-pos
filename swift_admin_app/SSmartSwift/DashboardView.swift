import SwiftUI

/// Phase 2 dashboard: real unified TOTAL SALE hero + 4 PERFORMANCE
/// tiles + closing statement + Total Sale history, from the same
/// RTDB nodes and the same day engine as Flutter. Read-only.
@MainActor
final class DashboardModel: ObservableObject {
    @Published var loading = true
    @Published var failedNodes: [String] = []
    @Published var selectedDay = DayKey.todayPKT()
    @Published var totals: DashboardTotals?
    @Published var summary: DaySummary?
    @Published var yesterdaySale: Double = 0
    @Published var history: [(day: DayKey, totals: DashboardTotals, summary: DaySummary)] = []
    @Published var loadedAt: Date?
    private var inputs = ShopInputs()

    var isToday: Bool { selectedDay == DayKey.todayPKT() }

    func load() async {
        loading = true
        defer { loading = false }
        let result = await BackendClient.shared.loadShopInputs()
        inputs = result.inputs
        failedNodes = result.failedNodes
        loadedAt = Date()
        recompute()
    }

    func select(_ day: DayKey) {
        selectedDay = day
        recompute()
    }

    private func recompute() {
        let s = DayEngine.summarize(day: selectedDay, inputs: inputs)
        summary = s
        totals = DayEngine.dashboardTotals(
            day: selectedDay, inputs: inputs,
            openingCash: s.openingCash, openingOnline: s.openingOnline)
        let yesterday = selectedDay.adding(days: -1)
        let ys = DayEngine.summarize(day: yesterday, inputs: inputs)
        yesterdaySale = DayEngine.dashboardTotals(
            day: yesterday, inputs: inputs,
            openingCash: ys.openingCash, openingOnline: ys.openingOnline).totalSale
        history = DayEngine.history(today: DayKey.todayPKT(), inputs: inputs)
    }
}

struct DashboardView: View {
    @StateObject private var model = DashboardModel()
    var signedInEmail: String?
    var onSignOut: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if !model.failedNodes.isEmpty {
                        Text("Could not load: \(model.failedNodes.joined(separator: ", ")). Figures may be incomplete — pull to retry.")
                            .foregroundColor(Graphite.danger)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    if !model.isToday {
                        HStack {
                            Text("Showing \(dayLabel(model.selectedDay))")
                                .foregroundColor(Graphite.platinum).bold()
                            Spacer()
                            Button("Back to today") {
                                model.select(DayKey.todayPKT())
                            }
                            .foregroundColor(Graphite.success)
                        }
                        .padding(12)
                        .graphiteCard()
                    }
                    hero
                    performanceTiles
                    statement
                    historySection
                    quickWork
                    Text(footerText)
                        .font(.footnote)
                        .foregroundColor(Graphite.slate)
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await model.load() }
            dock
        }
        .task {
            await model.load()
            // Live-ish: re-read the nodes every 45s while visible.
            // (RTDB listeners land with the Firebase SDK phase; REST
            // polling is the honest Phase 2 equivalent.)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                if Task.isCancelled { break }
                await model.load()
            }
        }
    }

    private var footerText: String {
        let who = signedInEmail.map { "Signed in as \($0)." }
            ?? "Read-only preview (not signed in)."
        return "Swift preview Phase 2 · v0.2.0 — unified day engine, read-only. "
            + who + " Khata/vendor writing and billing land in Phases 3–4. "
            + "Flutter app stays the live shop app."
    }

    private var header: some View {
        HStack {
            Text("SS")
                .font(.headline.bold())
                .foregroundColor(.black)
                .frame(width: 40, height: 40)
                .background(Graphite.platinum)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text("SS MART")
                .font(.title3.bold())
                .foregroundColor(Graphite.ink)
            Spacer()
            Circle().fill(model.loading ? Graphite.slate : Graphite.success)
                .frame(width: 8, height: 8)
            Text(model.loading ? "Loading" : "Live")
                .font(.subheadline)
                .foregroundColor(Graphite.slate)
            if signedInEmail != nil {
                Button("Sign out") { onSignOut() }
                    .font(.subheadline)
                    .foregroundColor(Graphite.platinum)
            }
        }
    }

    private var hero: some View {
        let totals = model.totals
        let sale = totals?.totalSale ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Text("TOTAL SALE")
                .font(.caption.bold())
                .tracking(2)
                .foregroundColor(Graphite.slate)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Rs.").foregroundColor(Graphite.slate)
                Text(format(sale))
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .foregroundColor(sale > 0 ? Graphite.success : Graphite.platinum)
            }
            if let totals {
                Text(totals.breakdownLine(format))
                    .foregroundColor(Graphite.ink)
                Text(totals.ofWhichUdhaarLine(format))
                    .foregroundColor(Graphite.slate)
                Text(totals.inflowLine(format))
                    .font(.subheadline).foregroundColor(Graphite.slate)
                Text(totals.outflowLine(format))
                    .font(.subheadline).foregroundColor(Graphite.slate)
                let transfers = totals.transfersLine(format)
                if !transfers.isEmpty {
                    Text(transfers).font(.subheadline).foregroundColor(Graphite.slate)
                }
            }
            if model.yesterdaySale > 0 {
                let pct = (sale - model.yesterdaySale) / model.yesterdaySale * 100
                Text("\(pct >= 0 ? "▲" : "▼") \(String(format: "%.1f", abs(pct)))% vs yesterday")
                    .font(.subheadline.bold())
                    .foregroundColor(pct >= 0 ? Graphite.success : Graphite.danger)
            }
            if let totals {
                HStack {
                    Text("\(totals.billCount) bills").foregroundColor(Graphite.slate)
                    Spacer()
                    if totals.billCount > 0 {
                        Text("avg bill Rs. \(format(sale / Double(totals.billCount)))")
                            .foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Text(dayLabel(model.selectedDay)).foregroundColor(Graphite.slate)
                }
                .font(.subheadline)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private var performanceTiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PERFORMANCE")
                .font(.caption.bold()).tracking(2)
                .foregroundColor(Graphite.slate)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                tile("TOTAL ONLINE", "Rs. \(format(model.totals?.totalOnline ?? 0))")
                tile("TOTAL OFFLINE", "Rs. \(format(model.totals?.totalOffline ?? 0))")
                tile("TOTAL EXPENSES", "Rs. \(format(model.totals?.expensesTotal ?? 0))")
                tile("VENDOR", "Rs. \(format(model.totals?.vendorPaymentsTotal ?? 0))")
            }
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text(value).font(.title3.bold()).foregroundColor(Graphite.ink)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    /// Daily closing statement for the selected day: opening, the
    /// day's in/out, drawer + pile as two numbers, closing balances.
    private var statement: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DAILY STATEMENT · \(dayLabel(model.selectedDay))")
                .font(.caption.bold()).tracking(2)
                .foregroundColor(Graphite.slate)
            if let s = model.summary, let t = model.totals {
                row("Opening cash", s.openingCash)
                row("Opening online", s.openingOnline)
                row("Cash in (today)", s.effectiveCashIn)
                row("Online in (today)", s.effectiveOnlineIn)
                if s.khataReceivedOlder > 0 {
                    row("Older wasool → pile", s.khataReceivedOlder)
                }
                if s.onlineKhataReceivedOlder > 0 {
                    row("Older wasool online → pool", s.onlineKhataReceivedOlder)
                }
                row("Cash out (today's drawer)", -t.accounting.todayCashOut)
                if t.accounting.savedCashOut > 0 {
                    row("Cash out (saved / prev. day)", -t.accounting.savedCashOut)
                }
                if t.accounting.onlineOut > 0 {
                    row("Online out", -t.accounting.onlineOut)
                }
                if s.movementCashNet != 0 {
                    row("Pool transfers (cash)", s.movementCashNet)
                }
                if s.movementOnlineNet != 0 {
                    row("Pool transfers (online)", s.movementOnlineNet)
                }
                let corrections = s.adjustmentsIn - s.adjustmentsOut
                    + s.savedAdjustmentsIn - s.savedAdjustmentsOut
                if corrections != 0 {
                    row("Drawer corrections", corrections)
                }
                if s.hasClosingRecord {
                    row("Counted drawer take", s.closingCashTake)
                    row("Typed online take", s.closingOnlineTake)
                } else {
                    Text("No closing record for this day yet — unbilled is 0 until the count is entered in the Flutter app.")
                        .font(.subheadline).foregroundColor(Graphite.slate)
                }
                if s.cashShortage > 0 {
                    row("Cash shortage", -s.cashShortage, danger: true)
                }
                if s.onlineShortage > 0 {
                    row("Online shortage", -s.onlineShortage, danger: true)
                }
                Divider().background(Color.white.opacity(0.12))
                Text("Drawer \(format(s.drawer)) + Pile \(format(s.pile)) = \(format(s.closingCashBalance))")
                    .foregroundColor(Graphite.ink).bold()
                row("Closing cash", s.closingCashBalance, bold: true)
                row("Closing online", s.closingOnlineBalance, bold: true)
            } else {
                Text("Loading…").foregroundColor(Graphite.slate)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func row(_ label: String, _ value: Double,
                     bold: Bool = false, danger: Bool = false) -> some View {
        HStack {
            Text(label).foregroundColor(bold ? Graphite.ink : Graphite.slate)
                .fontWeight(bold ? .bold : .regular)
            Spacer()
            Text("Rs. \(format(value))")
                .foregroundColor(danger ? Graphite.danger : Graphite.ink)
                .fontWeight(bold ? .bold : .regular)
        }
        .font(.subheadline)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TOTAL SALE HISTORY")
                .font(.caption.bold()).tracking(2)
                .foregroundColor(Graphite.slate)
            if model.history.isEmpty {
                Text(model.loading ? "Loading…" : "No days with sales or a closing in the last 30 days.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(model.history, id: \.day.description) { entry in
                Button {
                    model.select(entry.day)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(dayLabel(entry.day))
                                .foregroundColor(Graphite.ink).bold()
                            if entry.day == model.selectedDay {
                                Text("· showing").foregroundColor(Graphite.success)
                                    .font(.caption.bold())
                            }
                            Spacer()
                            Text("Rs. \(format(entry.totals.totalSale))")
                                .foregroundColor(Graphite.success).bold()
                        }
                        Text(entry.totals.breakdownLine(format))
                            .font(.caption).foregroundColor(Graphite.slate)
                        Text("Closing cash \(format(entry.summary.closingCashBalance)) · online \(format(entry.summary.closingOnlineBalance)) · Drawer \(format(entry.summary.drawer)) + Pile \(format(entry.summary.pile))")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var quickWork: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick work").font(.headline).foregroundColor(Graphite.ink)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                quickButton("cart.fill", "New Bill", "Phase 4")
                quickButton("book.fill", "Khata", "Phase 3")
                quickButton("dollarsign.circle.fill", "Kharcha", "Phase 4")
                quickButton("cube.box.fill", "Vendor", "Phase 3")
            }
        }
    }

    private func quickButton(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(Graphite.success)
            VStack(alignment: .leading) {
                Text(title).font(.subheadline.bold()).foregroundColor(Graphite.ink)
                Text(subtitle).font(.caption).foregroundColor(Graphite.slate)
            }
            Spacer()
        }
        .padding(14)
        .graphiteCard()
    }

    /// Floating labelled pill — same five plain words as Flutter.
    private var dock: some View {
        HStack {
            dockItem("cart.fill", "Bill")
            dockItem("bolt.fill", "Entry")
            dockItem("book.fill", "Khata")
            dockItem("dollarsign.circle.fill", "Kharcha")
            dockItem("cube.box.fill", "Vendor")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Graphite.cardStart.opacity(Graphite.floatingAlpha))
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func dockItem(_ icon: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 18))
            Text(label).font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(Graphite.platinum)
        .frame(maxWidth: .infinity)
        .frame(height: 48)
    }

    private func dayLabel(_ day: DayKey) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let name = (1...12).contains(day.month) ? months[day.month - 1] : "?"
        return "\(day.day) \(name) \(day.year)"
    }

    private func format(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: value.rounded())) ?? "0"
    }
}
