import AuthenticationServices
import CryptoKit
import Foundation
import Network
import SwiftUI
import UIKit

/// v1.1.0 completion services: Google sign-in + Drive backup,
/// cloud AI (Gemini / NVIDIA), live RTDB streaming, LAN print
/// relay test, and full restore. Plain word labels everywhere —
/// brother-friendly, no icon-only controls.

// MARK: - Google sign-in + Drive

/// Google OAuth via ASWebAuthenticationSession + PKCE, then
/// Firebase Auth REST `signInWithIdp`, then Drive REST with the
/// Google access token (appDataFolder only, same scope as Flutter).
///
/// Uses the Flutter iOS OAuth client: CI injects it from the
/// same GOOGLE_SERVICE_INFO_PLIST secret into GIDClientID +
/// reversed scheme. Bundle com.ssmartpos matches registration,
/// so no paste/setup. Installing replaces the Flutter app.
enum GoogleAuth {
    /// True iOS CLIENT_ID from the Flutter GoogleService-Info.plist
    /// (bundled by CI from the same secret, exactly like Flutter),
    /// falling back to the injected GIDClientID. Never the WEB
    /// client — Google blocks custom-scheme redirects for it.
    static var clientId: String {
        if let path = Bundle.main.path(
            forResource: "GoogleService-Info", ofType: "plist"),
           let dict = NSDictionary(contentsOfFile: path),
           let cid = dict["CLIENT_ID"] as? String,
           GoogleOAuthCore.isUsableIOSClientId(
               cid, webClientId: BackendConfig.googleWebClientId) {
            return cid
        }
        return Bundle.main.object(forInfoDictionaryKey: "GIDClientID")
            as? String ?? ""
    }
    static var isConfigured: Bool {
        GoogleOAuthCore.isUsableIOSClientId(
            clientId, webClientId: BackendConfig.googleWebClientId)
    }
    static var hasDriveSession: Bool {
        Keychain.load("googleRefreshToken") != nil
            || Keychain.load("googleAccessToken") != nil
    }


    private static func randomToken(_ count: Int) -> String {
        let chars = Array(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return String((0..<count).map { _ in chars.randomElement()! })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Full Google sign-in. Returns the signed-in Firebase email.
    @MainActor
    static func signIn() async throws -> String {
        guard isConfigured else {
            throw plainError(
                "Google iOS client is missing in this build. "
                + "Install the latest SS Mart update, then try again. "
                + "Email sign-in works now.")
        }
        let verifier = randomToken(64)
        let challenge = base64URL(Data(
            SHA256.hash(data: Data(verifier.utf8))))
        let state = randomToken(24)
        guard let url = GoogleOAuthCore.authorizationURL(
            clientId: clientId, codeChallenge: challenge, state: state)
        else {
            throw plainError("Google sign-in link could not be made.")
        }
        let callback = try await WebAuthSession.present(
            url: url,
            scheme: GoogleOAuthCore.reversedScheme(clientId: clientId))
        let query = URLComponents(url: callback,
                                  resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value
        }
        if let error = value("error") {
            throw plainError(
                "Google said: \(error). "
                + (isConfigured
                   ? "Try again."
                   : "This build still needs the one-time iOS client "
                     + "registration. "
                     + "Email sign-in works now."))
        }
        guard value("state") == state, let code = value("code") else {
            throw plainError("Google sign-in did not finish. Try again.")
        }
        let tokens = try await exchangeCode(code, verifier: verifier)
        store(tokens)
        guard let idToken = tokens.idToken else {
            throw plainError("Google did not return an identity token.")
        }
        return try await AuthSession.shared.signInWithGoogle(
            googleIdToken: idToken)
    }

    struct Tokens {
        var accessToken: String?
        var refreshToken: String?
        var idToken: String?
        var expiresIn: Double = 3600
    }

    private static func store(_ tokens: Tokens) {
        if let access = tokens.accessToken {
            Keychain.save(access, for: "googleAccessToken")
            UserDefaults.standard.set(
                Date().timeIntervalSince1970 + tokens.expiresIn - 60,
                forKey: "google_access_expiry")
        }
        if let refresh = tokens.refreshToken {
            Keychain.save(refresh, for: "googleRefreshToken")
        }
    }

    private static func tokenRequest(
        _ fields: [String: String]) async throws -> Tokens {
        var req = URLRequest(
            url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/x-www-form-urlencoded",
                     forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)"
        }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = LedgerJSON.object(data) else {
            let detail = LedgerJSON.object(data)
                .flatMap { LedgerJSON.string($0["error_description"])
                    ?? LedgerJSON.string($0["error"]) } ?? "unknown"
            throw plainError("Google token step failed: \(detail).")
        }
        return Tokens(
            accessToken: LedgerJSON.string(json["access_token"]),
            refreshToken: LedgerJSON.string(json["refresh_token"]),
            idToken: LedgerJSON.string(json["id_token"]),
            expiresIn: LedgerJSON.number(json["expires_in"]))
    }

    private static func exchangeCode(
        _ code: String, verifier: String) async throws -> Tokens {
        try await tokenRequest([
            "client_id": clientId,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": GoogleOAuthCore.redirectURI(
                clientId: clientId),
        ])
    }

