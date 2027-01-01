import SwiftUI
import UIKit

/// Easy labels + shared pieces for Phase 3 screens. Same Noir
/// Graphite design: ASCII background, pattern-in-cards, green =
/// good / money in, red = bad / money out, amber = Pending only.
enum AppVersion {
    static var label: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        return "SS Mart v\(v)"
    }
}

enum Money {
    // Static formatters: allocating one per money string was
    // hundreds of allocations per list render.
    private static let whole: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()
    private static let fraction: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        return f
    }()
    static func fmt(_ value: Double) -> String {
        let f = value == value.rounded() ? whole : fraction
        return f.string(from: NSNumber(value: value)) ?? "0"
    }
    static func rs(_ value: Double) -> String { "Rs. \(fmt(value))" }
    static func dayLabel(_ day: DayKey) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let name = (1...12).contains(day.month) ? months[day.month - 1] : "?"
        return "\(day.day) \(name) \(day.year)"
    }
    static func stampLabel(_ iso: String) -> String {
        guard let day = DayKey.parse(iso) else { return iso }
        return dayLabel(day)
    }
}

struct PendingChip: View {
    var text: String = "Pending"
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .foregroundColor(.black)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Graphite.amber)
            .clipShape(Capsule())
    }
}

struct ScreenHeader: View {
    var title: String
    var subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(Graphite.title()).tracking(-0.4)
                .foregroundColor(Graphite.ink).lineLimit(1)
                .minimumScaleFactor(0.75)
            if !subtitle.isEmpty {
                Text(subtitle).font(Graphite.body())
                    .foregroundColor(Graphite.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Flutter AppBar: back chevron + 20pt title + labelled actions,
/// transparent over the ASCII layer (no system nav bar slab).
struct TopBar: View {
    var title: String
    var onBack: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            // No Home button: iPhone-style swipe from the left
            // edge goes back (pill stays Bill/Entry/Khata/
            // Kharcha/Vendor only).
            if let onBack {
                Button(action: onBack) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.iconOnly).accessibilityLabel("Back")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Graphite.platinum)
                        .frame(width: 36, height: 36)
                }.buttonStyle(.plain)
            }
            Text(title).font(Graphite.title()).tracking(-0.4)
                .foregroundColor(Graphite.ink).lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Flutter sectionHeader: tracked label + hairline rule.
struct SectionHeader: View {
    var label: String
    var trailing: String = ""
    var body: some View {
        HStack(spacing: 12) {
            Text(label.uppercased()).font(Graphite.eyebrow()).tracking(2.8)
                .foregroundColor(Graphite.slate)
            Rectangle().fill(Graphite.platinum.opacity(0.10))
                .frame(height: 1)
            if !trailing.isEmpty {
                Text(trailing).font(Graphite.body(12).bold())
                    .foregroundColor(Graphite.platinum)
            }
        }
    }
}

/// Flutter filter chip: platinum filled when selected, graphite
/// chipAlpha + hairline otherwise. Always a word label.
struct FilterChip: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                }
                Text(title).font(.system(size: 12, weight: .bold))
                    // Never squeeze into vertical letters when
                    // the row is wider than the screen.
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(selected ? Graphite.deep : Graphite.platinum)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(selected ? Graphite.platinum
                        : Graphite.cardStart.opacity(Graphite.chipAlpha))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(
                Graphite.platinum.opacity(selected ? 0 : 0.28), lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

struct ChoiceRow: View {
    var label: String
    var options: [(value: String, title: String)]
    @Binding var selection: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline.bold()).foregroundColor(Graphite.ink)
            HStack(spacing: 8) {
                ForEach(options, id: \.value) { option in
                    Button(option.title) { selection = option.value }
                        .font(.subheadline.bold())
                        .foregroundColor(selection == option.value ? .black : Graphite.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(selection == option.value
                            ? Graphite.platinum : Graphite.cardStart.opacity(Graphite.chipAlpha))
                        .clipShape(Capsule())
                        .overlay(Capsule()
                            .stroke(Color.white.opacity(0.10), lineWidth: 1))
                }
            }
        }
    }
}

struct AmountField: View {
    var label: String = "Amount (Rs.)"
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold()).foregroundColor(Graphite.ink)
            TextField("0", text: $text)
                .keyboardType(.decimalPad)
                .font(.title3.bold())
                .foregroundColor(Graphite.ink)
                .padding(12)
                .background(Graphite.cardStart.opacity(Graphite.inputAlpha))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.10), lineWidth: 1))
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { dismissKeyboard() }
            }
        }
    }
    var value: Double { Double(text.trimmingCharacters(in: .whitespaces)) ?? 0 }
}

struct NoteField: View {
    var label: String = "Note (optional)"
    @Binding var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.bold()).foregroundColor(Graphite.ink)
            TextField("Write a note", text: $text)
                .foregroundColor(Graphite.ink)
                .padding(12)
                .background(Graphite.cardStart.opacity(Graphite.inputAlpha))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.10), lineWidth: 1))
        }
    }
}

