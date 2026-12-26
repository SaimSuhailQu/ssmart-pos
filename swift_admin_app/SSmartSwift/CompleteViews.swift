import SwiftUI
import AVFoundation
import CryptoKit
import PhotosUI
import Vision

/// Complete-app parity surfaces: every control has a plain word
/// label, every money total shows its workings (140 + 130 = 270).

enum AdminPassword {
    static var isSet: Bool { Keychain.load("adminPasswordHash") != nil }
    static func set(_ password: String) {
        let salt = UUID().uuidString
        Keychain.save(salt, for: "adminPasswordSalt")
        Keychain.save(hash(password, salt: salt), for: "adminPasswordHash")
    }
    static func verify(_ password: String) -> Bool {
        guard let salt = Keychain.load("adminPasswordSalt"),
              let expected = Keychain.load("adminPasswordHash") else { return false }
        return hash(password, salt: salt) == expected
    }
    private static func hash(_ password: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + "|" + password).utf8))
            .map { String(format: "%02x", $0) }.joined()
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
            PrimaryButton(title: "Save printer settings") { note = "Printer settings saved: \(host):\(port)" }
            if !note.isEmpty { Text(note).foregroundColor(Graphite.success) }
            Text("iPhone cannot drive the USB-B shop printer directly. Use shop-computer relay, Wi-Fi printer, AirPrint, or share PDF.")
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
            Text("Local Ask rules work without keys and never guess. Add your own key only if you want cloud help; keys stay in this phone's Keychain.")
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
            Text("Dashboard + Quick Entry").font(.headline).foregroundColor(Graphite.ink)
            Toggle("Show Shop Brain cards", isOn: $brain)
            Toggle("Show Total Sale history", isOn: $history)
            Toggle("Show Quick work buttons", isOn: $quick)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Demo mode — sample only").font(.headline).foregroundColor(Graphite.ink)
            Text("TOTAL SALE Rs. 10,000 = Bills 7,000 + Unbilled cash 2,000 + Unbilled online 1,000. Demo numbers never touch shop data.")
                .foregroundColor(Graphite.slate)
            Text("Bill / Khata / Kharcha / Vendor buttons in the real app always have word labels.")
                .foregroundColor(Graphite.slate)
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
                    .background(Graphite.success).foregroundColor(.black)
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
