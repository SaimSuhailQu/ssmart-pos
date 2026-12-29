import Foundation

// MARK: - Phase 5 core: Ask/brain-local, reports, search, ASCII
// catalogue, items-to-bring, backup preview, timings, checklist,
// access lists, photo-khata OCR text, licensing read.
//
// Pure Foundation ports of the Flutter modules:
//   core/commands/command_parser.dart (rule parser, no cloud AI)
//   core/brain/brain_reports.dart + brain_search.dart (scoped)
//   core/theme/ascii_wave_background.dart (full catalogue + fields)
//   models/item_to_bring.dart, core/utils/full_data_export.dart,
//   core/utils/perf_timings.dart, core/utils/shop_setup_checklist.dart
//   services/allowed_admins_service.dart + access_requests_service.dart
//   core/brain/brain_khata_photo.dart (review rules; OCR is on-device
//   Vision in the app layer, never a faked cloud read)
//   core/licensing/license_state.dart (read-only state shape)
//
// Nothing here writes, fetches, or invents a figure. Every entry the
// Ask parser proposes still needs the shopkeeper's explicit Confirm
// in the UI, and every write goes through the Phase 3/4 verified
// paths. CI runs Tests/Phase5CoreTests with mocks only.

// MARK: - Name matching (command_parser.dart scoreNameMatch)

public enum NameMatch {
    /// Lowercase, letters and spaces only, single spaces.
    public static func normalize(_ s: String) -> String {
        let kept = s.lowercased().unicodeScalars.filter {
            ($0.value >= 97 && $0.value <= 122) || $0 == " "
        }
        return String(String.UnicodeScalarView(kept))
            .split(separator: " ").joined(separator: " ")
    }

    /// Exact 1.0, substring 0.85, else token-overlap + edit-distance
    /// blend. An empty query never matches (v2.7.124 rule).
    public static func score(query: String, name: String) -> Double {
        let q = normalize(query)
        let n = normalize(name)
        if q.isEmpty || n.isEmpty { return 0 }
        if n == q { return 1 }
        if n.contains(q) || q.contains(n) { return 0.85 }
        let at = Set(q.split(separator: " ").map(String.init))
        let bt = Set(n.split(separator: " ").map(String.init))
        let overlap = Double(at.intersection(bt).count)
            / Double(max(1, at.union(bt).count))
        let dist = levenshtein(q, n)
        let edit = 1 - Double(dist) / Double(max(q.count, n.count))
        return overlap * 0.6 + edit * 0.4
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let ac = Array(a), bc = Array(b)
        if ac.isEmpty { return bc.count }
        if bc.isEmpty { return ac.count }
        var prev = Array(0...bc.count)
        for i in 1...ac.count {
            var curr = [i] + Array(repeating: 0, count: bc.count)
            for j in 1...bc.count {
                curr[j] = ac[i - 1] == bc[j - 1]
                    ? prev[j - 1]
                    : 1 + min(prev[j], curr[j - 1], prev[j - 1])
            }
            prev = curr
        }
        return prev[bc.count]
    }
}

// MARK: - Ask local entry parser (command_parser.dart, scoped port)

public struct AskName {
    public var key: String
    public var name: String
    public init(key: String, name: String) { self.key = key; self.name = name }
}

public struct AskProduct {
    public var key: String
    public var id: Int64
    public var name: String
    public var price: Double
    public var stock: Int
    public init(key: String, id: Int64, name: String,
                price: Double, stock: Int) {
        self.key = key; self.id = id; self.name = name
        self.price = price; self.stock = stock
    }
}

public enum AskAction: String {
    case khataLoan, khataWasool, vendorBill, vendorPayment, vendorOrder
    case expense, sale, unknown
}

/// One proposed entry. `confident` is true only when action + entity
/// + amount all resolved; otherwise `problem` says plainly what is
/// missing and Confirm stays blocked. Candidates are picks for the
/// shopkeeper — a close rival is never guessed.
public struct AskEntry {
    public var action: AskAction = .unknown
    public var entityKey: String?
    public var entityName: String?
    public var candidates: [AskName] = []
    public var amount: Double?
    /// Canonical method the words named, nil when they named none
    /// (the card then asks — never a silent Cash).
    public var method: String?
    public var day: DayKey?
    public var preview: String = ""
    public var confident: Bool = false
    public var problem: String?
    // Sale only.
    public var saleProduct: AskProduct?
    public var saleCandidates: [AskProduct] = []
    public var saleQty: Int = 1
    public var saleUnitPrice: Double?
    public var saleCustomerKey: String?
    public var saleCustomerName: String?
    public var expenseLabel: String?
}

