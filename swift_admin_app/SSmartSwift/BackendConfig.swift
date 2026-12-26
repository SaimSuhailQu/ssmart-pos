import Foundation

/// Same Firebase project/backend as the Flutter app (ssmart-c6e43).
/// READ-ONLY through Phase 2: owner/allowed email sign-in (or the
/// anonymous preview session) + RTDB REST reads. Google sign-in is
/// blocked on an iOS OAuth client for com.ssmartpos.swift (see
/// AuthGate.swift). Nothing writes to the shop database.
enum BackendConfig {
    static let apiKey = "AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c"
    static let databaseURL = "https://ssmart-c6e43-default-rtdb.firebaseio.com"
    static let projectId = "ssmart-c6e43"
}
