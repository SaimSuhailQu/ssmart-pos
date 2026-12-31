import SwiftUI
import UniformTypeIdentifiers

/// Settings: appearance/designs, allowed accounts + access
/// requests, Google & Drive, backup export + restore (missing-only
/// and full), items to bring, setup checklist, licensing, speed
/// timings, help. Every button carries a plain word label.
struct SettingsView: View {
    @EnvironmentObject var store: ShopStore
    @Environment(\.dismiss) var dismiss
    var signedInEmail: String?
    var onSignOut: () -> Void
    @State private var page = "hub"
    @AppStorage(AppearanceKeys.design) private var designId = "waves"
    @AppStorage(AppearanceKeys.patternInCards)
    private var patternInCards = true
    @AppStorage(AppearanceKeys.wallpaper)
    private var wallpaperOn = true

    var body: some View {
        ZStack {
            AsciiBackground()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            TopBar(title: pageTitle)
                            Text(signedInEmail.map { "Signed in as \($0)" }
                                 ?? "Read-only (not signed in)")
                                .font(Graphite.body(12))
                                .foregroundColor(Graphite.slate)
                        }
                        if page != "hub" {
                            Button("Back") { page = "hub" }
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.success)
                        }
                    }
                    switch page {
                    case "designs":
                        BackgroundDesignsView()
                    case "allowed":
                        AllowedAccountsView()
                    case "backup":
                        BackupView()
                    case "google":
                        GoogleDriveView()
                    case "items":
                        ItemsToBringView()
                    case "checklist":
                        ChecklistView()
                    case "license":
                        LicenseView()
                    case "timings":
                        TimingsView()
                    case "help":
                        HelpView()
                    // Each tool is its own page — only related
                    // things on each, never one long stack.
                    case "layout": LayoutSettingsView()
                    case "admin": AdminPasswordView()
                    case "printer": PrinterSettingsView()
                    case "ai": CloudAISettingsView()
                    case "prefs": DashboardPrefsView()
                    case "shelf": ShelfLabelsView()
                    case "vendorbulk": VendorBulkImportView()
                    case "billphoto": BillPhotoView()
                    case "pile": CountedPileView()
                    case "promote": PromoteQuickView()
                    case "activate": LicenseActivateView()
                    case "demo": DemoModeView()
                    case "licensemanager": LicenseManagerView()
                    case "autobackup": AutoBackupView()
                    default:
                        hub
                    }
                    Color.clear.frame(height: 94)
                }
                .padding(16)
            }
        }
        // Edge-swipe back steps sub-page -> hub first (RootView
        // reads store.settingsPage), then hub -> previous page.
        .onChange(of: page) { _, newPage in
            if store.settingsPage != newPage {
                store.settingsPage = newPage
            }
        }
        .onChange(of: store.settingsPage) { _, newPage in
            if page != newPage { page = newPage }
        }
        .onAppear { store.settingsPage = page }
    }

    private var pageTitle: String {
        switch page {
        case "designs": return "Background designs"
        case "allowed": return "Allowed accounts"
        case "backup": return "Backup"
        case "google": return "Google & Drive"
        case "items": return "Items to bring"
        case "checklist": return "Setup checklist"
        case "license": return "License"
        case "timings": return "Speed timings"
        case "help": return "Help — easy guide"
        case "layout": return "Layout & theme"
        case "admin": return "Admin password"
        case "printer": return "Printer"
        case "ai": return "Cloud AI keys"
        case "prefs": return "Page visibility + Quick Entry"
        case "shelf": return "Shelf labels"
        case "vendorbulk": return "Vendor bills — bulk import"
        case "billphoto": return "Vendor bill photo"
        case "pile": return "Counted previous cash"
        case "promote": return "Promote quick khata"
        case "activate": return "License activation"
        case "demo": return "Demo mode"
        case "licensemanager": return "License manager"
        case "autobackup": return "Auto backup"
        default: return "Settings"
        }
    }

    private var hub: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(label: "Appearance")
            Toggle(isOn: $wallpaperOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Background ASCII")
                        .font(.headline).foregroundColor(Graphite.ink)
                    Text(wallpaperOn
                         ? "On — ASCII design behind every page."
                         : "Off — plain background, no ASCII.")
                        .font(.caption).foregroundColor(Graphite.slate)
                }
            }
            .tint(Graphite.success)
            .padding(14).graphiteCard()
            row("wallpaper", "Background designs",
                "Now: \(AsciiCatalogue.byId(designId).label) · \(AsciiCatalogue.catalogue.count) designs") {
                page = "designs"
            }
            Toggle(isOn: $patternInCards) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pattern inside cards")
                        .font(.headline).foregroundColor(Graphite.ink)
                    Text("The ASCII design shows through every card.")
                        .font(.caption).foregroundColor(Graphite.slate)
                }
            }
            .tint(Graphite.success)
            .padding(14).graphiteCard()
            SectionHeader(label: "Data")
            row("person.2", "Allowed accounts",
                (store.isOwner || OwnerConfig.isOwner(signedInEmail))
                    ? "Who can sign in, and access requests."
                    : "Owner only — your account cannot manage this list.") {
                page = "allowed"
            }
            row("externaldrive", "Backup",
                "Export file · Drive backup · restore missing or full.") {
                page = "backup"
            }
            row("person.crop.circle", "Google & Drive",
                GoogleAuth.isConfigured
                    ? "Google set up on this phone · Drive backup."
                    : "Google client built in · Drive backup.") {
                page = "google"
            }
            row("cart.badge.plus", "Items to bring",
                "\(store.itemsToBring.filter { !$0.isBrought }.count) still to bring.") {
                page = "items"
            }
            SectionHeader(label: "New shop setup")
            row("checklist", "Setup checklist",
                SetupChecklist.summaryLine(checklistSteps)) {
                page = "checklist"
            }
            row("key", "License",
                "State and what activation needs.") {
                page = "license"
            }
            SectionHeader(label: "Performance")
            row("speedometer", "Speed timings",
                PerfTimings.shared.slowestLine().isEmpty
                    ? "Measured on this phone, in memory."
                    : PerfTimings.shared.slowestLine()) {
                page = "timings"
            }
            SectionHeader(label: "Layout — your taste")
            row("rectangle.3.group", "Layout & theme",
                "Wallpaper on/off · pages shown · Home order · text size.") {
                page = "layout"
            }
            row("eye", "Page visibility + Quick Entry",
                "History/Brain pages, Quick work, wasool defaults.") {
                page = "prefs"
            }
            SectionHeader(label: "Shop tools — one page each")
            row("lock", "Admin password", "Protect edits and deletes.") {
                page = "admin"
            }
            row("printer", "Printer",
                "Shop-computer relay · LAN relay · Wi-Fi · AirPrint.") {
                page = "printer"
            }
            row("sparkles", "Cloud AI keys",
                "Optional Gemini / NVIDIA keys for Entry + Photo khata.") {
                page = "ai"
            }
            row("tag", "Shelf labels", "Name + price list to share/print.") {
                page = "shelf"
            }
            row("cube.box", "Vendor bills — bulk import",
                "Many vendor bills, one line each.") { page = "vendorbulk" }
            row("camera", "Vendor bill photo",
                "Read a vendor bill photo, check, then save.") {
                page = "billphoto"
            }
            row("banknote", "Counted previous cash",
                "Count the pile and set it with workings.") { page = "pile" }
            row("person.crop.circle.badge.plus", "Promote quick khata",
                "Quick name → full customer, server-counted.") {
                page = "promote"
            }
            row("key", "License activation", "Activate this shop's license.") {
                page = "activate"
            }
            row("play.rectangle", "Demo mode", "Sample numbers only.") {
                page = "demo"
            }
            row("key.fill", "License manager",
                "All device licenses: activate, extend, delete.") {
                page = "licensemanager"
            }
            row("arrow.triangle.2.circlepath", "Auto backup",
                "After sale · after closing · nightly to Drive.") {
                page = "autobackup"
            }
            row("questionmark.circle", "Help — easy guide",
                "Plain words for every screen.") {
                page = "help"
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("GOOGLE SETUP + PRINTER — PLAIN WORDS")
                    .font(.caption.bold()).tracking(1.5)
                    .foregroundColor(Graphite.slate)
                Text("Google sign-in + Drive use the same Flutter client, built in. This app replaces Flutter (same bundle com.ssmartpos). USB-B printer direct from iPhone is not possible; shop-computer relay / LAN relay / Wi-Fi / AirPrint are the routes.")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard()
            if signedInEmail != nil {
                Button("Sign out") { onSignOut() }
                    .font(.headline).foregroundColor(Graphite.danger)
                    .frame(maxWidth: .infinity).padding(14)
                    .graphiteCard()
            }
            Text(AppVersion.label + " · Khata refresh retry fixed")
                .font(.caption).foregroundColor(Graphite.slate)
        }
    }

    var checklistSteps: [SetupStep] {
        SetupChecklist.steps(
            productCount: store.shownProducts.count,
            customerCount: store.people.count,
            vendorCount: store.vendors.count,
            saleCount: store.transactions.count,
            adminPasswordSet: AdminPassword.isSet,
            hasBackup: store.lastExportAt != nil ? true : nil)
    }

    private func row(_ icon: String, _ title: String,
                     _ subtitle: String,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(Graphite.platinum)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                        .foregroundColor(Graphite.ink)
                    Text(subtitle).font(.caption)
                        .foregroundColor(Graphite.slate)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundColor(Graphite.slate)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Background designs picker

struct BackgroundDesignsView: View {
    @AppStorage(AppearanceKeys.design) private var designId = "waves"
    @AppStorage(AppearanceKeys.patternInCards)
    private var patternInCards = true
    @State private var query = ""
    @State private var schemeFilter: String?

    private var visible: [AsciiDesignEntry] {
        AsciiCatalogue.catalogue.filter { entry in
            if let schemeFilter,
               entry.scheme.rawValue != schemeFilter { return false }
            if query.isEmpty { return true }
            return entry.label.lowercased()
                .contains(query.lowercased())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Now showing: \(AsciiCatalogue.byId(designId).label). \(AsciiCatalogue.catalogue.count) designs — tap one and it applies behind every screen at once, same design ids as Flutter.")
                .font(.subheadline).foregroundColor(Graphite.platinum)
            Toggle("Pattern inside cards", isOn: $patternInCards)
                .font(.subheadline.bold())
                .foregroundColor(Graphite.ink)
                .tint(Graphite.success)
                .padding(12).graphiteCard()
            SearchField(placeholder: "Search designs", text: $query)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("All colours", value: nil)
                    ForEach(AsciiScheme.allCases, id: \.rawValue) { scheme in
                        chip(scheme.label, value: scheme.rawValue)
                    }
                }
            }
            ForEach([AsciiCategory.pictureArt, .patterns, .monogram],
                    id: \.rawValue) { category in
                let entries = visible.filter { $0.category == category }
                if !entries.isEmpty {
                    Text(category.rawValue.uppercased()
                         + " · \(entries.count)")
                        .font(.caption.bold()).tracking(1.5)
                        .foregroundColor(Graphite.slate)
                    LazyVGrid(columns: [GridItem(.flexible()),
                                        GridItem(.flexible())],
                              spacing: 10) {
                        ForEach(entries) { entry in
                            designCard(entry)
                        }
                    }
                }
            }
        }
    }

    private func chip(_ title: String, value: String?) -> some View {
        Button(title) { schemeFilter = value }
            .font(.caption.bold())
            .foregroundColor(schemeFilter == value
                ? .black : Graphite.platinum)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(schemeFilter == value
                ? Graphite.success : Graphite.cardStart.opacity(0.6))
            .clipShape(Capsule())
    }

    private func designCard(_ entry: AsciiDesignEntry) -> some View {
        Button { designId = entry.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                AsciiBackground(previewEntry: entry)
                    .frame(height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(designId == entry.id
                            ? Graphite.success
                            : Color.white.opacity(0.08),
                            lineWidth: designId == entry.id ? 2 : 1))
                HStack(spacing: 4) {
                    Text(entry.label)
                        .font(.caption.bold())
                        .foregroundColor(Graphite.ink)
                        .lineLimit(1)
                    if designId == entry.id {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(Graphite.success)
                            .font(.caption)
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Allowed accounts + access requests

struct AllowedAccountsView: View {
    @EnvironmentObject var store: ShopStore
    @State private var allowed: [AllowedAdminRow] = []
    @State private var requests: [AccessRequestRow] = []
    @State private var errorText: String?
    @State private var newEmail = ""
    @State private var loading = true
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !store.isOwner {
                Text("Only the owner account manages this list. Allowed accounts get full shop access; they cannot manage the list.")
                    .font(.subheadline).foregroundColor(Graphite.slate)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            if loading {
                Text("Loading accounts…").foregroundColor(Graphite.slate)
            }
            if let errorText {
                Text(errorText).font(.subheadline)
                    .foregroundColor(Graphite.danger)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
            }
            Text("OWNER")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            accountRow(email: OwnerConfig.ownerEmail,
                       detail: "Owner — always allowed, cannot be removed.",
                       actionTitle: nil, action: nil)
            Text("ALLOWED ACCOUNTS · \(allowed.count)")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            if allowed.isEmpty && !loading {
                Text("No other accounts allowed yet.")
                    .foregroundColor(Graphite.slate)
            }
            ForEach(allowed) { row in
                accountRow(
                    email: row.email,
                    detail: "Added \(Money.stampLabel(row.addedAt)) by \(row.addedBy)",
                    actionTitle: store.isOwner ? "Remove" : nil) {
                    Task {
                        busy = true
                        _ = await store.removeAllowedAccount(
                            email: row.email)
                        busy = false
                        await reload()
                    }
                }
            }
            Text("ACCESS REQUESTS · \(requests.count)")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            if requests.isEmpty && !loading {
                Text("No one is waiting for access.")
                    .foregroundColor(Graphite.slate)
            }
            ForEach(requests) { request in
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.email).font(.headline)
                        .foregroundColor(Graphite.ink)
                    Text("Asked \(Money.stampLabel(request.requestedAt))")
                        .font(.caption).foregroundColor(Graphite.slate)
                    if store.isOwner {
                        HStack(spacing: 10) {
                            Button("Approve") {
                                Task {
                                    busy = true
                                    _ = await store.approveAccessRequest(
                                        email: request.email)
                                    busy = false
                                    await reload()
                                }
                            }
                            .font(.subheadline.bold())
                            .foregroundColor(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Graphite.platinum)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            Button("Deny") {
                                Task {
                                    busy = true
                                    _ = await store.denyAccessRequest(
                                        email: request.email)
                                    busy = false
                                    await reload()
                                }
                            }
                            .font(.subheadline.bold())
                            .foregroundColor(Graphite.danger)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
            if store.isOwner {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Allow an account")
                        .font(.headline).foregroundColor(Graphite.ink)
                    TextField("their Google/email address",
                              text: $newEmail)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                        .foregroundColor(Graphite.ink)
                        .padding(12)
                        .background(Graphite.cardStart)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    PrimaryButton(title: busy ? "Saving…" : "Allow this account",
                                  disabled: busy || newEmail.isEmpty) {
                        Task {
                            busy = true
                            if await store.addAllowedAccount(
                                email: newEmail) {
                                newEmail = ""
                            }
                            busy = false
                            await reload()
                        }
                    }
                }
                .padding(14).graphiteCard()
            }
            Button("Reload") { Task { await reload() } }
                .font(.subheadline.bold())
                .foregroundColor(Graphite.success)
        }
        .task { await reload() }
    }

    private func accountRow(email: String, detail: String,
                            actionTitle: String?,
                            action: (() -> Void)?) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(email).font(.headline)
                    .foregroundColor(Graphite.ink)
                Text(detail).font(.caption)
                    .foregroundColor(Graphite.slate)
            }
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.danger)
                    .disabled(busy)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func reload() async {
        loading = true
        let result = await store.loadAccessLists()
        allowed = result.allowed
        requests = result.requests
        errorText = result.error
        loading = false
    }
}

// MARK: - Backup export + import preview

struct BackupView: View {
    @EnvironmentObject var store: ShopStore
    @State private var busy = false
    @State private var shareFile: ShareFile?
    @State private var exportNote: String?
    @State private var showImporter = false
    @State private var preview: BackupCore.Preview?
    @State private var previewName = ""
    @State private var restoreData: Data?
    @State private var restoreNote: String?
    @State private var confirmFullRestore = false
    @State private var restoring = false

    struct ShareFile: Identifiable {
        var id = UUID()
        var url: URL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Export is the same whole-shop JSON file as Flutter (sales, products, customers, khata, expenses, vendors, orders, closings, items, corrections, delete markers). Licensing and sign-in data are never included.")
                .font(.subheadline).foregroundColor(Graphite.platinum)
            if let last = store.lastExportAt {
                Text("Last export from this app: \(Money.stampLabel(last))")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
            PrimaryButton(
                title: busy ? "Preparing backup…" : "Export full data (backup file)",
                disabled: busy || !store.canWrite) {
                Task { await export() }
            }
            if !store.canWrite {
                Text("Sign in as the owner to export. Read-only mode never exports shop data.")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
            if let exportNote {
                Text(exportNote).font(.subheadline)
                    .foregroundColor(Graphite.platinum)
            }
            Divider().background(Color.white.opacity(0.12))
            Text("IMPORT / RESTORE MISSING RECORDS")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text("Pick a backup file to see what is inside. Two restores: missing records only (never overwrites), or full restore (replaces each section — a safety backup of live data is saved on this phone first, then every section is proven on the server).")
                .font(.subheadline).foregroundColor(Graphite.platinum)
            Button {
                showImporter = true
            } label: {
                Label("Pick backup file",
                      systemImage: "folder")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity).padding(12)
                    .graphiteCard().foregroundColor(Graphite.ink)
            }
            if let preview {
                previewCard(preview)
            }
            DriveBackupSection(restoreData: $restoreData,
                               preview: $preview,
                               previewName: $previewName)
        }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url])
        }
        .confirmationDialog(
            "Full restore will replace live shop data with this backup. "
            + "A safety backup of live data is saved first. Continue?",
            isPresented: $confirmFullRestore,
            titleVisibility: .visible) {
            Button("Yes — full restore now", role: .destructive) {
                guard let restoreData else { return }
                restoring = true
                Task {
                    restoreNote = await store.fullRestore(data: restoreData)
                    restoring = false
                }
            }
            Button("Cancel — change nothing", role: .cancel) {}
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json, .data]) { result in
            switch result {
            case .success(let url):
                previewName = url.lastPathComponent
                let scoped = url.startAccessingSecurityScopedResource()
                defer {
                    if scoped {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                if let data = try? Data(contentsOf: url) {
                    restoreData = data
                    preview = BackupCore.preview(data: data)
                } else {
                    var failed = BackupCore.Preview()
                    failed.problem = "That file could not be read."
                    preview = failed
                }
            case .failure(let error):
                var failed = BackupCore.Preview()
                failed.problem = error.localizedDescription
                preview = failed
            }
        }
    }

    private func previewCard(_ preview: BackupCore.Preview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(previewName).font(.headline)
                .foregroundColor(Graphite.ink)
            if let problem = preview.problem {
                Text(problem).font(.subheadline)
                    .foregroundColor(Graphite.danger)
            }
            if let exportedAt = preview.exportedAt {
                Text("Exported \(Money.stampLabel(exportedAt)) · format \(preview.format.map(String.init) ?? "?") · \(preview.totalRecords) records")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            ForEach(preview.sections, id: \.name) { section in
                HStack {
                    Text(section.name).foregroundColor(Graphite.slate)
                    Spacer()
                    Text(preview.failedSections.contains(section.name)
                         ? "could not be read in that backup"
                         : "\(section.count)")
                        .foregroundColor(Graphite.ink).bold()
                }
                .font(.subheadline)
            }
            if !preview.unknownSections.isEmpty {
                Text("Unknown sections (would be ignored): \(preview.unknownSections.joined(separator: ", "))")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
            Text("Nothing changed yet.")
                .font(.caption.bold()).foregroundColor(Graphite.success)
            if let restoreData, preview.problem == nil {
                    PrimaryButton(title: "Restore missing records only (never overwrite)",
                                  disabled: !store.canWrite || restoring) {
                        Task { restoreNote = await store.restoreMissingRecords(data: restoreData) }
                    }
                    Button {
                        confirmFullRestore = true
                    } label: {
                        Label("Full restore — replace shop data with this backup",
                              systemImage: "arrow.counterclockwise")
                            .font(.subheadline.bold())
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity).padding(12)
                            .background(Graphite.danger)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(!store.canWrite || restoring)
                    Text("Full restore first saves a safety backup of the live data on this phone, then replaces each backup section and proves the record count on the server. Sections missing from the file stay live.")
                        .font(.caption).foregroundColor(Graphite.slate)
                }
            if let restoreNote {
                Text(restoreNote).font(.subheadline).foregroundColor(Graphite.success)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .graphiteCard()
    }

    private func export() async {
        busy = true
        defer { busy = false }
        guard let result = await store.exportBackup() else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmm"
        let name = "ssmart-pos-backup-\(stamp.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name)
        do {
            try result.data.write(to: url, options: [.atomic])
            exportNote = "Backup ready: \(result.records) records."
                + (result.failed.isEmpty ? ""
                   : " Could not read: \(result.failed.joined(separator: ", ")) — those sections carry an error marker in the file.")
            shareFile = ShareFile(url: url)
        } catch {
            exportNote = "Backup file could not be written: \(error.localizedDescription)"
        }
    }
}

// MARK: - Items to bring

struct ItemsToBringView: View {
    @EnvironmentObject var store: ShopStore
    @State private var name = ""
    @State private var quantity = ""
    @State private var note = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ReadOnlyNote()
            Text("\(store.itemsToBring.filter { !$0.isBrought }.count) still to bring · \(store.itemsToBring.filter { $0.isBrought }.count) brought")
                .font(.subheadline).foregroundColor(Graphite.slate)
            VStack(alignment: .leading, spacing: 10) {
                Text("Add an item").font(.headline)
                    .foregroundColor(Graphite.ink)
                field("Item name", text: $name)
                field("Quantity (e.g. 5 kg, 2 cartons)", text: $quantity)
                field("Note (optional)", text: $note)
                PrimaryButton(title: busy ? "Saving…" : "Add to list",
                              disabled: busy || !store.canWrite
                                || name.trimmingCharacters(
                                    in: .whitespaces).isEmpty) {
                    Task {
                        busy = true
                        if await store.saveItemToBring(
                            existing: nil, name: name,
                            quantity: quantity, note: note) {
                            name = ""; quantity = ""; note = ""
                        }
                        busy = false
                    }
                }
            }
            .padding(14).graphiteCard()
            if store.itemsToBring.isEmpty {
                Text("Nothing on the list. Add what the shop needs brought in.")
                    .foregroundColor(Graphite.slate)
            }
            ForEach(store.itemsToBring) { item in
                HStack(spacing: 12) {
                    Button {
                        Task {
                            _ = await store.setItemBrought(
                                item, brought: !item.isBrought)
                        }
                    } label: {
                        Image(systemName: item.isBrought
                            ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(item.isBrought
                                ? Graphite.success : Graphite.slate)
                            .font(.title3)
                    }
                    .disabled(!store.canWrite)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.headline)
                            .foregroundColor(item.isBrought
                                ? Graphite.slate : Graphite.ink)
                            .strikethrough(item.isBrought)
                        let detail = [item.quantity, item.note]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        if !detail.isEmpty {
                            Text(detail).font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                    }
                    Spacer()
                    Button {
                        Task { _ = await store.deleteItemToBring(item) }
                    } label: {
                        Label("Delete", systemImage: "trash")
                            .font(.caption.bold())
                            .foregroundColor(Graphite.danger)
                    }
                    .disabled(!store.canWrite)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
        }
    }

    private func field(_ placeholder: String,
                       text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .foregroundColor(Graphite.ink)
            .padding(12)
            .background(Graphite.cardStart)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Checklist / license / timings / help

struct ChecklistView: View {
    @EnvironmentObject var store: ShopStore
    var body: some View {
        let steps = SetupChecklist.steps(
            productCount: store.shownProducts.count,
            customerCount: store.people.count,
            vendorCount: store.vendors.count,
            saleCount: store.transactions.count,
            adminPasswordSet: AdminPassword.isSet,
            hasBackup: store.lastExportAt != nil ? true : nil)
        VStack(alignment: .leading, spacing: 12) {
            Text(SetupChecklist.summaryLine(steps))
                .font(.headline).foregroundColor(Graphite.ink)
            Text("Judged from the shop data itself, never stored separately — the checklist cannot disagree with the shop.")
                .font(.caption).foregroundColor(Graphite.slate)
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: step.done
                        ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(step.done
                            ? Graphite.success : Graphite.slate)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.headline)
                            .foregroundColor(Graphite.ink)
                        Text(step.hint).font(.caption)
                            .foregroundColor(Graphite.slate)
                        if let note = step.note {
                            Text(note).font(.caption.bold())
                                .foregroundColor(Graphite.danger)
                        }
                    }
                    Spacer()
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
        }
    }
}

struct LicenseView: View {
    // activation below
    @EnvironmentObject var store: ShopStore
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("License state for this Swift app.")
                    .font(.headline).foregroundColor(Graphite.ink)
                Text("Offline Ed25519 product key, device code, 14-day trial, 3-day grace — activate below.")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard()
            VStack(alignment: .leading, spacing: 8) {
                Text("SETUP CHECKLIST FOR LICENSING")
                    .font(.caption.bold()).tracking(1.5)
                    .foregroundColor(Graphite.slate)
                Text("1. Owner account signed in (this app: \(store.signedInEmail ?? "not signed in")).\n2. License key / device code activated in Flutter or desktop.\n3. Trial/grace dates checked there before they expire.\n4. Swift cutover only after licensing is ported and device-proven — not in this preview.")
                    .font(.subheadline).foregroundColor(Graphite.platinum)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .graphiteCard()
        }
    }
}

struct TimingsView: View {
    @State private var snapshot = PerfTimings.shared.snapshot()
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Measured on this phone since the app opened. In memory only — nothing is sent anywhere.")
                .font(.caption).foregroundColor(Graphite.slate)
            if snapshot.isEmpty {
                Text("Nothing timed yet. Open screens, save an entry, then come back.")
                    .foregroundColor(Graphite.platinum)
            }
            ForEach(snapshot, id: \.name) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.headline)
                            .foregroundColor(Graphite.ink)
                        Text("seen \(row.timing.count) time\(row.timing.count == 1 ? "" : "s") · last \(Int(row.timing.lastMs.rounded()))ms")
                            .font(.caption).foregroundColor(Graphite.slate)
                    }
                    Spacer()
                    Text("max \(Int(row.timing.maxMs.rounded()))ms")
                        .font(.headline)
                        .foregroundColor(row.timing.maxMs > 1000
                            ? Graphite.danger : Graphite.success)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
            Button("Refresh") {
                snapshot = PerfTimings.shared.snapshot()
            }
            .font(.subheadline.bold()).foregroundColor(Graphite.success)
        }
        .onAppear { snapshot = PerfTimings.shared.snapshot() }
    }
}