public enum AskParser {
    static let loanWords: Set<String> = [
        "loan", "udhaar", "udhar", "qarza", "qarz", "karz", "diya",
        "diye", "dia", "dena", "deni", "debit",
    ]
    static let wasoolWords: Set<String> = [
        "wasool", "wasuli", "wasooli", "vasool", "received", "receive",
        "collection", "jama", "liya", "wapas",
    ]
    static let orderWords: Set<String> = ["order", "po", "purchase", "maal", "stock"]
    static let payWords: Set<String> = ["pay", "paid", "payment", "payments", "ada", "adaigi"]
    static let billWords: Set<String> = ["bill", "bills", "invoice"]
    static let expenseWords: Set<String> = [
        "expense", "kharcha", "kharch", "rent", "salary",
        "utilities", "chaai", "chai", "bijli", "gas",
    ]
    static let saleWords: Set<String> = [
        "sold", "sell", "sale", "becha", "bech", "bechna", "beche", "bechay",
    ]
    static let khataWords: Set<String> = ["khata", "udhaar", "udhar", "credit"]
    static let tailFillers: Set<String> = [
        "paisay", "paisa", "rupees", "rupee", "got", "hua", "hue",
        "gaya", "gayi", "kiya", "kar", "hai", "ko", "ka", "ki", "se",
        "ne", "each", "per",
    ]
    /// Trailing method phrases, longest first (command_parser tail).
    static let tailMethods: [(String, String)] = [
        ("cash previous day", "Cash (Previous Day)"),
        ("previous day cash", "Cash (Previous Day)"),
        ("previous cash", "Cash (Previous Day)"),
        ("bank transfer", "Bank Transfer"),
        ("jazz cash", "JazzCash"),
        ("easy paisa", "EasyPaisa"),
        ("jazzcash", "JazzCash"),
        ("easypaisa", "EasyPaisa"),
        ("cheque", "Cheque"),
        ("check", "Cheque"),
        ("online", "Online"),
        ("bank", "Bank Transfer"),
        ("card", "Card"),
        ("cash", "Cash"),
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
    static func hasWord(_ text: String, _ set: Set<String>) -> Bool {
        !Set(words(text)).isDisjoint(with: set)
    }

    static func unknown(_ problem: String) -> AskEntry {
        var e = AskEntry()
        e.problem = problem
        e.preview = problem
        return e
    }

    public static func parse(_ raw: String,
                             customers: [AskName],
                             vendors: [AskName],
                             products: [AskProduct],
                             today: DayKey = DayKey.todayPKT()) -> AskEntry {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty {
            return unknown("Type an entry, e.g. \"jamshad mamu loan 700\"")
        }
        // 1. Date: explicit DD-MM-YYYY / YYYY-MM-DD, else yesterday.
        // "kal" is deliberately not a date word (yesterday/tomorrow).
        var day: DayKey?
        if let (found, range) = explicitDate(in: working) {
            guard let parsed = found else {
                return unknown("Could not read that date — use DD-MM-YYYY, e.g. \"02-12-2026\".")
            }
            if parsed > today {
                return unknown("That date is in the future — entries can only be dated today or earlier.")
            }
            day = parsed
            working.replaceSubrange(range, with: " ")
        } else if hasWord(working, ["yesterday"]) {
            day = today.adding(days: -1)
            working = removeWord(working, "yesterday")
        }
        // 1b. Trailing method words sit after the amount.
        var tailMethod: String?
        var stripped = true
        while stripped {
            stripped = false
            let lower = working.lowercased()
                .trimmingCharacters(in: .whitespaces)
            for (phrase, method) in tailMethods {
                if lower == phrase || lower.hasSuffix(" " + phrase) {
                    if tailMethod == nil { tailMethod = method }
                    working = String(working.dropLast(phrase.count))
                        .trimmingCharacters(in: .whitespaces)
                    stripped = true
                    break
                }
            }
        }
        // 2. Amount = last number token (700 / 7,000 / 2.5k / 500rs /
        // 500/-), optionally followed by a tail of ONLY known words.
        let amountParse = parseAmountTail(working)
        var amount: Double?
        var rest: String
        var combined: String
        if let amountParse {
            amount = amountParse.amount
            rest = amountParse.rest.lowercased()
            combined = (rest + " " + amountParse.tail).lowercased()
            if rest.trimmingCharacters(in: .whitespaces).isEmpty {
                return unknown("Who is this for? Add a name, e.g. \"jamshad mamu loan 700\"")
            }
        } else {
            if !hasWord(working, saleWords) {
                return unknown("No amount found — end with a number, e.g. \"… 700\"")
            }
            rest = working.lowercased()
            combined = rest
        }
        // 3. Action keyword.
        let hasBill = hasWord(combined, billWords)
        var action = detectAction(combined)
        let gotPending = action == .unknown && !hasBill
            && hasWord(combined, ["got"])
        if action == .unknown && !hasBill && !gotPending {
            return unknown("Unknown action — use loan/udhaar, wasool, order, pay, bill, kharcha, or sold.")
        }
        if action == .sale {
            return parseSale(rest: combined, tailMethod: tailMethod,
                             amount: amount, day: day,
                             customers: customers, products: products)
        }
        guard let amount, amount > 0 else {
            return unknown("Could not read the amount.")
        }
        let namePart = stripKeywords(combined)
        // 4. Method named anywhere in the words.
        let namedMethod = tailMethod ?? detectMethod(combined)
        // 5. "got" / "bill" resolve by who matches.
        if gotPending || hasBill {
            let cust = rank(namePart, customers)
            let vend = rank(namePart, vendors)
            if gotPending {
                if let v = vend.first, cust.first == nil
                    || scoreOf(namePart, v) >= scoreOf(namePart, cust.first!) {
                    action = .vendorPayment
                } else if cust.first != nil {
                    action = .khataLoan
                } else {
                    return unknown("Who got it? The name did not match a customer or vendor.")
                }
            } else {
                // bill: vendor bill when a vendor matches, else expense.
                action = vend.first != nil ? .vendorBill : .expense
            }
        }
        var entry = AskEntry()
        entry.action = action
        entry.amount = amount
        entry.day = day
        let amt = fmt(amount)
        let dateSuffix = day.map { " on \(dayLabel($0))" } ?? ""
        switch action {
        case .khataLoan, .khataWasool:
            let ranked = rank(namePart, customers)
            guard let best = ranked.first else {
                return unknown("No khata customer matches \"\(namePart)\" — check the spelling, or add them in Khata first. Nothing was guessed.")
            }
            entry.entityKey = best.key
            entry.entityName = best.name
            entry.candidates = Array(ranked.dropFirst().prefix(3))
            entry.method = action == .khataWasool ? namedMethod : "Khata (Udhaar)"
            entry.preview = action == .khataLoan
                ? "Add Rs. \(amt) udhaar to \(best.name)\(dateSuffix)"
                : "Record Rs. \(amt) wasool from \(best.name)\(dateSuffix)"
            entry.confident = true
        case .vendorBill, .vendorPayment, .vendorOrder:
            let ranked = rank(namePart, vendors)
            guard let best = ranked.first else {
                return unknown("No vendor matches \"\(namePart)\" — check the spelling, or add the vendor first. Nothing was guessed.")
            }
            entry.entityKey = best.key
            entry.entityName = best.name
            entry.candidates = Array(ranked.dropFirst().prefix(3))
            entry.method = action == .vendorPayment
                ? (namedMethod ?? "Cash") : nil
            entry.preview = action == .vendorOrder
                ? "Order Rs. \(amt) stock from \(best.name) (bill, pay later)\(dateSuffix)"
                : action == .vendorBill
                ? "Add Rs. \(amt) bill to \(best.name)'s account\(dateSuffix)"
                : "Pay Rs. \(amt) to \(best.name) (\(entry.method ?? "Cash"))\(dateSuffix)"
            entry.confident = true
        case .expense:
            let label = namePart.isEmpty ? "expense" : namePart
            entry.expenseLabel = label
            entry.entityName = label
            entry.method = namedMethod
            entry.preview = "Record Rs. \(amt) kharcha (\(label))\(dateSuffix)"
            entry.confident = true
        default:
            return unknown("Unknown action.")
        }
        return entry
    }

    static func detectAction(_ rest: String) -> AskAction {
        if rest.contains("payment received") { return .khataWasool }
        if hasWord(rest, saleWords) { return .sale }
        if hasWord(rest, payWords) { return .vendorPayment }
        if hasWord(rest, loanWords) { return .khataLoan }
        if hasWord(rest, wasoolWords) { return .khataWasool }
        if hasWord(rest, orderWords) { return .vendorOrderBill }
        if hasWord(rest, expenseWords) { return .expense }
        return .unknown
    }

    static func detectMethod(_ rest: String) -> String? {
        let lower = " " + rest.lowercased() + " "
        for (phrase, method) in tailMethods
        where lower.contains(" " + phrase + " ") {
            return method
        }
        return nil
    }

    static func scoreOf(_ query: String, _ entry: AskName) -> Double {
        NameMatch.score(query: query, name: entry.name)
    }

    /// Best-first matches at/above the 0.55 bar (Flutter rule).
    static func rank(_ query: String, _ pool: [AskName]) -> [AskName] {
        pool.map { ($0, scoreOf(query, $0)) }
            .filter { $0.1 >= 0.55 }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    static func stripKeywords(_ rest: String) -> String {
        var out = " " + rest.lowercased() + " "
        var phrases = Array(loanWords) + Array(wasoolWords)
            + Array(orderWords) + Array(payWords) + Array(billWords)
            + Array(expenseWords) + Array(saleWords) + [
                "payment received", "cash previous day", "previous day",
                "bank transfer", "jazz cash", "easy paisa", "tomorrow",
                "online", "bank", "jazzcash", "easypaisa", "cheque",
                "check", "cash", "in hand", "through", "card", "via",
                "by", "for", "to", "on", "credit", "khata", "each",
                "per", "paisay", "paisa", "rupees", "rupee", "got",
                "hua", "hue", "gaya", "gayi", "kiya", "kar", "hai",
                "ko", "ka", "ki", "se", "ne",
            ]
        phrases.sort { $0.count > $1.count }
        for phrase in phrases {
            out = out.replacingOccurrences(of: " " + phrase + " ",
                                           with: " ")
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    static func removeWord(_ text: String, _ word: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: word, with: " ")
    }

    /// Explicit date anywhere; returns (parsed-or-nil, range) when a
    /// date-shaped token exists, nil when none does.
    static func explicitDate(in text: String)
        -> (DayKey?, Range<String.Index>)? {
        let patterns = [
            "\\b(\\d{1,2})[-/](\\d{1,2})[-/](\\d{4})\\b",
            "\\b(\\d{4})[-/](\\d{1,2})[-/](\\d{1,2})\\b",
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(
                    in: text,
                    range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text)
            else { continue }
            func group(_ i: Int) -> Int {
                guard let r = Range(match.range(at: i), in: text)
                else { return 0 }
                return Int(text[r]) ?? 0
            }
            let y = index == 0 ? group(3) : group(1)
            let mo = group(2)
            let d = index == 0 ? group(1) : group(3)
            guard (1...12).contains(mo), (1...31).contains(d),
                  isRealDate(year: y, month: mo, day: d)
            else { return (nil, range) }
            return (DayKey(y, mo, d), range)
        }
        return nil
    }

    static func isRealDate(year: Int, month: Int, day: Int) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let date = cal.date(from: DateComponents(
            year: year, month: month, day: day)) else { return false }
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return c.year == year && c.month == month && c.day == day
    }

    struct AmountTail { var amount: Double; var rest: String; var tail: String }

    /// Last amount token + optional known-words tail, mirroring the
    /// Dart _amountPattern. A tail with any unknown word fails the
    /// whole parse instead of mis-parsing.
    static func parseAmountTail(_ text: String) -> AmountTail? {
        let known = loanWords.union(wasoolWords).union(orderWords)
            .union(billWords).union(expenseWords).union(tailFillers)
            .union(payWords).union(saleWords)
        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }
        // Walk from the end collecting known tail words.
        var tailWords: [String] = []
        var i = tokens.count - 1
        while i >= 0 {
            let w = tokens[i].lowercased()
            if known.contains(w) {
                tailWords.insert(w, at: 0)
                i -= 1
            } else if w == "received", i > 0,
                      tokens[i - 1].lowercased() == "payment" {
                tailWords.insert("payment received", at: 0)
                i -= 2
            } else { break }
        }
        guard i >= 0 else { return nil }
        var token = tokens[i].lowercased()
        var multiplier = 1.0
        if token.hasSuffix("k"), token.count > 1,
           Double(token.dropLast().replacingOccurrences(of: ",", with: "")) != nil {
            multiplier = 1000
            token = String(token.dropLast())
        } else if token.hasSuffix("rs") {
            token = String(token.dropLast(2))
        } else if token.hasSuffix("rps") {
            token = String(token.dropLast(3))
        } else if token.hasSuffix("/-") {
            token = String(token.dropLast(2))
        }
        // A bare suffix token ("500 rs") — amount is the token before.
        if token.isEmpty || ["rs", "rps", "/-"].contains(tokens[i].lowercased()) {
            guard i > 0 else { return nil }
            i -= 1
            token = tokens[i].lowercased()
                .replacingOccurrences(of: ",", with: "")
        } else {
            token = token.replacingOccurrences(of: ",", with: "")
        }
        guard let value = Double(token), value > 0,
              token.first?.isNumber == true else { return nil }
        let rest = tokens[..<i].joined(separator: " ")
        return AmountTail(amount: value * multiplier, rest: rest,
                          tail: tailWords.joined(separator: " "))
    }

    static func parseSale(rest: String, tailMethod: String?,
                          amount: Double?, day: DayKey?,
                          customers: [AskName],
                          products: [AskProduct]) -> AskEntry {
        let perUnit = hasWord(rest, ["each", "per"])
        let isKhata = hasWord(rest, khataWords)
        var namePart = stripKeywords(rest)
        var customer: AskName?
        if isKhata {
            // Best contiguous word run against customers (Flutter).
            let ws = namePart.split(separator: " ").map(String.init)
            var best: AskName?
            var bestScore = 0.0, bestLen = 0, bestStart = -1
            if !ws.isEmpty {
                for len in stride(from: ws.count, through: 1, by: -1) {
                    for start in 0...(ws.count - len) {
                        let window = ws[start..<(start + len)]
                            .joined(separator: " ")
                        for c in customers {
                            let s = NameMatch.score(query: window,
                                                    name: c.name)
                            if s < 0.55 { continue }
                            if s > bestScore
                                || (s == bestScore && len > bestLen)
                                || (s == bestScore && len == bestLen
                                    && start > bestStart) {
                                best = c; bestScore = s
                                bestLen = len; bestStart = start
                            }
                        }
                    }
                }
            }
            guard let found = best else {
                return unknown("Who is this on credit for? Add their name, e.g. \"sold 2 atta udhaar to Jamshad 500\".")
            }
            customer = found
            var remaining = ws
            remaining.removeSubrange(bestStart..<(bestStart + bestLen))
            namePart = remaining.joined(separator: " ")
        }
        var qty = 1
        var itemPart = namePart
        let tokens = itemPart.split(separator: " ").map(String.init)
        if let first = tokens.first, let n = Int(first) {
            qty = n
            itemPart = tokens.dropFirst().joined(separator: " ")
        } else if tokens.count > 1, let last = tokens.last,
                  let n = Int(last),
                  !rankProducts(tokens.dropLast().joined(separator: " "),
                                products).isEmpty {
            qty = n
            itemPart = tokens.dropLast().joined(separator: " ")
        }
        if qty <= 0 { qty = 1 }
        if itemPart.trimmingCharacters(in: .whitespaces).isEmpty {
            return unknown("What did you sell? Add an item, e.g. \"sold 2 atta for 500\".")
        }
        if products.isEmpty {
            return unknown("No catalog loaded yet — open Bill once so items load, then try again.")
        }
        let ranked = rankProducts(itemPart, products)
        guard let best = ranked.first else {
            return unknown("No match for \"\(itemPart)\" in the catalog — check the spelling or add it first.")
        }
        let second = ranked.count > 1 ? ranked[1] : nil
        let ambiguous = (second != nil && best.1 - second!.1 < 0.10)
            || best.1 < 0.75
        var unitPrice: Double
        var total: Double
        if let amount {
            unitPrice = round2(perUnit ? amount : amount / Double(qty))
            total = round2(unitPrice * Double(qty))
        } else {
            unitPrice = round2(best.0.price)
            if unitPrice <= 0 {
                return unknown("\(best.0.name) has no price in the catalog — add a price first.")
            }
            total = round2(unitPrice * Double(qty))
        }
        var entry = AskEntry()
        entry.action = .sale
        entry.amount = total
        entry.day = day
        entry.saleProduct = best.0
        entry.saleCandidates = ambiguous
            ? ranked.prefix(4).map { $0.0 } : []
        entry.saleQty = qty
        entry.saleUnitPrice = unitPrice
        entry.saleCustomerKey = customer?.key
        entry.saleCustomerName = customer?.name
        entry.method = isKhata ? "Khata (Udhaar)"
            : (tailMethod ?? detectMethod(rest))
        entry.preview = "Sell \(qty) × \(best.0.name) — Rs. \(fmt(total))"
            + (customer.map { " on khata to \($0.name)" } ?? "")
        entry.confident = !ambiguous
        if ambiguous {
            entry.problem = "Which item? Pick the exact one — it is never guessed."
        }
        if day != nil {
            entry.confident = false
            entry.problem = "A word-sale books today only here — use Bill for a past-day sale, or remove the date."
        }
        return entry
    }

    static func rankProducts(_ query: String, _ pool: [AskProduct])
        -> [(AskProduct, Double)] {
        pool.map { ($0, NameMatch.score(query: query, name: $0.name)) }
            .filter { $0.1 >= 0.55 }
            .sorted { $0.1 > $1.1 }
    }

    static func round2(_ v: Double) -> Double {
        (v * 100).rounded() / 100
    }
    public static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v.rounded()))
            : String(format: "%.2f", v)
    }
    public static func dayLabel(_ day: DayKey) -> String {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let name = (1...12).contains(day.month) ? months[day.month - 1] : "?"
        return "\(day.day) \(name) \(day.year)"
    }
}