    /// A live Google access token for Drive, refreshing when needed.
    static func accessToken() async throws -> String {
        let expiry = UserDefaults.standard.double(
            forKey: "google_access_expiry")
        if let saved = Keychain.load("googleAccessToken"),
           expiry > Date().timeIntervalSince1970 {
            return saved
        }
        guard let refresh = Keychain.load("googleRefreshToken") else {
            throw plainError(
                "Google Drive is not connected yet. "
                + "Tap Connect Google Drive first.")
        }
        let tokens = try await tokenRequest([
            "client_id": clientId,
            "refresh_token": refresh,
            "grant_type": "refresh_token",
        ])
        store(tokens)
        guard let access = tokens.accessToken else {
            throw plainError("Google Drive session expired. Connect again.")
        }
        return access
    }

    static func signOutGoogle() {
        Keychain.delete("googleAccessToken")
        Keychain.delete("googleRefreshToken")
    }

    static func plainError(_ message: String) -> NSError {
        NSError(domain: "SSmartSwift", code: 400, userInfo: [
            NSLocalizedDescriptionKey: message])
    }
}

/// ASWebAuthenticationSession presenter with a real anchor window.
@MainActor
final class WebAuthSession: NSObject,
    ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    static func present(url: URL, scheme: String) async throws -> URL {
        let presenter = WebAuthSession()
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url, callbackURLScheme: scheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error {
                    let ns = error as NSError
                    if ns.domain == ASWebAuthenticationSessionErrorDomain,
                       ns.code == ASWebAuthenticationSessionError
                           .canceledLogin.rawValue {
                        continuation.resume(throwing: GoogleAuth.plainError(
                            "Google sign-in was cancelled."))
                    } else {
                        continuation.resume(throwing: GoogleAuth.plainError(
                            "Google sign-in failed: "
                            + error.localizedDescription))
                    }
                } else {
                    continuation.resume(throwing: GoogleAuth.plainError(
                        "Google sign-in did not finish."))
                }
            }
            session.presentationContextProvider = presenter
            session.prefersEphemeralWebBrowserSession = false
            presenter.session = session
            if !session.start() {
                continuation.resume(throwing: GoogleAuth.plainError(
                    "Google sign-in screen could not open."))
            }
        }
    }

    func presentationAnchor(
        for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
            ?? UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.windows.first
            ?? ASPresentationAnchor()
    }
}

// MARK: - Drive backup (appDataFolder, same as Flutter)

enum DriveClient {
    struct DriveFile: Identifiable {
        var id: String
        var name: String
        var createdTime: String
    }

    private static func request(
        _ url: URL, method: String = "GET",
        body: Data? = nil, contentType: String? = nil
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("Bearer \(try await GoogleAuth.accessToken())",
                     forHTTPHeaderField: "Authorization")
        if let contentType {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        req.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let detail = LedgerJSON.object(data)
                .flatMap { $0["error"] as? [String: Any] }
                .flatMap { LedgerJSON.string($0["message"]) }
                ?? "HTTP \(status)"
            throw GoogleAuth.plainError("Google Drive failed: \(detail)")
        }
        return data
    }

