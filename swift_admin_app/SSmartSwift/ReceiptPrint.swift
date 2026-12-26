import Foundation
import Network
import SwiftUI
import UIKit

/// Receipt output (Phase 4). Bill logo unchanged: the exact
/// ss_mart_logo.png asset from the Flutter app ships in the asset
/// catalog and heads the preview/AirPrint bill; the printed header
/// text stays 'SS MART' + the same address/phones as Flutter.
///
/// Print routes, honestly:
/// - Shop computer: print_requests relay (ShopStore.remotePrint) —
///   the route that reaches the USB thermal printer on the laptop.
/// - AirPrint: PDF of the same bill for any AirPrint printer.
/// - ESC/POS: the exact usb_receipt_builder bytes, shareable as a
///   .bin, or sent to a network thermal printer (IP, port 9100).
///   iOS cannot drive the shop's USB-B printer directly (no USB
///   host printing on iPhone), so there is no fake USB button.
enum ReceiptPrint {
    /// Render the bill as a one-page PDF (80mm-wide receipt look)
    /// for AirPrint / share.
    static func pdfData(_ receipt: ReceiptData) -> Data {
        let pageWidth: CGFloat = 226.8 // 80mm in points
        let text = ReceiptText.make(receipt)
        let font = UIFont.monospacedSystemFont(ofSize: 9, weight: .regular)
        let lineHeight: CGFloat = 12
        let lines = text.components(separatedBy: "\n")
        let logoHeight: CGFloat = 56
        let pageHeight = logoHeight + CGFloat(lines.count) * lineHeight + 24
        let bounds = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            context.beginPage()
            var y: CGFloat = 8
            if let logo = UIImage(named: "SSMartLogo") {
                let aspect = logo.size.height / max(1, logo.size.width)
                let width: CGFloat = 72
                let height = min(logoHeight - 8, width * aspect)
                logo.draw(in: CGRect(
                    x: (pageWidth - width) / 2, y: y,
                    width: width, height: height))
                y += logoHeight
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: UIColor.black,
            ]
            for line in lines {
                (line as NSString).draw(
                    at: CGPoint(x: 10, y: y), withAttributes: attrs)
                y += lineHeight
            }
        }
    }

    static func airPrint(_ receipt: ReceiptData) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "SS MART Bill #\(receipt.saleId)"
        controller.printInfo = info
        controller.printingItem = pdfData(receipt)
        controller.present(animated: true, completionHandler: nil)
    }

    /// Temp file for the share sheet (PDF / text / ESC-POS .bin).
    static func shareFile(_ receipt: ReceiptData,
                          kind: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory
        let base = "ssmart-bill-\(receipt.saleId)"
        let url: URL
        let data: Data
        switch kind {
        case "pdf":
            url = dir.appendingPathComponent("\(base).pdf")
            data = pdfData(receipt)
        case "escpos":
            url = dir.appendingPathComponent("\(base)-escpos.bin")
            data = EscPosReceipt.make(receipt, columns: 48)
        default:
            url = dir.appendingPathComponent("\(base).txt")
            data = Data(ReceiptText.make(receipt).utf8)
        }
        do {
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }

    /// Send ESC/POS bytes to a network thermal printer (raw 9100).
    /// Completion is plain words; a sent socket write is reported
    /// as sent, never as proven printed.
    static func sendNetworkEscPos(_ receipt: ReceiptData, host: String,
                                  columns: Int,
                                  completion: @escaping (String) -> Void) {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            completion("Enter the printer IP address first.")
            return
        }
        let connection = NWConnection(
            host: NWEndpoint.Host(trimmed),
            port: NWEndpoint.Port(rawValue: 9100)!,
            using: .tcp)
        let bytes = EscPosReceipt.make(receipt, columns: columns)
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
                            finish("Printer send failed: "
                                   + error.localizedDescription)
                        } else {
                            finish("Bill sent to printer \(trimmed). "
                                   + "Check the paper — sending is not "
                                   + "proof it printed.")
                        }
                    })
            case .failed(let error):
                finish("Could not reach printer \(trimmed): "
                       + error.localizedDescription)
            case .waiting(let error):
                finish("Could not reach printer \(trimmed): "
                       + error.localizedDescription)
            default:
                break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) {
            finish("Printer \(trimmed) did not answer in time. "
                   + "Check it is on and on the same Wi-Fi.")
        }
    }
}

