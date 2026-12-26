import Foundation

/// Same Firebase project/backend as the Flutter app (ssmart-c6e43).
/// Phase 1 is READ-ONLY: anonymous Identity Toolkit session + RTDB
/// REST reads, exactly the connector's proven read path. Google
/// sign-in + allowlist + writes land in later phases; nothing in
/// Phase 1 writes to the shop database.
enum BackendConfig {
    static let apiKey = "AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c"
    static let databaseURL = "https://ssmart-c6e43-default-rtdb.firebaseio.com"
    static let projectId = "ssmart-c6e43"
}
