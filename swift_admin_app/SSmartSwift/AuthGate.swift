import Foundation
import Security
import SwiftUI

/// Owner / allowlist gate (Phase 2, writes gated on it in Phase 3).
///
/// Two real Firebase Auth paths, same allowlist enforcement (owner
/// email always passes, anyone else needs `allowed_admins`):
/// email + password via Identity Toolkit REST, and Google via
/// ASWebAuthenticationSession + PKCE -> `signInWithIdp` (see
/// GoogleAuth in CompleteServices.swift for the one-time iOS OAuth
/// client injected by CI). Writes require this
/// signed-in session — the anonymous preview below is read-only.
enum OwnerConfig {
    static let ownerEmail = "saim.suhail.5@gmail.com"
    static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespaces).lowercased()
    }
    static func isOwner(_ email: String?) -> Bool {
        guard let email else { return false }
        return normalize(email) == ownerEmail
    }
    /// RTDB key for an email: normalize, then '.' -> ','.
    static func encodeKey(_ email: String) -> String {
        normalize(email).replacingOccurrences(of: ".", with: ",")
    }
}

actor AuthSession {
    static let shared = AuthSession()
    private var idToken: String?
    private var expiresAt: Date = .distantPast
    private(set) var email: String?

    private struct SignInResponse: Decodable {
        let idToken: String
        let refreshToken: String
        let email: String?
        let expiresIn: String?
    }

    /// A live id token, refreshing from the Keychain refresh token
    /// when needed. Nil when signed out (anonymous preview reads).
    private var refreshTask: Task<String?, Never>?

    func validIdToken() async -> String? {
        if let idToken, expiresAt > Date().addingTimeInterval(60) { return idToken }
        // One refresh in flight: dozens of concurrent node reads
        // at token expiry used to stampede the refresh endpoint.
        if let refreshTask { return await refreshTask.value }
        let task = Task<String?, Never> { await self.refreshIdToken() }
        refreshTask = task
        defer { refreshTask = nil }
        return await task.value
    }

    private func refreshIdToken() async -> String? {
        if let idToken, expiresAt > Date().addingTimeInterval(60) { return idToken }
        guard let refresh = Keychain.load("refreshToken") else { return nil }
        email = Keychain.load("email")
        var req = URLRequest(url: URL(string:
            "https://securetoken.googleapis.com/v1/token?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "grant_type=refresh_token&refresh_token="
            + (refresh.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? refresh)
        req.httpBody = Data(body.utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: req)
        else { return nil } // offline: keep saved session, retry later
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 || status == 401 {
            signOut() // refresh token revoked/expired for real
            return nil
        }
        guard status == 200,
              let resp = try? JSONDecoder().decode(FirebaseRefreshResponse.self, from: data)
        else { return nil }
        idToken = resp.idToken
        expiresAt = Date().addingTimeInterval(Double(resp.expiresIn ?? "3600") ?? 3600)
        if let rotated = resp.refreshToken { Keychain.save(rotated, for: "refreshToken") }
        return idToken
    }

    /// Drop the cached id token so the next call refreshes it
    /// (401 retry). The saved session itself is untouched.
    func invalidateIdToken() {
        idToken = nil
        expiresAt = .distantPast
    }

    func currentEmail() async -> String? {
        if email == nil { email = Keychain.load("email") }
        return email
    }

    /// Durable restore on launch/reopen/reinstall-update: a saved
    /// refresh token + email means signed in. Refresh the id token
    /// now; a network failure must not bounce the owner back to
    /// sign-in (writes refresh again when back online). Only a
    /// real 400/401 from Firebase clears the session (above).
    func restoreSession() async -> String? {
        guard Keychain.load("refreshToken") != nil,
              let saved = Keychain.load("email") else { return nil }
        email = saved
        _ = await validIdToken()
        // validIdToken cleared everything only on revoked token.
        return Keychain.load("refreshToken") == nil ? nil : saved
    }

    /// Email + password sign-in, then allowlist enforcement. Throws
    /// with a plain-words message; never leaves a non-allowed session.
    func signIn(email rawEmail: String, password: String) async throws -> String {
        var req = URLRequest(url: URL(string:
            "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": OwnerConfig.normalize(rawEmail),
            "password": password,
            "returnSecureToken": true,
        ])
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let resp = try? JSONDecoder().decode(SignInResponse.self, from: data)
        else {
            throw NSError(domain: "SSmartSwift", code: 401, userInfo: [
                NSLocalizedDescriptionKey:
                    "Sign-in failed. Check the email and password for the owner account."])
        }
        let signedEmail = resp.email ?? OwnerConfig.normalize(rawEmail)
        return try await finishSignIn(resp: resp, signedEmail: signedEmail)
    }

    /// Google sign-in: exchange the Google id token for a Firebase
    /// session via Identity Toolkit signInWithIdp, then the same
    /// owner/allowlist gate as email sign-in.
    func signInWithGoogle(googleIdToken: String) async throws -> String {
        var req = URLRequest(url: URL(string:
            "https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let postBody = "id_token="
            + (googleIdToken.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics) ?? googleIdToken)
            + "&providerId=google.com"
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "postBody": postBody,
            "requestUri": "https://\(BackendConfig.authDomain)/__/auth/handler",
            "returnSecureToken": true,
            "returnIdpCredential": true,
        ])
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let resp = try? JSONDecoder().decode(SignInResponse.self, from: data),
              let signedEmail = resp.email
        else {
            throw NSError(domain: "SSmartSwift", code: 401, userInfo: [
                NSLocalizedDescriptionKey:
                    "Google sign-in was refused by Firebase. "
                    + "Email sign-in still works."])
        }
        return try await finishSignIn(
            resp: resp, signedEmail: OwnerConfig.normalize(signedEmail))
    }

    private func finishSignIn(resp: SignInResponse,
                              signedEmail: String) async throws -> String {
        if !OwnerConfig.isOwner(signedEmail) {
            let allowed = await isOnAllowlist(email: signedEmail, token: resp.idToken)
            if !allowed {
                // Record access request for owner approval.
                let key = OwnerConfig.encodeKey(signedEmail)
                var req = URLRequest(url: URL(string:
                    "\(BackendConfig.databaseURL)/access_requests/\(key).json?auth=\(resp.idToken)")!)
                req.httpMethod = "PUT"
                req.httpBody = try? JSONSerialization.data(withJSONObject: [
                    "email": signedEmail,
                    "requestedAt": Int64(Date().timeIntervalSince1970 * 1000)])
                _ = try? await URLSession.shared.data(for: req)
                throw NSError(domain: "SSmartSwift", code: 403, userInfo: [
                    NSLocalizedDescriptionKey:
                        "\(signedEmail) is not on this shop's allowed list. "
                        + "Access request sent. Ask the owner to approve it in Settings → Allowed accounts, then sign in again."])
            }
        }
        idToken = resp.idToken
        expiresAt = Date().addingTimeInterval(Double(resp.expiresIn ?? "3600") ?? 3600)
        email = signedEmail
        Keychain.save(resp.refreshToken, for: "refreshToken")
        Keychain.save(signedEmail, for: "email")
        return signedEmail
    }

    private func isOnAllowlist(email: String, token: String) async -> Bool {
        let key = OwnerConfig.encodeKey(email)
        let url = URL(string:
            "\(BackendConfig.databaseURL)/allowed_admins/\(key).json?auth=\(token)")!
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return data != Data("null".utf8)
    }

    /// Forgot password: Firebase reset email (Flutter parity).
    func sendPasswordReset(email rawEmail: String) async throws {
        var req = URLRequest(url: URL(string:
            "https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "requestType": "PASSWORD_RESET",
            "email": OwnerConfig.normalize(rawEmail),
        ])
        let (_, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "SSmartSwift", code: 400, userInfo: [
                NSLocalizedDescriptionKey:
                    "Reset email could not be sent. Check the email address."])
        }
    }

    func signOut() {
        idToken = nil
        email = nil
        expiresAt = .distantPast
        Keychain.delete("refreshToken")
        Keychain.delete("email")
    }
}