/// Receipt preview sheet: exact logo asset + bill text, with
/// shop-computer print, AirPrint, share (PDF/text/ESC-POS) and
/// network-printer ESC/POS. Pending bills say Pending, not saved.
struct ReceiptView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var receipt: ReceiptData
    var landed: Bool
    @State private var status: String?
    @State private var printing = false
    @AppStorage("printer_host") private var printerHost = ""
    @AppStorage("printer_relay") private var printerRelay = ""
    @State private var paper80 = true
    @State private var shareURL: URL?

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScreenHeader(
                        title: "Bill #\(receipt.saleId)",
                        subtitle: landed
                            ? "Saved — proven on the server."
                            : "Pending — counted, will send with the same attempt id. Not saved yet.")
                    if !landed { PendingChip() }
                    billCard
                    if let status {
                        Text(status)
                            .font(.subheadline).foregroundColor(Graphite.ink)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .graphiteCard()
                    }
                    PrimaryButton(
                        title: printing
                            ? "Printing on shop computer…"
                            : "Print on shop computer",
                        disabled: printing || !store.canWrite) {
                        printing = true
                        Task {
                            status = await store.remotePrint(
                                receipt: receipt)
                            printing = false
                        }
                    }
                    HStack(spacing: 10) {
                        actionButton("AirPrint", "printer.fill") {
                            ReceiptPrint.airPrint(receipt)
                        }
                        actionButton("Share PDF", "square.and.arrow.up") {
                            shareURL = ReceiptPrint.shareFile(
                                receipt, kind: "pdf")
                        }
                    }
                    actionButton("WhatsApp receipt", "message.fill") {
                        WhatsAppReceipt.open(text: ReceiptText.make(receipt))
                    }
                    HStack(spacing: 10) {
                        actionButton("Share text", "doc.text") {
                            shareURL = ReceiptPrint.shareFile(
                                receipt, kind: "txt")
                        }
                        actionButton("ESC/POS file", "terminal") {
                            shareURL = ReceiptPrint.shareFile(
                                receipt, kind: "escpos")
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Network thermal printer (ESC/POS)")
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.ink)
                        Text("For a Wi-Fi/LAN thermal printer only. The shop USB printer prints through the shop computer button above.")
                            .font(.caption).foregroundColor(Graphite.slate)
                        HStack(spacing: 8) {
                            TextField("Printer IP, e.g. 192.168.1.50",
                                      text: $printerHost)
                                .keyboardType(.numbersAndPunctuation)
                                .autocorrectionDisabled()
                                .foregroundColor(Graphite.ink)
                                .padding(12)
                                .background(Graphite.cardStart)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Button(paper80 ? "80mm" : "58mm") {
                                paper80.toggle()
                            }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                            .padding(12)
                            .graphiteCard()
                        }
                        Button("Send ESC/POS to printer") {
                            status = "Sending…"
                            ReceiptPrint.sendNetworkEscPos(
                                receipt, host: printerHost,
                                columns: paper80 ? 48 : 32) { message in
                                status = message
                            }
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.success)
                        if !printerRelay.isEmpty {
                            Button("Print via LAN relay (\(printerRelay))") {
                                status = "Sending to relay…"
                                let target = PrintRelay.parseRelay(printerRelay)
                                PrintRelay.send(
                                    bytes: EscPosReceipt.make(
                                        receipt,
                                        columns: paper80 ? 48 : 32),
                                    host: target.host, port: target.port) {
                                        message in status = message
                                    }
                            }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.success)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                    Button("Done") { dismiss() }
                        .font(.headline).foregroundColor(Graphite.platinum)
                        .frame(maxWidth: .infinity).padding(10)
                    Color.clear.frame(height: 30)
                }
                .padding(16)
            }
        }
        .sheet(item: Binding(
            get: { shareURL.map { SheetKey(id: $0.path) } },
            set: { if $0 == nil { shareURL = nil } })) { _ in
            if let shareURL {
                ShareSheet(items: [shareURL])
            }
        }
    }

    private var billCard: some View {
        VStack(spacing: 8) {
            Image("SSMartLogo")
                .resizable()
                .scaledToFit()
                .frame(maxHeight: 84)
            Text(ReceiptText.make(receipt))
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func actionButton(_ title: String, _ icon: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity).padding(12)
                .graphiteCard().foregroundColor(Graphite.ink)
        }
        .buttonStyle(.plain)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context)
        -> UIActivityViewController {
        UIActivityViewController(activityItems: items,
                                 applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController,
                                context: Context) {}
}
