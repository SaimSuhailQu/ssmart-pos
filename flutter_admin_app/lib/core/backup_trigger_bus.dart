/// Zero-dependency trigger bus: FirebaseService announces "a sale was
/// saved" without importing the Drive backup code (which imports
/// FirebaseService back — a cycle). The dashboard wires the callback
/// to the backup scheduler; with nothing wired, the call is a no-op.
///
/// The callback must never throw into the sale flow: FirebaseService
/// invokes it inside try/catch, and the scheduler never throws.
class BackupTriggerBus {
  static void Function()? onSaleSaved;
}
