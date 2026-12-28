import Foundation

/// Pure helpers for the v1.1.0 completion work: Firebase RTDB
/// streaming (SSE) parsing, cloud-AI entry mapping, Google OAuth
/// URL building, and the full-restore plan. No UIKit, no network —
/// unit-tested in Phase5CoreTests with mocks only.


// MARK: - Huge-string stripping (real-data memory guard)

/// The live `purchase_orders` node is ~32 MB of JSON because
/// bill photos are stored as base64 `bill_url` strings, repeated
/// inside order_entries/payments rows. Parsing that whole graph
/// on every load (and re-streaming it over SSE) is what kept
/// auto-closing the app on device at real data scale, while
/// every simulator fixture stayed tiny. The shop screens never
/// read those image strings, so loads blank any string longer
/// than `maxStringBytes` BEFORE JSONSerialization builds the
/// object graph. Single byte pass, valid JSON out, every other
/// value byte-identical. Backup export does NOT strip — a
/// backup must keep the bill photos.
public enum HugeStringStripper {
    public static let marker = "__SSMART_PHOTO__"
    public static func strip(_ data: Data,
                             maxStringBytes: Int = 16384) -> Data {
        // Fast path: nothing that large can hide in a small body.
        if data.count <= maxStringBytes { return data }
        let bytes = [UInt8](data)
        var out = Data()
        out.reserveCapacity(min(data.count, 1 << 20))
        var i = 0
        var segmentStart = 0
        var stripped = false
        while i < bytes.count {
            if bytes[i] != 0x22 { // not a quote
                i += 1
                continue
            }
            // Scan one string literal, honouring backslash escapes.
            var j = i + 1
            var escaped = false
            while j < bytes.count {
                let b = bytes[j]
                if escaped {
                    escaped = false
                } else if b == 0x5C { // backslash
                    escaped = true
                } else if b == 0x22 {
                    break
                }
                j += 1
            }
            if j >= bytes.count { break } // unterminated: leave as-is
            if j - i - 1 > maxStringBytes {
                // Replace content with a tiny marker: screens can
                // still know a bill photo EXISTS (and fetch just
                // that one on tap) without holding megabytes.
                out.append(contentsOf: bytes[segmentStart...i])
                out.append(contentsOf: Array(marker.utf8))
                segmentStart = j
                stripped = true
            }
            i = j + 1
        }
        if !stripped { return data }
        out.append(contentsOf: bytes[segmentStart...])
        return out
    }
}

// MARK: - RTDB REST streaming (Server-Sent Events)

/// Incremental parser for the RTDB REST stream format:
///   event: put
///   data: {"path":"/","data":{...}}
/// Blank line ends one event. `keep-alive` events carry null data.
public struct SSEParser {
    public struct Event: Equatable {
        public var name: String
        public var data: String
        public init(name: String, data: String) {
            self.name = name
            self.data = data
        }
        /// True when this event means shop data changed.
        public var isDataChange: Bool {
            name == "put" || name == "patch"
        }
        /// True when the stream must be reopened with a fresh token.
        public var needsReconnect: Bool {
            name == "auth_revoked" || name == "cancel"
        }
    }

    private var buffer = ""
    private var eventName = "message"
    private var dataLines: [String] = []
    private var discardingLongLine = false
    /// We only need the event name. RTDB's first `put` for a node
    /// carries the WHOLE node on one line (megabytes for sales /
    /// khata). v1.4.1 buffered and re-sliced that line on every
    /// chunk — O(n^2) copying across 12 streams, a device
    /// watchdog/jetsam auto-close. Cap what is kept and discard
    /// the rest of any long line as it streams past.
    private static let maxKeptLine = 8192
    private static let maxKeptData = 1024

    public init() {}

