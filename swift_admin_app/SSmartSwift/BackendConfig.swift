import Foundation

/// Same Firebase project/backend as the Flutter app (ssmart-c6e43).
/// Owner/allowed email sign-in reads + writes (Phase 3, exact-key
/// REST, server-verified); the anonymous preview session is
/// read-only and never writes. Google sign-in is blocked on an
/// iOS OAuth client for com.ssmartpos.swift (see AuthGate.swift).
enum BackendConfig {
    static let apiKey = "AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c"
    static let databaseURL = "https://ssmart-c6e43-default-rtdb.firebaseio.com"
    static let projectId = "ssmart-c6e43"
}
