import SwiftUI

/// Launch breadcrumb: written before each risky stage. Hidden —
/// if a run dies during live sync, the next launch skips live
/// sync by itself. No safe-boot screen; launch goes straight
/// to the dashboard (signed in) or sign-in gate.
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

    var body: some Scene {
        WindowGroup {
            Group {
                if signedInEmail != nil || previewMode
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
            .task {
                guard !checkedSession else { return }
                BootMark.set("checking session")
                signedInEmail = await AuthSession.shared.restoreSession()
                BootMark.set("gate shown")
                checkedSession = true
            }
        }
    }
}

/// Separate-page shell. Every page shows only its own things.
/// The bottom pill is exactly Bill / Entry / Khata / Kharcha /
/// Vendor with word labels always — nothing else in the pill.
/// History, Shop Brain and Settings open from labelled
/// dashboard/header taps, never from the pill. No Home button:
/// swipe from the left edge goes back to the previous page
/// (dashboard when there is no previous page).
struct RootView: View {
    @StateObject private var store = ShopStore()
    @State private var liveSync = LiveSync()
    @State private var tab = ProcessInfo.processInfo
        .environment["SSMART_SCREENSHOT"] ?? "home"
    /// Page history for iPhone-style swipe-from-left-edge back.
    @State private var history: [String] = []
    @State private var suppressHistory = false
    @AppStorage("pill_icons") private var pillIcons = true
    @Environment(\.scenePhase) private var scenePhase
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
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.16), value: tab)
            .accessibilityHint(
                "Swipe from left edge to go back")
            // Swipe from the left edge to go back, like iPhone.
            // Edge strip ONLY: the old whole-page simultaneous
            // gesture + per-frame offset state re-rendered the
            // heavy page on every drag tick (swipe lag).
            .overlay(alignment: .leading) {
                if tab != "home" {
                    Color.clear
                        .frame(width: 20)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .simultaneousGesture(edgeBackGesture)
                }
            }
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
                    .padding(.bottom, 68)
            }
        }
        .environmentObject(store)
        .onChange(of: scenePhase) { _, phase in
            // Back to the front (internet may have returned while
            // away): send Pending entries, refresh figures.
            if phase == .active { store.appBecameActive() }
        }
        .onChange(of: signedInEmail) { _, email in
            // Sign-in/restore can land after RootView first
            // appears (preview/deep-link first, owner session
            // second). The store must follow it, or every page
            // stays read-only while Settings shows signed in.
            store.setSignedIn(email)
        }
        .onChange(of: store.requestedTab) { _, requested in
            if let requested { tab = requested; store.requestedTab = nil }
        }
        .onChange(of: tab) { oldTab, newTab in
            if suppressHistory {
                suppressHistory = false
            } else if oldTab != newTab {
                history.append(oldTab)
                if history.count > 30 { history.removeFirst() }
            }
        }
        .onAppear {
            if let deep = UserDefaults.standard.string(forKey: "deep_link_tab"),
               ["home", "dashboard", "history", "brain", "bill",
                "entry", "khata", "kharcha", "vendor",
                "settings"].contains(deep) {
                tab = deep == "dashboard" ? "home" : deep
            }
        }
        .task {
            // Fall back to the saved session itself: if this
            // view appeared before restore finished, the prop
            // is nil but the owner is signed in on this phone.
            if let signedInEmail {
                store.setSignedIn(signedInEmail)
            } else {
                store.setSignedIn(
                    await AuthSession.shared.restoreSession())
            }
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
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                if Task.isCancelled { break }
                await store.load()
            }
            liveSync.stop()
        }
    }

    private var edgeBackGesture: some Gesture {
        // No onChanged state: recognition only, zero re-renders
        // while dragging; back fires once on release.
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onEnded { value in
                let farEnough = value.translation.width > 56
                let horizontal = abs(value.translation.width)
                    > abs(value.translation.height) * 1.5
                if farEnough && horizontal {
                    goBack()
                }
            }
    }

    private func goBack() {
        // Settings sub-page steps back to the hub first.
        if tab == "settings", store.settingsPage != "hub" {
            withAnimation(.easeInOut(duration: 0.16)) {
                store.settingsPage = "hub"
            }
            return
        }
        guard tab != "home" else { return }
        let target = history.popLast() ?? "home"
        guard target != tab else { return }
        suppressHistory = true
        withAnimation(.easeInOut(duration: 0.16)) { tab = target }
    }

    /// Bottom pill: exactly these five, word labels always.
    /// No Home, History, Brain or Settings in the pill.
    private var dock: some View {
        HStack(spacing: 2) {
            dockItem("cart.fill", "Bill", selected: tab == "bill",
                     badge: store.pending.filter {
                         $0.kind == .sale && !$0.confirmedOnServer
                     }.count) {
                tab = "bill"
            }
            dockItem("bolt.fill", "Entry", selected: tab == "entry") {
                tab = "entry"
            }
            dockItem("book.fill", "Khata", selected: tab == "khata",
                     badge: store.pendingCount) { tab = "khata" }
            dockItem("dollarsign.circle.fill", "Kharcha",
                     selected: tab == "kharcha") { tab = "kharcha" }
            dockItem("cube.box.fill", "Vendor",
                     selected: tab == "vendor") { tab = "vendor" }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frostedSurface(radius: 999)
        .padding(.horizontal, 16)
        // A little lower still: 10pt into the home-indicator
        // safe area, labels remain fully tappable (user
        // 2026-12-31, after v1.7.2).
        .padding(.bottom, 2)
        .offset(y: 10)
        .accessibilityLabel("Floating pill lower still")
    }

    private func dockItem(_ icon: String, _ label: String,
                          selected: Bool, badge: Int = 0,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    if pillIcons { Image(systemName: icon).font(.system(size: 20)) }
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
            .foregroundColor(Graphite.platinum)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Color.clear)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
