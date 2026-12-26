import SwiftUI

/// Easy labels + shared pieces for Phase 3 screens. Same Noir
/// Graphite design: ASCII background, pattern-in-cards, green =
/// good / money in, red = bad / money out, amber = Pending only.
enum AppVersion {
    static var label: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        return "SS Mart Swift v\(v)"
    }
}

enum Money {
    static func fmt(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = value == value.rounded() ? 0 : 2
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
            .background(Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255))
            .clipShape(Capsule())
    }
}

struct ScreenHeader: View {
    var title: String
    var subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold()).foregroundColor(Graphite.ink)
            Text(subtitle).font(.subheadline).foregroundColor(Graphite.slate)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                            ? Graphite.success : Graphite.cardStart)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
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
                .background(Graphite.cardStart)
                .clipShape(RoundedRectangle(cornerRadius: 10))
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
                .background(Graphite.cardStart)
                .clipShape(RoundedRectangle(cornerRadius: 10))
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
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(disabled ? Graphite.slate : Graphite.success)
            .foregroundColor(.black)
            .clipShape(RoundedRectangle(cornerRadius: 12))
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
        .padding(12)
        .background(Graphite.cardStart.opacity(0.85))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Pending list: every unproven write, with Retry / Send anyway /
/// Discard. Pending is never called saved here.
struct PendingSection: View {
    @EnvironmentObject var store: ShopStore
    var body: some View {
        if !store.pending.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("PENDING — NOT SAVED YET")
                        .font(.caption.bold()).tracking(1.5)
                        .foregroundColor(Graphite.slate)
                    PendingChip(text: "\(store.pending.count)")
                    Spacer()
                    Button("Retry all") {
                        Task { await store.flushOutbox(manual: true) }
                    }
                    .font(.subheadline.bold()).foregroundColor(Graphite.success)
                }
                Text("Counted in the figures below. Each sends with its same key when connection is back — it cannot double-add.")
                    .font(.caption).foregroundColor(Graphite.slate)
                ForEach(store.pending) { item in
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
                                .foregroundColor(Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255))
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
