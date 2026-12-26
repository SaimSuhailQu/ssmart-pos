import SwiftUI

@main
struct SSmartSwiftApp: App {
    @State private var signedInEmail: String?
    @State private var previewMode = false
    @State private var checkedSession = false

    var body: some Scene {
        WindowGroup {
            Group {
                if signedInEmail != nil || previewMode {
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
                        Graphite.deep.ignoresSafeArea()
                        Text("SS MART").font(.title3.bold())
                            .foregroundColor(Graphite.ink)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .task {
                if await AuthSession.shared.validIdToken() != nil {
                    signedInEmail = await AuthSession.shared.currentEmail()
                }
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
    @State private var tab = "dashboard"
    @State private var showAsk = false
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
            AskView().environmentObject(store)
        }
        .task {
            store.setSignedIn(signedInEmail)
            await store.load()
            // Live-ish: re-read nodes every 45s (REST polling until
            // the Firebase SDK phase). Flush rides each load.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                if Task.isCancelled { break }
                await store.load()
            }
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Graphite.cardStart.opacity(Graphite.floatingAlpha))
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func dockItem(_ icon: String, _ label: String,
                          selected: Bool, badge: Int = 0,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon).font(.system(size: 18))
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color(red: 0xF5 / 255,
                                              green: 0x9E / 255,
                                              blue: 0x0B / 255))
                            .clipShape(Capsule())
                            .offset(x: 10, y: -6)
                    }
                }
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(selected ? Graphite.success : Graphite.platinum)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
        }
        .buttonStyle(.plain)
    }
}