struct HelpView: View {
    private let sections: [(String, String)] = [
        ("The five words at the bottom",
         "Bill makes a sale. Entry opens Ask — type an entry in your own words. Khata is who owes the shop. Kharcha is expenses and the daily closing. Vendor is suppliers you buy from."),
        ("TOTAL SALE",
         "Bills + unbilled cash + unbilled online. Udhaar goods count once. Wasool for today's credit counts in today's sale; wasool for older credit goes to the saved pile and never counts in the sale."),
        ("Ask",
         "Type it like you say it: \"jamshad mamu loan 700\", \"wasool mq 500 cash\", \"falak pay 3000\", \"bijli 2500\", \"sold 2 lays 100 cash\". Check the card, pick anything it asks, then Confirm. It also answers \"how much did I sell last week?\" and finds records: \"find the lays bill\"."),
        ("Pending means not saved yet",
         "Amber Pending entries count in the figures so the numbers stay honest, but they are not saved until the server proves them. They retry with the same key, so they cannot double-add. Possible duplicate means your call: Send anyway or Discard."),
        ("Closing the day",
         "Kharcha → Closing: count the drawer cash and type the online take. Until the count is entered, unbilled is 0 — that is by design, never force it with a manual adjustment."),
        ("Drawer and pile",
         "Drawer is today's cash. Pile is saved/previous cash. Every cash-out asks which one it came from — today's cash affects the day, previous cash only leaves the pile."),
        ("Backup",
         "Settings → Backup exports the whole shop as one file, backs up to Google Drive, and restores — missing records only, or full restore with a safety backup first and server proof after."),
        ("Which app is live?",
         "The Flutter app is the shop's live app. This Swift preview runs beside it on the same data. Nothing cuts over until it is proven on your phone and you say so."),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(sections, id: \.0) { title, body in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                        .foregroundColor(Graphite.ink)
                    Text(body).font(.subheadline)
                        .foregroundColor(Graphite.platinum)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            }
        }
    }
}

