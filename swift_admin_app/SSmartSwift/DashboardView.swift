import SwiftUI

/// Dashboard: real unified TOTAL SALE hero + 4 PERFORMANCE tiles
/// + closing statement + Total Sale history, from the same RTDB
/// nodes and day engine as Flutter. Phase 3: figures include
/// Pending khata/vendor rows (marked, never called saved).
struct DashboardView: View {
    @EnvironmentObject var store: ShopStore
    @Binding var tab: String
    /// Separate pages: "home" is dashboard only; History and
    /// Shop Brain each live on their own page, never stacked
    /// under Home.
    var page: String = "home"
    var signedInEmail: String?
    var onSignOut: () -> Void
    @State private var selectedDay = DayKey.todayPKT()
    @State private var detailRow: DashboardHistoryRow?
    @AppStorage("dash_show_brain") private var showBrain = true
    @AppStorage("dash_show_history") private var showHistory = true
    @AppStorage("dash_show_quick") private var showQuick = true
    @AppStorage("dash_show_statement") private var showStatement = true
    @AppStorage("dash_order") private var orderRaw = "hero,tiles,statement,quick"
    @AppStorage("text_size") private var textSize = "normal"

    // Snapshot only — computed once in ShopStore off-main.
    private var row: DashboardHistoryRow? {
        store.dashboardRows.first { $0.day == selectedDay }
            ?? store.dashboardRows.first
    }
    private var summary: DaySummary? { row?.summary }
    private var totals: DashboardTotals? { row?.totals }
    private var yesterdaySale: Double {
        store.dashboardRows.first {
            $0.day == selectedDay.adding(days: -1)
        }?.totals.totalSale ?? 0
    }
    private var history: [DashboardHistoryRow] { store.dashboardRows }
    private var isToday: Bool { selectedDay == DayKey.todayPKT() }
    private var model: DashboardShim {
        DashboardShim(loading: store.loading || !store.dashboardReady,
                      failedNodes: store.failedNodes,
                      selectedDay: row?.day ?? selectedDay,
                      totals: totals, summary: summary,
                      yesterdaySale: yesterdaySale,
                      history: history, isToday: isToday)
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    header
                    accountRow
                    if page == "history" {
                        pageHeader("Sale history",
                                   "Tap any day to open that day's full detail.")
                    } else if page == "brain" {
                        pageHeader("Shop Brain",
                                   "Today's brief, dues and low stock — with workings.")
                    } else {
                        vendorAlert
                        greeting
                        dashboardTaps
                    }
                    if !store.failedNodes.isEmpty {
                        Text("Could not load: \(store.failedNodes.joined(separator: ", ")). Figures may be incomplete — pull to retry.")
                            .foregroundColor(Graphite.danger)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    if !store.pending.isEmpty {
                        Button { tab = "khata" } label: {
                            HStack(spacing: 8) {
                                PendingChip(text: "\(store.pending.count) Pending")
                                Text("Counted in these figures, not saved yet. Tap to review.")
                                    .font(.subheadline).foregroundColor(Graphite.ink)
                                Spacer()
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                        }
                        .buttonStyle(.plain)
                    }
                    if !store.dashboardReady {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Loading shop figures…").font(.headline)
                                .foregroundColor(Graphite.ink)
                            Text("Reading sales, khata, closing and cash from the shop account. Rs. 0 is not shown as a figure until the real numbers arrive.")
                                .foregroundColor(Graphite.slate)
                            ProgressView().tint(Graphite.success)
                            Button("Retry loading") {
                                Task { await store.load() }
                            }.foregroundColor(Graphite.success).bold()
                        }
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                    } else if page == "history" {
                        historySection
                    } else if page == "brain" {
                        brainCards
                    } else {
                        // Home = dashboard only. Old saved orders may
                        // still name brain/history; they are ignored
                        // here because those are separate pages now.
                        ForEach(homeOrder, id: \.self) { section in
                            switch section {
                            case "hero": hero
                            case "tiles": performanceTiles
                            case "quick": if showQuick { quickWork }
                            case "statement": if showStatement { statement }
                            default: EmptyView()
                            }
                        }
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await store.load(force: true) }
        }
        .sheet(item: $detailRow) { entry in
            SaleDayDetailView(entry: entry)
                .environmentObject(store).graphiteSheet()
        }
    }

    private var homeOrder: [String] {
        let known = ["hero", "tiles", "statement", "quick"]
        var seen: [String] = []
        for key in orderRaw.split(separator: ",").map(String.init)
        where known.contains(key) && !seen.contains(key) {
            seen.append(key)
        }
        for key in known where !seen.contains(key) { seen.append(key) }
        return seen
    }

