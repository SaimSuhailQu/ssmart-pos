import PhotosUI
import SwiftUI
import UIKit
import Vision

/// Photo khata (Phase 5): photograph a paper khata page, read it
/// with on-device Vision OCR, review every line, then Confirm.
/// Honest limits, stated on screen: handwriting OCR is weak, so
/// every line starts unsure ("?") and Confirm stays blocked until
/// each line is checked; a line with no readable amount is named
/// as not added, never guessed. Cloud vision (Gemini / NVIDIA key
/// in Keychain) can read the photo instead — its lines land in the
/// same review box and still need your check + Confirm.
struct PhotoKhataView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var image: UIImage?
    @State private var ocrText = ""
    @State private var reading = false
    @State private var lines: [ReviewLine] = []
    @State private var busy = false
    @State private var doneNote: String?
    @State private var errorNote: String?

    struct ReviewLine: Identifiable {
        var id: Int
        var raw: String
        var personKey: String?
        var personName: String
        var amountText: String
        var isWasool: Bool
        var day: DayKey
        var checked: Bool = false
        var channel: String?
        var wasoolFor: String?
        var amount: Double { Double(amountText) ?? 0 }
    }

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Photo khata",
                        subtitle: "Photo → read on this phone → check every line → Confirm. Nothing writes before Confirm.")
                    ReadOnlyNote()
                    Text("On-device OCR. Handwriting reads badly — every line below is marked ? until you check it. For a page that matters, type/paste the lines in the box and review the same way.")
                        .font(.subheadline).foregroundColor(Graphite.slate)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .graphiteCard()
                    HStack(spacing: 10) {
                        Button { showCamera = true } label: {
                            Label("Take photo", systemImage: "camera")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(12)
                                .background(Graphite.platinum)
                                .foregroundColor(.black)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        PhotosPicker(selection: $pickerItem,
                                     matching: .images) {
                            Label("Pick photo", systemImage: "photo")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(12)
                                .graphiteCard()
                                .foregroundColor(Graphite.ink)
                        }
                    }
                    if let image {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .frame(maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Button {
                            Task { await readCloudVision(image) }
                        } label: {
                            Label(reading
                                  ? "Cloud AI is reading the photo…"
                                  : "Read photo with cloud AI (Gemini / NVIDIA)",
                                  systemImage: "sparkles")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity).padding(12)
                                .graphiteCard().foregroundColor(Graphite.ink)
                        }
                        .disabled(reading)
                    }
                    if reading {
                        Text("Reading the photo on this phone…")
                            .foregroundColor(Graphite.slate)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Lines as read (fix anything wrong here, then Review)")
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.ink)
                        TextEditor(text: $ocrText)
                            .frame(minHeight: 120)
                            .foregroundColor(Graphite.ink)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(Graphite.cardStart.opacity(0.85))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Button("Review lines") { review() }
                            .font(.headline).foregroundColor(.black)
                            .frame(maxWidth: .infinity).padding(12)
                            .background(Graphite.platinum)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    if let errorNote {
                        Text(errorNote).font(.subheadline)
                            .foregroundColor(Graphite.danger)
                    }
                    ForEach($lines) { $line in
                        reviewCard($line)
                    }
                    if !lines.isEmpty {
                        PrimaryButton(
                            title: busy ? "Saving…" : "Confirm checked lines",
                            disabled: busy || !canConfirm) {
                            Task { await confirm() }
                        }
                        if !canConfirm {
                            Text(blockReason)
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                    }
                    if let doneNote {
                        Text(doneNote).font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                    }
                    Button("Close") { dismiss() }
                        .foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { picked in
                image = picked
                Task { await readOCR(picked) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(
                    type: Data.self),
                   let picked = UIImage(data: data) {
                    image = picked
                    await readOCR(picked)
                }
            }
        }
    }

    private var canConfirm: Bool {
        store.canWrite && !lines.isEmpty && lines.allSatisfy {
            $0.checked && $0.personKey != nil && $0.amount > 0
                && (!$0.isWasool
                    || ($0.channel != nil && $0.wasoolFor != nil))
        }
    }
    private var blockReason: String {
        if !store.canWrite {
            return "Read-only preview — sign in as the owner to save."
        }
        return "Confirm unlocks when every line is checked, has a person and an amount, and wasool lines have Cash/Online + today's/older picked."
    }

    @ViewBuilder
    private func reviewCard(_ line: Binding<ReviewLine>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(line.wrappedValue.checked ? "Checked" : "? Check this line")
                    .font(.caption.bold())
                    .foregroundColor(line.wrappedValue.checked
                        ? Graphite.success : Graphite.danger)
                Spacer()
                Text(line.wrappedValue.raw)
                    .font(.caption).foregroundColor(Graphite.slate)
                    .lineLimit(1)
            }
            Menu {
                ForEach(store.people) { person in
                    Button(person.name) {
                        line.wrappedValue.personKey = person.key
                        line.wrappedValue.personName = person.name
                    }
                }
            } label: {
                HStack {
                    Text(line.wrappedValue.personKey == nil
                         ? "Pick person — never guessed"
                         : line.wrappedValue.personName)
                        .font(.headline).foregroundColor(Graphite.ink)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .foregroundColor(Graphite.slate)
                }
            }
            HStack(spacing: 10) {
                AmountField(text: line.amountText)
                ChoiceRow(label: "Kind", options: [
                    ("udhaar", "Udhaar"), ("wasool", "Wasool"),
                ], selection: Binding(
                    get: { line.wrappedValue.isWasool ? "wasool" : "udhaar" },
                    set: { line.wrappedValue.isWasool = $0 == "wasool" }))
            }
            BookDateField(day: line.day)
            if line.wrappedValue.isWasool {
                ChoiceRow(label: "Wasool received as", options: [
                    ("cash", "Cash"), ("online", "Online"),
                ], selection: line.channel)
                ChoiceRow(label: "This wasool is for", options: [
                    ("today", "Today's credit"),
                    ("older", "Older credit"),
                ], selection: line.wasoolFor)
            }
            Toggle("I checked this line against the page",
                   isOn: line.checked)
                .font(.subheadline.bold())
                .foregroundColor(Graphite.ink)
                .tint(Graphite.success)
            Button("Remove line") {
                lines.removeAll { $0.id == line.wrappedValue.id }
            }
            .font(.caption.bold()).foregroundColor(Graphite.danger)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func review() {
        errorNote = nil
        doneNote = nil
        let parsed = PhotoKhataCore.parse(
            ocrText: ocrText,
            knownNames: store.people.map(\.name))
        if parsed.isEmpty {
            errorNote = "No amount lines found. A line needs a name (or a heading above it) and an amount, e.g. \"MQ 40\". Lines without a readable amount are not added."
            lines = []
            return
        }
        lines = parsed.map { line in
            let match = line.personName.flatMap { name in
                store.people
                    .map { ($0, NameMatch.score(query: name,
                                                name: $0.name)) }
                    .filter { $0.1 >= 0.55 }
                    .sorted { $0.1 > $1.1 }
                    .first?.0
            }
            return ReviewLine(
                id: line.id, raw: line.raw,
                personKey: match?.key,
                personName: match?.name ?? line.personName ?? "",
                amountText: line.amount.map {
                    AskParser.fmt($0)
                } ?? "",
                isWasool: line.isWasool ?? false,
                day: line.day ?? DayKey.todayPKT())
        }
    }

    private func confirm() async {
        busy = true
        defer { busy = false }
        var saved = 0
        var failed: [String] = []
        for line in lines {
            guard let key = line.personKey,
                  let person = store.person(key: key) else {
                failed.append(line.raw)
                continue
            }
            let method = line.isWasool
                ? (line.channel == "online"
                    ? "Bank Transfer" : "Cash")
                : "Khata (Udhaar)"
            let ok = await store.addKhataEntry(
                personKey: person.key, personName: person.name,
                type: line.isWasool ? "PAYMENT" : "LOAN",
                amount: line.amount, method: method,
                notes: "Photo khata: \(line.raw)",
                bookDay: line.day == DayKey.todayPKT()
                    ? nil : line.day,
                wasoolFor: line.isWasool ? line.wasoolFor : nil)
            if ok { saved += 1 } else { failed.append(line.raw) }
        }
        doneNote = "\(saved) line\(saved == 1 ? "" : "s") saved or Pending (counted, same key on retry)."
            + (failed.isEmpty ? ""
               : " Not saved: \(failed.joined(separator: "; ")).")
        if failed.isEmpty { lines = [] }
    }

    /// On-device Vision OCR. Failure is named, never faked.
    /// Cloud vision read: lines land in the same review box,
    /// still unsure until checked. Never writes anything.
    private func readCloudVision(_ image: UIImage) async {
        guard let jpeg = image.jpegData(compressionQuality: 0.8) else {
            errorNote = "That photo could not be prepared for cloud AI."
            return
        }
        reading = true
        errorNote = nil
        defer { reading = false }
        do {
            let reply = try await CloudAI.ask(
                system: "You read a Pakistani shop paper khata page. "
                    + "Reply with one line per entry only, format: "
                    + "Name Amount. Add wasool after the amount when "
                    + "the line is a payment received. If a name or "
                    + "amount is unsure, write ? in its place. "
                    + "Never invent a name or amount.",
                user: "Read every khata line in this photo.",
                imageJPEG: jpeg)
            ocrText = reply.trimmingCharacters(
                in: .whitespacesAndNewlines)
            review()
        } catch {
            errorNote = error.localizedDescription
        }
    }

    private func readOCR(_ image: UIImage) async {
        guard let cgImage = image.cgImage else {
            errorNote = "That photo could not be read. Type the lines in the box instead."
            return
        }
        reading = true
        defer { reading = false }
        let text: String? = await Task.detached(
            priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(
                cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                return nil
            }
            let observations = request.results ?? []
            let lines = observations.compactMap {
                $0.topCandidates(1).first?.string
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }.value
        if let text {
            ocrText = text
            review()
        } else {
            errorNote = "No text could be read from that photo on this phone. Type the lines in the box — review works the same."
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) var dismiss

    func makeUIViewController(context: Context)
        -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController
            .isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController,
                                context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject,
        UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info:
                [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPick(image)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(
            _ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