    /// Feed one chunk of stream text; returns completed events.
    public mutating func feed(_ chunk: String) -> [Event] {
        var rest = Substring(chunk)
        if discardingLongLine {
            guard let newline = rest.firstIndex(of: "\n") else {
                return []
            }
            rest = rest[rest.index(after: newline)...]
            discardingLongLine = false
        }
        buffer += rest
        var events: [Event] = []
        while let newline = buffer.firstIndex(of: "\n") {
            var line = String(buffer[..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            if line.hasSuffix("\r") { line = String(line.dropLast()) }
            if line.isEmpty {
                if !dataLines.isEmpty || eventName != "message" {
                    events.append(Event(
                        name: eventName,
                        data: dataLines.joined(separator: "\n")))
                }
                eventName = "message"
                dataLines = []
            } else if line.hasPrefix("event:") {
                eventName = line.dropFirst(6)
                    .trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let kept = dataLines.reduce(0) { $0 + $1.count }
                if kept < Self.maxKeptData {
                    dataLines.append(String(
                        line.dropFirst(5)
                            .trimmingCharacters(in: .whitespaces)
                            .prefix(Self.maxKeptData - kept)))
                }
            }
            // Lines starting with ":" are stream comments; ignore.
        }
        if buffer.count > Self.maxKeptLine {
            // One giant data line still streaming: keep nothing,
            // skip to its newline in a later chunk.
            buffer = ""
            discardingLongLine = true
        }
        return events
    }
}

// MARK: - Cloud AI entry mapping

/// Cloud AI never writes and never invents a record: it only turns
/// the shopkeeper's words into one JSON proposal, which is mapped
/// back to the local Ask grammar and re-parsed by AskParser. The
/// local parser + Confirm card remain the only gate to a write, so
/// a cloud hallucination cannot create a name or an amount the
/// local rules would not accept.
public enum CloudAIEntry {
    /// JSON proposal -> canonical Ask text, or nil when the proposal
    /// is not a usable entry (caller then shows the AI answer text).
    public static func canonicalText(json: [String: Any]) -> String? {
        let kind = (json["kind"] as? String ?? "")
            .lowercased().trimmingCharacters(in: .whitespaces)
        let name = (json["name"] as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        let amount = amountValue(json["amount"])
        let method = (json["method"] as? String ?? "")
            .lowercased().trimmingCharacters(in: .whitespaces)
        let methodTail = method == "online" ? " online"
            : (method == "cash" ? " cash" : "")
        guard amount > 0 else { return nil }
        let amt = amount == amount.rounded()
            ? String(Int(amount)) : String(amount)
        switch kind {
        case "khata_loan", "udhaar", "loan":
            guard !name.isEmpty else { return nil }
            return "\(name) loan \(amt)"
        case "khata_wasool", "wasool":
            guard !name.isEmpty else { return nil }
            return "wasool \(name) \(amt)\(methodTail)"
        case "vendor_bill":
            guard !name.isEmpty else { return nil }
            return "\(name) bill \(amt)"
        case "vendor_payment":
            guard !name.isEmpty else { return nil }
            return "pay \(name) \(amt)\(methodTail)"
        case "expense", "kharcha":
            let label = name.isEmpty ? "kharcha" : name
            return "\(label) kharcha \(amt)\(methodTail)"
        case "sale":
            guard !name.isEmpty else { return nil }
            let qty = max(1, Int(amountValue(json["qty"])))
            return "sold \(qty) \(name) \(amt)\(methodTail)"
        default:
            return nil
        }
    }

    static func amountValue(_ value: Any?) -> Double {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String {
            return Double(text.replacingOccurrences(of: ",", with: "")) ?? 0
        }
        return 0
    }

    /// Extract the first JSON object from an AI reply that may wrap
    /// it in prose or code fences.
    public static func extractJSON(_ text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"), start < end else {
            return nil
        }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return nil }
        return dict
    }
}

// MARK: - Google OAuth (PKCE, iOS client)

public enum GoogleOAuthCore {
    /// Reversed-client-id scheme Google registers for iOS clients:
    /// 123-abc.apps.googleusercontent.com ->
    /// com.googleusercontent.apps.123-abc
    public static func reversedScheme(clientId: String) -> String {
        let suffix = ".apps.googleusercontent.com"
        var base = clientId.trimmingCharacters(in: .whitespaces)
        if base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        return "com.googleusercontent.apps.\(base)"
    }

    public static func redirectURI(clientId: String) -> String {
        "\(reversedScheme(clientId: clientId)):/oauth2redirect"
    }

