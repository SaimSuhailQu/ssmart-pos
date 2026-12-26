import SwiftUI

@MainActor
final class DashboardModel: ObservableObject {
    @Published var today = DayBills()
    @Published var yesterday = DayBills()
    @Published var loading = true
    @Published var errorText: String?

    func load() async {
        loading = true
        defer { loading = false }
        do {
            let node = try await BackendClient.shared.node("sales") ?? [:]
            let sales = node.compactMap { key, value in
                (value as? [String: Any]).flatMap { SaleRow(id: key, json: $0) }
            }
            let now = Date()
            today = BillsMath.bills(on: now, sales: sales)
            yesterday = BillsMath.bills(
                on: Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now,
                sales: sales)
            errorText = nil
        } catch {
            errorText = "Could not load shop data. Pull to retry."
        }
    }
}

struct DashboardView: View {
    @StateObject private var model = DashboardModel()

    var body: some View {
        ZStack(alignment: .bottom) {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let errorText = model.errorText {
                        Text(errorText)
                            .foregroundColor(Graphite.danger)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    hero
                    performanceTiles
                    quickWork
                    Text("Swift preview — read-only. Bills today only; full TOTAL SALE day model, khata, vendor and billing land in the next phases. Flutter app stays the live shop app.")
                        .font(.footnote)
                        .foregroundColor(Graphite.slate)
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
            .refreshable { await model.load() }
            dock
        }
        .task { await model.load() }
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
            Circle().fill(Graphite.success).frame(width: 8, height: 8)
            Text(model.loading ? "Loading" : "Live")
                .font(.subheadline)
                .foregroundColor(Graphite.slate)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TOTAL SALE · BILLS TODAY (PREVIEW)")
                .font(.caption.bold())
                .tracking(2)
                .foregroundColor(Graphite.slate)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Rs.").foregroundColor(Graphite.slate)
                Text(format(model.today.total))
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .foregroundColor(Graphite.success)
            }
            Text("Bills \(format(model.today.total)) · Cash \(format(model.today.cash)) · Online \(format(model.today.online))")
                .foregroundColor(Graphite.ink)
            Text("of which Udhaar \(format(model.today.udhaar)) on credit")
                .foregroundColor(Graphite.slate)
            if model.yesterday.total > 0 {
                let pct = (model.today.total - model.yesterday.total) / model.yesterday.total * 100
                Text("\(pct >= 0 ? "▲" : "▼") \(String(format: "%.1f", abs(pct)))% vs yesterday")
                    .font(.subheadline.bold())
                    .foregroundColor(pct >= 0 ? Graphite.success : Graphite.danger)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private var performanceTiles: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            tile("BILLS", "\(model.today.count)")
            tile("CASH", "Rs. \(format(model.today.cash))")
            tile("ONLINE", "Rs. \(format(model.today.online))")
            tile("UDHAAR", "Rs. \(format(model.today.udhaar))")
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

    private var quickWork: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick work").font(.headline).foregroundColor(Graphite.ink)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                quickButton("cart.fill", "New Bill", "Customer ko bill")
                quickButton("book.fill", "Khata", "Udhaar / wasool")
                quickButton("dollarsign.circle.fill", "Kharcha", "Expense likho")
                quickButton("cube.box.fill", "Vendor", "Stock / payment")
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

    /// Floating labelled pill — same five plain words as Flutter v2.7.234.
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

    private func format(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: value.rounded())) ?? "0"
    }
}