// Vendor order/bill share one write path in Swift (add bill on the
// open PO), exactly as the Flutter executor merges them.
extension AskAction {
    static var vendorOrderBill: AskAction { .vendorOrder }
}

// MARK: - Reports by words (brain_reports.dart, scoped port)
//
// Deterministic on-device answers over the same day engine the hero
// uses. Every answer states its range and how it was counted; a
// question it cannot answer says so — never an invented figure.

public struct ReportAnswer {
    public var title: String
    public var body: String
}

public enum ShopReports {
    struct Window { var label: String; var days: [DayKey] }

    static func window(for text: String, today: DayKey) -> Window {
        let lower = text.lowercased()
        if lower.contains("yesterday") {
            return Window(label: "yesterday (\(AskParser.dayLabel(today.adding(days: -1))))",
                          days: [today.adding(days: -1)])
        }
        if lower.contains("last month") {
            let firstThis = today.monthStart
            let lastPrev = firstThis.adding(days: -1)
            var days: [DayKey] = []
            var d = lastPrev.monthStart
            while d <= lastPrev { days.append(d); d = d.adding(days: 1) }
            return Window(label: "last month (\(AskParser.dayLabel(days.first!)) – \(AskParser.dayLabel(lastPrev)))",
                          days: days)
        }
        if lower.contains("this month") {
            var days: [DayKey] = []
            var d = today.monthStart
            while d <= today { days.append(d); d = d.adding(days: 1) }
            return Window(label: "this month (\(AskParser.dayLabel(today.monthStart)) – \(AskParser.dayLabel(today)))",
                          days: days)
        }
        if lower.contains("last week") || lower.contains("this week")
            || lower.contains("7 days") || lower.contains("seven days") {
            let days = (0..<7).map { today.adding(days: $0 - 6) }
            return Window(label: "last 7 days (\(AskParser.dayLabel(days.first!)) – \(AskParser.dayLabel(today)))",
                          days: days)
        }
        return Window(label: "today (\(AskParser.dayLabel(today)))",
                      days: [today])
    }

    static func totals(_ day: DayKey, _ inputs: ShopInputs)
        -> (DashboardTotals, DaySummary) {
        let s = DayEngine.summarize(day: day, inputs: inputs)
        let t = DayEngine.dashboardTotals(
            day: day, inputs: inputs,
            openingCash: s.openingCash, openingOnline: s.openingOnline)
        return (t, s)
    }

    /// Nil when the words are not a report question this module can
    /// answer from the data it has.
    public static func answer(
        question: String, inputs: ShopInputs,
        debtors: [(name: String, balance: Double)],
        vendors: [(name: String, billed: Double, paid: Double)],
        today: DayKey = DayKey.todayPKT()) -> ReportAnswer? {
        let q = question.lowercased()
        let win = window(for: q, today: today)
        let rs = { (v: Double) in "Rs. " + AskParser.fmt(v.rounded()) }

        if q.contains("biggest debtor") || q.contains("most udhaar")
            || q.contains("owes the most") || q.contains("top debtor") {
            let ranked = debtors.filter { $0.balance > 0.005 }
                .sorted { $0.balance > $1.balance }
            guard let top = ranked.first else {
                return ReportAnswer(
                    title: "Biggest debtor",
                    body: "No one owes udhaar right now — every khata balance is clear or in advance.")
            }
            let rest = ranked.dropFirst().prefix(4)
                .map { "\($0.name) \(rs($0.balance))" }
                .joined(separator: ", ")
            return ReportAnswer(
                title: "Biggest debtor",
                body: "\(top.name) owes the most: \(rs(top.balance))."
                    + (rest.isEmpty ? "" : " Next: \(rest).")
                    + " Counted from each khata ledger balance.")
        }
        if q.contains("best day") {
            var best: (DayKey, Double)?
            for day in win.days {
                let sale = totals(day, inputs).0.totalSale
                if best == nil || sale > best!.1 { best = (day, sale) }
            }
            guard let best, best.1 > 0 else {
                return ReportAnswer(
                    title: "Best day",
                    body: "No sale recorded in \(win.label), so there is no best day to name.")
            }
            return ReportAnswer(
                title: "Best day",
                body: "\(AskParser.dayLabel(best.0)) was the best day in \(win.label): TOTAL SALE \(rs(best.1)), same unified day model as the dashboard hero.")
        }
        if q.contains("paid to") || q.contains("pay to")
            || q.contains("given to") && q.contains("vendor") {
            // Vendor named in the words, matched with the same scorer.
            let namePart = AskParser.stripKeywords(
                q.replacingOccurrences(of: "how much", with: " ")
                    .replacingOccurrences(of: "did i", with: " ")
                    .replacingOccurrences(of: "paid to", with: " ")
                    .replacingOccurrences(of: "pay to", with: " "))
            let scored = vendors
                .map { ($0, NameMatch.score(query: namePart, name: $0.name)) }
                .filter { $0.1 >= 0.55 }
                .sorted { $0.1 > $1.1 }
            guard let best = scored.first else {
                return ReportAnswer(
                    title: "Vendor paid",
                    body: "No vendor matches \"\(namePart)\" — check the spelling. Nothing was guessed.")
            }
            if scored.count > 1, best.1 - scored[1].1 < 0.10 {
                return ReportAnswer(
                    title: "Vendor paid",
                    body: "That could be \(best.0.name) or \(scored[1].0.name) — ask with the fuller name.")
            }
            let inWindow = inputs.vendorPayments.filter {
                guard let d = DayKey.parse($0.timestamp) else { return false }
                return win.days.contains(d)
                    && NameMatch.score(query: best.0.name,
                                       name: $0.vendorName) >= 0.85
            }.reduce(0) { $0 + $1.amount }
            return ReportAnswer(
                title: "Paid to \(best.0.name)",
                body: "\(best.0.name): \(rs(inWindow)) paid in \(win.label). All-time on the account: billed \(rs(best.0.billed)), paid \(rs(best.0.paid)), due \(rs(max(0, best.0.billed - best.0.paid))). Counted from the vendor account payments.")
        }
        if q.contains("vendor") && (q.contains("spend") || q.contains("paid")
            || q.contains("payment")) {
            let daySet = Set(win.days)
            let total = inputs.vendorPayments.filter {
                guard let d = DayKey.parse($0.timestamp) else { return false }
                return daySet.contains(d) && $0.amount > 0
            }.reduce(0) { $0 + $1.amount }
            return ReportAnswer(
                title: "Vendor payments",
                body: "\(rs(total)) paid to vendors in \(win.label), counted from vendor account payments on those days.")
        }
        if q.contains("expense") || q.contains("kharcha")
            || q.contains("spent") {
            let daySet = Set(win.days)
            let total = inputs.expenses.filter {
                guard let d = DayKey.parse($0.timestamp) else { return false }
                return daySet.contains(d)
            }.reduce(0) { $0 + $1.amount }
            return ReportAnswer(
                title: "Kharcha",
                body: "\(rs(total)) kharcha in \(win.label), counted from expense entries on those days.")
        }
        if q.contains("cash") && (q.contains("taken") || q.contains("took")
            || q.contains("in") || q.contains("received")) {
            var cashIn = 0.0, onlineIn = 0.0
            for day in win.days {
                let s = totals(day, inputs).1
                cashIn += s.effectiveCashIn
                onlineIn += s.effectiveOnlineIn
            }
            return ReportAnswer(
                title: "Cash taken",
                body: "Cash in \(rs(cashIn)) and online in \(rs(onlineIn)) in \(win.label). Cash in is bills + unbilled cash + same-day cash wasool — a flow into the drawer, not the closing balance.")
        }
        if q.contains("sell") || q.contains("sale") || q.contains("sold") {
            var sale = 0.0, bills = 0
            for day in win.days {
                let t = totals(day, inputs).0
                sale += t.totalSale
                bills += t.billCount
            }
            return ReportAnswer(
                title: "Total sale",
                body: "TOTAL SALE \(rs(sale)) in \(win.label) across \(bills) bills, same unified day model as the dashboard hero (bills + unbilled, udhaar counted once).")
        }
        if q.contains("udhaar") || q.contains("debtor")
            || q.contains("outstanding") {
            let total = debtors.filter { $0.balance > 0 }
                .reduce(0) { $0 + $1.balance }
            let count = debtors.filter { $0.balance > 0.005 }.count
            return ReportAnswer(
                title: "Udhaar outstanding",
                body: "\(rs(total)) udhaar outstanding across \(count) khata accounts, counted from ledger balances.")
        }
        return nil
    }
}

