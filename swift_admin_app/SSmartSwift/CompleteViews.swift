import SwiftUI
import AVFoundation
import CryptoKit
import PhotosUI
import Vision

/// Complete-app parity surfaces: every control has a plain word
/// label, every money total shows its workings (140 + 130 = 270).

enum AdminPassword {
    // Flutter-compatible algorithm: 16 random salt bytes (base64),
    // SHA-256(salt bytes + password UTF-8), hex. Keys match Flutter.
    static var isSet: Bool {
        Keychain.load("admin_password_hash_v1") != nil
            && Keychain.load("admin_password_salt_v1") != nil
    }
    static func set(_ password: String) {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let salt = Data(bytes)
        Keychain.save(salt.base64EncodedString(), for: "admin_password_salt_v1")
        Keychain.save(hash(password, salt: salt), for: "admin_password_hash_v1")
    }
    static func verify(_ password: String) -> Bool {
        guard let saltB64 = Keychain.load("admin_password_salt_v1"),
              let salt = Data(base64Encoded: saltB64),
              let expected = Keychain.load("admin_password_hash_v1") else { return false }
        return hash(password, salt: salt) == expected
    }
    private static func hash(_ password: String, salt: Data) -> String {
        var data = salt; data.append(Data(password.utf8))
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum LicenseCoreSwift {
    static let publicKeyB64 = "MCowBQYDK2VwAyEAi5Xepc/uZULn5HPaBvAR3PRNDGDlSTfPO3oWBiBRpg0="
    static func deviceCode() -> String {
        let vendor = UIDevice.current.identifierForVendor?.uuidString ?? "ios-fallback"
        let material = "ios:\(vendor):ssmart-pos-v1"
        return SHA256.hash(data: Data(material.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    /// Verify SSM1- product key (Ed25519, SPKI public key stripped).
    static func verify(productKey raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces).uppercased()
        guard text.hasPrefix("SSM1-") else { return "Key must start with SSM1-" }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, value = 0, bytes: [UInt8] = []
        for ch in text.dropFirst(5) {
            guard let idx = alphabet.firstIndex(of: ch) else { continue }
            value = (value << 5) | idx; bits += 5
            if bits >= 8 { bits -= 8; bytes.append(UInt8((value >> bits) & 0xff)) }
        }
        guard bytes.count == 113 else { return "Key length wrong (\(bytes.count), need 113)." }
        let payload = Array(bytes[0..<49]), signature = Array(bytes[49..<113])
        guard payload[0] == 1 else { return "Key version not supported." }
        guard var pub = Data(base64Encoded: publicKeyB64) else { return "Public key missing." }
        if pub.count == 44 { pub = pub.suffix(32) }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub),
              key.isValidSignature(Data(signature), for: Data(payload)) else {
            return "Signature invalid — key not accepted."
        }
        let tier = payload[1]
        let expires = (UInt32(payload[6]) << 24) | (UInt32(payload[7]) << 16)
            | (UInt32(payload[8]) << 8) | UInt32(payload[9])
        if expires > 0 && TimeInterval(expires) <= Date().timeIntervalSince1970 {
            return "Key expired."
        }
        let bind = payload[12..<44].map { String(format: "%02x", $0) }.joined()
        if bind != String(repeating: "0", count: 64) && bind != deviceCode() {
            return "Key is for a different device. This device code: \(deviceCode())"
        }
        if tier == 0 { return "Trial keys do not activate. Trial runs automatically." }
        Keychain.save(text, for: "ssmart_license_product_key_v1")
        return tier == 2 ? "Licensed — Enterprise/Master." : "Licensed — Standard."
    }
    static var trialLine: String {
        let key = "ssmart_trial_expires_at"
        let now = Date().timeIntervalSince1970
        var expiry = UserDefaults.standard.double(forKey: key)
        if expiry == 0 {
            expiry = now + 14 * 86400
            UserDefaults.standard.set(expiry, forKey: key)
        }
        if now < expiry {
            return "Trial: \(Int((expiry - now) / 86400)) days left (14-day trial, then 3-day grace)."
        }
        if now < expiry + 3 * 86400 { return "Trial grace: activate within 3 days." }
        return "Trial expired — activate a product key."
    }
}

struct LicenseActivateView: View {
    @State private var keyText = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("License activation").font(.headline).foregroundColor(Graphite.ink)
            Text("Device code: \(LicenseCoreSwift.deviceCode())")
                .font(.caption.monospaced()).foregroundColor(Graphite.slate)
            Text(LicenseCoreSwift.trialLine).font(.subheadline).foregroundColor(Graphite.platinum)
            TextField("Product key SSM1-…", text: $keyText)
                .autocorrectionDisabled().textInputAutocapitalization(.characters)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            PrimaryButton(title: "Activate product key", disabled: keyText.isEmpty) {
                note = LicenseCoreSwift.verify(productKey: keyText)
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
}

struct AdminPasswordView: View {
    @EnvironmentObject var store: ShopStore
    @State private var current = ""
    @State private var next = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AdminPassword.isSet ? "Admin password is set on this phone." : "No admin password set yet on this phone.")
                .foregroundColor(Graphite.platinum)
            Text("Used to unlock editing records older than 30 minutes. Stored hashed in the iPhone Keychain, never in shop data.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            if AdminPassword.isSet {
                SecureField("Current admin password", text: $current)
                    .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            SecureField("New admin password", text: $next)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            PrimaryButton(title: AdminPassword.isSet ? "Change admin password" : "Set admin password",
                          disabled: next.count < 4) {
                if AdminPassword.isSet && !AdminPassword.verify(current) {
                    note = "Current password is wrong. Nothing changed."
                } else {
                    AdminPassword.set(next); next = ""; current = ""
                    note = "Admin password saved on this phone."
                }
            }
            if AdminPassword.isSet {
                Text("Forgot it? The signed-in owner can reset it here without the old password (owner Google/email re-verify = this signed-in session).")
                    .font(.caption).foregroundColor(Graphite.slate)
                PrimaryButton(
                    title: "Forgot password — owner reset",
                    disabled: next.count < 4 || !store.isOwner) {
                    AdminPassword.set(next); next = ""; current = ""
                    note = "Admin password reset by signed-in owner."
                }
                if !store.isOwner {
                    Text("Sign in as the owner first to use owner reset.")
                        .font(.caption).foregroundColor(Graphite.danger)
                }
            }
            if AdminPassword.isSet && !store.adminUnlocked {
                PrimaryButton(title: "Unlock admin for old-record edits", disabled: current.isEmpty) {
                    note = store.unlockAdmin(current) ? "Admin unlocked." : "Admin password wrong."
                }
            }
            if store.adminUnlocked {
                Text("Admin unlocked for this session.").foregroundColor(Graphite.success).bold()
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
}

struct PrinterSettingsView: View {
    @AppStorage("printer_host") private var host = ""
    @AppStorage("printer_port") private var port = "9100"
    @AppStorage("printer_relay") private var relay = ""
    @AppStorage("printer_paper_mm") private var paperMM = "80"
    @AppStorage("printer_auto_print") private var autoPrint = false
    @AppStorage("printer_relay_pin") private var relayPIN = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Printer settings").font(.headline).foregroundColor(Graphite.ink)
            Text("Wi-Fi thermal printer address, and shop-computer relay for the USB printer. Labels stay on every button.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            TextField("Printer IP address (example 192.168.1.50)", text: $host)
                .keyboardType(.numbersAndPunctuation).padding(12)
                .background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            TextField("Printer port (usually 9100)", text: $port)
                .keyboardType(.numberPad).padding(12)
                .background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            TextField("Shop-computer relay address (optional)", text: $relay)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            ChoiceRow(label: "Paper width (saved on this phone)",
                      options: [("80", "80mm"), ("58", "58mm")],
                      selection: Binding(get: { paperMM },
                                         set: { paperMM = $0 ?? "80" }))
            Toggle("Auto-print after every sale (shop computer relay)",
                   isOn: $autoPrint)
                .foregroundColor(Graphite.ink)
            TextField("Relay PIN (pairing, optional)", text: $relayPIN)
                .keyboardType(.numberPad).padding(12)
                .background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            PrimaryButton(title: "Save printer settings") { note = "Printer settings saved: \(host):\(port), paper \(paperMM)mm" }
            PrimaryButton(title: "Ping relay / printer") {
                let target: (host: String, port: Int) = relay.isEmpty
                    ? (host: host, port: Int(port) ?? 9100)
                    : PrintRelay.parseRelay(relay)
                note = "Pinging \(target.host):\(target.port)…"
                PrintRelay.send(bytes: Data(), host: target.host,
                                port: target.port) { message in
                    note = message
                }
            }
            PrimaryButton(title: "Forget relay pairing") {
                relay = ""; relayPIN = ""
                note = "Relay pairing forgotten on this phone."
            }
            PrimaryButton(title: "Send test print to relay / Wi-Fi printer") {
                let target: (host: String, port: Int) = relay.isEmpty
                    ? (host: host, port: Int(port) ?? 9100)
                    : PrintRelay.parseRelay(relay)
                note = "Sending test print…"
                let test = Data("SS MART\nTest print from Swift app\n\n\n".utf8)
                PrintRelay.send(bytes: test, host: target.host,
                                port: target.port) { message in
                    note = message
                }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
            Text("iPhone cannot drive the USB-B shop printer directly. Print on shop computer (Firebase relay to the laptop/Android), LAN relay address above, Wi-Fi printer, AirPrint, or share PDF.")
                .font(.caption).foregroundColor(Graphite.slate)
        }.padding(14).graphiteCard()
    }
}

struct CloudAISettingsView: View {
    @State private var gemini = ""
    @State private var nvidia = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Cloud AI keys (optional)").font(.headline).foregroundColor(Graphite.ink)
            Text("Local Ask rules work without keys and never guess. With a key, Ask and Photo khata can call cloud AI — it only proposes, you still Confirm. Keys stay in this phone's Keychain.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            SecureField(Keychain.load("geminiKey") == nil ? "Gemini API key" : "Gemini key saved — type to replace", text: $gemini)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            SecureField(Keychain.load("nvidiaKey") == nil ? "NVIDIA API key" : "NVIDIA key saved — type to replace", text: $nvidia)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            PrimaryButton(title: "Save AI keys on this phone") {
                if !gemini.isEmpty { Keychain.save(gemini, for: "geminiKey"); gemini = "" }
                if !nvidia.isEmpty { Keychain.save(nvidia, for: "nvidiaKey"); nvidia = "" }
                note = "AI keys saved in Keychain."
            }
            PrimaryButton(title: "Test cloud AI now") {
                note = "Testing cloud AI…"
                Task {
                    do {
                        let reply = try await CloudAI.ask(
                            system: "Reply with exactly: AI OK",
                            user: "test")
                        note = "Cloud AI works (\(CloudAI.providerName)): "
                            + reply.trimmingCharacters(
                                in: .whitespacesAndNewlines)
                    } catch {
                        note = error.localizedDescription
                    }
                }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
}

struct DashboardPrefsView: View {
    @AppStorage("dash_show_brain") private var brain = true
    @AppStorage("dash_show_history") private var history = true
    @AppStorage("dash_show_quick") private var quick = true
    @AppStorage("quick_default_wasool") private var wasool = "Cash"
    @AppStorage("quick_default_age") private var age = "older"
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Page visibility + Quick Entry").font(.headline).foregroundColor(Graphite.ink)
            Toggle("Show Shop Brain page", isOn: $brain)
            Toggle("Show Sale History page", isOn: $history)
            Toggle("Show Quick work buttons on Home", isOn: $quick)
            Text("TOTAL SALE hero and PERFORMANCE tiles always stay.").font(.caption).foregroundColor(Graphite.slate)
            ChoiceRow(label: "Quick Entry wasool default (always shown before saving)",
                      options: [("Cash", "Cash"), ("Online", "Online")],
                      selection: Binding(get: { wasool }, set: { wasool = $0 ?? "Cash" }))
            ChoiceRow(label: "Quick Entry wasool age default (always shown)",
                      options: [("today", "Today's credit"), ("older", "Older credit")],
                      selection: Binding(get: { age }, set: { age = $0 ?? "older" }))
        }.padding(14).graphiteCard().tint(Graphite.success)
    }
}

struct ShelfLabelsView: View {
    @EnvironmentObject var store: ShopStore
    @State private var shareText: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shelf labels").font(.headline).foregroundColor(Graphite.ink)
            Text("Name + price labels for every item. Share/print the list.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            ForEach(store.shownProducts.prefix(50)) { p in
                HStack { Text(p.name).foregroundColor(Graphite.ink); Spacer()
                    Text("Rs. \(Money.fmt(p.price))").bold().foregroundColor(Graphite.success) }
            }
            PrimaryButton(title: "Share shelf labels") {
                shareText = store.shownProducts.map { "\($0.name) — Rs. \(Money.fmt($0.price))" }.joined(separator: "\n")
            }
            PrimaryButton(title: "Share barcode labels") {
                shareText = store.shownProducts
                    .filter { !$0.barcode.isEmpty }
                    .map { "\($0.name)\n|\($0.barcode)|\nRs. \(Money.fmt($0.price))" }
                    .joined(separator: "\n\n")
            }
        }.padding(14).graphiteCard()
        .sheet(item: Binding(get: { shareText.map { SheetKey(id: $0) } },
                             set: { if $0 == nil { shareText = nil } })) { _ in
            if let shareText { ShareSheet(items: [shareText]) }
        }
    }
}

struct VendorBulkImportView: View {
    @EnvironmentObject var store: ShopStore
    @State private var text = ""
    @State private var note = ""
    @State private var busy = false
    private var lines: [(name: String, amount: Double)] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: ",", maxSplits: 1)
            guard parts.count == 2, let amt = Double(parts[1].trimmingCharacters(in: .whitespaces)), amt > 0 else { return nil }
            return (parts[0].trimmingCharacters(in: .whitespaces), amt)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vendor bills — bulk import").font(.headline).foregroundColor(Graphite.ink)
            Text("One line each: Vendor name, Amount. Example: Hafiz Bilal, 6180. Unknown vendors are never guessed.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            TextEditor(text: $text).frame(minHeight: 110).scrollContentBackground(.hidden)
                .padding(8).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            if !lines.isEmpty {
                Text("Workings: " + lines.map { "\($0.name) \(Money.fmt($0.amount))" }.joined(separator: " + ")
                     + " = Rs. \(Money.fmt(lines.reduce(0) { $0 + $1.amount }))")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            PrimaryButton(title: busy ? "Saving…" : "Add these vendor bills", disabled: busy || lines.isEmpty) {
                Task { await save() }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
    private func save() async {
        busy = true; defer { busy = false }
        var done: [String] = [], missed: [String] = []
        for line in lines {
            if let account = store.vendors.first(where: { $0.name.lowercased() == line.name.lowercased() }) {
                if await store.addVendorBill(account: account, amount: line.amount, notes: "Bulk import", bookDay: nil) {
                    done.append(line.name)
                } else { missed.append(line.name) }
            } else { missed.append(line.name + " (not found)") }
        }
        note = "Added: \(done.joined(separator: ", "))." + (missed.isEmpty ? "" : " Not added: \(missed.joined(separator: ", ")).")
        await store.load()
    }
}

struct DemoModeView: View {
    @AppStorage("demo_sale") private var demoSale = 10000.0
    @AppStorage("demo_khata") private var demoKhata = 2500.0
    @AppStorage("demo_cash") private var demoCash = 8000.0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Demo mode — sample only, on this phone")
                .font(.headline).foregroundColor(Graphite.ink)
            Text("Demo numbers live only in this phone's settings. They never touch shop data, khata, or sale figures.")
                .foregroundColor(Graphite.slate)
            Text("TOTAL SALE \(Money.rs(demoSale)) = Bills \(Money.fmt(demoSale * 0.7)) + Unbilled cash \(Money.fmt(demoSale * 0.2)) + Unbilled online \(Money.fmt(demoSale * 0.1))")
                .foregroundColor(Graphite.platinum)
            Text("Demo khata due \(Money.rs(demoKhata)) · Demo cash \(Money.rs(demoCash))")
                .foregroundColor(Graphite.platinum)
            HStack(spacing: 10) {
                Button("Demo bill +500") { demoSale += 500 }
                Button("Demo wasool −500") {
                    demoKhata = max(0, demoKhata - 500)
                    demoCash += 500
                }
            }.font(.subheadline.bold())
                .foregroundColor(Graphite.success)
            Button("Reset demo numbers") {
                demoSale = 10000; demoKhata = 2500; demoCash = 8000
            }.font(.subheadline.bold())
                .foregroundColor(Graphite.danger)
        }.padding(14).graphiteCard()
    }
}

enum WhatsAppReceipt {
    static func open(text: String, phone: String = "") {
        let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let digits = phone.filter(\.isNumber)
        let urlString = digits.isEmpty
            ? "https://wa.me/?text=\(encoded)"
            : "https://wa.me/\(digits)?text=\(encoded)"
        if let url = URL(string: urlString) { UIApplication.shared.open(url) }
    }
}

/// Camera barcode scanner with plain labels around it.
struct BarcodeScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController {
        let vc = ScannerController(); vc.onCode = onCode; return vc
    }
    func updateUIViewController(_ vc: ScannerController, context: Context) {}
    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        override func viewDidLoad() {
            super.viewDidLoad(); view.backgroundColor = .black
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.ean13, .ean8, .code128, .code39, .upce, .qr]
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.frame = view.bounds; preview.videoGravity = .resizeAspectFill
            view.layer.addSublayer(preview)
            DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
        }
        func metadataOutput(_ output: AVCaptureMetadataOutput,
                            didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard let obj = objects.first as? AVMetadataMachineReadableCodeObject,
                  let value = obj.stringValue else { return }
            session.stopRunning(); onCode?(value)
        }
    }
}

