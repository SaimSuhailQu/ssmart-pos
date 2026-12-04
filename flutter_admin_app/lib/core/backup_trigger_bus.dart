/// Zero-dependency trigger bus: FirebaseService announces "a sale was
/// saved" / "a Daily Closing was saved" without importing the Drive
/// backup code (which imports FirebaseService back — a cycle). The
/// dashboard wires the callbacks to the backup scheduler; with
/// nothing wired, the calls are no-ops.
///
/// The callbacks must never throw into the sale/closing flow:
/// FirebaseService invokes them inside try/catch, and the scheduler
/// never throws.
class BackupTriggerBus {
  static void Function()? onSaleSaved;

  /// Fired after a Daily Closing record is saved successfully (not on
  /// delete). The scheduler debounces it to one silent backup an hour;
  /// a closing save must never block, fail, or slow down because a
  /// backup failed or the device is offline.
  static void Function()? onClosingSaved;
}
