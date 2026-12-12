import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';

/// Settings > Allowed accounts — the owner-managed list of Google
/// accounts that may sign in to this shop.
///
/// Only the owner ever sees this screen (the Settings entry is hidden
/// from everyone else, and the list node is owner-write-only in the
/// Firebase rules). An added account signs in with its own Google
/// account and gets full access to the admin app; the only thing it
/// cannot do is manage this list. The owner row can never be removed.
class AllowedAccountsScreen extends StatefulWidget {
  const AllowedAccountsScreen({super.key});

  @override
  State<AllowedAccountsScreen> createState() => _AllowedAccountsScreenState();
}

class _AllowedAccountsScreenState extends State<AllowedAccountsScreen> {
  final _emailCtrl = TextEditingController();
  bool _adding = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_adding) return;
    final service = context.read<AllowedAdminsService>();
    final email = _emailCtrl.text.trim();
    if (email.isEmpty) return;
    setState(() => _adding = true);
    try {
      await service.addAdmin(email);
      if (!mounted) return;
      _emailCtrl.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$email can now sign in to this shop.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on AllowedAdminsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not add that account: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _remove(AllowedAdmin admin) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Remove this account?'),
        content: Text(
          '${admin.email} will be signed out on next app start and '
          'will not be able to sign in again until you add it back.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Keep it'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await context.read<AllowedAdminsService>().removeAdmin(admin.email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${admin.email} removed.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on AllowedAdminsException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not remove that account: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = OwnerConfig.isMasterEmail(
      context.read<AuthService>().currentUser?.email,
    );
    if (!isOwner) {
      return Scaffold(
        appBar: AppBar(title: const Text('Allowed accounts')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Only the owner can manage allowed accounts.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final service = context.read<AllowedAdminsService>();
    return Scaffold(
      appBar: AppBar(title: const Text('Allowed accounts')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Google accounts that can sign in to this shop. An added '
              'account signs in with its own Google account and sees the '
              'same shop. Only you can add or remove accounts.',
              style: AppTheme.bodySmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    textCapitalization: TextCapitalization.none,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Google account email',
                      hintText: 'name@gmail.com',
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _adding ? null : _add,
                  child: _adding
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Add'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          PendingAccessRequestsSection(
            requests: context.read<AccessRequestsService>(),
            isOwner: isOwner,
          ),
          Expanded(
            child: StreamBuilder<List<AllowedAdmin>>(
              stream: service.watchAll(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Could not load the list: ${snapshot.error}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                final admins = snapshot.data ?? const <AllowedAdmin>[];
                if (admins.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Only the owner can sign in right now.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: admins.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final admin = admins[index];
                    return ListTile(
                      leading: Icon(
                        admin.isOwner
                            ? Icons.verified_user_outlined
                            : Icons.person_outline,
                      ),
                      title: Text(admin.email),
                      subtitle: Text(
                        admin.isOwner
                            ? 'Owner — always allowed'
                            : 'Added ${_formatDate(admin.addedAt)}'
                                '${admin.addedBy.isNotEmpty ? ' by ${admin.addedBy}' : ''}',
                      ),
                      trailing: admin.isOwner
                          ? const Chip(label: Text('OWNER'))
                          : IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Remove',
                              onPressed: () => _remove(admin),
                            ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime value) {
    if (value.millisecondsSinceEpoch == 0) return 'long ago';
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year}';
  }
}

/// "Waiting for approval" — the accounts that signed in, are not the
/// owner and are not on the allowed list, and asked the owner to let
/// them in (v2.7.187). Owner only: a non-owner never sees this
/// section (the screen itself already returns early for non-owners;
/// this widget enforces the same at its own layer, so it is safe to
/// reuse anywhere).
///
/// Approve adds the account to the allowed list and clears the
/// request; Deny clears the request only — the account then sees
/// "Not approved" and can ask again. While the two small Console
/// rules are not in place, the stream errors with permission-denied
/// and the section says so plainly instead of showing an empty list.
class PendingAccessRequestsSection extends StatefulWidget {
  const PendingAccessRequestsSection({
    super.key,
    required this.requests,
    required this.isOwner,
  });

  final AccessRequestsService requests;
  final bool isOwner;

  @override
  State<PendingAccessRequestsSection> createState() =>
      _PendingAccessRequestsSectionState();
}

class _PendingAccessRequestsSectionState
    extends State<PendingAccessRequestsSection> {
  final _busy = <String>{};

  Future<void> _approve(AccessRequest request) async {
    if (_busy.contains(request.email)) return;
    setState(() => _busy.add(request.email));
    try {
      await widget.requests.approve(request.email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${request.email} can now sign in to this shop.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on AccessRequestException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not approve that account: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(request.email));
    }
  }

  Future<void> _deny(AccessRequest request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Deny this request?'),
        content: Text(
          '${request.email} will see "Not approved" and will not be '
          'able to sign in until you add it — it can ask again from '
          'that screen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Keep it'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Deny'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (_busy.contains(request.email)) return;
    setState(() => _busy.add(request.email));
    try {
      await widget.requests.deny(request.email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Request from ${request.email} denied.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on AccessRequestException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not deny that request: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(request.email));
    }
  }

  String _formatDate(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isOwner) return const SizedBox.shrink();
    return StreamBuilder<List<AccessRequest>>(
      stream: widget.requests.watchPending(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              'Could not load waiting requests: ${snapshot.error}',
              style: AppTheme.bodySmall,
            ),
          );
        }
        final pending = snapshot.data ?? const <AccessRequest>[];
        if (pending.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Waiting for approval',
                style: AppTheme.bodySmall.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                'Accounts that signed in and asked for access. Approve '
                'to let one in, Deny to turn it away.',
                style: AppTheme.bodySmall,
              ),
            ),
            ...pending.map((request) {
              final busy = _busy.contains(request.email);
              return ListTile(
                leading: const Icon(Icons.hourglass_top_outlined),
                title: Text(request.email),
                subtitle: Text('Requested ${_formatDate(request.requestedAt)}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => _deny(request),
                      child: const Text('Deny'),
                    ),
                    const SizedBox(width: 4),
                    ElevatedButton(
                      onPressed: busy ? null : () => _approve(request),
                      child: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Approve'),
                    ),
                  ],
                ),
              );
            }),
            const Divider(height: 1),
          ],
        );
      },
    );
  }
}