// MARK: - Search by words (brain_search.dart, scoped port)

public struct SearchRecord {
    public var kind: String      // sale / khata / vendor / expense / movement / correction
    public var title: String
    public var names: String
    public var amount: Double
    public var day: DayKey?
    public var method: String
    public init(kind: String, title: String, names: String,
                amount: Double, day: DayKey?, method: String) {
        self.kind = kind; self.title = title; self.names = names
        self.amount = amount; self.day = day; self.method = method
    }
}

public enum ShopSearch {
    /// "find the Lays bill", "find Jamshad payments 5000",
    /// "where is the Falak order" — every named filter must pass;
    /// a named person is a hard gate, never a ranking.
    public static func search(query: String, records: [SearchRecord],
                              today: DayKey = DayKey.todayPKT())
        -> [SearchRecord]? {
        let q = query.lowercased()
        let verbs = ["find", "search", "where is", "show me", "look for"]
        guard verbs.contains(where: { q.contains($0) }) else { return nil }
        var rest = q
        for verb in verbs {
            rest = rest.replacingOccurrences(of: verb, with: " ")
        }
        // Amount: a number token (7+ digits = an id substring).
        var amount: Double?
        var idNeedle: String?
        for token in rest.split(separator: " ").map(String.init) {
            let digits = token.filter { $0.isNumber }
            if digits.count >= 7, digits.count == token.count {
                idNeedle = digits
            } else if let value = Double(token.replacingOccurrences(of: ",", with: "")),
                      value > 0, token.first?.isNumber == true {
                amount = value
            }
        }
        // Date window.
        var days: Set<DayKey>?
        if rest.contains("yesterday") {
            days = [today.adding(days: -1)]
        } else if rest.contains("today") {
            days = [today]
        } else if rest.contains("last week") || rest.contains("this week") {
            days = Set((0..<7).map { today.adding(days: $0 - 6) })
        } else if rest.contains("this month") {
            var set: Set<DayKey> = []
            var d = today.monthStart
            while d <= today { set.insert(d); d = d.adding(days: 1) }
            days = set
        }
        // Record-type word.
        let typeMap: [(String, String)] = [
            ("wasool", "khata"), ("udhaar", "khata"), ("khata", "khata"),
            ("order", "vendor"), ("vendor", "vendor"),
            ("expense", "expense"), ("kharcha", "expense"),
            ("correction", "correction"), ("transfer", "movement"),
            ("sale", "sale"), ("bill", "sale"),
        ]
        var kind: String?
        for (word, mapped) in typeMap where AskParser.hasWord(rest, [word]) {
            kind = mapped
            break
        }
        if AskParser.hasWord(rest, ["payment", "payments"]), kind == nil {
            kind = nil // payment can be khata or vendor — do not narrow
        }
        let method: String? = AskParser.hasWord(rest, ["online"])
            ? "online" : (AskParser.hasWord(rest, ["cash"]) ? "cash" : nil)
        // Name words left over.
        var nameText = " " + rest + " "
        for word in ["the", "a", "an", "from", "last", "week", "this",
                     "month", "yesterday", "today", "sale", "bill",
                     "wasool", "udhaar", "khata", "payment", "payments",
                     "order", "vendor", "expense", "kharcha", "payout",
                     "correction", "transfer", "cash", "online", "of"] {
            nameText = nameText.replacingOccurrences(
                of: " " + word + " ", with: " ")
        }
        let nameWords = nameText.split(separator: " ").map(String.init)
            .filter { Double($0.replacingOccurrences(of: ",", with: "")) == nil }
        let nameQuery = nameWords.joined(separator: " ")
        if amount == nil && idNeedle == nil && kind == nil
            && nameQuery.isEmpty {
            return nil
        }
        let hits = records.filter { record in
            if let kind, record.kind != kind { return false }
            if let amount, abs(record.amount - amount) > 0.005 {
                return false
            }
            if let idNeedle,
               !record.title.contains(idNeedle)
                && !record.names.contains(idNeedle) { return false }
            if let days {
                guard let day = record.day, days.contains(day)
                else { return false }
            }
            if let method {
                let isOnline = DayEngine.isOnlineMethod(record.method)
                if method == "online" && !isOnline { return false }
                if method == "cash" && isOnline { return false }
            }
            if !nameQuery.isEmpty {
                // Every name word must score against the record names
                // (best contiguous run, same 0.55 bar as reports).
                let score = NameMatch.score(query: nameQuery,
                                            name: record.names)
                let wordScore = nameWords.map {
                    NameMatch.score(query: $0, name: record.names)
                }.min() ?? 0
                if max(score, wordScore) < 0.55 { return false }
            }
            return true
        }
        return Array(hits.sorted {
            ($0.day?.description ?? "") > ($1.day?.description ?? "")
        }.prefix(5))
    }
}

// MARK: - ASCII background catalogue (ascii_wave_background.dart)
//
// Same 21 legacy designs (exact ids/inks), same generated catalogue:
// picture-art colour variants, patterns × schemes, monograms ×
// schemes — 100+ designs, same ids as Flutter so a pick means the
// same design on both apps. Brightness fields ported 1:1; static,
// painted once per size, never animated.

public struct AsciiInk {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ argb: UInt32) {
        a = Double((argb >> 24) & 0xFF) / 255
        r = Double((argb >> 16) & 0xFF) / 255
        g = Double((argb >> 8) & 0xFF) / 255
        b = Double(argb & 0xFF) / 255
    }
}

public enum AsciiScheme: String, CaseIterable {
    case blue, red, teal, amber, green, purple, platinum
    case original, sunset, multi
    public var label: String { rawValue.capitalized }
    public var ink: AsciiInk {
        switch self {
        case .blue: return AsciiInk(0x305AA8FF)
        case .red: return AsciiInk(0x30FF4638)
        case .teal: return AsciiInk(0x302DD4BF)
        case .amber: return AsciiInk(0x30FFBE50)
        case .green: return AsciiInk(0x303CDC78)
        case .purple: return AsciiInk(0x30B478FF)
        case .platinum: return AsciiInk(0x2EA0A0AF)
        case .original: return AsciiInk(0x382850A0)
        case .sunset: return AsciiInk(0x38FF783C)
        case .multi: return AsciiInk(0x382D4682)
        }
    }
    public var isRamp: Bool {
        self == .original || self == .sunset || self == .multi
    }
    public var ramp: [(Double, AsciiInk)] {
        switch self {
        case .original:
            return [(0, AsciiInk(0x3D786950)), (0.25, AsciiInk(0x3D2850A0)),
                    (0.55, AsciiInk(0x3D1E3C8C)), (0.8, AsciiInk(0x42F0EBDC))]
        case .sunset:
            return [(0, AsciiInk(0x3D5A2878)), (0.3, AsciiInk(0x3DC83C5A)),
                    (0.55, AsciiInk(0x3DFF783C)), (0.8, AsciiInk(0x42FFDC96))]
        case .multi:
            return [(0, AsciiInk(0x3D465A8C)), (0.35, AsciiInk(0x3D2D4682)),
                    (0.7, AsciiInk(0x3DE65A46)), (0.92, AsciiInk(0x42F5F0E6))]
        default:
            return [(0, ink)]
        }
    }
    public func color(brightness: Double) -> AsciiInk {
        var chosen = ramp[0].1
        for (threshold, band) in ramp where brightness >= threshold {
            chosen = band
        }
        return chosen
    }
}

