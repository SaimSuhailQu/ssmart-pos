import SwiftUI

/// Batch khata paste (Phase 3): `Name, Amount[, Date[, Note]]`
/// per line. Positive = udhaar (goods), negative = wasool.
/// Nothing writes until Confirm. Unknown names are never guessed —
/// pick the person or start a quick khata. Possible duplicates are
/// flagged and stay included until removed by hand. Wasool lines
/// demand one Cash/Online + today's/older pick for the batch.
struct BatchPasteView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss

    struct Review: Identifiable {
        var row: BatchRow
        var personKey: String?
        var personName: String?
        var candidates: [KhataPerson] = []
        var createQuick = false
        var pickedByHand = false
        var included: Bool
        var duplicateDetail: String?
        var entryKey: String?
        var outcome: String? // saved / pending / failed
        var id: Int { row.lineNumber }
        var resolved: Bool { personKey != nil }
        var ledgerKey: String {
            personKey ?? QuickKhata.keyForName(row.name)
        }
        var ledgerName: String {
            personName ?? QuickKhata.normalizeName(row.name)
        }
    }

    @State private var text = ""
    @State private var reviews: [Review] = []
    @State private var previewed = false
    @State private var wasoolChannel: String?
    @State private var wasoolOnlineMethod: String?
    @State private var wasoolFor: String?
    @State private var busy = false
    @State private var resultText: String?

    private var aliases: [String: String] {
        UserDefaults.standard.dictionary(forKey: "batchAliases")
            as? [String: String] ?? [:]
    }
    private var includedReviews: [Review] {
        reviews.filter { $0.included && $0.row.isValid }
    }
    private var hasWasool: Bool { includedReviews.contains { $0.row.isWasool } }
    private var confirmBlock: String? {
        if !previewed { return "Paste lines, then tap Preview." }
        if includedReviews.isEmpty {
            return "Nothing to add — every line is removed or has an error."
        }
        if let unresolved = includedReviews.first(where: { !$0.resolved }) {
            return "Pick who \"\(unresolved.row.name)\" is first — or start a quick khata for them."
        }
        if hasWasool {
            if wasoolChannel == nil { return "Pick Cash or Online for the wasool lines first." }
            if wasoolChannel == "online" && wasoolOnlineMethod == nil {
                return "Pick the online method for the wasool lines first."
            }
            if wasoolFor == nil { return "Pick today's or older credit for the wasool lines first." }
        }
        return nil
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Batch khata paste",
                        subtitle: "One line each: Name, Amount — minus for wasool. Optional Date (DD-MM-YYYY), Note.")
                    ReadOnlyNote()
                    TextEditor(text: $text)
                        .frame(minHeight: 130)
                        .foregroundColor(Graphite.ink)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .background(Graphite.cardStart)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Example:\nMamu, 500\nMQ, -250\nShoaib, 210, 22-12-2026, eggs\nUdhaar lines are goods on credit (no cash moves). Cash loans still go in one by one.")
                        .font(.caption).foregroundColor(Graphite.slate)
                    PrimaryButton(title: "Preview — check names first",
                                  disabled: busy) { preview() }
                    if previewed {
                        totalsCard
                        if hasWasool { wasoolSelectors }
                        ForEach($reviews) { $review in
                            reviewRow($review)
                        }
                        if let confirmBlock {
                            Text(confirmBlock).font(.subheadline)
                                .foregroundColor(Graphite.danger)
                        }
                        if let resultText {
                            Text(resultText).font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .graphiteCard()
                        }
                        PrimaryButton(
                            title: busy ? "Adding…"
                                : "Confirm — add \(includedReviews.count) entries",
                            disabled: busy || confirmBlock != nil || !store.canWrite) {
                            Task { await confirm() }
                        }
                    }
                    Button("Close") { dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
    }

    private var totalsCard: some View {
        let udhaar = includedReviews.filter { !$0.row.isWasool }
            .reduce(0) { $0 + $1.row.absAmount }
        let wasool = includedReviews.filter { $0.row.isWasool }
            .reduce(0) { $0 + $1.row.absAmount }
        let people = Set(includedReviews.map(\.ledgerKey)).count
        return VStack(alignment: .leading, spacing: 4) {
            Text("PREVIEW — NOTHING WRITTEN YET")
                .font(.caption.bold()).tracking(1.5).foregroundColor(Graphite.slate)
            Text("Udhaar \(Money.rs(udhaar)) · Wasool \(Money.rs(wasool)) · "
                 + "\(includedReviews.count) entries · \(people) people")
                .font(.subheadline.bold()).foregroundColor(Graphite.ink)
            let errors = reviews.filter { !$0.row.isValid }
            if !errors.isEmpty {
                Text("Lines with errors do not write: "
                     + errors.map { String($0.row.lineNumber) }.joined(separator: ", "))
                    .font(.caption).foregroundColor(Graphite.danger)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private var wasoolSelectors: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChoiceRow(label: "Wasool lines received as", options: [
                ("cash", "Cash"), ("online", "Online"),
            ], selection: $wasoolChannel)
            if wasoolChannel == "online" {
                ChoiceRow(label: "Online method", options: [
                    ("Bank Transfer", "Bank"),
                    ("JazzCash", "JazzCash"),
                    ("EasyPaisa", "EasyPaisa"),
                ], selection: $wasoolOnlineMethod)
            }
            ChoiceRow(label: "Wasool lines are for", options: [
                ("today", "Today's credit"), ("older", "Older credit"),
            ], selection: $wasoolFor)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func reviewRow(_ review: Binding<Review>) -> some View {
        let r = review.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Line \(r.row.lineNumber): \(r.row.rawLine)")
                    .font(.caption).foregroundColor(Graphite.slate)
                Spacer()
                if r.row.isValid {
                    Toggle("", isOn: review.included).labelsHidden()
                        .tint(Graphite.success)
                }
            }
            if let error = r.row.error {
                Text(error).font(.subheadline.bold())
                    .foregroundColor(Graphite.danger)
            } else {
                HStack {
                    Text(r.row.isWasool ? "Wasool" : "Udhaar")
                        .font(.subheadline.bold())
                        .foregroundColor(r.row.isWasool
                            ? Graphite.success : Graphite.danger)
                    Text(Money.rs(r.row.absAmount))
                        .font(.headline.bold()).foregroundColor(Graphite.ink)
                    Text(Money.dayLabel(r.row.bookDay(today: DayKey.todayPKT())))
                        .font(.caption).foregroundColor(Graphite.slate)
                    Spacer()
                    if let outcome = r.outcome {
                        Text(outcome).font(.caption.bold())
                            .foregroundColor(outcome == "Saved"
                                ? Graphite.success : Graphite.slate)
                    }
                }
                if !r.row.note.isEmpty {
                    Text("Note: \(r.row.note)").font(.caption)
                        .foregroundColor(Graphite.slate)
                }
                if r.resolved {
                    Text("→ \(r.ledgerName)"
                         + (r.createQuick ? " (new quick khata)" : "")
                         + " · balance now "
                         + Money.rs(abs(currentBalance(r))))
                        .font(.subheadline).foregroundColor(Graphite.ink)
                } else {
                    Text("Who is \"\(r.row.name)\"? Never guessed — pick:")
                        .font(.subheadline.bold()).foregroundColor(Graphite.danger)
                    ForEach(r.candidates) { candidate in
                        Button {
                            pick(review, person: candidate, createQuick: false)
                        } label: {
                            Text("\(candidate.name) · owes \(Money.rs(abs(store.shownBalance(candidate))))")
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10).graphiteCard()
                        }
                    }
                    Button {
                        pick(review, person: nil, createQuick: true)
                    } label: {
                        Text("New quick khata for \"\(QuickKhata.normalizeName(r.row.name))\"")
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10).graphiteCard()
                    }
                }
                if let duplicate = r.duplicateDetail, r.included {
                    Text("Possible duplicate — \(duplicate) Flagged, not skipped. Turn the switch off if it is the same entry twice.")
                        .font(.caption.bold())
                        .foregroundColor(Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255))
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
        .opacity(r.included || !r.row.isValid ? 1 : 0.5)
    }

    private func currentBalance(_ review: Review) -> Double {
        guard let person = store.person(key: review.ledgerKey) else { return 0 }
        return store.shownBalance(person)
    }

    private func pick(_ review: Binding<Review>, person: KhataPerson?,
                      createQuick: Bool) {
        if createQuick {
            review.wrappedValue.personKey =
                QuickKhata.keyForName(review.wrappedValue.row.name)
            review.wrappedValue.personName =
                QuickKhata.normalizeName(review.wrappedValue.row.name)
            review.wrappedValue.createQuick = true
            review.wrappedValue.pickedByHand = false
        } else if let person {
            review.wrappedValue.personKey = person.key
            review.wrappedValue.personName = person.name
            review.wrappedValue.createQuick = false
            review.wrappedValue.pickedByHand = true
        }
        refreshDuplicates()
    }

    private func preview() {
        let rows = BatchPaste.parse(text, today: DayKey.todayPKT())
        reviews = rows.map { row in
            var review = Review(row: row, included: row.isValid)
            if row.isValid {
                let resolved = BatchPaste.resolve(
                    name: row.name, people: store.people, aliases: aliases)
                if let person = resolved.person {
                    review.personKey = person.key
                    review.personName = person.name
                } else {
                    review.candidates = resolved.candidates
                }
            }
            return review
        }
        previewed = true
        resultText = nil
        refreshDuplicates()
    }

    private func refreshDuplicates() {
        let today = DayKey.todayPKT()
        for i in reviews.indices {
            reviews[i].duplicateDetail = nil
            let review = reviews[i]
            guard review.included, review.row.isValid, review.resolved
            else { continue }
            let day = review.row.bookDay(today: today)
            if let person = store.person(key: review.ledgerKey),
               let warning = DuplicateCheck.khata(
                   entries: person.entries, amount: review.row.absAmount,
                   day: day, type: review.row.type) {
                reviews[i].duplicateDetail = warning.detail
                continue
            }
            for j in 0..<i {
                let earlier = reviews[j]
                guard earlier.included, earlier.row.isValid, earlier.resolved,
                      earlier.ledgerKey == review.ledgerKey,
                      earlier.row.type == review.row.type,
                      abs(earlier.row.absAmount - review.row.absAmount) < 0.005,
                      earlier.row.bookDay(today: today) == day
                else { continue }
                reviews[i].duplicateDetail =
                    "same as line \(earlier.row.lineNumber) of this paste."
                break
            }
        }
    }

    private func confirm() async {
        guard confirmBlock == nil else { return }
        busy = true
        defer { busy = false }
        // Remember hand-picked names locally for next time.
        var updatedAliases = aliases
        for review in includedReviews where review.pickedByHand {
            updatedAliases[QuickKhata.normalizedKeyPart(review.row.name)]
                = review.ledgerKey
        }
        UserDefaults.standard.set(updatedAliases, forKey: "batchAliases")

        var landed = 0
        var pendingCount = 0
        var failed = 0
        for i in reviews.indices {
            guard reviews[i].included, reviews[i].row.isValid,
                  reviews[i].resolved,
                  reviews[i].outcome != "Saved" else { continue }
            if reviews[i].entryKey == nil {
                reviews[i].entryKey = KhataCore.newEntryKey()
            }
            let review = reviews[i]
            let isWasool = review.row.isWasool
            let method = isWasool
                ? (wasoolChannel == "cash" ? "Cash" : (wasoolOnlineMethod ?? "Bank Transfer"))
                : "Khata (Udhaar)"
            let day = review.row.bookDay(today: DayKey.todayPKT())
            let before = store.pending.count
            let ok = await store.addKhataEntry(
                personKey: review.ledgerKey, personName: review.ledgerName,
                type: review.row.type, amount: review.row.absAmount,
                method: method,
                notes: review.row.note.isEmpty ? nil : review.row.note,
                bookDay: day == DayKey.todayPKT() ? nil : day,
                wasoolFor: isWasool ? wasoolFor : nil,
                entryKey: review.entryKey,
                duplicateAllowed: review.duplicateDetail != nil)
            if !ok {
                reviews[i].outcome = "Failed"
                failed += 1
            } else if store.pending.contains(where: {
                $0.key == review.entryKey && !$0.confirmedOnServer
            }) {
                reviews[i].outcome = "Pending"
                pendingCount += 1
                _ = before
            } else {
                reviews[i].outcome = "Saved"
                landed += 1
            }
        }
        resultText = "\(landed) saved (proven on server)"
            + (pendingCount > 0 ? " · \(pendingCount) Pending (counted, will send with same key)" : "")
            + (failed > 0 ? " · \(failed) failed — fix and Confirm again, saved lines will not repeat" : "")
            + "."
        refreshDuplicates()
    }
}