    static func uploadBackup(data: Data, name: String) async throws -> String {
        let boundary = "ssmart-\(UUID().uuidString)"
        let metadata: [String: Any] = [
            "name": name, "parents": ["appDataFolder"],
            "mimeType": "application/json",
        ]
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(LedgerJSON.data(metadata))
        body.append(Data("\r\n--\(boundary)\r\n".utf8))
        body.append(Data("Content-Type: application/json\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = URL(string:
            "https://www.googleapis.com/upload/drive/v3/files"
            + "?uploadType=multipart&fields=id,name")!
        let response = try await request(
            url, method: "POST", body: body,
            contentType: "multipart/related; boundary=\(boundary)")
        let json = LedgerJSON.object(response) ?? [:]
        // Keep newest 10, delete the rest (Flutter retention shape).
        if let files = try? await listBackups() {
            for id in DriveBackupCore.idsToDelete(
                idsNewestFirst: files.map { $0.id }, keep: 10) {
                _ = try? await request(
                    URL(string:
                        "https://www.googleapis.com/drive/v3/files/\(id)")!,
                    method: "DELETE")
            }
        }
        UserDefaults.standard.set(
            KhataCore.isoPKT(Date()), forKey: "sspos_swift_drive_last_ok")
        return LedgerJSON.string(json["name"]) ?? name
    }

    static func listBackups() async throws -> [DriveFile] {
        let query = "name contains 'ssmart-pos-backup'"
        let encoded = query.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed) ?? query
        let url = URL(string:
            "https://www.googleapis.com/drive/v3/files"
            + "?spaces=appDataFolder&q=\(encoded)"
            + "&orderBy=createdTime%20desc"
            + "&fields=files(id,name,createdTime)&pageSize=30")!
        let data = try await request(url)
        let json = LedgerJSON.object(data) ?? [:]
        let files = json["files"] as? [[String: Any]] ?? []
        return files.compactMap { file in
            guard let id = LedgerJSON.string(file["id"]) else { return nil }
            return DriveFile(
                id: id,
                name: LedgerJSON.string(file["name"]) ?? id,
                createdTime: LedgerJSON.string(file["createdTime"]) ?? "")
        }
    }

    static func download(_ file: DriveFile) async throws -> Data {
        try await request(URL(string:
            "https://www.googleapis.com/drive/v3/files/\(file.id)?alt=media")!)
    }
}

// MARK: - Cloud AI (Gemini / NVIDIA, keys in Keychain)

enum CloudAI {
    static var hasKey: Bool {
        Keychain.load("geminiKey") != nil
            || Keychain.load("nvidiaKey") != nil
    }
    static var providerName: String {
        if Keychain.load("geminiKey") != nil { return "Gemini" }
        if Keychain.load("nvidiaKey") != nil { return "NVIDIA" }
        return "none"
    }

    /// One real HTTPS chat call. Gemini first when its key exists,
    /// NVIDIA as fallback; errors are plain words, never faked.
    static func ask(system: String, user: String,
                    imageJPEG: Data? = nil) async throws -> String {
        var lastError: Error?
        if let key = Keychain.load("geminiKey") {
            do {
                return try await gemini(
                    key: key, system: system, user: user,
                    imageJPEG: imageJPEG)
            } catch { lastError = error }
        }
        if let key = Keychain.load("nvidiaKey") {
            do {
                return try await nvidia(
                    key: key, system: system, user: user,
                    imageJPEG: imageJPEG)
            } catch { lastError = error }
        }
        if let lastError { throw lastError }
        throw GoogleAuth.plainError(
            "No cloud AI key saved. Add a Gemini or NVIDIA key in "
            + "Settings → Cloud AI keys. "
            + "Local Ask rules still work without a key.")
    }

    private static func gemini(key: String, system: String,
                               user: String,
                               imageJPEG: Data?) async throws -> String {
        let model = "gemini-2.0-flash"
        var parts: [[String: Any]] = [["text": user]]
        if let imageJPEG {
            parts.append(["inline_data": [
                "mime_type": "image/jpeg",
                "data": imageJPEG.base64EncodedString(),
            ]])
        }
        let payload: [String: Any] = [
            "system_instruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["temperature": 0.1],
        ]
        var req = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/"
            + "\(model):generateContent")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = LedgerJSON.data(payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = LedgerJSON.object(data) ?? [:]
        guard status == 200 else {
            let detail = (json["error"] as? [String: Any])
                .flatMap { LedgerJSON.string($0["message"]) }
                ?? "HTTP \(status)"
            throw GoogleAuth.plainError("Gemini failed: \(detail)")
        }
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let content = candidates.first?["content"] as? [String: Any]
        let outParts = content?["parts"] as? [[String: Any]] ?? []
        let text = outParts.compactMap {
            LedgerJSON.string($0["text"])
        }.joined(separator: "\n")
        guard !text.isEmpty else {
            throw GoogleAuth.plainError("Gemini returned no answer.")
        }
        return text
    }

