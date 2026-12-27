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
                // Deep links: ssmart://bill|khata|kharcha|vendor|dashboard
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

/// Tab shell with the floating labelled pill — same five plain
/// words as Flutter: Bill / Entry / Khata / Kharcha / Vendor.
/// Entry opens Ask (local entries, batch paste, photo khata).
struct RootView: View {
    @StateObject private var store = ShopStore()
    @State private var liveSync = LiveSync()
    @State private var tab = ProcessInfo.processInfo
        .environment["SSMART_SCREENSHOT"] ?? "dashboard"
    @State private var showSettings = ProcessInfo.processInfo
        .environment["SSMART_SCREENSHOT"] == "settings"
    @State private var showAsk = false
    @AppStorage("pill_icons") private var pillIcons = true
    var signedInEmail: String?
    var onSignOut: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case "bill":
                    BillView()
                case "kharcha":
                    MoneyView()
                case "khata":
                    KhataListView()
                case "vendor":
                    VendorListView()
                default:
                    DashboardView(tab: $tab,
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
        .sheet(isPresented: $showAsk) {
            AskView().environmentObject(store).graphiteSheet()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(signedInEmail: signedInEmail,
                         onSignOut: onSignOut)
                .environmentObject(store).graphiteSheet()
        }
        .onAppear {
            if let deep = UserDefaults.standard.string(forKey: "deep_link_tab"),
               ["bill", "khata", "kharcha", "vendor", "dashboard"].contains(deep) {
                tab = deep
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
            liveSync.start {
                Task { @MainActor in
                    await liveStore.load(flush: false)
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
        HStack {
            dockItem("cart.fill", "Bill", selected: tab == "bill",
                     badge: store.pending.filter { $0.kind == .sale }.count) {
                tab = tab == "bill" ? "dashboard" : "bill"
            }
            dockItem("bolt.fill", "Entry", selected: false) {
                showAsk = true
            }
            dockItem("book.fill", "Khata", selected: tab == "khata",
                     badge: store.pending.count) {
                tab = tab == "khata" ? "dashboard" : "khata"
            }
            dockItem("dollarsign.circle.fill", "Kharcha",
                     selected: tab == "kharcha") {
                tab = tab == "kharcha" ? "dashboard" : "kharcha"
            }
            dockItem("cube.box.fill", "Vendor", selected: tab == "vendor") {
                tab = tab == "vendor" ? "dashboard" : "vendor"
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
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
            .frame(maxWidth: .infinity)
            .frame(height: 44)
        }
        .buttonStyle(.plain)
    }
}