// MARK: - Google & Drive

/// Same Flutter iOS OAuth client, built in by CI. No paste/setup.
/// Bundle com.ssmartpos: installing replaces the Flutter app.
struct GoogleDriveView: View {
    @EnvironmentObject var store: ShopStore
    @State private var note: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(GoogleAuth.isConfigured
                 ? "Google is built in — same client as Flutter."
                 : "Google client missing in this build.")
                .font(.headline).foregroundColor(Graphite.ink)
            Text("Tap Connect Google. Sign-in and Drive backup work with no setup. This Swift app replaces the Flutter app (same bundle).")
                .font(.subheadline).foregroundColor(Graphite.platinum)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard()
            PrimaryButton(
                title: busy ? "Opening Google…" : "Connect Google (sign-in + Drive)",
                disabled: busy) {
                busy = true
                Task {
                    do {
                        let email = try await GoogleAuth.signIn()
                        note = "Google connected as \(email). "
                            + "Drive backup is in Settings → Backup."
                    } catch {
                        note = error.localizedDescription
                    }
                    busy = false
                }
            }
            if GoogleAuth.hasDriveSession {
                Text("Drive session is saved on this phone.")
                    .font(.subheadline).foregroundColor(Graphite.success)
                Button("Disconnect Google Drive on this phone") {
                    GoogleAuth.signOutGoogle()
                    note = "Google Drive disconnected on this phone. "
                        + "Shop sign-in is unchanged."
                }
                .font(.subheadline.bold())
                .foregroundColor(Graphite.danger)
            }
            if let note {
                Text(note).font(.subheadline)
                    .foregroundColor(Graphite.platinum)
            }
        }
    }
}