public enum AsciiCategory: String {
    case pictureArt = "Picture art"
    case patterns = "Patterns"
    case monogram = "Monogram"
}

public struct AsciiDesignEntry: Identifiable, Equatable {
    public var id: String
    public var label: String
    public var category: AsciiCategory
    public var scheme: AsciiScheme
    public var fieldId: String
    public var legacyInk: AsciiInk?
    public var isOff: Bool { id == "off" }
    public var ink: AsciiInk { legacyInk ?? scheme.ink }
    public var artLines: [String]? {
        switch fieldId {
        case "monogram": return AsciiCatalogue.monogramArt
        case "big_s": return AsciiCatalogue.bigSArt
        default: return nil
        }
    }
    public var chars: String {
        switch fieldId {
        case "rain": return " .:-=+*#%@01"
        case "stars": return " .:*"
        case "contour": return " .:-=+*#"
        case "diamonds": return " .:+#"
        default: return " .:-=+*#%@"
        }
    }
    public static func == (a: AsciiDesignEntry,
                           b: AsciiDesignEntry) -> Bool { a.id == b.id }
}

public enum AsciiCatalogue {
    public static let monogramArt = [
        "   __________",
        "  / ___/ ___/",
        "  \\__ \\\\__ \\",
        " ___/ /__/ /",
        "/____/____/",
    ]
    public static let bigSArt = [
        "   _____",
        "  / ___/",
        "  \\__ \\",
        " ___/ /",
        "/____/",
    ]
    /// Legacy designs: (id, label, ink ARGB, isPictureArt).
    static let legacy: [(String, String, UInt32, Bool)] = [
        ("off", "Off", 0x00000000, false),
        ("waves", "Waves", 0x2EA0A0AF, false),
        ("scene", "Scene", 0x302DD4BF, false),
        ("rain", "Rain", 0x2A3CDC78, false),
        ("skyline", "Skyline", 0x30FFBE50, false),
        ("stars", "Stars", 0x42DCE1FF, false),
        ("contour", "Contour", 0x2C2DD4BF, false),
        ("monogram", "SS Monogram", 0x382DD4BF, false),
        ("circles", "Circles", 0x2D2DD4BF, false),
        ("diamonds", "Diamonds", 0x2DFFBE50, false),
        ("text_repeat", "Text Repeat", 0x22A0A0AF, false),
        ("sunset", "Sunset", 0x30FF8C50, false),
        ("big_s", "Big S", 0x2E3CDC78, false),
        ("great_wave", "Great Wave", 0x345AA8FF, true),
        ("fuji_moon", "Fuji & Moon", 0x38C8D2FF, true),
        ("pine_tree", "Pine Tree", 0x3050DC8C, true),
        ("koi_pond", "Koi Pond", 0x30FF965A, true),
        ("mountain_valley", "Mountain Valley", 0x3078DCC8, true),
        ("great_wave_red", "Great Wave (Red)", 0x34FF4638, true),
        ("fuji_moon_red", "Fuji & Sun (Red)", 0x38FF5040, true),
        ("koi_pond_red", "Koi Pond (Red)", 0x30FF4638, true),
    ]
    static let generatedPatterns: [(String, String)] = [
        ("spiral", "Spiral"), ("grid", "Grid"),
        ("diagonal", "Diagonal"), ("checker", "Checker"),
        ("dots", "Dots"), ("crosshatch", "Crosshatch"),
        ("zigzag", "Zigzag"), ("mountains", "Mountains"),
    ]

    static func legacyScheme(_ id: String) -> AsciiScheme {
        switch id {
        case "great_wave_red", "fuji_moon_red", "koi_pond_red":
            return .red
        case "great_wave": return .blue
        case "scene", "contour", "monogram", "circles": return .teal
        case "rain", "pine_tree", "big_s": return .green
        case "skyline", "diamonds", "sunset", "koi_pond": return .amber
        default: return .platinum
        }
    }

    public static let catalogue: [AsciiDesignEntry] = build()

    static func build() -> [AsciiDesignEntry] {
        var entries: [AsciiDesignEntry] = []
        var seen: Set<String> = []
        func add(_ e: AsciiDesignEntry) {
            if seen.insert(e.id).inserted { entries.append(e) }
        }
        for (id, label, ink, isArt) in legacy {
            add(AsciiDesignEntry(
                id: id, label: label,
                category: isArt ? .pictureArt
                    : (id == "monogram" || id == "big_s")
                        ? .monogram : .patterns,
                scheme: legacyScheme(id), fieldId: id,
                legacyInk: AsciiInk(ink)))
        }
        let scenes = [("great_wave", "Great Wave"), ("fuji_moon", "Fuji"),
                      ("pine_tree", "Pine Tree"), ("koi_pond", "Koi Pond"),
                      ("mountain_valley", "Mountain Valley")]
        add(AsciiDesignEntry(
            id: "art_great_wave_original",
            label: "Great Wave Original Colours",
            category: .pictureArt, scheme: .original,
            fieldId: "great_wave", legacyInk: nil))
        add(AsciiDesignEntry(
            id: "art_great_wave_sunset", label: "Great Wave Sunset",
            category: .pictureArt, scheme: .sunset,
            fieldId: "great_wave", legacyInk: nil))
        add(AsciiDesignEntry(
            id: "art_fuji_multi", label: "Fuji Multi Colour",
            category: .pictureArt, scheme: .multi,
            fieldId: "fuji_moon", legacyInk: nil))
        for (key, name) in scenes {
            for scheme in [AsciiScheme.original, .sunset, .multi, .purple] {
                add(AsciiDesignEntry(
                    id: "art_\(key)_\(scheme.rawValue)",
                    label: "\(name) \(scheme.label)",
                    category: .pictureArt, scheme: scheme,
                    fieldId: key, legacyInk: nil))
            }
        }
        var patternFields: [(String, String)] = [
            ("waves", "Waves"), ("scene", "Scene"), ("rain", "Rain"),
            ("skyline", "Skyline"), ("stars", "Stars"),
            ("contour", "Contour"), ("circles", "Circles"),
            ("diamonds", "Diamonds"), ("sunset", "Sunset Bands"),
        ]
        patternFields += generatedPatterns
        for (key, name) in patternFields {
            for scheme in [AsciiScheme.blue, .red, .teal, .amber,
                           .green, .purple] {
                add(AsciiDesignEntry(
                    id: "pat_\(key)_\(scheme.rawValue)",
                    label: "\(name) \(scheme.label)",
                    category: .patterns, scheme: scheme,
                    fieldId: key, legacyInk: nil))
            }
        }
        for (field, name) in [("monogram", "SS"), ("big_s", "Big S")] {
            for scheme in [AsciiScheme.blue, .red, .amber, .purple,
                           .platinum] {
                add(AsciiDesignEntry(
                    id: "mono_\(field)_\(scheme.rawValue)",
                    label: "\(name) \(scheme.label)",
                    category: .monogram, scheme: scheme,
                    fieldId: field, legacyInk: nil))
            }
        }
        return entries
    }

    public static func byId(_ id: String?) -> AsciiDesignEntry {
        if let id, let found = catalogue.first(where: { $0.id == id }) {
            return found
        }
        return catalogue.first { $0.id == "waves" }!
    }

    // MARK: Brightness fields (ported 1:1)

