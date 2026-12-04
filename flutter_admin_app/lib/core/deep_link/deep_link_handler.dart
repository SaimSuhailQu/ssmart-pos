import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';

import '../../features/quick_entry/screens/quick_entry_screen.dart';
import 'pending_deep_link.dart';

/// Listens for `ssmartpos://quick-entry?action=<loan|wasool|order|expense>`
/// deep links (from the iOS home-screen widget) and opens QuickEntryScreen.
///
/// Placement matters: this widget sits INSIDE [MobileLicenseGate]'s
/// allowed branch (see main.dart), so it only mounts once the owner
/// session exists AND the license check has passed. A link arriving
/// during cold start — before auth resolves, while the license is
/// still verifying, or before the dashboard shell mounts — is held in
/// a [PendingDeepLink] buffer and replayed exactly once, on the first
/// frame after this widget mounts (the shell is up by then). Links
/// arriving while logged out or license-blocked are ignored by
/// design: the handler is not in the tree, and Quick Entry needs an
/// owner session to write to the ledger.
///
/// Link parsing and destinations are unchanged: only the timing
/// (buffer → drain once ready) is new.
class DeepLinkHandler extends StatefulWidget {
  final Widget child;
  const DeepLinkHandler({super.key, required this.child});

  @override
  State<DeepLinkHandler> createState() => _DeepLinkHandlerState();
}

class _DeepLinkHandlerState extends State<DeepLinkHandler> {
  StreamSubscription<Uri>? _sub;
  final _appLinks = AppLinks();
  final _pending = PendingDeepLink();

  /// True once the first frame has built (the shell is mounted).
  /// Links are drained only after this flips, never during initState.
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    // Cold start (app launched from widget tap): the initial link is
    // still retrievable after auth + license resolve — buffer it,
    // don't navigate yet.
    _appLinks.getInitialLink().then((uri) {
      if (uri != null) {
        _pending.offer(uri);
        _drainIfReady();
      }
    }).catchError((_) {});
    // Warm (app already running): buffer every arrival; drain when ready.
    _sub = _appLinks.uriLinkStream.listen(
      (uri) {
        _pending.offer(uri);
        _drainIfReady();
      },
      onError: (_) {},
    );
    // The shell (DashboardScreen, this widget's child) is mounted by
    // the end of this frame. Drain then, exactly once per buffered link.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ready = true;
      _drainIfReady();
    });
  }

  void _drainIfReady() {
    if (!_ready || !mounted) return;
    final uri = _pending.take();
    if (uri == null) return;
    // The cold-start burst is over: a later tap of the same action
    // is a fresh request, not an echo of this one.
    _pending.suppressEcho = false;
    _navigate(uri);
  }

  void _navigate(Uri uri) {
    if (!mounted) return;
    if (uri.scheme != 'ssmartpos' || uri.host != 'quick-entry') return;
    final action = uri.queryParameters['action'];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => QuickEntryScreen(initialAction: action),
      ),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
