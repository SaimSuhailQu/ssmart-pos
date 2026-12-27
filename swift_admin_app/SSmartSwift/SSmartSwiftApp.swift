import SwiftUI

/// Launch breadcrumb: written before each risky stage, shown on the
/// safe-boot screen so a device crash names the leg that died.
enum BootMark {
    static func set(_ stage: String) {
        UserDefaults.standard.set(stage, forKey: "ssmart_boot_stage")
    }
    static var last: String {
        UserDefaults.standard.string(forKey: "ssmart_boot_stage") ?? "first launch"
    }
    /// Previous run died after live sync started and before the
    /// 20s stable mark: next launch skips live sync by itself.
    static var crashedInLiveSync: Bool { last == "live sync started" }
    static var liveSyncDisabledOnce: Bool {
        get { UserDefaults.standard.bool(forKey: "ssmart_no_live_sync_once") }
        set { UserDefaults.standard.set(newValue, forKey: "ssmart_no_live_sync_once") }
    }
}

@main
struct SSmartSwiftApp: App {
    @State private var signedInEmail: String?
    @State private var previewMode = false
    @State private var checkedSession = false
    @State private var opened = ProcessInfo.processInfo
        .environment["SSMART_SCREENSHOT"] != nil

    var body: some Scene {
        WindowGroup {
            Group {
                if !opened {
                    // Safe boot: plain SwiftUI only — no Canvas, no
                    // Keychain, no network, no AppStorage — so the
                    // first frame cannot be watchdog-killed. v0.5.2
                    // closed on device while simulator passed.
                    VStack(spacing: 18) {
                        Text("SS").font(.title.bold()).foregroundColor(.black)
                            .frame(width: 64, height: 64)
                            .background(LinearGradient(
                                colors: [.white, Graphite.platinum],
                                startPoint: .top, endPoint: .bottom))
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        Text("SS MART").font(.largeTitle.bold())
                        Text(AppVersion.label)
                            .foregroundColor(Graphite.slate)
                        Button("Open app") {
                            BootMark.set("opening gate")
                            opened = true
                        }
                        .font(.headline)
                        .padding(.horizontal, 28).padding(.vertical, 14)
                        .background(LinearGradient(colors: [.white, Graphite.platinum], startPoint: .top, endPoint: .bottom))
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                        Button("Open without live sync (safe)") {
                            BootMark.liveSyncDisabledOnce = true
                            BootMark.set("opening gate safe")
                            opened = true
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(Graphite.platinum)
                        if BootMark.crashedInLiveSync {
                            Text("Last run closed during live sync. Safe open is recommended.")
                                .font(.footnote).foregroundColor(.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                        Text("Last stage: \(BootMark.last)")
                            .font(.footnote).foregroundColor(.gray)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Graphite.screenGradient)
                    .foregroundColor(Graphite.ink)
                } else if signedInEmail != nil || previewMode
                            || ProcessInfo.processInfo
                                .environment["SSMART_SCREENSHOT"] != nil {
                    RootView(signedInEmail: signedInEmail) {
                        Task {
                            await AuthSession.shared.signOut()
                            signedInEmail = nil
                            previewMode = false
                        }
                    }
                } else if checkedSession {
                    AuthGateView(signedInEmail: $signedInEmail,
                                 previewMode: $previewMode)
                } else {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        Text("SS MART").font(.title3.bold())
                            .foregroundColor(.white)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                // Deep links: ssmart://home|history|brain|bill|entry|khata|kharcha|vendor|settings
                let host = url.host ?? url.lastPathComponent
                UserDefaults.standard.set(host, forKey: "deep_link_tab")
                previewMode = previewMode || signedInEmail == nil
            }
            .task(id: opened) {
                guard opened, !checkedSession else { return }
                BootMark.set("checking session")
                if await AuthSession.shared.validIdToken() != nil {
                    signedInEmail = await AuthSession.shared.currentEmail()
                }
                BootMark.set("gate shown")
                checkedSession = true
            }
        }
    }
}

/// Separate-page shell. Every page shows only its own things:
/// Home (dashboard only) / History / Shop Brain / Bill / Entry /
/// Khata / Kharcha / Vendor / Settings. The floating pill is a
/// labelled, sideways-scrollable page bar — word labels always.
struct RootView: View {
    @StateObject private var store = ShopStore()
    @State private var liveSync = LiveSync()
    @State private var tab = ProcessInfo.processInfo
        .environment["SSMART_SCREENSHOT"] ?? "home"
    @AppStorage("pill_icons") private var pillIcons = true
    @AppStorage("dash_show_history") private var showHistoryPage = true
    @AppStorage("dash_show_brain") private var showBrainPage = true
    var signedInEmail: String?
    var onSignOut: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case "history":
                    DashboardView(tab: $tab, page: "history",
                                  signedInEmail: signedInEmail,
                                  onSignOut: onSignOut)
                case "brain":
                    DashboardView(tab: $tab, page: "brain",
                                  signedInEmail: signedInEmail,
                                  onSignOut: onSignOut)
                case "bill":
                    BillView()
                case "entry":
                    AskView()
                case "kharcha":
                    MoneyView()
                case "khata":
                    KhataListView()
                case "vendor":
                    VendorListView()
                case "settings":
                    SettingsView(signedInEmail: signedInEmail,
                                 onSignOut: onSignOut)
                default:
                    DashboardView(tab: $tab, page: "home",
                                  signedInEmail: signedInEmail,
                                  onSignOut: onSignOut)
                }
            }
            .environmentObject(store)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .animation(.easeInOut(duration: 0.22), value: tab)
            dock
            if let toast = store.toast {
                Text(toast)
                    .font(.subheadline.bold())
                    .foregroundColor(Graphite.ink)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Graphite.cardStart.opacity(0.95))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 86)
            }
        }
        .environmentObject(store)
        .onAppear {
            if let deep = UserDefaults.standard.string(forKey: "deep_link_tab"),
               ["home", "dashboard", "history", "brain", "bill",
                "entry", "khata", "kharcha", "vendor",
                "settings"].contains(deep) {
                tab = deep == "dashboard" ? "home" : deep
            }
        }
        .task {
            store.setSignedIn(signedInEmail)
            await store.load()
            // Live: RTDB REST streaming (SSE) per shop node — a
            // change on any device reloads here within about a
            // second. The 60s poll is only a backstop if a stream
            // dies silently; flush rides each load.
            let liveStore = store
            if BootMark.liveSyncDisabledOnce || BootMark.crashedInLiveSync {
                BootMark.liveSyncDisabledOnce = false
                BootMark.set("stable safe mode")
                store.toast = ("Safe mode: live sync off this run. Figures load on open and every minute.")
            } else {
                BootMark.set("live sync started")
                liveSync.start {
                    Task { @MainActor in
                        await liveStore.load(flush: false)
                    }
                }
                Task {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    if BootMark.last == "live sync started" {
                        BootMark.set("stable")
                    }
                }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if Task.isCancelled { break }
                await store.load()
            }
            liveSync.stop()
        }
    }

    private var dock: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                dockItem("house.fill", "Home",
                         selected: tab == "home" || tab == "dashboard") {
                    tab = "home"
                }
                if showHistoryPage {
                    dockItem("clock.arrow.circlepath", "History",
                             selected: tab == "history") { tab = "history" }
                }
                if showBrainPage {
                    dockItem("brain.head.profile", "Brain",
                             selected: tab == "brain") { tab = "brain" }
                }
                dockItem("cart.fill", "Bill", selected: tab == "bill",
                         badge: store.pending.filter { $0.kind == .sale }.count) {
                    tab = "bill"
                }
                dockItem("bolt.fill", "Entry", selected: tab == "entry") {
                    tab = "entry"
                }
                dockItem("book.fill", "Khata", selected: tab == "khata",
                         badge: store.pending.count) { tab = "khata" }
                dockItem("dollarsign.circle.fill", "Kharcha",
                         selected: tab == "kharcha") { tab = "kharcha" }
                dockItem("cube.box.fill", "Vendor",
                         selected: tab == "vendor") { tab = "vendor" }
                dockItem("gearshape.fill", "Settings",
                         selected: tab == "settings") { tab = "settings" }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .frostedSurface(radius: 28)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func dockItem(_ icon: String, _ label: String,
                          selected: Bool, badge: Int = 0,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    if pillIcons { Image(systemName: icon).font(.system(size: 18)) }
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Graphite.amber)
                            .clipShape(Capsule())
                            .offset(x: 10, y: -6)
                    }
                }
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(selected ? Graphite.platinum : Graphite.slate)
            .frame(width: 62)
            .frame(height: 44)
        }
        .buttonStyle(.plain)
    }
}