    static func hash(_ a: Int, _ b: Int) -> Double {
        let v = sin(Double(a) * 127.1 + Double(b) * 311.7) * 43758.5453
        return v - floor(v)
    }
    static func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }
    static func disc(_ x: Double, _ y: Double, _ cx: Double,
                     _ cy: Double, _ r: Double) -> Double {
        clamp01(1 - sqrt(pow(x - cx, 2) + pow((y - cy) * 1.9, 2)) / r)
    }
    static func ellipse(_ x: Double, _ y: Double, _ cx: Double,
                        _ cy: Double, _ rx: Double,
                        _ ry: Double) -> Double {
        clamp01(1 - sqrt(pow((x - cx) / rx, 2) + pow((y - cy) / ry, 2)))
    }
    static func triangle(_ x: Double, _ y: Double, _ cx: Double,
                         _ peakY: Double, _ baseY: Double,
                         _ halfW: Double) -> Double {
        if y < peakY || y > baseY { return 0 }
        let w = halfW * (y - peakY) / (baseY - peakY)
        return abs(x - cx) < w ? 1 : 0
    }
    static func koi(_ x: Double, _ y: Double, _ cx: Double,
                    _ cy: Double, _ angle: Double,
                    _ scale: Double) -> Double {
        let dx = x - cx
        let dy = (y - cy) * 1.9
        let u = dx * cos(angle) + dy * sin(angle)
        let v = -dx * sin(angle) + dy * cos(angle)
        let body = clamp01(1 - sqrt(pow(u / (0.20 * scale), 2)
            + pow(v / (0.055 * scale), 2)))
        var tail = 0.0
        if u > -0.34 * scale && u < -0.18 * scale {
            tail = clamp01(1 - abs(v) / (0.09 * scale
                * (1 - (-u - 0.18 * scale) / (0.16 * scale) + 0.2)))
        }
        let eye = disc(u, v, 0.13 * scale, 0.02 * scale, 0.018 * scale)
        return max(body, tail * 0.8) - eye * 0.9
    }

    public static func brightness(fieldId: String, x: Double,
                                  y: Double, col: Int,
                                  row: Int) -> Double {
        switch fieldId {
        case "off", "monogram", "text_repeat", "big_s":
            return 0
        case "waves":
            let wave = 0.5 + 0.5 * sin((x * 3 + y * 6) * Double.pi
                                       + sin(x * 10) * 1.2)
            return wave * 0.55
        case "scene":
            let dx = x - 0.78
            let dy = (y - 0.16) * 1.6
            let sun = max(0, 1 - sqrt(dx * dx + dy * dy) * 3.2)
            let ridge = 0.55 + 0.16 * sin(x * 9) + 0.08 * sin(x * 23 + 2)
            let mtn = y > ridge ? (y - ridge) * 1.5 : 0
            let ridge2 = 0.72 + 0.10 * sin(x * 7 + 4)
            let mtn2 = y > ridge2 ? (y - ridge2) * 1.8 : 0
            return min(1, sun * 0.9 + mtn + mtn2)
        case "rain":
            let head = hash(col, 7)
            var dist = (head - y).truncatingRemainder(dividingBy: 1)
            if dist < 0 { dist += 1 }
            return dist < 0.55 ? max(0, 0.85 - dist * 1.6) : 0.02
        case "skyline":
            let building = Int(floor(x * 14))
            let height = 0.35 + hash(building, 3) * 0.4
            if y <= 1 - height { return 0.02 }
            let window = (col % 3 == 0 && row % 4 == 0) ? 1.0 : 0.35
            return window * 0.8
        case "stars":
            let cellW = 1.0 / 26, cellH = 1.0 / 52
            let cx = Int(floor(x / cellW))
            let cy = Int(floor(y / cellH))
            if hash(cx, cy) > 0.22 { return 0 }
            let sx = (Double(cx) + 0.25 + hash(cx, cy + 100) * 0.5) * cellW
            let sy = (Double(cy) + 0.25 + hash(cx + 100, cy) * 0.5) * cellH
            let dx = x - sx
            let dy = (y - sy) * 2
            let d = sqrt(dx * dx + dy * dy)
            if d >= 0.012 { return 0 }
            return (1 - d / 0.012) * (0.4 + hash(cx + 200, cy) * 0.6)
        case "contour":
            let v = sin(x * 7 + sin(y * 5) * 2)
                + cos(y * 9 + sin(x * 6) * 2)
            var frac = (v * 2).truncatingRemainder(dividingBy: 1)
            if frac < 0 { frac += 1 }
            return (1 - abs(frac - 0.5) * 2) * 0.6
        case "circles":
            let dx = (x - 0.5) * 1.4
            let dy = (y - 0.42) * 2.0
            let d = sqrt(dx * dx + dy * dy)
            return (0.5 + 0.5 * sin(d * 55)) * 0.75
        case "diamonds":
            func mod2(_ v: Double) -> Double {
                var r = v.truncatingRemainder(dividingBy: 2)
                if r < 0 { r += 2 }
                return r
            }
            let v = abs(mod2(x * 8 + y * 14) - 1)
                + abs(mod2(x * 8 - y * 14) - 1)
            return max(0, 1 - v * 0.8) * 0.7
        case "sunset":
            let dx = x - 0.5
            let dy = (y - 0.30) * 1.8
            let sun = max(0, 1 - sqrt(dx * dx + dy * dy) * 2.6)
            let bands = 0.5 + 0.5 * sin(y * 70)
            return min(1, sun * 0.95 + (y > 0.45 ? bands * 0.30 : 0))
        case "great_wave", "great_wave_red":
            return greatWave(x, y)
        case "fuji_moon", "fuji_moon_red":
            var b = disc(x, y, 0.74, 0.20, 0.13) * 0.95
            let shade = x < 0.46 ? 0.75 : 0.35
            b = max(b, triangle(x, y, 0.46, 0.34, 0.86, 0.46) * shade)
            b = max(b, triangle(x, y, 0.46, 0.34, 0.47, 0.12) * 0.95)
            for cy in [0.44, 0.58] {
                b = max(b, ellipse(x, y, 0.5, cy, 0.55, 0.035) * 0.5)
            }
            if y > 0.86 {
                b = max(b, (0.5 + 0.5 * sin(y * 80)) * 0.4)
            }
            return clamp01(b)
        case "pine_tree":
            var b = 0.0
            let tx = 0.5 + 0.06 * sin(y * 5)
            if y > 0.42 && y < 0.92 {
                b = max(b, clamp01(1 - abs(x - tx) / 0.022) * 0.9)
            }
            let pads: [(Double, Double, Double, Double)] = [
                (0.5, 0.20, 0.30, 0.10), (0.34, 0.34, 0.26, 0.09),
                (0.66, 0.36, 0.26, 0.09), (0.42, 0.48, 0.22, 0.08),
                (0.62, 0.52, 0.20, 0.07),
            ]
            for (cx, cy, rx, ry) in pads {
                let texture = 0.6 + 0.4 * sin(x * 90 + y * 40)
                b = max(b, ellipse(x, y, cx, cy, rx, ry) * texture * 0.9)
            }
            if y > 0.92 { b = max(b, 0.5) }
            return clamp01(b)
        case "koi_pond", "koi_pond_red":
            var b = 0.0
            for (cx, cy) in [(0.35, 0.35), (0.68, 0.66)] {
                let d = sqrt(pow(x - cx, 2) + pow((y - cy) * 1.9, 2))
                var frac = (d * 7).truncatingRemainder(dividingBy: 1)
                if frac < 0 { frac += 1 }
                b = max(b, clamp01(1 - abs(frac - 0.5) * 2) * 0.16)
            }
            b = max(b, koi(x, y, 0.38, 0.38, 0.7, 1.25))
            b = max(b, koi(x, y, 0.66, 0.68, -2.2, 1.0))
            b = max(b, ellipse(x, y, 0.82, 0.22, 0.11, 0.05) * 0.7)
            b = max(b, ellipse(x, y, 0.16, 0.80, 0.09, 0.04) * 0.7)
            return clamp01(b)
        case "mountain_valley":
            var b = disc(x, y, 0.24, 0.18, 0.10) * 0.9
            let ridges: [(Double, Double, Double)] = [
                (0.42, 0.10, 0.45), (0.58, 0.14, 0.65),
                (0.74, 0.12, 0.85),
            ]
            for (base, amp, bright) in ridges {
                let r = base + amp * sin(x * 6 + base * 20)
                    + amp * 0.5 * sin(x * 13)
                if y > r {
                    b = max(b, bright
                        * (0.85 + 0.15 * sin(x * 18 + y * 12)))
                }
            }
            let rx = 0.5 + 0.16 * sin(y * 7)
            if y > 0.55 {
                b = max(b, clamp01(1 - abs(x - rx) / 0.035) * 0.95)
            }
            return clamp01(b)
        case "spiral":
            let dx = (x - 0.5) * 1.3
            let dy = (y - 0.45) * 2.0
            let d = sqrt(dx * dx + dy * dy)
            let ang = atan2(dy, dx)
            return (0.5 + 0.5 * sin(d * 42 - ang * 3)) * 0.7
        case "grid":
            let gx = (x * 12).truncatingRemainder(dividingBy: 1)
            let gy = (y * 24).truncatingRemainder(dividingBy: 1)
            return clamp01(1 - min(gx, gy) / 0.10) * 0.65
        case "diagonal":
            return (0.5 + 0.5 * sin((x + y * 0.55) * 46)) * 0.6
        case "checker":
            let cell = Int(floor(x * 10)) + Int(floor(y * 20))
            return cell % 2 == 0 ? 0.55 : 0.08
        case "dots":
            let cx = (x * 14).truncatingRemainder(dividingBy: 1) - 0.5
            let cy = (y * 28).truncatingRemainder(dividingBy: 1) - 0.5
            return clamp01(1 - sqrt(cx * cx + cy * cy) / 0.30) * 0.8
        case "crosshatch":
            let v = sin(x * 64) * sin(y * 128)
            return (0.5 + 0.5 * v) * 0.6
        case "zigzag":
            let phase = (x * 7 + floor(y * 18) * 0.5)
                .truncatingRemainder(dividingBy: 1)
            let tri = abs(phase - 0.5) * 2
            let rowPhase = (y * 18).truncatingRemainder(dividingBy: 1)
            return clamp01(1 - abs(rowPhase - tri) / 0.16) * 0.75
        case "mountains":
            var b = disc(x, y, 0.80, 0.16, 0.10) * 0.85
            let ridges: [(Double, Double, Double)] = [
                (0.40, 0.09, 0.40), (0.58, 0.12, 0.62),
                (0.76, 0.10, 0.85),
            ]
            for (base, amp, bright) in ridges {
                let r = base + amp * sin(x * 5 + base * 24)
                    + amp * 0.6 * sin(x * 11 + 1)
                if y > r { b = max(b, bright) }
            }
            return clamp01(b)
        default:
            return 0
        }
    }

    static func greatWave(_ x: Double, _ y: Double) -> Double {
        var b = 0.0
        let edge = 0.28
            + 0.36 * exp(-pow((y - 0.18) / 0.15, 2))
            + 0.32 * exp(-pow((y - 0.68) / 0.20, 2))
        if y > 0.09 && x < edge {
            let ang = atan2((y - 0.34) * 1.55, x - 0.34)
            let d = sqrt(pow(x - 0.34, 2) + pow((y - 0.34) * 1.55, 2))
            let stripes = 0.5 + 0.5 * sin(d * 40 - ang * 2)
            let depth = clamp01((edge - x) / 0.22)
            b = max(b, (0.40 + 0.38 * stripes) * (0.55 + 0.45 * depth))
        }
        let cdx = x - 0.36
        let cdy = (y - 0.34) * 1.55
        let cd = sqrt(cdx * cdx + cdy * cdy)
        let cang = atan2(cdy, cdx)
        if cang > -3.05 && cang < 0.55 {
            b = max(b, clamp01(1 - abs(cd - 0.34) / 0.055) * 0.9)
        }
        let fingers: [(Double, Double)] = [
            (-2.45, 0.42), (-1.95, 0.45), (-1.45, 0.47),
            (-0.95, 0.475), (-0.45, 0.47), (0.05, 0.455), (0.5, 0.43),
        ]
        for (a, r) in fingers {
            let fx = 0.36 + cos(a) * r
            let fy = 0.34 + sin(a) * r / 1.55
            let tx = -sin(a)
            let ty = cos(a) / 1.55
            let u = (x - fx) * tx + ((y - fy) * 1.9) * ty
            let v = -(x - fx) * ty + ((y - fy) * 1.9) * tx
            b = max(b, clamp01(1 - sqrt(pow(u / 0.07, 2)
                                        + pow(v / 0.026, 2))))
        }
        b *= 1 - disc(x, y, 0.54, 0.45, 0.30) * 0.94
        b = max(b, triangle(x, y, 0.62, 0.505, 0.70, 0.16) * 0.52)
        b = max(b, triangle(x, y, 0.62, 0.505, 0.56, 0.052) * 0.95)
        let sdx = x - 0.87
        let sdy = (y - 0.67) * 1.55
        let sd = sqrt(sdx * sdx + sdy * sdy)
        let sang = atan2(sdy, sdx)
        if sang > -3.0 && sang < 0.4 {
            b = max(b, clamp01(1 - abs(sd - 0.16) / 0.045) * 0.75)
        }
        b = max(b, ellipse(x, y, 0.89, 0.79, 0.19, 0.13)
            * (0.35 + 0.4 * sin(x * 16 + y * 26)) * 0.8)
        if y > 0.71 {
            b = max(b, (0.5 + 0.5 * sin(y * 95 + sin(x * 11) * 2.2)) * 0.34)
        }
        let spray: [(Double, Double, Double)] = [
            (0.76, 0.14, 0.02), (0.84, 0.23, 0.016),
            (0.70, 0.06, 0.014), (0.92, 0.33, 0.013),
        ]
        for (sx, sy, sr) in spray {
            b = max(b, disc(x, y, sx, sy, sr) * 0.9)
        }
        return clamp01(b)
    }

    /// Character grid for a catalogue entry. Pure and deterministic.
    public static func lines(entry: AsciiDesignEntry, cols: Int,
                             rows: Int) -> [String] {
        if cols <= 0 || rows <= 0 { return [] }
        if let art = entry.artLines { return art }
        if entry.fieldId == "text_repeat" {
            let unit = "SS MART - "
            return (0..<rows).map { r in
                let shift = (r % 3) * 4
                var repeated = ""
                while repeated.count < cols + shift {
                    repeated += unit
                }
                let start = repeated.index(repeated.startIndex,
                                           offsetBy: shift)
                return String(repeated[start...].prefix(cols))
            }
        }
        if entry.isOff {
            return Array(repeating: String(repeating: " ", count: cols),
                         count: rows)
        }
        let chars = Array(entry.chars)
        return (0..<rows).map { r in
            var line = ""
            line.reserveCapacity(cols)
            for c in 0..<cols {
                let b = brightness(fieldId: entry.fieldId,
                                   x: Double(c) / Double(cols),
                                   y: Double(r) / Double(rows),
                                   col: c, row: r)
                let index = min(chars.count - 1,
                                max(0, Int(b * Double(chars.count))))
                line.append(chars[index])
            }
            return line
        }
    }
}

