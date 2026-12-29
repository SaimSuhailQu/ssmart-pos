import SwiftUI

/// Ask: local rule-parser entries with an explicit Confirm card,
/// reports by words, search by words — plus cloud AI (Gemini /
/// NVIDIA keys in Keychain) for words the local rules cannot read.
/// Cloud AI only proposes: its JSON is mapped back to the local
/// Ask grammar, re-parsed locally, and shown on the same Confirm
/// card. Nothing writes before Confirm, ever.
struct AskView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var text = ""
    @State private var entry: AskEntry?
    @State private var answer: ReportAnswer?
    @State private var hits: [SearchRecord]?
    @State private var showBatch = false
    @State private var showPhoto = false
    // Confirm-card picks (never silent defaults).
    @State private var channel: String? // cash / online
    @State private var onlineMethod: String? = "Bank Transfer"
    @State private var wasoolFor: String? // today / older
    @State private var cashSource: String? // today / previous
    @State private var busy = false
    @State private var duplicateNote: String?
    @State private var doneNote: String?
    @State private var cloudBusy = false
    @State private var cloudNote: String?

    private let examples = [
        "jamshad mamu loan 700",
        "wasool mq 500 cash",
        "falak naz pay 3000 cash",
        "bijli 2500",
        "sold 2 lays 100 cash",
        "how much did I sell last week?",
        "who is my biggest debtor?",
        "find the lays bill",
        "summary",
        "debtors",
        "vendor due",
        "morning brief",
        "what should I order?",
        "price watch",
        "cash check",
        "cash on hand",
        "closing today?",
    ]

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Entry",
                        subtitle: "Type it like you say it. Nothing is written until you Confirm.")
                    ReadOnlyNote()
                    HStack(spacing: 8) {
                        TextField("e.g. jamshad mamu loan 700", text: $text)
                            .foregroundColor(Graphite.ink)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { run() }
                            .padding(12)
                            .background(Graphite.cardStart.opacity(0.85))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Button("Ask") { run() }
                            .font(.headline).foregroundColor(.black)
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .background(Graphite.platinum)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(examples, id: \.self) { example in
                                Button(example) {
                                    text = example
                                    run()
                                }
                                .font(.caption.bold())
                                .foregroundColor(Graphite.platinum)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .graphiteCard()
                            }
                        }
                    }
                    if let answer {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(answer.title).font(.headline)
                                .foregroundColor(Graphite.ink)
                            Text(answer.body)
                                .foregroundColor(Graphite.platinum)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                    }
                    if let hits {
                        searchResults(hits)
                    }
                    if let entry {
                        confirmCard(entry)
                    }
                    if let doneNote {
                        Text(doneNote)
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    HStack(spacing: 10) {
                        Button { showBatch = true } label: {
                            Label("Batch paste", systemImage: "doc.on.clipboard")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(12)
                                .graphiteCard().foregroundColor(Graphite.ink)
                        }
                        Button { showPhoto = true } label: {
                            Label("Photo khata", systemImage: "camera")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(12)
                                .graphiteCard().foregroundColor(Graphite.ink)
                        }
                    }
                    Button {
                        Task { await askCloudAI() }
                    } label: {
                        Label(cloudBusy
                              ? "Asking cloud AI…"
                              : "Ask cloud AI (Gemini / NVIDIA)",
                              systemImage: "sparkles")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity).padding(12)
                            .graphiteCard().foregroundColor(Graphite.ink)
                    }
                    .disabled(cloudBusy
                              || text.trimmingCharacters(
                                  in: .whitespaces).isEmpty)
                    if let cloudNote {
                        Text(cloudNote)
                            .font(.subheadline)
                            .foregroundColor(Graphite.platinum)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    Text("Local Ask rules never guess a name, amount, or method. Cloud AI only proposes — you still check and Confirm. Keys: Settings → Cloud AI keys.")
                        .font(.caption).foregroundColor(Graphite.slate)
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showBatch) {
            BatchPasteView().environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showPhoto) {
            PhotoKhataView().environmentObject(store).graphiteSheet()
        }
    }

    /// Cloud AI call: proposal JSON -> canonical Ask text -> the
    /// same local parser + Confirm card as typed entries. A
    /// question gets a plain answer using only figures supplied
    /// from the loaded shop data.
    private func askCloudAI() async {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        cloudBusy = true
        cloudNote = nil
        defer { cloudBusy = false }
        let debtors = store.people
            .map { "\($0.name): Rs. \(Money.fmt(store.shownBalance($0)))" }
            .joined(separator: "; ")
        let vendors = store.vendors
            .map { "\($0.name): due Rs. \(Money.fmt(store.shownBilled($0) - store.shownPaid($0)))" }
            .joined(separator: "; ")
        let context = "Khata balances: \(debtors). Vendor dues: \(vendors). "
            + "Use only these figures; never invent a figure."
        do {
            let reply = try await CloudAI.ask(
                system: CloudAI.entrySystem + " " + context,
                user: query)
            if let json = CloudAIEntry.extractJSON(reply),
               let canonical = CloudAIEntry.canonicalText(json: json) {
                cloudNote = "Cloud AI read it as: \(canonical). "
                    + "Check the card below, then Confirm — nothing saved yet."
                let savedText = text
                text = canonical
                run()
                if entry == nil {
                    text = savedText
                    cloudNote = "Cloud AI proposed \"\(canonical)\" but "
                        + "the local rules could not match it safely. "
                        + "Nothing was guessed or saved."
                }
            } else if let json = CloudAIEntry.extractJSON(reply),
                      let answerText = LedgerJSON.string(json["answer"]),
                      !answerText.isEmpty {
                cloudNote = answerText
            } else {
                cloudNote = reply
            }
        } catch {
            cloudNote = error.localizedDescription
        }
    }

    // MARK: Run: search -> report -> entry

    private func run() {
        doneNote = nil
        duplicateNote = nil
        channel = nil
        wasoolFor = nil
        cashSource = nil
        let query = text.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return }
        let start = Date()
        defer {
            PerfTimings.shared.record(
                "ask parse",
                ms: Date().timeIntervalSince(start) * 1000)
        }
        if let brain = brainAnswer(query) {
            answer = brain
            hits = nil
            entry = nil
            return
        }
        if let found = ShopSearch.search(query: query,
                                         records: searchRecords()) {
            hits = found
            answer = nil
            entry = nil
            return
        }
        hits = nil
        if let report = ShopReports.answer(
            question: query, inputs: store.inputsWithPending,
            debtors: store.people.map {
                (name: $0.name, balance: store.shownBalance($0))
            },
            vendors: store.vendors.map {
                (name: $0.name, billed: store.shownBilled($0),
                 paid: store.shownPaid($0))
            }) {
            answer = report
            entry = nil
            return
        }
        answer = nil
        entry = AskParser.parse(
            applyAliases(query),
            customers: store.people.map {
                AskName(key: $0.key, name: $0.name)
            },
            vendors: store.vendors.map {
                AskName(key: $0.poKey ?? ("vendor:" + ($0.vendorKey ?? $0.name)),
                        name: $0.name)
            },
            products: store.shownProducts.map {
                AskProduct(key: $0.key, id: $0.id, name: $0.name,
                           price: $0.price, stock: $0.stock)
            })
        if let method = entry?.method {
            if method == "Cash" { channel = "cash" }
            else if DayEngine.isOnlineMethod(method) {
                channel = "online"
                if method != "Online" { onlineMethod = method }
            }
        }
    }

    /// Learned name aliases (local only): when the shopkeeper picks
    /// a candidate, the typed words are remembered for that person.
    private func applyAliases(_ query: String) -> String {
        let aliases = UserDefaults.standard
            .dictionary(forKey: "sspos_swift_ask_aliases")
            as? [String: String] ?? [:]
        var out = " " + query.lowercased() + " "
        for (alias, canonical) in aliases.sorted(
            by: { $0.key.count > $1.key.count }) {
            out = out.replacingOccurrences(
                of: " " + alias + " ",
                with: " " + canonical.lowercased() + " ")
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    private func rememberAlias(typed: String, canonical: String) {
        var aliases = UserDefaults.standard
            .dictionary(forKey: "sspos_swift_ask_aliases")
            as? [String: String] ?? [:]
        let key = NameMatch.normalize(typed)
        if key.count >= 2, key != NameMatch.normalize(canonical) {
            aliases[key] = canonical
            UserDefaults.standard.set(
                aliases, forKey: "sspos_swift_ask_aliases")
        }
    }

    private func searchRecords() -> [SearchRecord] {
        var records: [SearchRecord] = []
        for tx in store.shownTransactions {
            records.append(SearchRecord(
                kind: "sale",
                title: "Bill #\(tx.saleId) — \(Money.rs(tx.receipt.total))",
                names: tx.searchableText,
                amount: tx.receipt.total, day: tx.day,
                method: tx.receipt.paymentMethod))
        }
        for person in store.people {
            for e in person.entries {
                records.append(SearchRecord(
                    kind: e.isPayment ? "khata-payment" : "khata-loan",
                    title: "\(e.isPayment ? "Wasool" : "Udhaar") — \(person.name) \(Money.rs(e.amount))",
                    names: person.name, amount: e.amount,
                    day: e.day, method: e.method))
            }
        }
        for vendor in store.vendors {
            for bill in vendor.bills {
                records.append(SearchRecord(
                    kind: "vendor-bill",
                    title: "Bill — \(vendor.name) \(Money.rs(bill.amount))",
                    names: vendor.name, amount: bill.amount,
                    day: bill.day, method: bill.method))
            }
            for payment in vendor.payments {
                records.append(SearchRecord(
                    kind: "vendor-payment",
                    title: "Payment — \(vendor.name) \(Money.rs(payment.amount))",
                    names: vendor.name, amount: payment.amount,
                    day: payment.day, method: payment.method))
            }
        }
        for expense in store.expenses {
            records.append(SearchRecord(
                kind: "expense",
                title: "Kharcha — \(expense.description) \(Money.rs(expense.amount))",
                names: expense.description + " " + expense.category,
                amount: expense.amount, day: expense.day,
                method: expense.paymentMethod))
        }
        for movement in store.movements {
            records.append(SearchRecord(
                kind: "movement",
                title: "\(movement.kindLabel) \(Money.rs(movement.amount))",
                names: movement.kindLabel + " " + movement.note,
                amount: movement.amount, day: movement.day,
                method: movement.sourcePool == "online"
                    ? "Online" : "Cash"))
        }
        for adjustment in store.adjustments {
            records.append(SearchRecord(
                kind: "correction",
                title: "Correction \(Money.rs(adjustment.amount)) — \(adjustment.reason)",
                names: adjustment.reason, amount: abs(adjustment.amount),
                day: adjustment.day, method: "Cash"))
        }
        return records
    }

    private func searchResults(_ hits: [SearchRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("FOUND \(hits.count)")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            if hits.isEmpty {
                Text("Nothing matches those words in the records loaded. It was searched, not guessed — try a name, an amount, or a day.")
                    .foregroundColor(Graphite.platinum)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                Button {
                    switch hit.kind {
                    case "sale": store.requestedTab = "kharcha"
                    case "khata-loan", "khata-payment":
                        store.requestedTab = "khata"
                    case "vendor-bill", "vendor-payment":
                        store.requestedTab = "vendor"
                    default: store.requestedTab = "kharcha"
                    }
                } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).font(.subheadline.bold())
                        .foregroundColor(Graphite.ink)
                    Text((hit.day.map { Money.dayLabel($0) } ?? "")
                         + " · " + hit.method)
                        .font(.caption).foregroundColor(Graphite.slate)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
                }.buttonStyle(.plain)
            }
            Text("Tap a result to open that page.")
                .font(.caption).foregroundColor(Graphite.slateDim)
        }
    }

    /// Flutter brain question intents, answered from loaded
    /// figures with workings — never invented.
    private func brainAnswer(_ query: String) -> ReportAnswer? {
        let q = query.lowercased()
        let today = DayKey.todayPKT()
        let row = store.dashboardRows.first { $0.day == today }
        let debtors = store.people
            .map { (name: $0.name, balance: store.shownBalance($0)) }
            .filter { $0.balance > 0 }
            .sorted { $0.balance > $1.balance }
        let vendorDue = store.vendors
            .map { (name: $0.name, due: store.shownDue($0)) }
            .filter { $0.due > 0 }
            .sorted { $0.due > $1.due }
        func answer(_ title: String, _ body: String) -> ReportAnswer {
            ReportAnswer(title: title, body: body)
        }
        if q.contains("summary") || q.contains("brief") {
            guard let row else {
                return answer("Summary", "Figures still loading.")
            }
            return answer("Today summary",
                          ParityText.dailySummary(day: today, row: row))
        }
        if q.contains("debtor") || q == "debtors" {
            let total = debtors.reduce(0) { $0 + $1.balance }
            return answer("Khata debtors",
                          debtors.prefix(8).map {
                              "\($0.name): \(Money.rs($0.balance))"
                          }.joined(separator: "\n")
                          + "\nTotal due \(Money.rs(total)) from \(debtors.count) people.")
        }
        if q.contains("vendor due") || q == "due" {
            let total = vendorDue.reduce(0) { $0 + $1.due }
            return answer("Vendor due",
                          vendorDue.prefix(8).map {
                              "\($0.name): \(Money.rs($0.due))"
                          }.joined(separator: "\n")
                          + "\nTotal vendor due \(Money.rs(total)).")
        }
        if q.contains("order") {
            let low = store.products.filter { $0.stock <= 5 }
                .sorted { $0.stock < $1.stock }
            return answer("Smart order",
                          low.isEmpty ? "Nothing at 5 or below."
                          : low.prefix(10).map {
                              "\($0.name): \($0.stock) left"
                            }.joined(separator: "\n"))
        }
        if q.contains("price watch") || q.contains("margin") {
            let bad = store.products.filter {
                $0.costPrice > 0 && $0.price <= $0.costPrice
            }
            return answer("Price watch",
                          bad.isEmpty
                          ? "No item sells at or below cost."
                          : bad.prefix(10).map {
                              "\($0.name): sell \(Money.rs($0.price)) vs cost \(Money.rs($0.costPrice))"
                            }.joined(separator: "\n"))
        }
        if q.contains("cash check") || q.contains("cash on hand")
            || q.contains("pile") || q.contains("closing") {
            guard let row else {
                return answer("Cash check", "Figures still loading.")
            }
            let s = row.summary
            return answer("Cash check",
                          "Drawer \(Money.fmt(s.drawer)) + Pile \(Money.fmt(s.pile)) = Closing cash \(Money.fmt(s.closingCashBalance))\n"
                          + "Closing online \(Money.fmt(s.closingOnlineBalance))\n"
                          + (s.hasClosingRecord
                             ? "Closing saved today: cash take \(Money.fmt(s.closingCashTake)), online take \(Money.fmt(s.closingOnlineTake))."
                             : "No closing saved yet today."))
        }
        if q.contains("wasool") && q.contains("today") {
            let total = store.people.flatMap(\.entries)
                .filter { $0.isPayment && $0.day == today }
                .reduce(0) { $0 + $1.amount }
            return answer("Wasool today",
                          "Wasool received today: \(Money.rs(total)).")
        }
        return nil
    }

    // MARK: Confirm card

    @ViewBuilder
    private func confirmCard(_ entry: AskEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.confident ? "CHECK, THEN CONFIRM" : "NOT READY")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text(entry.preview)
                .font(.headline).foregroundColor(Graphite.ink)
            if let problem = entry.problem {
                Text(problem).font(.subheadline)
                    .foregroundColor(Graphite.danger)
            }
            if !entry.candidates.isEmpty {
                Text("Close matches — pick the right one:")
                    .font(.subheadline).foregroundColor(Graphite.slate)
                ForEach(entry.candidates, id: \.key) { candidate in
                    Button(candidate.name) {
                        pickCandidate(candidate)
                    }
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.success)
                }
            }
            if !entry.saleCandidates.isEmpty {
                Text("Which item?")
                    .font(.subheadline).foregroundColor(Graphite.slate)
                ForEach(entry.saleCandidates, id: \.key) { product in
                    Button("\(product.name) — \(Money.rs(product.price))") {
                        pickSaleProduct(product)
                    }
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.success)
                }
            }
            confirmPicks(entry)
            if let duplicateNote {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Possible duplicate")
                        .font(.headline).foregroundColor(Graphite.danger)
                    Text(duplicateNote
                         + " Flagged, never skipped. Confirm again only if it is a genuine second entry.")
                        .font(.subheadline).foregroundColor(Graphite.ink)
                    Button("Add anyway") {
                        Task { await confirm(duplicateAllowed: true) }
                    }
                    .font(.headline).foregroundColor(.black)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Graphite.platinum)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            Text(reasoningLine(entry))
                .font(.caption).foregroundColor(Graphite.slate)
            PrimaryButton(
                title: busy ? "Saving…" : "Confirm — save this entry",
                disabled: busy || !canConfirm(entry)) {
                if let warning = duplicateWarning(entry) {
                    duplicateNote = warning
                    return
                }
                Task { await confirm(duplicateAllowed: false) }
            }
            if !store.canWrite {
                Text("Read-only — sign in as the owner to save.")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    @ViewBuilder
    private func confirmPicks(_ entry: AskEntry) -> some View {
        switch entry.action {
        case .khataWasool:
            ChoiceRow(label: "Wasool received as", options: [
                ("cash", "Cash"), ("online", "Online"),
            ], selection: $channel)
            if channel == "online" {
                ChoiceRow(label: "Online method", options: [
                    ("Bank Transfer", "Bank"),
                    ("JazzCash", "JazzCash"),
                    ("EasyPaisa", "EasyPaisa"),
                    ("Card", "Card"),
                ], selection: $onlineMethod)
            }
            ChoiceRow(label: "This wasool is for", options: [
                ("today", "Today's credit"),
                ("older", "Older credit"),
            ], selection: $wasoolFor)
        case .expense, .sale:
            if entry.method == nil || entry.method == "Online" {
                ChoiceRow(label: entry.action == .sale
                            ? "Sale paid as" : "Kharcha paid as",
                          options: [("cash", "Cash"),
                                    ("online", "Online")],
                          selection: $channel)
                if channel == "online" {
                    ChoiceRow(label: "Online method", options: [
                        ("Bank Transfer", "Bank"),
                        ("JazzCash", "JazzCash"),
                        ("EasyPaisa", "EasyPaisa"),
                        ("Card", "Card"),
                    ], selection: $onlineMethod)
                }
            }
            if entry.action == .expense, let day = entry.day,
               day != DayKey.todayPKT() {
                Text("Past-day kharcha will be booked on \(Money.dayLabel(day)).")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
            if entry.action == .expense, channel == "cash" {
                ChoiceRow(label: "Cash came from", options: [
                    ("today", "Today's cash"),
                    ("previous", "Previous cash"),
                ], selection: $cashSource)
            }
        default:
            EmptyView()
        }
    }

    private func canConfirm(_ entry: AskEntry) -> Bool {
        guard entry.confident, store.canWrite else { return false }
        switch entry.action {
        case .khataWasool:
            return channel != nil && wasoolFor != nil
                && (channel != "online" || onlineMethod != nil)
        case .expense:
            if entry.method == nil || entry.method == "Online" {
                if channel == nil { return false }
                if channel == "cash" && cashSource == nil { return false }
            }
            if entry.method == "Cash" && cashSource == nil {
                return false
            }
            return true
        case .sale:
            if entry.method == nil || entry.method == "Online" {
                return channel != nil
            }
            return true
        default:
            return true
        }
    }

    private func duplicateWarning(_ entry: AskEntry) -> String? {
        guard let amount = entry.amount else { return nil }
        let day = entry.day ?? DayKey.todayPKT()
        switch entry.action {
        case .khataLoan, .khataWasool:
            guard let key = entry.entityKey,
                  let person = store.person(key: key) else { return nil }
            return DuplicateCheck.khata(
                entries: person.entries, amount: amount, day: day,
                type: entry.action == .khataLoan ? "LOAN" : "PAYMENT")?
                .detail
        case .vendorBill, .vendorPayment, .vendorOrder:
            guard let account = vendorAccount(entry) else { return nil }
            if entry.action == .vendorBill || entry.action == .vendorOrder {
                return DuplicateCheck.vendorBill(
                    bills: account.bills, amount: amount, day: day)?.detail
            }
            return DuplicateCheck.vendorPayment(
                payments: account.payments, amount: amount, day: day,
                method: entry.method ?? "Cash")?.detail
        default:
            return nil
        }
    }

    private func vendorAccount(_ entry: AskEntry) -> VendorAccount? {
        guard let key = entry.entityKey else { return nil }
        return store.vendors.first {
            $0.poKey == key
                || ("vendor:" + ($0.vendorKey ?? $0.name)) == key
        }
    }

    private func pickCandidate(_ candidate: AskName) {
        guard var current = entry else { return }
        rememberAlias(typed: text, canonical: candidate.name)
        current.entityKey = candidate.key
        current.entityName = candidate.name
        current.candidates = []
        current.confident = current.amount != nil
        current.problem = nil
        current.preview = previewLine(current)
        entry = current
    }

    private func pickSaleProduct(_ product: AskProduct) {
        guard var current = entry else { return }
        current.saleProduct = product
        current.saleCandidates = []
        current.confident = true
        current.problem = nil
        current.preview = previewLine(current)
        entry = current
    }

    private func previewLine(_ entry: AskEntry) -> String {
        let amt = Money.rs(entry.amount ?? 0)
        switch entry.action {
        case .khataLoan:
            return "Add \(amt) udhaar to \(entry.entityName ?? "")"
        case .khataWasool:
            return "Record \(amt) wasool from \(entry.entityName ?? "")"
        case .vendorBill:
            return "Add \(amt) bill to \(entry.entityName ?? "")'s account"
        case .vendorPayment:
            return "Pay \(amt) to \(entry.entityName ?? "")"
        case .vendorOrder:
            return "Order \(amt) stock from \(entry.entityName ?? "") (bill, pay later)"
        case .sale:
            return "Sell \(entry.saleQty) × \(entry.saleProduct?.name ?? "") — \(amt)"
        default:
            return entry.preview
        }
    }

    private func reasoningLine(_ entry: AskEntry) -> String {
        let amt = entry.amount ?? 0
        switch entry.action {
        case .khataLoan, .khataWasool:
            if let key = entry.entityKey,
               let person = store.person(key: key) {
                let before = person.balance
                let after = entry.action == .khataLoan
                    ? before + amt : before - amt
                return "Why: matched \(person.name) exactly. Balance \(Money.fmt(before)) → \(Money.fmt(after)). Nothing writes until Confirm."
            }
        case .vendorBill, .vendorPayment, .vendorOrder:
            if let account = vendorAccount(entry) {
                let before = account.due
                let after = entry.action == .vendorPayment
                    ? before - amt : before + amt
                return "Why: matched \(account.name) exactly. Due \(Money.fmt(before)) → \(Money.fmt(after)). Nothing writes until Confirm."
            }
        default:
            break
        }
        return "Why: parsed from your words. Nothing writes until Confirm; unknown names are never guessed."
    }

    private func confirm(duplicateAllowed: Bool) async {
        guard let entry, let amount = entry.amount else { return }
        busy = true
        defer { busy = false }
        duplicateNote = nil
        let bookDay = entry.day == DayKey.todayPKT() ? nil : entry.day
        var ok = false
        switch entry.action {
        case .khataLoan:
            guard let key = entry.entityKey,
                  let person = store.person(key: key) else { return }
            ok = await store.addKhataEntry(
                personKey: person.key, personName: person.name,
                type: "LOAN", amount: amount, method: "Khata (Udhaar)",
                notes: "Ask: \(text)", bookDay: bookDay,
                wasoolFor: nil, duplicateAllowed: duplicateAllowed)
        case .khataWasool:
            guard let key = entry.entityKey,
                  let person = store.person(key: key),
                  let wasoolFor else { return }
            let method = channel == "online"
                ? (onlineMethod ?? "Bank Transfer") : "Cash"
            ok = await store.addKhataEntry(
                personKey: person.key, personName: person.name,
                type: "PAYMENT", amount: amount, method: method,
                notes: "Ask: \(text)", bookDay: bookDay,
                wasoolFor: wasoolFor,
                duplicateAllowed: duplicateAllowed)
        case .vendorBill:
            guard let account = vendorAccount(entry) else { return }
            if account.poKey != nil {
                ok = await store.addVendorBill(
                    account: account, amount: amount,
                    notes: "Ask: \(text)", bookDay: bookDay,
                    duplicateAllowed: duplicateAllowed)
            } else {
                ok = await store.addVendor(
                    name: account.name, contact: account.contact,
                    category: account.category, firstBill: amount,
                    firstPayment: 0, paymentMethod: "Cash",
                    bookDay: bookDay)
            }
        case .vendorOrder:
            guard let account = vendorAccount(entry) else { return }
            if account.poKey != nil {
                ok = await store.addVendorBill(
                    account: account, amount: amount,
                    notes: "Ask order: \(text)", bookDay: bookDay,
                    duplicateAllowed: duplicateAllowed)
            } else {
                ok = await store.addVendor(
                    name: account.name, contact: account.contact,
                    category: account.category, firstBill: amount,
                    firstPayment: 0, paymentMethod: "Cash",
                    bookDay: bookDay)
            }
        case .vendorPayment:
            guard let account = vendorAccount(entry) else { return }
            let method = entry.method == "Online"
                ? (onlineMethod ?? "Bank Transfer")
                : (entry.method ?? "Cash")
            if account.poKey != nil {
                ok = await store.addVendorPayment(
                    account: account, amount: amount, method: method,
                    notes: "Ask: \(text)", bookDay: bookDay,
                    duplicateAllowed: duplicateAllowed)
            } else {
                ok = await store.addVendor(
                    name: account.name, contact: account.contact,
                    category: account.category, firstBill: 0,
                    firstPayment: amount, paymentMethod: method,
                    bookDay: bookDay)
            }
        case .expense:
            let method: String
            var savedCash = false
            if let named = entry.method, named != "Online" {
                method = named == "Cash (Previous Day)" ? "Cash" : named
                savedCash = named == "Cash (Previous Day)"
                    || cashSource == "previous"
            } else if channel == "online" {
                method = onlineMethod ?? "Bank Transfer"
            } else {
                method = "Cash"
                savedCash = cashSource == "previous"
            }
            ok = await store.addExpense(
                amount: amount,
                description: entry.expenseLabel ?? "expense",
                category: "General", method: method,
                savedCash: savedCash, bookDay: bookDay)
        case .sale:
            guard let product = entry.saleProduct,
                  let unitPrice = entry.saleUnitPrice else { return }
            let row = store.shownProducts.first { $0.key == product.key }
            let line = CartLine(
                productKey: product.key, productId: product.id,
                name: product.name, barcode: row?.barcode ?? "",
                category: row?.category ?? "General",
                price: unitPrice, qty: entry.saleQty)
            let method: String
            if let named = entry.method, named != "Online" {
                method = named
            } else if channel == "online" {
                method = onlineMethod ?? "Bank Transfer"
            } else {
                method = "Cash"
            }
            let customer = entry.saleCustomerKey.flatMap {
                store.person(key: $0)
            }
            let outcome = await store.checkout(
                lines: [line], discount: 0,
                legs: [CheckoutLeg(method: method, amount: amount)],
                tendered: amount, customer: customer, quickName: nil)
            ok = outcome != nil
        default:
            return
        }
        if ok {
            doneNote = "Done — \(entry.preview). Saved means proven on the server; if it shows Pending it is counted and will send with the same key."
            self.entry = nil
            text = ""
        }
    }
}