struct BillPhotoView: View {
    @EnvironmentObject var store: ShopStore
    @State private var item: PhotosPickerItem?
    @State private var ocrText = ""
    @State private var amountText = ""
    @State private var vendorName = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vendor bill photo").font(.headline).foregroundColor(Graphite.ink)
            Text("Photograph/pick a vendor bill. Text is read on this phone; check vendor + amount before saving. Nothing is guessed.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            PhotosPicker(selection: $item, matching: .images) {
                Label("Pick bill photo", systemImage: "camera.fill").bold()
                    .frame(maxWidth: .infinity).padding(12)
                    .background(Graphite.platinum).foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if !ocrText.isEmpty {
                Text(ocrText).font(.caption).foregroundColor(Graphite.slate)
                    .frame(maxHeight: 120)
            }
            TextField("Vendor name (exact, as in Vendor list)", text: $vendorName)
                .padding(12).background(Graphite.cardStart).clipShape(RoundedRectangle(cornerRadius: 10))
            AmountField(label: "Bill amount (Rs.) — check against photo", text: $amountText)
            PrimaryButton(title: "Add vendor bill", disabled: vendorName.isEmpty || (Double(amountText) ?? 0) <= 0) {
                Task { await save() }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
        .onChange(of: item) { _, new in Task { await read(new) } }
    }
    private func read(_ item: PhotosPickerItem?) async {
        guard let data = try? await item?.loadTransferable(type: Data.self),
              let image = UIImage(data: data), let cg = image.cgImage else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        ocrText = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
        let numbers = ocrText.split { !$0.isNumber && $0 != "." }
            .compactMap { Double($0) }.filter { $0 >= 10 }
        if let biggest = numbers.max() { amountText = String(Int(biggest)) }
    }
    private func save() async {
        guard let account = store.vendors.first(where: {
            $0.name.lowercased() == vendorName.trimmingCharacters(in: .whitespaces).lowercased()
        }), let amount = Double(amountText) else {
            note = "Vendor not found exactly. Check spelling in Vendor list — nothing saved."
            return
        }
        note = await store.addVendorBill(account: account, amount: amount,
                                         notes: "Bill photo", bookDay: nil)
            ? "Vendor bill added for \(account.name): Rs. \(Money.fmt(amount))."
            : "Could not save. Check sign-in/internet."
        await store.load()
    }
}

struct CountedPileView: View {
    @EnvironmentObject var store: ShopStore
    @State private var targetText = ""
    @State private var note = ""
    private var currentPile: Double { store.dashboardRows.first?.summary.pile ?? 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Counted previous cash (pile)").font(.headline).foregroundColor(Graphite.ink)
            Text("Current pile Rs. \(Money.fmt(currentPile)). Count the saved/previous cash, type it, workings show the correction.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            AmountField(label: "Counted previous cash (Rs.)", text: $targetText)
            if let target = Double(targetText) {
                Text("Workings: counted \(Money.fmt(target)) − current pile \(Money.fmt(currentPile)) = correction \(Money.fmt(target - currentPile))")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            PrimaryButton(title: "Save counted pile only (comparison, no figure moves)",
                          disabled: Double(targetText) == nil || !store.canWrite) {
                Task { if let t = Double(targetText) { note = await store.setCountedPile(amount: t) } }
            }
            PrimaryButton(title: "Set previous cash to counted amount",
                          disabled: Double(targetText) == nil || !store.canWrite) {
                Task {
                    guard let target = Double(targetText) else { return }
                    let delta = target - currentPile
                    if abs(delta) < 0.005 { note = "Already exact. Nothing changed."; return }
                    note = await store.addAdjustment(day: DayKey.todayPKT(), amount: delta,
                        reason: "Counted previous cash set to \(Money.fmt(target))", bucketSaved: true)
                        ? "Previous cash set to Rs. \(Money.fmt(target))." : "Could not save."
                    await store.load()
                }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
}

struct PromoteQuickView: View {
    @EnvironmentObject var store: ShopStore
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Promote quick khata").font(.headline).foregroundColor(Graphite.ink)
            Text("Turn a quick name into a full customer. Entries copy first and are counted on the server before the quick ledger is removed.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            ForEach(store.people.filter(\.isQuick).prefix(20)) { person in
                HStack {
                    VStack(alignment: .leading) {
                        Text(person.name).foregroundColor(Graphite.ink).bold()
                        Text("\(person.entries.count) entries · balance Rs. \(Money.fmt(store.shownBalance(person)))")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Button("Promote") { Task { note = await store.promoteQuick(person) } }
                        .font(.subheadline.bold()).foregroundColor(Graphite.success)
                }
            }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
        }.padding(14).graphiteCard()
    }
}

/// Layout editing — brother's own taste. Every control labelled;
/// changes apply live and are saved on this phone.
struct LayoutSettingsView: View {
    @AppStorage(AppearanceKeys.design) private var designId = "waves"
    @AppStorage(AppearanceKeys.patternInCards) private var patternInCards = true
    @AppStorage("wallpaper_on") private var wallpaperOn = true
    @AppStorage("card_style") private var cardStyle = "pattern"
    @AppStorage("text_size") private var textSize = "normal"
    @AppStorage("pill_icons") private var pillIcons = true
    @AppStorage("dash_order") private var orderRaw = "hero,tiles,statement,quick"
    @AppStorage("dash_show_brain") private var showBrain = true
    @AppStorage("dash_show_history") private var showHistory = true
    @AppStorage("dash_show_quick") private var showQuick = true
    @AppStorage("dash_show_statement") private var showStatement = true

    private var order: [String] {
        let known = ["hero", "tiles", "statement", "quick"]
        var seen: [String] = []
        for key in orderRaw.split(separator: ",").map(String.init)
        where known.contains(key) && !seen.contains(key) { seen.append(key) }
        for key in known where !seen.contains(key) { seen.append(key) }
        return seen
    }
    private func label(_ key: String) -> String {
        ["hero": "TOTAL SALE card (Home)", "tiles": "Performance tiles (Home)",
         "quick": "Quick work buttons (Home)",
         "statement": "Daily statement (Home)"][key] ?? key
    }
    private func move(_ key: String, _ delta: Int) {
        var list = order
        guard let i = list.firstIndex(of: key) else { return }
        let j = i + delta
        guard list.indices.contains(j) else { return }
        list.swapAt(i, j); orderRaw = list.joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Layout & theme — your taste").font(.headline).foregroundColor(Graphite.ink)
            Toggle("Background wallpaper / ASCII design", isOn: $wallpaperOn)
            Toggle("Pattern inside cards", isOn: $patternInCards)
            Toggle("Show History in Quick work (dashboard tap stays)", isOn: $showHistory)
            Toggle("Show Shop Brain in Quick work (dashboard tap stays)", isOn: $showBrain)
            Toggle("Show Daily statement on Home", isOn: $showStatement)
            Toggle("Show Quick work buttons on Home", isOn: $showQuick)
            Toggle("Bottom pill icons (word labels always stay)", isOn: $pillIcons)
            ChoiceRow(label: "Card style",
                      options: [("pattern", "Pattern"), ("solid", "Solid"), ("glass", "Glass")],
                      selection: Binding(get: { cardStyle }, set: { cardStyle = $0 ?? "pattern" }))
            ChoiceRow(label: "Text size",
                      options: [("normal", "Normal"), ("big", "Big")],
                      selection: Binding(get: { textSize }, set: { textSize = $0 ?? "normal" }))
            Text("Background design now: \(AsciiCatalogue.byId(designId).label). Change it in Settings → Background designs (153 designs).")
                .font(.subheadline).foregroundColor(Graphite.slate)
            Text("Home order — move Home sections up/down (History and Brain are separate pages)").font(.subheadline.bold()).foregroundColor(Graphite.ink)
            ForEach(order, id: \.self) { key in
                HStack {
                    Text(label(key)).foregroundColor(Graphite.ink)
                    Spacer()
                    Button("Up") { move(key, -1) }.bold().foregroundColor(Graphite.success)
                    Button("Down") { move(key, 1) }.bold().foregroundColor(Graphite.success)
                }.padding(10).graphiteCard()
            }
            Button("Reset layout to default") {
                orderRaw = "hero,tiles,statement,quick"
                wallpaperOn = true; patternInCards = true
                showBrain = true; showQuick = true; showHistory = true
                showStatement = true
                pillIcons = true; cardStyle = "pattern"; textSize = "normal"
            }.bold().foregroundColor(Graphite.danger)
        }.padding(14).graphiteCard().tint(Graphite.success)
    }
}