    private static func nvidia(key: String, system: String,
                               user: String,
                               imageJPEG: Data?) async throws -> String {
        let model = imageJPEG == nil
            ? "meta/llama-3.3-70b-instruct"
            : "meta/llama-3.2-90b-vision-instruct"
        var content: Any = user
        if let imageJPEG {
            content = [
                ["type": "text", "text": user],
                ["type": "image_url", "image_url": [
                    "url": "data:image/jpeg;base64,"
                        + imageJPEG.base64EncodedString(),
                ]],
            ]
        }
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": content],
            ],
            "temperature": 0.1,
            "max_tokens": 1200,
        ]
        var req = URLRequest(url: URL(string:
            "https://integrate.api.nvidia.com/v1/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = LedgerJSON.data(payload)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = LedgerJSON.object(data) ?? [:]
        guard status == 200 else {
            let detail = LedgerJSON.string(json["detail"])
                ?? (json["error"] as? [String: Any])
                    .flatMap { LedgerJSON.string($0["message"]) }
                ?? "HTTP \(status)"
            throw GoogleAuth.plainError("NVIDIA failed: \(detail)")
        }
        let choices = json["choices"] as? [[String: Any]] ?? []
        let message = choices.first?["message"] as? [String: Any]
        guard let text = message.flatMap({
            LedgerJSON.string($0["content"])
        }), !text.isEmpty else {
            throw GoogleAuth.plainError("NVIDIA returned no answer.")
        }
        return text
    }

    static let entrySystem = """
        You turn a Pakistani shopkeeper's words (English/Roman Urdu) \
        into ONE JSON object only, no prose: {"kind": one of \
        khata_loan, khata_wasool, vendor_bill, vendor_payment, \
        expense, sale, question; "name": person/vendor/item/expense \
        name exactly as written; "amount": number in rupees; \
        "qty": number for sale else 1; "method": cash, online, or \
        empty when not said; "answer": short answer only when kind \
        is question}. Never invent a name or amount that was not \
        said. If unsure, use kind question and say what is missing.
        """
}

// MARK: - Live RTDB streaming (SSE, replaces 15s polling)

/// One SSE stream per shop node (RTDB REST streaming). Any put /
/// patch event reloads the shop (debounced). A slow safety poll in
/// RootView remains only as a backstop if a stream dies silently.
final class LiveSync: NSObject, URLSessionDataDelegate {
    // purchase_orders is deliberately NOT streamed: live it is
    // ~32 MB (base64 bill photos), so its initial SSE put and
    // every vendor change re-stream megabytes to the phone.
    // Vendor changes still land via the 60s poll and the reload
    // after this phone's own writes.
    static let nodes = [
        "sales", "expenses", "customer_khata",
        "deleted_khata_entries", "daily_closings",
        "daily_cash_adjustments", "cash_movements", "customers",
        "vendors", "products", "items_to_bring",
    ]

    private var session: URLSession?
    private var parsers: [Int: SSEParser] = [:]
    private var onChange: (() -> Void)?
    private var debounce: DispatchWorkItem?
    private var stopped = false
    private var reconnectScheduled = false
    private var seenFirstEvent: Set<Int> = []
    private var connectSerial = 0
    private var lastFire = Date.distantPast
    private let lock = NSLock()

    func start(onChange: @escaping () -> Void) {
        lock.lock()
        self.onChange = onChange
        stopped = false
        lock.unlock()
        Task { await connect() }
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        session?.invalidateAndCancel()
        session = nil
    }

    private func connect() async {
        guard let token = await BackendClient.shared.currentToken()
        else {
            scheduleReconnect()
            return
        }
        lock.lock()
        let isStopped = stopped
        lock.unlock()
        if isStopped { return }
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 16
        config.timeoutIntervalForRequest = 3600
        config.timeoutIntervalForResource = 3600
        let newSession = URLSession(
            configuration: config, delegate: self,
            delegateQueue: OperationQueue())
        lock.lock()
        reconnectScheduled = false
        connectSerial += 1
        seenFirstEvent = []
        parsers = [:]
        let oldSession = session
        session = newSession
        lock.unlock()
        oldSession?.invalidateAndCancel()
        for node in Self.nodes {
            guard let url = URL(string:
                "\(BackendConfig.databaseURL)/\(node).json?auth=\(token)")
            else { continue }
            var req = URLRequest(url: url)
            req.setValue("text/event-stream",
                         forHTTPHeaderField: "Accept")
            req.cachePolicy = .reloadIgnoringLocalCacheData
            newSession.dataTask(with: req).resume()
        }
    }

