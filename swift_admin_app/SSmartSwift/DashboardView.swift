import SwiftUI
import UIKit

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
    @State private var cashDetailOnline: Bool?
    /// A long-press on a tile must not also fire the tile's tap
    /// when the finger lifts (that sent Online/Offline to Kharcha).
    @State private var tileTapSuppressedUntil = Date.distantPast
    @State private var showDailyCash = false
    @State private var showDayUdhaar = false
    @AppStorage("dash_statement_collapsed") private var statementCollapsed = false
    @AppStorage("brain_dismissed") private var brainDismissed = ""
    @State private var headerExpanded = true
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
    private var yesterdayTotals: DashboardTotals? {
        store.dashboardRows.first {
            $0.day == selectedDay.adding(days: -1)
        }?.totals
    }
    private var yesterdaySale: Double { yesterdayTotals?.totalSale ?? 0 }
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
                    if page == "history" {
                        pageHeader("Sale history",
                                   "Tap any day to open that day's full detail.")
                        HStack(spacing: 10) {
                            Button("Daily Cash page") {
                                showDailyCash = true
                            }.font(.subheadline.bold())
                                .foregroundColor(Graphite.platinum)
                            Button("Day Udhaar page") {
                                showDayUdhaar = true
                            }.font(.subheadline.bold())
                                .foregroundColor(Graphite.platinum)
                        }
                    } else if page == "brain" {
                        pageHeader("Shop Brain",
                                   "Today's brief, dues and low stock — with workings.")
                    } else {
                        vendorAlert
                        greeting
                    }
                    if !store.figuresComplete, store.dashboardReady {
                        Text("Could not load: \(store.failedNodes.joined(separator: ", ")). Figures may be incomplete — pull to retry.")
                            .foregroundColor(Graphite.danger)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    if store.hasUnconfirmedPending {
                        Button { tab = "khata" } label: {
                            HStack(spacing: 8) {
                                PendingChip(text: "\(store.pendingCount) Pending")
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
        .sheet(isPresented: Binding(
            get: { cashDetailOnline != nil },
            set: { if !$0 { cashDetailOnline = nil } })) {
            CashDetailSheet(startDay: model.selectedDay,
                            online: cashDetailOnline ?? false)
                .environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showDailyCash) {
            DailyCashView().environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showDayUdhaar) {
            DayUdhaarView().environmentObject(store).graphiteSheet()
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
            Text(title).font(.system(size: 26, weight: .heavy))
                .foregroundColor(Graphite.ink)
            Text(subtitle).font(Graphite.body(13))
                .foregroundColor(Graphite.slate)
        }
    }

    /// Flutter Option J header: SS block + SS MART + flipping
    /// chevron; tap swaps status cluster for the five action
    /// icons (cart+, calendar+, items, catalog, account).
    private var header: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.25)) {
                    headerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("SS").font(.system(size: 13, weight: .black))
                        .foregroundColor(Graphite.deep)
                        .frame(width: 34, height: 34)
                        .background(LinearGradient(
                            colors: [.white, Graphite.platinum],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .shadow(color: Graphite.platinum.opacity(0.25),
                                radius: 12, y: 3)
                    Text("SS MART")
                        .font(.system(size: 16, weight: .heavy)).tracking(0.6)
                        .foregroundColor(Graphite.ink)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Graphite.slate)
                        .rotationEffect(.degrees(headerExpanded ? 180 : 0))
                }
            }.buttonStyle(.plain)
            .accessibilityLabel("SS MART — show or hide header actions")
            Spacer(minLength: 4)
            if headerExpanded {
                HStack(spacing: 0) {
                    headerIcon("cart.badge.plus", "Mobile POS Billing") { tab = "bill" }
                    headerIcon("calendar.badge.plus", "Daily Closing Sales") { tab = "kharcha" }
                    headerIcon("list.bullet.rectangle", "Items to Bring") { tab = "settings" }
                    headerIcon("square.grid.2x2.fill", "Items Catalog") { tab = "bill" }
                    Menu {
                        if let signedInEmail {
                            Text(signedInEmail)
                        }
                        Button("Settings", systemImage: "gearshape") { tab = "settings" }
                        Button("Shop Brain", systemImage: "brain.head.profile") { tab = "brain" }
                        Button("Sale history", systemImage: "clock.arrow.circlepath") { tab = "history" }
                        Divider()
                        Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right",
                               role: .destructive) { onSignOut() }
                    } label: {
                        Image(systemName: "person.circle")
                            .font(.system(size: 24))
                            .foregroundColor(Graphite.platinum)
                            .frame(width: 40, height: 48)
                    }.accessibilityLabel("Account")
                }
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                HStack(spacing: 6) {
                    Circle().fill(model.loading ? Graphite.slate : Graphite.success)
                        .frame(width: 7, height: 7)
                    Text(model.loading ? "Loading" : "Online · Live")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Graphite.slate)
                }.transition(.opacity)
            }
        }
        .frame(height: 48)
    }
    private func headerIcon(_ icon: String, _ label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundColor(Graphite.platinum)
                .frame(width: 40, height: 48)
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
            Text("\(word), Saim").font(.system(size: 15, weight: .semibold))
                .foregroundColor(Graphite.ink)
            Text("Here's your store today · \(shortDay(model.selectedDay))")
                .font(.system(size: 11, weight: .bold)).tracking(0.6).foregroundColor(Graphite.slate)
        }
    }
    private func shortDay(_ day: DayKey) -> String {
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        return "\(days[day.weekday]) , \(day.day) \(months[max(0,min(11,day.month-1))])"
            .replacingOccurrences(of: " ,", with: ",")
    }

    /// Flutter GraphiteHeroCard, literal: badge, green numeral,
    /// breakdown, of-which, delta pill, 52pt sparkline, footer
    /// trio, long-press hint. Long-press opens Sale history.
    private var hero: some View {
        let totals = model.totals
        let sale = totals?.totalSale ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill").font(.system(size: 12))
                Text("TOTAL SALE").font(Graphite.eyebrow()).tracking(2.4)
            }
            .foregroundColor(Graphite.slate)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.08), lineWidth: 1))
            Spacer().frame(height: 12)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Rs.").font(.system(size: 20, weight: .heavy)).tracking(0.5)
                    .foregroundColor(Graphite.slate)
                Text(format(sale))
                    .font(.system(size: textSize == "big" ? 56 : 48, weight: .heavy))
                    .tracking(-1)
                    .foregroundColor(sale > 0 ? Graphite.success : Graphite.platinum)
                    .lineLimit(1).minimumScaleFactor(0.55)
            }
            Spacer().frame(height: 10)
            Text(totals?.breakdownLine(format)
                 ?? "Bills 0 + Unbilled cash 0 + Unbilled online 0")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Graphite.slate).lineLimit(2)
            Spacer().frame(height: 10)
            Text(totals?.ofWhichUdhaarLine(format)
                 ?? "of which Udhaar 0 on credit")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Graphite.slate).lineLimit(2)
            Spacer().frame(height: 10)
            if sale == 0 {
                Text(model.yesterdaySale > 0
                     ? "No sales yet today · Rs. \(format(model.yesterdaySale)) yesterday"
                     : "No sales yet today")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Graphite.slate)
            } else if model.yesterdaySale > 0 {
                let pct = (sale - model.yesterdaySale) / model.yesterdaySale * 100
                HStack(spacing: 6) {
                    Text(pct >= 0 ? "▲" : "▼")
                        .font(.system(size: 11, weight: .heavy))
                    Text("\(String(format: "%.1f", abs(pct)))% vs yesterday")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundColor(pct >= 0 ? Graphite.success : Graphite.danger)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background((pct >= 0 ? Graphite.success : Graphite.danger).opacity(0.14))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(
                    (pct >= 0 ? Graphite.success : Graphite.danger).opacity(0.35),
                    lineWidth: 1))
            }
            Spacer().frame(height: 12)
            Sparkline(values: model.history.reversed().map(\.totals.totalSale),
                      color: sale > 0 ? Graphite.success : Graphite.slateDim)
                .frame(height: 52)
            Spacer().frame(height: 12)
            Rectangle().fill(Graphite.platinum.opacity(0.12)).frame(height: 1)
            Spacer().frame(height: 12)
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text("\(totals?.billCount ?? 0)")
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(Graphite.ink)
                    Text("bills").font(.system(size: 11.5))
                        .foregroundColor(Graphite.slate)
                }
                Rectangle().fill(Graphite.platinum.opacity(0.14))
                    .frame(width: 1, height: 12)
                HStack(spacing: 4) {
                    Text("avg bill").font(.system(size: 11.5, weight: .heavy))
                        .foregroundColor(Graphite.ink)
                    Text("Rs. \(format((totals?.billCount ?? 0) > 0 ? sale / Double(totals!.billCount) : 0))")
                        .font(.system(size: 11.5)).foregroundColor(Graphite.slate)
                }.lineLimit(1).minimumScaleFactor(0.7)
                Rectangle().fill(Graphite.platinum.opacity(0.14))
                    .frame(width: 1, height: 12)
                Spacer(minLength: 0)
                Text(dayLabel(model.selectedDay))
                    .font(.system(size: 11.5)).foregroundColor(Graphite.slate)
                    .lineLimit(1)
            }
            Spacer().frame(height: 10)
            HStack(spacing: 5) {
                Image(systemName: "hand.draw").font(.system(size: 11))
                Text("Long-press for sale history")
                    .font(.system(size: 10))
            }.foregroundColor(Graphite.slateDim)
        }
        .padding(EdgeInsets(top: 20, leading: 22, bottom: 18, trailing: 22))
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard(radius: Graphite.heroRadius,
                      border: Graphite.platinum.opacity(0.13))
        .contentShape(RoundedRectangle(cornerRadius: Graphite.heroRadius))
        .onLongPressGesture { tab = "history" }
        .accessibilityLabel("Total sale. Long-press for sale history")
    }

    /// Flutter PERFORMANCE: Online / Offline / Udhaar / Expenses.
    private var performanceTiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(label: "Performance",
                          trailing: "\(model.totals?.billCount ?? 0) bills")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                tile("TOTAL ONLINE", "dollarsign.circle.fill",
                     model.totals?.totalOnline ?? 0,
                     delta: deltaText(model.totals?.totalOnline ?? 0,
                                      yesterdayTotals?.totalOnline ?? 0),
                     up: (model.totals?.totalOnline ?? 0)
                         >= (yesterdayTotals?.totalOnline ?? 0),
                     valueColor: Graphite.success,
                     hint: "Tap or hold for detail",
                     longPress: { cashDetailOnline = true })
                { cashDetailOnline = true }
                tile("TOTAL OFFLINE", "doc.text.fill",
                     model.totals?.totalOffline ?? 0,
                     delta: deltaText(model.totals?.totalOffline ?? 0,
                                      yesterdayTotals?.totalOffline ?? 0),
                     up: (model.totals?.totalOffline ?? 0)
                         >= (yesterdayTotals?.totalOffline ?? 0),
                     valueColor: Graphite.ink,
                     hint: "Tap or hold for detail",
                     longPress: { cashDetailOnline = false })
                { cashDetailOnline = false }
                // Flutter: Udhaar/Expenses tiles are inert (no tap,
                // no chevron) — only Online/Offline drill down.
                tile("TOTAL UDHAAR", "chart.bar.fill",
                     model.totals?.saleLinkedUdhaar ?? 0,
                     delta: "goods on credit", up: nil,
                     valueColor: Graphite.danger, hint: nil) {}
                tile("TOTAL EXPENSES", "creditcard.fill",
                     model.totals?.expensesTotal ?? 0,
                     delta: "spent today", up: nil,
                     valueColor: Graphite.danger, hint: nil) {}
            }
        }
    }
    private func deltaText(_ today: Double, _ yesterday: Double) -> String {
        if (model.totals?.totalSale ?? 0) == 0 { return "— vs yesterday" }
        guard yesterday > 0 else { return "— vs yesterday" }
        return "\(String(format: "%.1f", abs((today - yesterday) / yesterday * 100)))% vs yesterday"
    }
    private func tile(_ label: String, _ icon: String, _ value: Double,
                      delta: String, up: Bool?, valueColor: Color,
                      hint: String?,
                      longPress: (() -> Void)? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: {
            guard Date() >= tileTapSuppressedUntil else { return }
            action()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Graphite.platinum)
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11)
                            .stroke(Graphite.platinum.opacity(0.28), lineWidth: 1))
                    Spacer()
                    if longPress != nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Graphite.slateDim)
                    }
                }
                Spacer().frame(height: 10)
                Text(label).font(.system(size: 11, weight: .bold)).tracking(0.6)
                    .foregroundColor(Graphite.slate).lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer().frame(height: 4)
                Text("Rs. \(format(value))")
                    .font(.system(size: 24, weight: .heavy)).tracking(-0.5)
                    .foregroundColor(valueColor).lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer().frame(height: 4)
                HStack(spacing: 4) {
                    if let up {
                        Text(up ? "▲" : "▼")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(up ? Graphite.success : Graphite.danger)
                    }
                    Text(delta).font(.system(size: 11, weight: .bold))
                        .foregroundColor(up == nil ? Graphite.slateDim
                                         : (up! ? Graphite.success : Graphite.danger))
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                if let hint {
                    Spacer().frame(height: 5)
                    HStack(spacing: 4) {
                        Image(systemName: "hand.draw").font(.system(size: 10))
                        Text(hint).font(.system(size: 10))
                    }.foregroundColor(Graphite.slateDim)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
            .graphiteCard()
        }.buttonStyle(.plain).accessibilityLabel(label)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.45)
            .onEnded { _ in
                guard let longPress else { return }
                tileTapSuppressedUntil = Date().addingTimeInterval(1)
                longPress()
            })
    }

    /// Daily closing statement for the selected day: opening, the
    /// day's in/out, drawer + pile as two numbers, closing balances.
    private var syncLabel: String {
        if store.loading { return "Updating" }
        if !store.figuresComplete { return "Incomplete" }
        if !store.degradedNodes.isEmpty { return "Cached" }
        return "Synced"
    }
    private var syncColor: Color {
        store.figuresComplete ? Graphite.success : Graphite.amber
    }

    private var statement: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Button(statementCollapsed
                       ? "Show Daily Statement" : "Hide Daily Statement") {
                    statementCollapsed.toggle()
                }.font(.caption.bold()).foregroundColor(Graphite.platinum)
                if let row {
                    Button("Copy daily summary") {
                        UIPasteboard.general.string =
                            ParityText.dailySummary(day: row.day, row: row)
                        store.toast = "Daily summary copied."
                    }.font(.caption.bold())
                        .foregroundColor(Graphite.success)
                }
                Spacer()
            }
            if !statementCollapsed {
                statementCard(entry: row, includeAsk: true)
            }
        }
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
                    Circle().fill(syncColor).frame(width: 7, height: 7)
                    Text(syncLabel).font(Graphite.body(12).bold())
                        .foregroundColor(syncColor)
                }.padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(Capsule().stroke(syncColor.opacity(0.5), lineWidth: 1))
            }
            Text("\(shortDay(entry?.day ?? model.selectedDay)) \((entry?.day ?? model.selectedDay).year) · Opening \(Money.rs((entry?.summary.openingCash ?? 0) + (entry?.summary.openingOnline ?? 0)))")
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
                row("Closing cash", s.closingCashBalance, bold: true)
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
        // Balances computed ONCE per person/vendor, not inside
        // sort comparators (each call filters pending writes).
        let debtorRows = store.people
            .map { (person: $0, balance: store.shownBalance($0)) }
            .filter { $0.balance > 0 }
            .sorted { $0.balance > $1.balance }
        let debtors = debtorRows.map(\.person)
        let vendorRows = store.vendors
            .map { (vendor: $0, due: store.shownDue($0)) }
            .filter { $0.due > 0 }
            .sorted { $0.due > $1.due }
        let dueVendors = vendorRows.map(\.vendor)
        let lowStock = store.products.filter { $0.stock <= 5 }
            .sorted { $0.stock < $1.stock }
        let totalKhata = debtorRows.reduce(0) { $0 + $1.balance }
        let totalVendorDue = vendorRows.reduce(0) { $0 + $1.due }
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
            brainExtraCards(debtorRows: debtorRows,
                            vendorRows: vendorRows,
                            lowStock: lowStock)
        }
    }

    /// Flutter brain modules: anomaly, due age, price watch,
    /// smart order, cash check, counted-pile prompt, dismiss.
    private func brainExtraCards(
        debtorRows: [(person: KhataPerson, balance: Double)],
        vendorRows: [(vendor: VendorAccount, due: Double)],
        lowStock: [ProductRow]) -> some View {
        let dismissed = Set(brainDismissed.split(separator: ",")
            .map(String.init))
        let today = DayKey.todayPKT()
        let saleToday = model.totals?.totalSale ?? 0
        let saleYesterday = yesterdaySale
        let anomaly: String = {
            if saleYesterday > 0, saleToday > saleYesterday * 2 {
                return "Sale is more than double yesterday (\(Money.rs(saleToday)) vs \(Money.rs(saleYesterday))). Check bills for a duplicate."
            }
            if saleYesterday > 0, saleToday < saleYesterday * 0.3,
               saleToday > 0 {
                return "Sale is under a third of yesterday (\(Money.rs(saleToday)) vs \(Money.rs(saleYesterday)))."
            }
            return "No sale anomaly against yesterday."
        }()
        let oldestDue = vendorRows.compactMap { item -> String? in
            guard let oldest = item.vendor.bills
                .compactMap(\.day).min() else { return nil }
            let age = today.daysSince(oldest)
            return age > 30
                ? "\(item.vendor.name): \(Money.rs(item.due)), oldest bill \(age) days old"
                : nil
        }
        let priceWatch = store.products.filter {
            $0.costPrice > 0 && $0.price <= $0.costPrice
        }
        let soldNames = store.shownTransactions
            .filter { ($0.day?.daysSince(today) ?? 999) >= -7 }
            .flatMap { $0.receipt.items.map(\.name) }
        var soldCount: [String: Int] = [:]
        for name in soldNames { soldCount[name, default: 0] += 1 }
        let smartOrder = lowStock.prefix(5).map { product in
            "\(product.name): \(product.stock) left, sold \(soldCount[product.name] ?? 0) in 7 days"
        }
        let summary = model.summary
        let cashCheck = summary.map {
            "Drawer \(Money.fmt($0.drawer)) + Pile \(Money.fmt($0.pile)) = \(Money.fmt($0.closingCashBalance)); online \(Money.fmt($0.closingOnlineBalance)). Count drawer + pile and compare."
        } ?? "Figures still loading."
        let cards: [(String, String)] = [
            ("Anomaly alerts", anomaly),
            ("Due reminders (oldest first)",
             oldestDue.isEmpty ? "No vendor due older than 30 days."
             : oldestDue.prefix(4).joined(separator: " · ")),
            ("Price watch",
             priceWatch.isEmpty
             ? "No item sells at or below cost."
             : priceWatch.prefix(5).map {
                 "\($0.name): sell \(Money.rs($0.price)) vs cost \(Money.rs($0.costPrice))"
               }.joined(separator: " · ")),
            ("Smart order (sales speed)",
             smartOrder.isEmpty ? "Nothing low to reorder."
             : smartOrder.joined(separator: " · ")),
            ("Cash check", cashCheck),
            ("Counted pile",
             (summary?.hasClosingRecord ?? false)
             ? "Closing saved today. Counted pile prompt is in Kharcha → Closing."
             : "No closing yet today — count drawer and pile separately in Kharcha → Closing."),
        ]
        return VStack(alignment: .leading, spacing: 10) {
        ForEach(cards, id: \.0) { card in
            if !dismissed.contains(card.0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(card.0).font(.subheadline.bold())
                            .foregroundColor(Graphite.ink)
                        Spacer()
                        Button("Hide") {
                            var next = dismissed
                            next.insert(card.0)
                            brainDismissed = next.sorted()
                                .joined(separator: ",")
                        }.font(.caption.bold())
                            .foregroundColor(Graphite.slate)
                    }
                    Text(card.1).font(.subheadline)
                        .foregroundColor(Graphite.slate)
                    Text("Why: computed from today's server figures, workings shown.")
                        .font(.caption2).foregroundColor(Graphite.slateDim)
                }
                .padding(14).frame(maxWidth: .infinity,
                                   alignment: .leading)
                .graphiteCard()
                .onLongPressGesture {
                    var next = dismissed
                    next.insert(card.0)
                    brainDismissed = next.sorted()
                        .joined(separator: ",")
                }
            }
        }
        if !dismissed.isEmpty {
            Button("Show hidden brain cards again") {
                brainDismissed = ""
            }.font(.caption.bold()).foregroundColor(Graphite.platinum)
        }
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

    /// Flutter Quick work: exactly the four daily jobs.
    private var quickWork: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(label: "Quick work")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                quickButton("cart.fill", "New Bill", "Customer ko bill") { tab = "bill" }
                quickButton("book.fill", "Khata", "Udhaar / wasool") { tab = "khata" }
                quickButton("dollarsign.circle.fill", "Kharcha", "Expense likho") { tab = "kharcha" }
                quickButton("cube.box.fill", "Vendor", "Stock / payment") { tab = "vendor" }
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
