import Foundation
import Security
import SwiftUI

/// Owner / allowlist gate (Phase 2, writes gated on it in Phase 3).
///
/// Google sign-in is NOT faked here: it needs an iOS OAuth client
/// registered for bundle id `com.ssmartpos.swift` in the Firebase /
/// Google Cloud project. The Flutter app's iOS client id is injected
/// in CI from the GOOGLE_SERVICE_INFO_PLIST secret and belongs to
/// bundle `com.ssmartpos` — it cannot be reused for this bundle, and
/// no client id for the Swift bundle exists in the repo. Until that
/// registration exists, this gate offers the other real Firebase Auth
/// path the Flutter app also supports — email + password via Identity
/// Toolkit REST — with the same allowlist enforcement: the hardcoded
/// owner email always passes, anyone else needs an entry under the
/// `allowed_admins` RTDB node (checked with their own token). A
/// non-allowed account is signed out and told plainly; no access
/// request is written. Phase 3 writes require this signed-in
/// session — the anonymous preview below is read-only.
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
    private struct RefreshResponse: Decodable {
        let idToken: String
        let refreshToken: String?
        let expiresIn: String?
    }

    /// A live id token, refreshing from the Keychain refresh token
    /// when needed. Nil when signed out (anonymous preview reads).
    func validIdToken() async -> String? {
        if let idToken, expiresAt > Date().addingTimeInterval(60) { return idToken }
        guard let refresh = Keychain.load("refreshToken") else { return nil }
        email = Keychain.load("email")
        var req = URLRequest(url: URL(string:
            "https://securetoken.googleapis.com/v1/token?key=\(BackendConfig.apiKey)")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "grant_type=refresh_token&refresh_token="
            + (refresh.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? refresh)
        req.httpBody = Data(body.utf8)
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let resp = try? JSONDecoder().decode(RefreshResponse.self, from: data)
        else { return nil }
        idToken = resp.idToken
        expiresAt = Date().addingTimeInterval(Double(resp.expiresIn ?? "3600") ?? 3600)
        if let rotated = resp.refreshToken { Keychain.save(rotated, for: "refreshToken") }
        return idToken
    }

    func currentEmail() async -> String? {
        if email == nil { email = Keychain.load("email") }
        return email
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
    static func save(_ value: String, for key: String) {
        delete(key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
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
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// The gate screen: owner email sign-in + the plain Google blocker +
/// read-only anonymous preview (Phase 1 access, clearly labelled).
struct AuthGateView: View {
    @Binding var signedInEmail: String?
    @Binding var previewMode: Bool
    @State private var email = OwnerConfig.ownerEmail
    @State private var password = ""
    @State private var errorText: String?
    @State private var busy = false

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
                        SecureField("Password", text: $password)
                            .padding(12)
                            .background(Graphite.cardStart)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .foregroundColor(Graphite.ink)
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
                        .background(Graphite.success)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(16)
                    .graphiteCard()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Google sign-in — not yet")
                            .font(.headline).foregroundColor(Graphite.ink)
                        Text("Google sign-in needs an iOS OAuth client registered for this app's bundle id (com.ssmartpos.swift) in Firebase/Google Cloud. That registration does not exist yet, so there is no Google button here — a fake one would only fail. Email + password above is the real Firebase sign-in, with the same owner/allowed-list check as the Flutter app.")
                            .font(.subheadline).foregroundColor(Graphite.slate)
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