// MARK: - Drive backup section (inside Backup)

struct DriveBackupSection: View {
    @EnvironmentObject var store: ShopStore
    @Binding var restoreData: Data?
    @Binding var preview: BackupCore.Preview?
    @Binding var previewName: String
    @State private var busy = false
    @State private var note: String?
    @State private var files: [DriveClient.DriveFile] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GOOGLE DRIVE BACKUP")
                .font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            Text("Same hidden app folder as the Flutter app. Only this app's backups are touched — never your other Drive files.")
                .font(.subheadline).foregroundColor(Graphite.platinum)
            if let last = UserDefaults.standard.string(
                forKey: "sspos_swift_drive_last_ok") {
                Text("Last Drive backup from this app: \(Money.stampLabel(last))")
                    .font(.caption).foregroundColor(Graphite.slate)
            }
            PrimaryButton(
                title: busy ? "Working…" : "Back up to Google Drive now",
                disabled: busy || !store.canWrite) {
                Task { await backupToDrive() }
            }
            Button {
                Task { await listDrive() }
            } label: {
                Label("Show Drive backups (for restore)",
                      systemImage: "list.bullet")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity).padding(12)
                    .graphiteCard().foregroundColor(Graphite.ink)
            }
            .disabled(busy)
            ForEach(files) { file in
                Button {
                    Task { await download(file) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.subheadline.bold())
                                .foregroundColor(Graphite.ink)
                            Text(file.createdTime)
                                .font(.caption)
                                .foregroundColor(Graphite.slate)
                        }
                        Spacer()
                        Text("Load for restore")
                            .font(.caption.bold())
                            .foregroundColor(Graphite.success)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .graphiteCard()
                }
                .buttonStyle(.plain)
                .disabled(busy)
            }
            if let note {
                Text(note).font(.subheadline)
                    .foregroundColor(Graphite.platinum)
            }
        }
    }

    private func backupToDrive() async {
        busy = true
        defer { busy = false }
        guard let result = await store.exportBackup() else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmm"
        let name = DriveBackupCore.fileName(
            stamp: stamp.string(from: Date()))
        do {
            let saved = try await DriveClient.uploadBackup(
                data: result.data, name: name)
            note = "Drive backup saved: \(saved) "
                + "(\(result.records) records). Newest 10 are kept."
        } catch {
            note = error.localizedDescription
        }
    }

    private func listDrive() async {
        busy = true
        defer { busy = false }
        do {
            files = try await DriveClient.listBackups()
            note = files.isEmpty
                ? "No Drive backups found for this app yet."
                : "\(files.count) Drive backup(s). Tap one to load it "
                    + "into the restore preview above."
        } catch {
            note = error.localizedDescription
        }
    }

    private func download(_ file: DriveClient.DriveFile) async {
        busy = true
        defer { busy = false }
        do {
            let data = try await DriveClient.download(file)
            restoreData = data
            previewName = file.name
            preview = BackupCore.preview(data: data)
            note = "Loaded \(file.name). Check the restore card above "
                + "— nothing changed yet."
        } catch {
            note = error.localizedDescription
        }
    }
}