    private func pageHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { tab = "home" } label: {
                HStack(spacing: 6) {
                    Image(systemName: "house.fill")
                    Text("Back to Home")
                }
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.success)
            }.buttonStyle(.plain)
            Text(title).font(.system(size: 26, weight: .heavy))
                .foregroundColor(Graphite.ink)
            Text(subtitle).font(Graphite.body(13))
                .foregroundColor(Graphite.slate)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("SS").font(.system(size: 15, weight: .heavy))
                .foregroundColor(.black).frame(width: 38, height: 38)
                .background(LinearGradient(colors: [.white, Graphite.platinum],
                                           startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Button { tab = "settings" } label: {
                HStack(spacing: 4) {
                    Text("SS MART").font(.system(size: 17, weight: .heavy))
                        .foregroundColor(Graphite.ink)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Graphite.slate)
                }
            }.buttonStyle(.plain).accessibilityLabel("SS MART settings")
            Spacer()
            Circle().fill(model.loading ? Graphite.slate : Graphite.success)
                .frame(width: 7, height: 7)
            Text(model.loading ? "Loading" : "Online")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Graphite.slate)
            Text(store.failedNodes.isEmpty ? "Live" : "Failed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(store.failedNodes.isEmpty
                                 ? Graphite.slate : Graphite.danger)
            Button { tab = "settings" } label: {
                Label("Settings", systemImage: "gearshape.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Graphite.platinum)
            }.buttonStyle(.plain).accessibilityLabel("Settings")
        }
    }

    /// Signed-in account at the top (never a footer).
    private var accountRow: some View {
        Button { tab = "settings" } label: {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.fill")
                    .foregroundColor(Graphite.platinum)
                Text(signedInEmail.map { "Signed in as \($0)" }
                     ?? "Read-only — not signed in")
                    .font(Graphite.body(12).bold())
                    .foregroundColor(Graphite.platinum)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                Text("Account ›").font(Graphite.body(12).bold())
                    .foregroundColor(Graphite.slate)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard(radius: 14)
        }.buttonStyle(.plain).accessibilityLabel("Account")
    }

    /// History / Shop Brain / Settings live here as labelled
    /// dashboard taps — never in the bottom pill, which is
    /// exactly Bill / Entry / Khata / Kharcha / Vendor.
    private var dashboardTaps: some View {
        HStack(spacing: 8) {
            dashboardTap("clock.arrow.circlepath", "History") {
                tab = "history"
            }
            dashboardTap("brain.head.profile", "Shop Brain") {
                tab = "brain"
            }
            dashboardTap("gearshape.fill", "Settings") {
                tab = "settings"
            }
        }
    }
    private func dashboardTap(_ icon: String, _ label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Graphite.platinum)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.06))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(
                    Graphite.platinum.opacity(0.22), lineWidth: 1))
        }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private var oldestVendorDue: (VendorAccount, Int)? {
        let today = DayKey.todayPKT()
        return store.vendors.compactMap { account -> (VendorAccount, Int)? in
            guard store.shownDue(account) > 0,
                  let oldest = account.bills.compactMap(\.day).min()
            else { return nil }
            let age = today.daysSince(oldest)
            return age > 30 ? (account, age) : nil
        }.max { $0.1 < $1.1 }
    }
    @ViewBuilder private var vendorAlert: some View {
        if let (account, age) = oldestVendorDue {
            Button { tab = "vendor" } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Graphite.redBright)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("You still owe \(account.name) \(Money.rs(store.shownDue(account))) — \(age) days old")
                            .font(Graphite.bodyStrong()).foregroundColor(Graphite.ink)
                            .multilineTextAlignment(.leading)
                        Text("\(account.name) is still owed \(Money.rs(store.shownDue(account))) on a bill from \(age) days old. That is over a month — pay before it gets older.")
                            .font(Graphite.body(12)).foregroundColor(Graphite.slate)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Text("Check it ›").font(Graphite.body(12).bold())
                        .foregroundColor(Graphite.platinum)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(Graphite.redAccent.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(Graphite.redAccent.opacity(0.45), lineWidth: 1))
            }.buttonStyle(.plain)
        }
    }
    private var greeting: some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let word = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(word), Saim").font(.system(size: 17, weight: .heavy))
                .foregroundColor(Graphite.ink)
            Text("Here's your store today · \(shortDay(model.selectedDay))")
                .font(Graphite.body(12)).foregroundColor(Graphite.slate)
        }
    }
    private func shortDay(_ day: DayKey) -> String {
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        return "\(days[day.weekday]) , \(day.day) \(months[max(0,min(11,day.month-1))])"
            .replacingOccurrences(of: " ,", with: ",")
    }

    private var hero: some View {
        let totals = model.totals
        let sale = totals?.totalSale ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.fill").font(.system(size: 10))
                Text("TOTAL SALE").font(Graphite.eyebrow()).tracking(3.2)
            }
            .foregroundColor(Graphite.slate)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(0.06)).clipShape(Capsule())
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Rs.").font(.system(size: 13, weight: .bold)).tracking(2).foregroundColor(Graphite.slate)
                Text(format(sale))
                    .font(.system(size: textSize == "big" ? 58 : 48, weight: .heavy)).tracking(-1)
                    .foregroundColor(.white)
            }
            Text(totals?.breakdownLine(format)
                 ?? "Bills 0 + Unbilled cash 0 + Unbilled online 0")
                .font(Graphite.body()).foregroundColor(Graphite.ink)
            Text(totals?.ofWhichUdhaarLine(format)
                 ?? "of which Udhaar 0 on credit")
                .font(Graphite.body()).foregroundColor(Graphite.slate)
            if sale == 0 {
                Text("No sales yet today · Rs. \(format(model.yesterdaySale)) yesterday")
                    .font(Graphite.body()).foregroundColor(Graphite.slate)
            }
            if let totals {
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
            Sparkline(values: model.history.reversed().map(\.totals.totalSale))
                .frame(height: 28).padding(.top, 4)
            Button { tab = "history" } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("Sale history").bold()
                    Spacer()
                    Text("Open history page ›").bold()
                }
                .font(Graphite.body(12))
                .foregroundColor(Graphite.platinum)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
            .accessibilityLabel("Sale history — open history page")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard(radius: Graphite.heroRadius,
                      border: Graphite.platinum.opacity(0.13))
    }

    private var performanceTiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(label: "Performance",
                          trailing: "\(model.totals?.billCount ?? 0) bills")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                tile("TOTAL ONLINE", "wifi", "Rs. \(format(model.totals?.totalOnline ?? 0))")
                tile("TOTAL OFFLINE", "banknote", "Rs. \(format(model.totals?.totalOffline ?? 0))")
                tile("TOTAL EXPENSES", "dollarsign.circle", "Rs. \(format(model.totals?.expensesTotal ?? 0))")
                tile("VENDOR", "cube.box", "Rs. \(format(model.totals?.vendorPaymentsTotal ?? 0))")
            }
        }
    }

    private func tile(_ label: String, _ icon: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundColor(Graphite.platinum)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(label).font(Graphite.eyebrow(9)).tracking(2.2)
                .foregroundColor(Graphite.slate).lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value).font(.system(size: 20, weight: .heavy))
                .foregroundColor(Graphite.ink).lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    /// Daily closing statement for the selected day: opening, the
    /// day's in/out, drawer + pile as two numbers, closing balances.
    private var statement: some View {
        statementCard(entry: row, includeAsk: true)
    }

    private func statementCard(entry: DashboardHistoryRow?,
                               includeAsk: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("DAILY STATEMENT").font(Graphite.eyebrow()).tracking(2.8)
                .foregroundColor(Graphite.slate)
            HStack {
                Text("Daily Statement").font(.system(size: 20, weight: .heavy))
                    .foregroundColor(Graphite.ink)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(Graphite.success).frame(width: 7, height: 7)
                    Text("Synced").font(Graphite.body(12).bold())
                        .foregroundColor(Graphite.success)
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(Capsule().stroke(Graphite.success.opacity(0.5), lineWidth: 1))
            }
            Text("\(shortDay(entry?.day ?? model.selectedDay)) \((entry?.day ?? model.selectedDay).year) · Opening \(Money.rs((entry?.summary.openingCash ?? 0) + (entry?.summary.pile ?? 0)))")
                .font(Graphite.body(12)).foregroundColor(Graphite.slate)
            if includeAsk {
            Button { tab = "entry" } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").foregroundColor(Graphite.success)
                    Text("Tell me what happened — I'll handle it")
                        .font(Graphite.body()).foregroundColor(Graphite.platinum)
                    Spacer()
                    Text("AI").font(.system(size: 10, weight: .heavy))
                        .foregroundColor(Graphite.success)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Graphite.success.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }.padding(12).graphiteCard(radius: 14)
            }.buttonStyle(.plain)
            }
            Text("SUMMARY").font(Graphite.eyebrow()).tracking(2.8)
                .foregroundColor(Graphite.slate).padding(.top, 4)
            if let s = entry?.summary, let t = entry?.totals {
                row("Total sale", t.totalSale, bold: true)
                row("Cash in", s.effectiveCashIn)
                row("Cash out", -t.accounting.todayCashOut)
                row("Closing cash", s.hasClosingRecord ? s.closingCashBalance : 0, bold: true)
                Divider().background(Color.white.opacity(0.10))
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
                    Text("No closing record for this day yet — unbilled is 0 until the count is entered (Kharcha tab → Closing).")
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
                Text(store.loading ? "Loading…" : "No days with sales or a closing in the last 30 days.")
                    .foregroundColor(Graphite.slate)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(model.history) { entry in
                Button {
                    detailRow = entry
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(dayLabel(entry.day))
                                .foregroundColor(Graphite.ink).bold()
                            if entry.day == DayKey.todayPKT() {
                                Text("· today").foregroundColor(Graphite.success)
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
                        Text("Open day detail ›")
                            .font(.caption.bold()).foregroundColor(Graphite.platinum)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
                .buttonStyle(.plain)
            }
        }
    }


    /// Local brain cards with workings (labels + arithmetic shown).
    private var brainCards: some View {
        let debtors = store.people.filter { store.shownBalance($0) > 0 }
            .sorted { store.shownBalance($0) > store.shownBalance($1) }
        let dueVendors = store.vendors.filter { store.shownDue($0) > 0 }
            .sorted { store.shownDue($0) > store.shownDue($1) }
        let lowStock = store.products.filter { $0.stock <= 5 }
            .sorted { $0.stock < $1.stock }
        let totalKhata = debtors.reduce(0) { $0 + store.shownBalance($1) }
        let totalVendorDue = dueVendors.reduce(0) { $0 + store.shownDue($1) }
        return VStack(alignment: .leading, spacing: 10) {
            Text("SHOP BRAIN — TODAY ONLY").font(.caption.bold()).tracking(2)
                .foregroundColor(Graphite.slate)
            brainCard("Morning brief",
                      "Sale Rs. \(format(model.totals?.totalSale ?? 0)) · Closing cash Rs. \(format(model.summary?.closingCashBalance ?? 0)) · Online Rs. \(format(model.summary?.closingOnlineBalance ?? 0))")
            brainCard("Khata due — workings",
                      debtors.isEmpty ? "No khata due."
                      : debtors.prefix(3).map { "\($0.name) Rs. \(format(store.shownBalance($0)))" }.joined(separator: " + ")
                        + " · Total due Rs. \(format(totalKhata)) from \(debtors.count) people")
            brainCard("Vendor due — workings",
                      dueVendors.isEmpty ? "No vendor due."
                      : dueVendors.prefix(3).map { "\($0.name) Rs. \(format(store.shownDue($0)))" }.joined(separator: " + ")
                        + " · Total due Rs. \(format(totalVendorDue))")
            brainCard("Low stock / smart order",
                      lowStock.isEmpty ? "No item at 5 or below."
                      : lowStock.prefix(5).map { "\($0.name): \(format(Double($0.stock))) left" }.joined(separator: " · "))
            brainCard("Self-check",
                      store.failedNodes.isEmpty
                      ? "All shop sections loaded. Figures above are from the server snapshot."
                      : "Missing: \(store.failedNodes.joined(separator: ", ")). Tap Retry loading above.")
        }
    }
    private func brainCard(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.bold()).foregroundColor(Graphite.ink)
            Text(body).font(.subheadline).foregroundColor(Graphite.slate)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private var quickWork: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick work").font(.headline).foregroundColor(Graphite.ink)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                quickButton("book.fill", "Khata", "Udhaar · wasool") { tab = "khata" }
                quickButton("cube.box.fill", "Vendor", "Bill · payment") { tab = "vendor" }
                quickButton("doc.on.clipboard", "Entry", "Batch paste · photo") {
                    tab = "entry"
                }
                if showHistory {
                    quickButton("clock.arrow.circlepath", "History",
                                "Sale days · day detail") { tab = "history" }
                }
                if showBrain {
                    quickButton("brain.head.profile", "Shop Brain",
                                "Brief · dues · stock") { tab = "brain" }
                }
                quickButton("cart.fill", "New Bill", "Catalog · checkout") {
                    tab = "bill"
                }
                quickButton("dollarsign.circle.fill", "Kharcha",
                            "Expenses · closing") {
                    tab = "kharcha"
                }
                quickButton("gearshape.fill", "Settings",
                            "Layout · designs · backup") {
                    tab = "settings"
                }
            }
        }
    }

    private func quickButton(_ icon: String, _ title: String,
                             _ subtitle: String,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Graphite.platinum)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.bold())
                        .foregroundColor(Graphite.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(subtitle).font(.caption)
                        .foregroundColor(Graphite.slate)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 86, maxHeight: 86,
                   alignment: .leading)
            .graphiteCard()
        }
        .buttonStyle(.plain)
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

