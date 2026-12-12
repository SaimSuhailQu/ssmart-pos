import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/widgets/access_request_screens.dart';
import 'package:ssmart_pos_admin/widgets/logo_loading_screen.dart';

/// Startup + sign-in gate for non-owner sessions.
///
/// The hardcoded owner never passes through here (main.dart sends the
/// owner straight to the dashboard): the owner always gets in, even
/// offline. Any other session is checked against the allowlist and
/// the access-request node ([AccessRequestsService.watchStatus]):
/// - allowed -> the dashboard, as before.
/// - pending -> "Waiting for approval": the account asked the owner
///   for access and is waiting. NO shop data is shown — the dashboard
///   never mounts, and the database rules refuse the session's reads.
///   The screen flips to the shop the moment the owner approves, or
///   to "Not approved" the moment the owner denies; no restart
///   needed.
/// - denied -> "Not approved": no request on file and not on the
///   list. The account can ask again from that screen, or sign out
///   and pick another account.
///
/// The session is deliberately NOT signed out on denial (unlike the
/// pre-v2.7.187 gate): signing out would strand the requester on the
/// login screen with no way to know they were denied, and would stop
/// the live status stream that carries the approval. A non-allowed
/// session can do nothing but wait: it sees no shop data.
///
/// The check runs once per user id (the widget is keyed by uid).
class AllowedSessionGate extends StatefulWidget {
  const AllowedSessionGate({
    super.key,
    required this.user,
    required this.child,
  });

  final User user;
  final Widget child;

  @override
  State<AllowedSessionGate> createState() => _AllowedSessionGateState();
}

class _AllowedSessionGateState extends State<AllowedSessionGate> {
  late final Stream<AccessRequestStatus> _status;

  @override
  void initState() {
    super.initState();
    _status =
        context.read<AccessRequestsService>().watchStatus(widget.user.email);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AccessRequestStatus>(
      stream: _status,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const LogoLoadingScreen();
        }
        switch (snapshot.data!) {
          case AccessRequestStatus.allowed:
            return widget.child;
          case AccessRequestStatus.pending:
            return WaitingForApprovalScreen(
              email: widget.user.email ?? '',
              requests: context.read<AccessRequestsService>(),
              onSignOut: () => context.read<AuthService>().signOut(),
            );
          case AccessRequestStatus.denied:
            return NotApprovedScreen(
              email: widget.user.email ?? '',
              requests: context.read<AccessRequestsService>(),
              onSignOut: () => context.read<AuthService>().signOut(),
            );
        }
      },
    );
  }
}