enum Keychain {
    private static let service = "com.ssmartpos.swift.auth"
    // Sideloaded builds can lack a keychain access-group
    // entitlement, making SecItemAdd fail silently (-34018).
    // Mirror to the app sandbox only when Keychain refuses, so
    // the session still survives reopen/update; delete clears both.
    private static func mirrorKey(_ key: String) -> String {
        "ssmart_kc_mirror_\(key)"
    }
    @discardableResult
    static func save(_ value: String, for key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String:
                kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary,
                                   attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = query; add.merge(attrs) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: mirrorKey(key))
            return true
        }
        UserDefaults.standard.set(value, forKey: mirrorKey(key))
        return false
    }
    static func load(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let value = String(data: data, encoding: .utf8) {
            return value
        }
        return UserDefaults.standard.string(forKey: mirrorKey(key))
    }
    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: mirrorKey(key))
    }
}

/// The gate screen: owner email sign-in, Google sign-in, and the
/// read-only anonymous preview (clearly labelled).
struct AuthGateView: View {
    @Binding var signedInEmail: String?
    @Binding var previewMode: Bool
    @State private var email = OwnerConfig.ownerEmail
    @State private var password = ""
    @State private var errorText: String?
    @State private var busy = false
    @State private var showPassword = false
    @State private var resetNote: String?

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("SS")
                            .font(.headline.bold()).foregroundColor(.black)
                            .frame(width: 40, height: 40)
                            .background(Graphite.platinum)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Text("SS MART").font(.title3.bold()).foregroundColor(Graphite.ink)
                    }
                    Text("Owner sign-in")
                        .font(.title2.bold()).foregroundColor(Graphite.ink)
                    Text("Complete Swift app — bill, khata, kharcha, vendor, closing, Ask, settings. Same shop data.")
                        .foregroundColor(Graphite.slate)
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Owner email", text: $email)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .padding(12)
                            .background(Graphite.cardStart)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .foregroundColor(Graphite.ink)
                        HStack(spacing: 8) {
                            Group {
                                if showPassword {
                                    TextField("Password", text: $password)
                                } else {
                                    SecureField("Password", text: $password)
                                }
                            }
                            .foregroundColor(Graphite.ink)
                            Button(showPassword ? "Hide" : "Show") {
                                showPassword.toggle()
                            }.font(.caption.bold())
                                .foregroundColor(Graphite.platinum)
                        }
                        .padding(12)
                        .background(Graphite.cardStart)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        Button("Forgot password? Email me a reset link") {
                            Task {
                                do {
                                    try await AuthSession.shared
                                        .sendPasswordReset(email: email)
                                    resetNote = "Reset email sent to \(email). Open it, set a new password, then sign in here."
                                    errorText = nil
                                } catch {
                                    errorText = error.localizedDescription
                                }
                            }
                        }.font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                        if let resetNote {
                            Text(resetNote).font(.subheadline)
                                .foregroundColor(Graphite.success)
                        }
                        Text("Not on the allowed list? Sign in once — an access request is sent to the owner automatically. Waiting for approval? Ask the owner to approve in Settings → Allowed accounts, then sign in again.")
                            .font(.caption).foregroundColor(Graphite.slate)
                        if let errorText {
                            Text(errorText).foregroundColor(Graphite.danger)
                                .font(.subheadline)
                        }
                        Button(busy ? "Signing in…" : "Sign in") {
                            Task { await signIn() }
                        }
                        .disabled(busy || password.isEmpty)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(Graphite.platinum)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(16)
                    .graphiteCard()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Google sign-in")
                            .font(.headline).foregroundColor(Graphite.ink)
                        Text(GoogleAuth.isConfigured
                             ? "Google is set up on this phone. Sign in with the owner Google account — same allowed-list check."
                             : "Google client is built in (same as Flutter). If this build lacks it, email above works now.")
                            .font(.subheadline).foregroundColor(Graphite.slate)
                        Button(busy ? "Opening Google…" : "Sign in with Google") {
                            Task { await googleSignIn() }
                        }
                        .disabled(busy)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(Graphite.platinum)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(16)
                    .graphiteCard()
                    Button("Continue read-only (no sign-in)") {
                        previewMode = true
                    }
                    .foregroundColor(Graphite.platinum)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .graphiteCard()
                }
                .padding(16)
            }
        }
    }

    private func googleSignIn() async {
        busy = true
        defer { busy = false }
        do {
            signedInEmail = try await GoogleAuth.signIn()
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func signIn() async {
        busy = true
        defer { busy = false }
        do {
            signedInEmail = try await AuthSession.shared.signIn(
                email: email, password: password)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}