/// One day's full detail, opened by tapping a History day.
/// Only that day: sale workings + daily statement.
struct SaleDayDetailView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var entry: DashboardHistoryRow
    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Day detail").font(.caption.bold())
                                .tracking(2).foregroundColor(Graphite.slate)
                            Text(dayTitle).font(.system(size: 26, weight: .heavy))
                                .foregroundColor(Graphite.ink)
                        }
                        Spacer()
                        Button("Close") { dismiss() }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("TOTAL SALE").font(Graphite.eyebrow()).tracking(3)
                            .foregroundColor(Graphite.slate)
                        Text("Rs. \(Money.fmt(entry.totals.totalSale))")
                            .font(.system(size: 40, weight: .heavy))
                            .foregroundColor(.white)
                        Text(entry.totals.breakdownLine { Money.fmt($0) })
                            .foregroundColor(Graphite.ink)
                        Text(entry.totals.ofWhichUdhaarLine { Money.fmt($0) })
                            .foregroundColor(Graphite.slate)
                        Text(entry.totals.inflowLine { Money.fmt($0) })
                            .font(.subheadline).foregroundColor(Graphite.slate)
                        Text(entry.totals.outflowLine { Money.fmt($0) })
                            .font(.subheadline).foregroundColor(Graphite.slate)
                        Text("\(entry.totals.billCount) bills this day")
                            .font(.subheadline).foregroundColor(Graphite.slate)
                    }
                    .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard(radius: Graphite.heroRadius,
                                  border: Graphite.platinum.opacity(0.13))
                    statementOnly
                    Color.clear.frame(height: 30)
                }.padding(16)
            }
        }
    }
    private var dayTitle: String {
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        let d = entry.day
        return "\(d.day) \(months[max(0, min(11, d.month - 1))]) \(d.year)"
    }
    private var statementOnly: some View {
        let s = entry.summary, t = entry.totals
        return VStack(alignment: .leading, spacing: 8) {
            Text("DAILY STATEMENT").font(Graphite.eyebrow()).tracking(2.8)
                .foregroundColor(Graphite.slate)
            detailRow("Total sale", t.totalSale, bold: true)
            detailRow("Cash in", s.effectiveCashIn)
            detailRow("Online in", s.effectiveOnlineIn)
            detailRow("Cash out (today's drawer)", -t.accounting.todayCashOut)
            if t.accounting.savedCashOut > 0 {
                detailRow("Cash out (saved / prev. day)", -t.accounting.savedCashOut)
            }
            if t.accounting.onlineOut > 0 {
                detailRow("Online out", -t.accounting.onlineOut)
            }
            if s.khataReceivedOlder > 0 {
                detailRow("Older wasool → pile", s.khataReceivedOlder)
            }
            if s.onlineKhataReceivedOlder > 0 {
                detailRow("Older wasool online → pool", s.onlineKhataReceivedOlder)
            }
            if s.hasClosingRecord {
                detailRow("Counted drawer take", s.closingCashTake)
                detailRow("Typed online take", s.closingOnlineTake)
            } else {
                Text("No closing record for this day.")
                    .font(.subheadline).foregroundColor(Graphite.slate)
            }
            Divider().background(Color.white.opacity(0.12))
            Text("Drawer \(Money.fmt(s.drawer)) + Pile \(Money.fmt(s.pile)) = \(Money.fmt(s.closingCashBalance))")
                .foregroundColor(Graphite.ink).bold()
            detailRow("Closing cash", s.closingCashBalance, bold: true)
            detailRow("Closing online", s.closingOnlineBalance, bold: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }
    private func detailRow(_ label: String, _ value: Double,
                           bold: Bool = false) -> some View {
        HStack {
            Text(label).foregroundColor(bold ? Graphite.ink : Graphite.slate)
                .fontWeight(bold ? .bold : .regular)
            Spacer()
            Text("Rs. \(Money.fmt(value))").foregroundColor(Graphite.ink)
                .fontWeight(bold ? .bold : .regular)
        }.font(.subheadline)
    }
}

/// Value snapshot so dashboard sections read one consistent state.
struct DashboardShim {
    var loading: Bool
    var failedNodes: [String]
    var selectedDay: DayKey
    var totals: DashboardTotals?
    var summary: DaySummary?
    var yesterdaySale: Double
    var history: [DashboardHistoryRow]
    var isToday: Bool
}