    public static func authorizationURL(
        clientId: String, codeChallenge: String, state: String
    ) -> URL? {
        var components = URLComponents(
            string: "https://accounts.google.com/o/oauth2/v2/auth")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri",
                         value: redirectURI(clientId: clientId)),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(
                name: "scope",
                value: "openid email profile "
                    + "https://www.googleapis.com/auth/drive.appdata"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        return components?.url
    }

    /// True when a pasted client id looks like a Google OAuth client
    /// id (iOS or web). Never a secret — client ids are public.
    /// True only for a usable iOS OAuth client id. The WEB client
    /// (serverClientId) must never be used here: Google rejects the
    /// reversed-client custom-scheme redirect for WEB clients with
    /// "Access blocked: Custom scheme URIs are not allowed".
    public static func isUsableIOSClientId(
        _ text: String, webClientId: String) -> Bool {
        looksLikeClientId(text)
            && text.trimmingCharacters(in: .whitespacesAndNewlines)
                != webClientId
    }

    public static func looksLikeClientId(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix(".apps.googleusercontent.com")
            && !trimmed.contains(" ")
            && trimmed.count > 30
    }
}

// MARK: - Full restore plan

/// Full restore replaces each backup section on the server, but
/// only after a fresh backup of the live data has been taken and
/// the owner confirms. Sections missing from the file, marked
/// `_error`, or not in the known node list are never touched.
public enum RestoreCore {
    public struct Plan {
        public var replace: [(node: String, records: Int)] = []
        public var skipped: [String] = []
        public var totalRecords: Int {
            replace.reduce(0) { $0 + $1.records }
        }
    }

    public static func plan(sections: [String: Any],
                            knownNodes: [String]) -> Plan {
        var plan = Plan()
        for node in knownNodes {
            guard let value = sections[node] else {
                plan.skipped.append("\(node) (not in backup — kept live)")
                continue
            }
            if let map = value as? [String: Any] {
                if map["_error"] != nil {
                    plan.skipped.append(
                        "\(node) (backup section unreadable — kept live)")
                } else {
                    plan.replace.append((node, map.count))
                }
            } else if value is NSNull {
                plan.replace.append((node, 0))
            } else if let list = value as? [Any] {
                plan.replace.append(
                    (node, list.filter { !($0 is NSNull) }.count))
            } else {
                plan.skipped.append("\(node) (unknown shape — kept live)")
            }
        }
        return plan
    }
}

// MARK: - Drive backup naming

public enum DriveBackupCore {
    public static func fileName(stamp: String) -> String {
        "ssmart-pos-backup-\(stamp).json"
    }
    /// Keep the newest `keep` Drive backups; return ids to delete.
    /// Input must be newest-first (Drive list orderBy createdTime).
    public static func idsToDelete(idsNewestFirst: [String],
                                   keep: Int) -> [String] {
        guard idsNewestFirst.count > keep else { return [] }
        return Array(idsNewestFirst.dropFirst(max(0, keep)))
    }
}

// MARK: - Firebase session restore

/// securetoken.googleapis.com answers snake_case
/// (id_token / refresh_token / expires_in), unlike Identity
/// Toolkit sign-in which answers camelCase. Decoding the refresh
/// reply as camelCase failed every time, so a saved session never
/// restored and the sign-in screen returned on every reopen.
public struct FirebaseRefreshResponse: Decodable {
    public let idToken: String
    public let refreshToken: String?
    public let expiresIn: String?
    enum CodingKeys: String, CodingKey {
        case idToken = "id_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case camelId = "idToken"
        case camelRefresh = "refreshToken"
        case camelExpires = "expiresIn"
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        idToken = try c.decodeIfPresent(String.self, forKey: .idToken)
            ?? c.decode(String.self, forKey: .camelId)
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken)
            ?? c.decodeIfPresent(String.self, forKey: .camelRefresh)
        expiresIn = try c.decodeIfPresent(String.self, forKey: .expiresIn)
            ?? c.decodeIfPresent(String.self, forKey: .camelExpires)
    }
}
