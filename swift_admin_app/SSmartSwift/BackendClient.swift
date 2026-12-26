import Foundation

/// Phase 1 read-only backend: anonymous Identity Toolkit session +
/// RTDB REST reads of the same nodes the Flutter app uses. No writes.
actor BackendClient {
    static let shared = BackendClient()
    private var idToken: String?

    private func token() async throws -> String {
        if let idToken { return idToken }
        var req = URLRequest(url: URL(string:
            "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"{"returnSecureToken":true}"#.utf8)
        let (data, _) = try await URLSession.shared.data(for: req)
        struct Resp: Decodable { let idToken: String }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        idToken = resp.idToken
        return resp.idToken
    }

    /// GET one RTDB node as raw JSON object (nil when empty).
    func node(_ path: String) async throws -> [String: Any]? {
        let auth = try await token()
        let url = URL(string: "\(BackendConfig.databaseURL)/\(path).json?auth=\(auth)")!
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "SSmartSwift", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Read failed (\(http.statusCode)) for \(path)"])
        }
        if data == Data("null".utf8) { return nil }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

/// One sale row, fields exactly as written by Flutter/desktop
/// (see flutter_admin_app/lib/models/sale.dart).
struct SaleRow: Identifiable {
    let id: String
    let total: Double
    let paymentMethod: String
    let timestamp: String
    let legs: [(method: String, amount: Double)]

    init?(id: String, json: [String: Any]) {
        self.id = id
        total = (json["total"] as? NSNumber)?.doubleValue ?? 0
        paymentMethod = json["payment_method"] as? String ?? "Cash"
        timestamp = json["timestamp"] as? String ?? ""
        var parsed: [(String, Double)] = []
        if let payments = json["payments"] as? [[String: Any]] {
            for p in payments {
                let method = p["method"] as? String ?? p["payment_method"] as? String ?? "Cash"
                let amount = (p["amount"] as? NSNumber)?.doubleValue ?? 0
                parsed.append((method, amount))
            }
        }
        legs = parsed.isEmpty ? [(paymentMethod, total)] : parsed
    }
}

struct DayBills {
    var total = 0.0
    var cash = 0.0
    var online = 0.0
    var udhaar = 0.0
    var count = 0
}

enum BillsMath {
    /// Bills for one PKT business day, split by payment leg.
    /// PREVIEW ONLY (Phase 1): this is billed sales, not the unified
    /// day model's TOTAL SALE (unbilled/wasool/closing land Phase 2).
    static func bills(on day: Date, sales: [SaleRow]) -> DayBills {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let target = cal.dateComponents([.year, .month, .day], from: day)
        var out = DayBills()
        for sale in sales {
            guard let date = parseTimestamp(sale.timestamp) else { continue }
            let c = cal.dateComponents([.year, .month, .day], from: date)
            guard c.year == target.year, c.month == target.month, c.day == target.day
            else { continue }
            out.count += 1
            out.total += sale.total
            for leg in sale.legs {
                let m = leg.method.lowercased()
                if m.contains("khata") || m.contains("udhaar") {
                    out.udhaar += leg.amount
                } else if m.contains("cash") {
                    out.cash += leg.amount
                } else {
                    out.online += leg.amount
                }
            }
        }
        return out
    }

    static func parseTimestamp(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return d }
        // Mobile writers store local wall-clock ISO without offset;
        // treat as Asia/Karachi wall clock.
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Karachi")
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss",
                       "yyyy-MM-dd HH:mm:ss"] {
            f.dateFormat = format
            if let d = f.date(from: raw) { return d }
        }
        return nil
    }
}