// MARK: - Items to bring (models/item_to_bring.dart)

public struct ItemToBringRow: Identifiable {
    public var key: String
    public var name: String
    public var quantity: String
    public var note: String
    public var isBrought: Bool
    public var createdAtMs: Int64
    public var broughtAtMs: Int64?
    public var id: String { key }
}

public enum ItemsToBringCore {
    public static func parse(_ node: [String: Any]?) -> [ItemToBringRow] {
        LedgerJSON.rows(node).map { key, row in
            ItemToBringRow(
                key: key,
                name: (LedgerJSON.string(row["name"]) ?? "Item")
                    .trimmingCharacters(in: .whitespaces),
                quantity: (LedgerJSON.string(row["quantity"]) ?? "")
                    .trimmingCharacters(in: .whitespaces),
                note: (LedgerJSON.string(row["note"]) ?? "")
                    .trimmingCharacters(in: .whitespaces),
                isBrought: (row["is_brought"] as? Bool) == true
                    || (row["isBrought"] as? Bool) == true,
                createdAtMs: ms(row["created_at"]),
                broughtAtMs: row["brought_at"] == nil
                    || row["brought_at"] is NSNull
                    ? nil : ms(row["brought_at"]))
        }.sorted {
            if $0.isBrought != $1.isBrought { return !$0.isBrought }
            return $0.createdAtMs > $1.createdAtMs
        }
    }
    static func ms(_ value: Any?) -> Int64 {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String {
            if let v = Int64(s) { return v }
            let f = ISO8601DateFormatter()
            if let d = f.date(from: s) {
                return Int64(d.timeIntervalSince1970 * 1000)
            }
        }
        return 0
    }
    /// Exact Flutter toJson shape.
    public static func json(key: String, name: String,
                            quantity: String, note: String,
                            isBrought: Bool, createdAtMs: Int64,
                            broughtAtMs: Int64?) -> [String: Any] {
        var row: [String: Any] = [
            "id": key, "name": name, "quantity": quantity,
            "note": note, "is_brought": isBrought,
            "created_at": createdAtMs,
        ]
        if let broughtAtMs { row["brought_at"] = broughtAtMs }
        else { row["brought_at"] = NSNull() }
        return row
    }
}

// MARK: - Backup export / import preview (full_data_export.dart)
//
// Export = the same whole-dataset JSON, same 13 business nodes,
// licensing/user/session nodes never included. Import here is a
// PREVIEW only: parse + count + name what would change. Restoring
// over live shop data is deliberately not built in this preview —
// a restore that guesses is how ledgers die; it stays a Flutter /
// owner-supervised operation until proven with a quiet window.

public enum BackupCore {
    public static let nodes = [
        "sales", "products", "customers", "customer_khata",
        "expenses", "vendors", "purchase_orders", "daily_closings",
        "items_to_bring", "daily_cash_adjustments", "cash_movements",
        "deleted_customers", "deleted_khata_entries",
    ]

    public static func countRecords(_ value: Any?) -> Int {
        if let map = value as? [String: Any] {
            if map["_error"] != nil { return 0 }
            return map.count
        }
        if let list = value as? [Any] {
            return list.filter { !($0 is NSNull) }.count
        }
        return 0
    }

    public static func payload(data: [String: Any],
                               exportedAtIso: String) -> [String: Any] {
        ["app": "SSmart POS", "format": 1,
         "exported_at": exportedAtIso, "data": data]
    }

    public struct Preview {
        public var app: String?
        public var format: Int?
        public var exportedAt: String?
        public var sections: [(name: String, count: Int)] = []
        public var failedSections: [String] = []
        public var unknownSections: [String] = []
        public var totalRecords: Int = 0
        public var problem: String?
    }

    /// Parse a backup file for preview. Never writes anything.
    public static func preview(data: Data) -> Preview {
        var preview = Preview()
        guard let root = LedgerJSON.object(data) else {
            preview.problem = "This file is not a readable SSmart backup (not JSON)."
            return preview
        }
        preview.app = LedgerJSON.string(root["app"])
        if let f = root["format"] as? NSNumber {
            preview.format = f.intValue
        }
        preview.exportedAt = LedgerJSON.string(root["exported_at"])
        guard let sections = root["data"] as? [String: Any] else {
            preview.problem = "This file has no shop-data section — it is not an SSmart full backup."
            return preview
        }
        for name in nodes {
            guard let value = sections[name] else { continue }
            if let map = value as? [String: Any],
               map["_error"] != nil {
                preview.failedSections.append(name)
                preview.sections.append((name, 0))
                continue
            }
            let count = countRecords(value)
            preview.sections.append((name, count))
            preview.totalRecords += count
        }
        preview.unknownSections = sections.keys
            .filter { !nodes.contains($0) }.sorted()
        if preview.format != nil && preview.format != 1 {
            preview.problem = "Backup format \(preview.format!) is not format 1 — preview only, do not restore from it here."
        }
        return preview
    }
}

// MARK: - Speed timings (perf_timings.dart)

public struct PerfTiming {
    public var lastMs: Double
    public var maxMs: Double
    public var count: Int
}

public final class PerfTimings {
    public static let shared = PerfTimings()
    private var timings: [String: PerfTiming] = [:]
    private let lock = NSLock()
    public init() {}

    public func record(_ name: String, ms: Double) {
        lock.lock(); defer { lock.unlock() }
        let prev = timings[name]
        timings[name] = PerfTiming(
            lastMs: ms,
            maxMs: max(prev?.maxMs ?? 0, ms),
            count: (prev?.count ?? 0) + 1)
    }
    public func time<T>(_ name: String, _ work: () -> T) -> T {
        let start = Date()
        defer { record(name, ms: Date().timeIntervalSince(start) * 1000) }
        return work()
    }
    /// Slowest first.
    public func snapshot() -> [(name: String, timing: PerfTiming)] {
        lock.lock(); defer { lock.unlock() }
        return timings.map { (name: $0.key, timing: $0.value) }
            .sorted { $0.timing.maxMs > $1.timing.maxMs }
    }
    public func slowestLine() -> String {
        guard let first = snapshot().first else { return "" }
        let ms = Int(first.timing.maxMs.rounded())
        let n = first.timing.count
        return "Slowest step so far: \(first.name), \(ms)ms "
            + "(seen \(n) time\(n == 1 ? "" : "s"))."
    }
    public func reset() {
        lock.lock(); defer { lock.unlock() }
        timings = [:]
    }
}