struct LicenseManagerView: View {
    @EnvironmentObject var store: ShopStore
    @State private var rows: [LicenseRow] = []
    @State private var query = ""
    @State private var note = ""
    @State private var newCode = ""
    @State private var newTier = "standard"
    @State private var newDays = "365"
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(rows.count) licenses · \(rows.filter { $0.status == "active" }.count) active")
                .font(.subheadline).foregroundColor(Graphite.slate)
            SearchField(placeholder: "Search device code, status, tier",
                        text: $query)
            if rows.isEmpty {
                Text("No licenses yet, or the list could not be read. Sign in as owner and pull to refresh.")
                    .foregroundColor(Graphite.slate)
                    .padding(14).graphiteCard()
            }
            ForEach(rows.filter {
                query.isEmpty
                    || "\($0.fingerprint) \($0.status) \($0.tier) \($0.deviceName)"
                        .lowercased().contains(query.lowercased())
            }) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Text(row.deviceName.isEmpty
                         ? String(row.fingerprint.prefix(24)) + "…"
                         : row.deviceName)
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.ink)
                    Text("Status \(row.status) · Tier \(row.tier.isEmpty ? "—" : row.tier) · Expires \(row.expiresAt.isEmpty ? "—" : row.expiresAt)")
                        .font(.caption).foregroundColor(Graphite.slate)
                    HStack(spacing: 12) {
                        Button(row.status == "active"
                               ? "Deactivate" : "Reactivate") {
                            Task {
                                note = await store.setLicenseStatus(
                                    row,
                                    status: row.status == "active"
                                        ? "inactive" : "active")
                                rows = await store.loadLicenses()
                            }
                        }.font(.caption.bold())
                            .foregroundColor(Graphite.platinum)
                        Button("Extend 30 days") {
                            Task {
                                note = await store.extendLicense(
                                    row, days: 30)
                                rows = await store.loadLicenses()
                            }
                        }.font(.caption.bold())
                            .foregroundColor(Graphite.success)
                        Button("Delete") {
                            Task {
                                note = await store.deleteLicense(row)
                                rows = await store.loadLicenses()
                            }
                        }.font(.caption.bold())
                            .foregroundColor(Graphite.danger)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .graphiteCard(radius: 12)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Create license").font(.headline)
                    .foregroundColor(Graphite.ink)
                NoteField(label: "Device code", text: $newCode)
                NoteField(label: "Tier (standard / enterprise)",
                          text: $newTier)
                AmountField(label: "Days", text: $newDays)
                PrimaryButton(title: "Create license",
                              disabled: newCode.isEmpty) {
                    Task {
                        note = await store.createLicense(
                            code: newCode, tier: newTier,
                            days: Int(newDays) ?? 365)
                        rows = await store.loadLicenses()
                    }
                }
            }.padding(14).graphiteCard()
            if !note.isEmpty {
                Text(note).foregroundColor(Graphite.success)
            }
        }
        .task { rows = await store.loadLicenses() }
    }
}

