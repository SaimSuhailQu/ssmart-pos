import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/widgets/logo_loading_screen.dart';

/// Startup gate for non-owner sessions: an account the owner removed
/// from the allowed list is signed out on next app start, so a removed
/// account cannot keep using a restored session.
///
/// The hardcoded owner never passes through here (main.dart sends the
/// owner straight to the dashboard): the owner always gets in, even
/// offline. The check runs once per user id (the widget is keyed by
/// uid), live with a bounded timeout and the cached last-known list as
/// fallback — see [AllowedAdminsService.isAllowed]. While it runs the
/// splash stays up; on denial the session is signed out and the auth
/// stream re-emits null, which sends the app to the login screen.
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
  late final Future<bool> _check;

  @override
  void initState() {
    super.initState();
    _check = context.read<AuthService>().isSessionAllowed(widget.user);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _check,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LogoLoadingScreen();
        }
        if (snapshot.data != true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(context.read<AuthService>().signOut());
            }
          });
          return const LogoLoadingScreen();
        }
        return widget.child;
      },
    );
  }
}
