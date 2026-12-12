import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';

/// What a signed-in account that is not allowed yet sees instead of
/// the shop. Two states, both showing NO shop data — the dashboard
/// never mounts for a non-allowed account, and the database rules
/// refuse its reads.
///
/// - [WaitingForApprovalScreen]: a request is on file (or recorded
///   on this phone and waiting to be sent). The gate flips this
///   screen to the shop the moment the owner approves, or to
///   [NotApprovedScreen] the moment the owner denies — no restart
///   needed.
/// - [NotApprovedScreen]: no request on file and not on the list
///   (the owner denied it, or it was never approved). The account can
///   ask again from here, or sign out and pick another account.
///
/// Both screens take plain callbacks / the service, never
/// [FirebaseService] or any shop provider, so they cannot leak shop
/// data and are unit-testable without Firebase.
class WaitingForApprovalScreen extends StatefulWidget {
  const WaitingForApprovalScreen({
    super.key,
    required this.email,
    required this.requests,
    required this.onSignOut,
  });

  final String email;
  final AccessRequestsService requests;
  final Future<void> Function() onSignOut;

  @override
  State<WaitingForApprovalScreen> createState() =>
      _WaitingForApprovalScreenState();
}

class _WaitingForApprovalScreenState extends State<WaitingForApprovalScreen> {
  bool _unsent = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _loadUnsent();
  }

  Future<void> _loadUnsent() async {
    final unsent = await widget.requests.hasUnsentRequest(widget.email);
    if (mounted) setState(() => _unsent = unsent);
  }

  Future<void> _checkAgain() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final outcome =
          await widget.requests.requestAccess(widget.email, force: true);
      if (!mounted) return;
      setState(() => _unsent = !outcome.sent);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            outcome.sent
                ? 'Your request is with the owner. Waiting for approval.'
                : 'Still could not send your request. Check your '
                    'connection and try again.',
          ),
          backgroundColor:
              outcome.sent ? AppTheme.successGreen : AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not check again: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.onSignOut();
    } catch (_) {
      // Sign-out failure: the login screen is still reachable by
      // restarting the app; never leave the user on a dead button.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not sign out. Restart the app to try again.'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Waiting for approval')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hourglass_top_outlined, size: 48),
              const SizedBox(height: 16),
              const Text(
                'Waiting for approval',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                '${widget.email} asked the owner for access to this shop. '
                'You will be let in as soon as the owner approves it.',
                textAlign: TextAlign.center,
              ),
              if (_unsent) ...[
                const SizedBox(height: 12),
                const Text(
                  'Your request could not be sent yet. Check your '
                  'connection and tap "Check again" — the owner cannot '
                  'see it until it sends.',
                  textAlign: TextAlign.center,
                ),
              ],
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: _checking ? null : _checkAgain,
                child: _checking
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Check again'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _signOut,
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NotApprovedScreen extends StatelessWidget {
  const NotApprovedScreen({
    super.key,
    required this.email,
    required this.requests,
    required this.onSignOut,
  });

  final String email;
  final AccessRequestsService requests;
  final Future<void> Function() onSignOut;

  Future<void> _requestAgain(BuildContext context) async {
    try {
      final outcome =
          await requests.requestAccess(email, force: true);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            outcome.status == AccessRequestStatus.pending
                ? (outcome.sent
                    ? 'Request sent. Waiting for the owner to approve it.'
                    : 'Your request is recorded on this phone but could '
                        'not be sent yet. Try again when you are online.')
                : 'That account is not approved. Ask the owner to add it.',
          ),
          backgroundColor: outcome.status == AccessRequestStatus.pending
              ? AppTheme.successGreen
              : AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not send the request: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  Future<void> _signOut(BuildContext context) async {
    try {
      await onSignOut();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not sign out. Restart the app to try again.'),
            backgroundColor: AppTheme.errorRed,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Not approved')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.block_outlined, size: 48),
              const SizedBox(height: 16),
              const Text(
                'Not approved',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                'The owner did not approve $email for this shop. Ask '
                'the owner to add it in Settings > Allowed accounts, '
                'or request access again.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => _requestAgain(context),
                child: const Text('Request access again'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => _signOut(context),
                child: const Text('Sign out'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