    private func scheduleReconnect() {
        // ONE reconnect only. v1.4.1: each of 12 dying tasks
        // scheduled its own reconnect; each reconnect invalidated
        // the other 11 tasks, which scheduled 11 more — an
        // endless reconnect/full-payload storm that auto-closed
        // the app on device.
        lock.lock()
        if reconnectScheduled || stopped {
            lock.unlock(); return
        }
        reconnectScheduled = true
        lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isStopped = self.stopped
            self.lock.unlock()
            if !isStopped { Task { await self.connect() } }
        }
    }

    private func fireChange() {
        lock.lock()
        // Trailing-edge throttle: at most one reload per 10s,
        // but a change inside the window still reloads when the
        // window ends instead of waiting for the 120s poll.
        let elapsed = Date().timeIntervalSince(lastFire)
        let delay = elapsed < 10 ? (10 - elapsed) : 0.8
        if elapsed >= 10 { lastFire = Date() }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.lastFire = Date()
            self.lock.unlock()
            self.onChange?()
        }
        debounce = work
        lock.unlock()
        DispatchQueue.main.asyncAfter(
            deadline: .now() + delay, execute: work)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive data: Data) {
        guard let text = String(data: data, encoding: .utf8) else {
            return
        }
        lock.lock()
        var parser = parsers[dataTask.taskIdentifier] ?? SSEParser()
        let events = parser.feed(text)
        parsers[dataTask.taskIdentifier] = parser
        lock.unlock()
        for event in events {
            // The first put on each stream is the initial snapshot,
            // not a change — ignoring it stops a full reload storm
            // right after launch.
            lock.lock()
            let isFirst = !seenFirstEvent.contains(dataTask.taskIdentifier)
            if isFirst { seenFirstEvent.insert(dataTask.taskIdentifier) }
            let reconnected = connectSerial > 1
            lock.unlock()
            // First put after a REconnect is a fresh snapshot that
            // may contain changes missed while disconnected —
            // reload from it instead of ignoring it as initial.
            if event.isDataChange && (!isFirst || reconnected) {
                fireChange()
            }
            if event.needsReconnect { scheduleReconnect() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        lock.lock()
        parsers[task.taskIdentifier] = nil
        seenFirstEvent.remove(task.taskIdentifier)
        let isStopped = stopped
        let isCurrent = session === self.session
        lock.unlock()
        // Completions from an invalidated old session must not
        // schedule anything (that was the reconnect storm). A
        // clean server close (error nil, e.g. token expiry) must
        // reconnect too, or live sync silently dies.
        if !isStopped && isCurrent {
            scheduleReconnect()
        }
    }
}

// MARK: - LAN print relay

enum PrintRelay {
    /// Send raw ESC/POS bytes to a relay/printer at host:port and
    /// report plainly. Used for the shop-computer/Android relay and
    /// the settings test print. A sent write is "sent", never
    /// claimed as proven printed.
    static func send(bytes: Data, host: String, port: Int,
                     completion: @escaping (String) -> Void) {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, (1...65535).contains(port),
              let nwPort = NWEndpoint.Port(rawValue: UInt16(port))
        else {
            completion("Enter the relay address first, like 192.168.1.20:9100.")
            return
        }
        let connection = NWConnection(
            host: NWEndpoint.Host(trimmed), port: nwPort, using: .tcp)
        var finished = false
        func finish(_ message: String) {
            if finished { return }
            finished = true
            connection.cancel()
            DispatchQueue.main.async { completion(message) }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.send(
                    content: bytes,
                    completion: .contentProcessed { error in
                        if let error {
                            finish("Relay send failed: "
                                   + error.localizedDescription)
                        } else {
                            finish("Sent to relay \(trimmed):\(port). "
                                   + "Check the printer for the bill.")
                        }
                    })
            case .failed(let error):
                finish("Could not reach relay \(trimmed):\(port): "
                       + error.localizedDescription)
            default:
                break
            }
        }
        connection.start(queue: .global())
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
            finish("Relay \(trimmed):\(port) did not answer in time. "
                   + "Check it is on and on the same Wi-Fi.")
        }
    }

    static func parseRelay(_ text: String) -> (host: String, port: Int) {
        let parts = text.trimmingCharacters(in: .whitespaces)
            .split(separator: ":")
        if parts.count == 2, let port = Int(parts[1]) {
            return (String(parts[0]), port)
        }
        return (text.trimmingCharacters(in: .whitespaces), 9100)
    }
}