struct AutoBackupView: View {
    @EnvironmentObject var store: ShopStore
    @AppStorage("auto_backup_after_sale") private var afterSale = false
    @AppStorage("auto_backup_after_closing") private var afterClosing = false
    @AppStorage("auto_backup_nightly") private var nightly = false
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Auto backup to Google Drive. Needs Google sign-in (Settings → Google & Drive). Backups also keep a local history log below.")
                .font(.subheadline).foregroundColor(Graphite.slate)
            Toggle("Back up after every sale", isOn: $afterSale)
            Toggle("Back up after daily closing", isOn: $afterClosing)
            Toggle("Nightly backup (checked on app open)",
                   isOn: $nightly)
            PrimaryButton(title: "Back up to Drive now") {
                Task {
                    note = await AutoBackup.run(store: store,
                                                reason: "manual")
                }
            }
            if !note.isEmpty {
                Text(note).foregroundColor(Graphite.success)
            }
            Text("BACKUP HISTORY").font(.caption.bold()).tracking(1.5)
                .foregroundColor(Graphite.slate)
            ForEach(AutoBackup.history(), id: \.self) { line in
                Text(line).font(.caption)
                    .foregroundColor(Graphite.slate)
                    .padding(10).frame(maxWidth: .infinity,
                                       alignment: .leading)
                    .graphiteCard(radius: 10)
            }
        }
        .tint(Graphite.success)
        .foregroundColor(Graphite.ink)
    }
}

