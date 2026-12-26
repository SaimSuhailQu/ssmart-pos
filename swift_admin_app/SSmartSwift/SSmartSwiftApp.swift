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
                    DashboardView(signedInEmail: signedInEmail) {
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
                        AsciiBackground()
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
