import Foundation

/// Same Firebase project/backend as the Flutter app (ssmart-c6e43).
/// Owner/allowed sign-in (email, or Google via signInWithIdp) reads
/// + writes with exact-key REST, server-verified; the anonymous
/// preview session is read-only and never writes.
enum BackendConfig {
    static let apiKey = "AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c"
    static let databaseURL = "https://ssmart-c6e43-default-rtdb.firebaseio.com"
    static let projectId = "ssmart-c6e43"
    static let authDomain = "ssmart-c6e43.firebaseapp.com"
    /// Web OAuth client of this Firebase project (same id Flutter
    /// uses as serverClientId). Google only accepts the iOS
    /// reversed-client redirect for a registered iOS client, so
    /// GoogleAuth prefers the iOS client id saved in Settings.
    static let googleWebClientId =
        "3113728357-6oa94bop9p3i4do6cirels6hj431rffr.apps.googleusercontent.com"
}