enum AutoBackup {
    static func history() -> [String] {
        UserDefaults.standard.stringArray(
            forKey: "ssmart_backup_history") ?? []
    }
    static func log(_ line: String) {
        var lines = history()
        lines.insert(line, at: 0)
        UserDefaults.standard.set(Array(lines.prefix(30)),
                                  forKey: "ssmart_backup_history")
    }
    @MainActor
    static func run(store: ShopStore, reason: String) async -> String {
        do {
            guard let exported = await store.exportBackup() else {
                return "Backup could not be prepared. Sign in as owner."
            }
            let data = exported.data
            let stamp = KhataCore.isoPKT(Date())
            let name = "ssmart-backup-\(reason)-\(stamp).json"
            _ = try await DriveClient.uploadBackup(data: data,
                                                   name: name)
            log("\(stamp) · \(reason) · \(data.count) bytes · Drive OK")
            return "Backup uploaded to Drive (\(reason)) and logged."
        } catch {
            log("\(KhataCore.isoPKT(Date())) · \(reason) · FAILED: \(error.localizedDescription)")
            return "Backup failed: \(error.localizedDescription)"
        }
    }
    @MainActor
    static func maybeRun(store: ShopStore, reason: String) {
        let key: String
        switch reason {
        case "sale": key = "auto_backup_after_sale"
        case "closing": key = "auto_backup_after_closing"
        default: key = "auto_backup_nightly"
        }
        guard UserDefaults.standard.bool(forKey: key) else { return }
        if reason == "nightly" {
            let today = DayKey.todayPKT().description
            guard UserDefaults.standard.string(
                forKey: "ssmart_nightly_backup_day") != today
            else { return }
            UserDefaults.standard.set(
                today, forKey: "ssmart_nightly_backup_day")
        }
        Task { _ = await run(store: store, reason: reason) }
    }
}