// MARK: - Setup checklist (shop_setup_checklist.dart)

public struct SetupStep {
    public var title: String
    public var hint: String
    public var done: Bool
    /// Honest marker when Swift cannot judge the step itself.
    public var note: String?
}

public enum SetupChecklist {
    public static func steps(productCount: Int, customerCount: Int,
                             vendorCount: Int, saleCount: Int,
                             adminPasswordSet: Bool?,
                             hasBackup: Bool?) -> [SetupStep] {
        [
            SetupStep(title: "Add your products",
                      hint: "Bill tab — Catalog, name and price for what you sell.",
                      done: productCount > 0, note: nil),
            SetupStep(title: "Add khata customers",
                      hint: "Khata tab — people who take goods on credit.",
                      done: customerCount > 0, note: nil),
            SetupStep(title: "Add your vendors",
                      hint: "Vendor tab — suppliers you buy from on account.",
                      done: vendorCount > 0, note: nil),
            SetupStep(title: "Make your first sale",
                      hint: "Bill — cash, online or khata, the day sale starts here.",
                      done: saleCount > 0, note: nil),
            SetupStep(title: "Set the admin password",
                      hint: "Settings in the Flutter app — asked before old vendor records can be changed.",
                      done: adminPasswordSet ?? false,
                      note: adminPasswordSet == nil
                        ? "Cannot be checked from Swift yet — set/check it in Flutter."
                        : nil),
            SetupStep(title: "Take your first backup",
                      hint: "Settings — Export full data here, or Cloud backup in Flutter.",
                      done: hasBackup ?? false,
                      note: hasBackup == nil
                        ? "Drive backup state lives in Flutter; an export from here also counts."
                        : nil),
        ]
    }
    public static func summaryLine(_ steps: [SetupStep]) -> String {
        let done = steps.filter { $0.done }.count
        return done == steps.count
            ? "All set — every setup step is done."
            : "\(done) of \(steps.count) setup steps done."
    }
}

// MARK: - Allowed accounts + access requests
// (allowed_admins_service.dart / access_requests_service.dart)

public struct AllowedAdminRow: Identifiable {
    public var email: String
    public var addedAt: String
    public var addedBy: String
    public var id: String { email }
}

public struct AccessRequestRow: Identifiable {
    public var email: String
    public var requestedAt: String
    public var id: String { email }
}

public enum AccessCore {
    public static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespaces).lowercased()
    }
    /// RTDB key for an email: normalize, then '.' -> ','.
    public static func encodeKey(_ email: String) -> String {
        normalize(email).replacingOccurrences(of: ".", with: ",")
    }
    public static func isValidEmail(_ email: String) -> Bool {
        let e = normalize(email)
        let parts = e.split(separator: "@")
        return parts.count == 2 && !parts[0].isEmpty
            && parts[1].contains(".") && !e.contains(" ")
    }
    public static func parseAllowed(_ node: [String: Any]?,
                                    ownerEmail: String)
        -> [AllowedAdminRow] {
        LedgerJSON.rows(node).map { key, row in
            AllowedAdminRow(
                email: normalize(LedgerJSON.string(row["email"])
                                 ?? key.replacingOccurrences(of: ",", with: ".")),
                addedAt: stamp(row["addedAt"] ?? row["added_at"]),
                addedBy: LedgerJSON.string(row["addedBy"])
                    ?? LedgerJSON.string(row["added_by"]) ?? ownerEmail)
        }.sorted { $0.email < $1.email }
    }
    public static func parseRequests(_ node: [String: Any]?)
        -> [AccessRequestRow] {
        LedgerJSON.rows(node).map { key, row in
            AccessRequestRow(
                email: normalize(LedgerJSON.string(row["email"])
                                 ?? key.replacingOccurrences(of: ",", with: ".")),
                requestedAt: stamp(row["requestedAt"]
                                   ?? row["requested_at"]))
        }.sorted { $0.requestedAt < $1.requestedAt }
    }
    static func stamp(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            let d = Date(timeIntervalSince1970: n.doubleValue / 1000)
            return ISO8601DateFormatter().string(from: d)
        }
        return ""
    }
    public static func allowedJSON(email: String, addedBy: String,
                                   atIso: String) -> [String: Any] {
        ["email": normalize(email), "addedAt": atIso,
         "addedBy": addedBy]
    }
    public static func requestJSON(email: String,
                                   atIso: String) -> [String: Any] {
        ["email": normalize(email), "requestedAt": atIso]
    }
}

// MARK: - Photo khata OCR text -> review lines
// (brain_khata_photo.dart review rules; the read itself is
// on-device Vision OCR in the app layer. Handwriting OCR is weak,
// so every line is marked unsure until the shopkeeper checks it —
// nothing is guessed, a line with no readable amount is named as
// not added, and wasool lines still ask Cash/Online + today/older.)

public struct PhotoKhataLine: Identifiable {
    public var id: Int
    public var raw: String
    public var personName: String?
    public var amount: Double?
    public var isWasool: Bool?
    public var day: DayKey?
    public var uncertain: Bool = true
}

public enum PhotoKhataCore {
    public static func parse(ocrText: String,
                             knownNames: [String] = [],
                             today: DayKey = DayKey.todayPKT())
        -> [PhotoKhataLine] {
        var lines: [PhotoKhataLine] = []
        var currentName: String?
        var index = 0
        for rawLine in ocrText.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            index += 1
            let lower = line.lowercased()
            let isWasool: Bool? =
                AskParser.hasWord(lower, AskParser.wasoolWords)
                    || lower.contains("wasool") ? true
                : (AskParser.hasWord(lower, AskParser.loanWords)
                    || lower.contains("udhaar") ? false : nil)
            var day: DayKey?
            var working = line
            if let (found, range) = AskParser.explicitDate(in: line),
               let found, found <= today {
                day = found
                working.replaceSubrange(range, with: " ")
            }
            // Last number token is the amount; a line with no number
            // is a person heading for the lines below it.
            let tokens = working.split(separator: " ").map(String.init)
            var amount: Double?
            var amountIndex: Int?
            for (i, token) in tokens.enumerated().reversed() {
                let cleaned = token
                    .replacingOccurrences(of: ",", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "Rs./-"))
                if let value = Double(cleaned), value > 0,
                   cleaned.first?.isNumber == true {
                    amount = value
                    amountIndex = i
                    break
                }
            }
            if amount == nil {
                // Heading: keep letters only as the name as written.
                let name = line.filter { $0.isLetter || $0 == " " }
                    .split(separator: " ").joined(separator: " ")
                if name.count >= 2 { currentName = name }
                continue
            }
            var nameTokens = tokens
            if let amountIndex { nameTokens.remove(at: amountIndex) }
            let inlineName = nameTokens
                .filter { token in
                    !AskParser.loanWords.contains(token.lowercased())
                        && !AskParser.wasoolWords.contains(token.lowercased())
                        && token.lowercased() != "rs"
                }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            // A known name written on the line wins; otherwise the
            // heading above the line owns it (paper-page grouping).
            // An unmatched inline word is an item, not a person.
            let knownMatch = knownNames
                .map { ($0, NameMatch.score(query: inlineName, name: $0)) }
                .filter { $0.1 >= 0.55 }
                .sorted { $0.1 > $1.1 }
                .first?.0
            lines.append(PhotoKhataLine(
                id: index, raw: line,
                personName: knownMatch ?? currentName
                    ?? (inlineName.count >= 2 ? inlineName : nil),
                amount: amount, isWasool: isWasool, day: day,
                uncertain: true))
        }
        return lines
    }
}

// MARK: - Licensing read (license_state.dart shape, read-only)
//
// Swift does not activate, trial, or gate on a license in this
// preview: activation is the Flutter/desktop flow (Ed25519 key ->
// Firebase device code). This only reads a state node if one is
// readable and says plainly when it is not.

public struct LicenseInfo {
    public var status: String
    public var tier: String
    public var licensedTo: String?
    public var expiresAt: String?
    public var daysRemaining: Int?
    public var inGrace: Bool
    public var summary: String {
        var parts = ["Status: \(status)", "Tier: \(tier)"]
        if let licensedTo { parts.append("Licensed to: \(licensedTo)") }
        if let expiresAt { parts.append("Expires: \(expiresAt)") }
        if let daysRemaining {
            parts.append("Days remaining: \(daysRemaining)")
        }
        if inGrace { parts.append("In grace period") }
        return parts.joined(separator: " · ")
    }
}

public enum LicenseCore {
    public static func parse(_ node: [String: Any]?) -> LicenseInfo? {
        guard let node, !node.isEmpty else { return nil }
        return LicenseInfo(
            status: LedgerJSON.string(node["status"]) ?? "unknown",
            tier: LedgerJSON.string(node["tier"]) ?? "trial",
            licensedTo: LedgerJSON.string(node["licensedTo"]),
            expiresAt: LedgerJSON.string(node["expiresAt"]),
            daysRemaining: (node["daysRemaining"] as? NSNumber)?.intValue,
            inGrace: (node["inGrace"] as? Bool) == true)
    }
}