/// Entry-date picker: today or any past day, never future.
struct BookDateField: View {
    @Binding var day: DayKey
    var body: some View {
        HStack {
            Text("Entry date").font(.subheadline.bold())
                .foregroundColor(Graphite.ink)
            Spacer()
            DatePicker("", selection: Binding(
                get: { Self.date(from: day) },
                set: { day = DayKey.todayPKT(now: $0) }),
                in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .colorScheme(.dark)
            if day != DayKey.todayPKT() {
                Button("Today") { day = DayKey.todayPKT() }
                    .font(.subheadline.bold()).foregroundColor(Graphite.success)
            }
        }
    }
    static func date(from day: DayKey) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        return cal.date(from: DateComponents(
            year: day.year, month: day.month, day: day.day, hour: 12)) ?? Date()
    }
}

struct PrimaryButton: View {
    var title: String
    var disabled: Bool = false
    var action: () -> Void
    var body: some View {
        Button(title, action: action)
            .font(.system(size: 15, weight: .heavy)).tracking(0.3)
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(disabled ? AnyShapeStyle(Graphite.slate)
                        : AnyShapeStyle(LinearGradient(
                            colors: [.white, Color(red: 0xD9/255, green: 0xD9/255, blue: 0xDC/255)],
                            startPoint: .top, endPoint: .bottom)))
            .foregroundColor(Graphite.deep)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .shadow(color: Graphite.platinum.opacity(0.22), radius: 10, y: 6)
            .disabled(disabled)
    }
}

struct SearchField: View {
    var placeholder: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(Graphite.slate)
            TextField(placeholder, text: $text)
                .foregroundColor(Graphite.ink)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Label("Clear", systemImage: "xmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundColor(Graphite.slate)
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 36)
        .background(Graphite.cardStart.opacity(Graphite.inputAlpha))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// Pending list: every unproven write, with Retry / Send anyway /
/// Discard. Pending is never called saved here.
struct PendingSection: View {
    @EnvironmentObject var store: ShopStore
    var body: some View {
        if store.hasUnconfirmedPending {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("PENDING — NOT SAVED YET")
                        .font(.caption.bold()).tracking(1.5)
                        .foregroundColor(Graphite.slate)
                    PendingChip(text: "\(store.pendingCount)")
                    Spacer()
                    Button("Retry all") {
                        Task { await store.flushOutbox(manual: true) }
                    }
                    .font(.subheadline.bold()).foregroundColor(Graphite.success)
                }
                Text("Counted in the figures below. Each sends with its same key when connection is back — it cannot double-add.")
                    .font(.caption).foregroundColor(Graphite.slate)
                ForEach(store.pending.filter { !$0.confirmedOnServer }) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.label).font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            Spacer()
                            Text(Money.rs(item.amount))
                                .font(.subheadline.bold()).foregroundColor(Graphite.ink)
                        }
                        Text("\(Money.stampLabel(item.timestampIso)) · tries \(item.attempts)")
                            .font(.caption).foregroundColor(Graphite.slate)
                        if item.duplicateSuspected {
                            Text("Possible duplicate — \(item.duplicateDetail ?? "") It was not sent and not dropped. Your call:")
                                .font(.caption.bold())
                                .foregroundColor(Graphite.amber)
                        } else if let error = item.lastError {
                            Text(error).font(.caption).foregroundColor(Graphite.slate)
                        }
                        HStack(spacing: 10) {
                            if item.duplicateSuspected {
                                Button("Send anyway") {
                                    Task { await store.sendAnyway(item) }
                                }
                                .font(.subheadline.bold()).foregroundColor(Graphite.success)
                            } else {
                                Button("Retry") {
                                    Task { await store.retryPending(item) }
                                }
                                .font(.subheadline.bold()).foregroundColor(Graphite.success)
                            }
                            Button("Discard") { store.discardPending(item) }
                                .font(.subheadline.bold()).foregroundColor(Graphite.danger)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
            }
        }
    }
}

struct ReadOnlyNote: View {
    @EnvironmentObject var store: ShopStore
    var body: some View {
        if !store.canWrite {
            Text("Read-only — sign in as the owner to add or change entries. Nothing here writes shop data.")
                .font(.subheadline).foregroundColor(Graphite.slate)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
        }
    }
}

/// Hero sparkline (Flutter histogram/sparkline): hairline platinum
/// line, no axes, last point dotted. Values are display only.
struct Sparkline: View {
    var values: [Double]
    var color: Color = Graphite.platinum.opacity(0.55)
    var body: some View {
        GeometryReader { geo in
            let vals = values.isEmpty ? [0.0, 0.0] : values
            let maxV = max(vals.max() ?? 0, 1)
            let stepX = vals.count > 1
                ? geo.size.width / CGFloat(vals.count - 1) : geo.size.width
            ZStack {
                Path { path in
                    for (i, v) in vals.enumerated() {
                        let x = CGFloat(i) * stepX
                        let y = geo.size.height
                            - CGFloat(v / maxV) * (geo.size.height - 4) - 2
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color, lineWidth: 1.5)
                Circle().fill(color).frame(width: 5, height: 5)
                    .position(x: geo.size.width - 3,
                              y: geo.size.height
                                - CGFloat((vals.last ?? 0) / maxV)
                                * (geo.size.height - 4) - 2)
            }
        }
        .accessibilityLabel("Sale history sparkline")
    }
}

/// Close keyboard immediately (payment/entry Save + Cancel).
func dismissKeyboard() {
    UIApplication.shared.sendAction(
        #selector(UIResponder.resignFirstResponder),
        to: nil, from: nil, for: nil)
}
