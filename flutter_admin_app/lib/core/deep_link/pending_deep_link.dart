/// Single-slot buffer for a deep link received before the app shell
/// is ready to navigate.
///
/// Cold start from the iOS home-screen widget (QuickEntryWidget)
/// launches the app, but the link must wait for two things before it
/// can be replayed: the owner session (the handler only mounts inside
/// the authenticated branch) and the license gate (the handler only
/// mounts inside [MobileLicenseGate]'s allowed branch). A link that
/// arrives before either resolves was dropped by the old handler —
/// its `getInitialLink` future and stream subscription only existed
/// after mount, and navigation fired immediately, racing the shell.
///
/// Pure Dart, no Flutter imports: the buffering/drain rules are
/// unit-tested in `test/pending_deep_link_test.dart` without the
/// app-links plugin.
///
/// Rules:
/// - At most one link is held: a newer offer replaces the pending
///   one (the widget's latest tap is the one the shopkeeper meant).
/// - An offer identical to the link already pending is ignored.
/// - The launch link can arrive twice (the initial-link future and
///   the first stream event can both deliver it). While echo
///   suppression is on — until the handler drains the first link —
///   an offer identical to the link just replayed is ignored, so the
///   buffered link replays exactly once. The handler turns
///   suppression off after the first drain: a later tap of the same
///   action is a fresh request and must navigate again.
/// - [take] clears the slot and records the replayed link; the slot
///   stays empty until the next offer.
class PendingDeepLink {
  Uri? _pending;
  Uri? _replayed;

  /// True until the handler drains its first buffered link. See above.
  bool suppressEcho = true;

  bool get hasPending => _pending != null;

  void offer(Uri uri) {
    if (uri == _pending) return;
    if (suppressEcho && uri == _replayed) return;
    _pending = uri;
  }

  /// Removes and returns the pending link, or null when empty.
  Uri? take() {
    final uri = _pending;
    _pending = null;
    if (uri != null) _replayed = uri;
    return uri;
  }

  void clear() {
    _pending = null;
  }
}
