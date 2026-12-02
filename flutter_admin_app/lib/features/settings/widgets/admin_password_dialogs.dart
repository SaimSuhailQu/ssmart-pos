import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/services/admin_password_service.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';

/// The admin-password gate for vendor records older than the 30-minute
/// window, plus the setup / change / forgot sheets.
///
/// Young records never reach a prompt: [requireAdminPassword] returns
/// true immediately for them. Old records must pass the prompt (or the
/// first-time setup when no password exists yet). A wrong password
/// refuses the action and writes nothing.
class AdminPasswordGate {
  /// Returns true when the action may proceed. Shows no UI at all for
  /// young records.
  static Future<bool> requireAdminPassword(
    BuildContext context, {
    required bool isOldRecord,
    required String actionLabel,
  }) async {
    if (!isOldRecord) return true;
    final service = context.read<AdminPasswordService>();
    if (!await service.hasPassword()) {
      return showAdminPasswordSetupSheet(
        context,
        isFirstUse: true,
        actionLabel: actionLabel,
      );
    }
    return showAdminPasswordVerifySheet(
      context,
      actionLabel: actionLabel,
    );
  }

  /// Verify-only prompt. Returns true when the typed password verifies.
  /// The sheet stays open on a wrong password with an error message;
  /// Cancel (or dismiss) returns false. Writes nothing.
  static Future<bool> showAdminPasswordVerifySheet(
    BuildContext context, {
    required String actionLabel,
  }) async {
    final service = context.read<AdminPasswordService>();
    final passwordCtrl = TextEditingController();
    var errorText = '';
    var checking = false;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Admin password needed',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.cancel_outlined,
                          color: AppTheme.textSecondary),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                Text(
                  'This record is older than 30 minutes. $actionLabel',
                  style: const TextStyle(
                      color: AppTheme.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: passwordCtrl,
                  obscureText: true,
                  autofocus: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    errorText: errorText.isEmpty ? null : errorText,
                  ),
                  onSubmitted: (_) async {
                    if (checking) return;
                    setSheetState(() => checking = true);
                    final ok =
                        await service.verify(passwordCtrl.text.trim());
                    if (!ctx.mounted) return;
                    if (ok) {
                      Navigator.pop(ctx, true);
                    } else {
                      setSheetState(() {
                        checking = false;
                        errorText = 'Wrong password — try again.';
                        passwordCtrl.clear();
                      });
                    }
                  },
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: checking
                        ? null
                        : () async {
                            setSheetState(() => checking = true);
                            final ok = await service
                                .verify(passwordCtrl.text.trim());
                            if (!ctx.mounted) return;
                            if (ok) {
                              Navigator.pop(ctx, true);
                            } else {
                              setSheetState(() {
                                checking = false;
                                errorText = 'Wrong password — try again.';
                                passwordCtrl.clear();
                              });
                            }
                          },
                    child: const Text('Verify',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    return result == true;
  }

  /// Set-password sheet. Returns true when a password was saved.
  /// [isFirstUse] changes the explainer copy for the first gated action.
  static Future<bool> showAdminPasswordSetupSheet(
    BuildContext context, {
    bool isFirstUse = false,
    String? actionLabel,
  }) async {
    final service = context.read<AdminPasswordService>();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var errorText = '';
    var saving = false;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Future<void> save() async {
            final password = newCtrl.text.trim();
            final confirm = confirmCtrl.text.trim();
            if (password.length < kMinAdminPasswordLength) {
              setSheetState(() {
                errorText =
                    'Use at least $kMinAdminPasswordLength characters.';
              });
              return;
            }
            if (password != confirm) {
              setSheetState(() {
                errorText = 'Passwords do not match.';
              });
              return;
            }
            setSheetState(() => saving = true);
            try {
              await service.setPassword(password);
            } catch (e) {
              if (!ctx.mounted) return;
              setSheetState(() {
                saving = false;
                errorText = 'Could not save: $e';
              });
              return;
            }
            if (!ctx.mounted) return;
            Navigator.pop(ctx, true);
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Set admin password',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.cancel_outlined,
                          color: AppTheme.textSecondary),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                Text(
                  isFirstUse && actionLabel != null
                      ? 'This record is older than 30 minutes. $actionLabel '
                          'Set a password once — only its hash is stored '
                          'on this phone, never the password itself.'
                      : 'Only its hash is stored on this phone, never the '
                          'password itself. You will be asked for it when '
                          'editing or deleting vendor records older than '
                          '30 minutes.',
                  style: const TextStyle(
                      color: AppTheme.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: newCtrl,
                  obscureText: true,
                  autofocus: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'New admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Confirm admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    errorText: errorText.isEmpty ? null : errorText,
                  ),
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: saving ? null : save,
                    child: const Text('Save password',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    return result == true;
  }

  /// Change-password sheet. Verifies the current password first; the
  /// "Forgot password?" path re-proves owner identity with Google and,
  /// only then, clears the hash and opens the setup sheet.
  static Future<bool> showAdminPasswordChangeSheet(
    BuildContext context,
  ) async {
    final service = context.read<AdminPasswordService>();
    final authService = context.read<AuthService>();
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    var errorText = '';
    var saving = false;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Future<void> save() async {
            final current = currentCtrl.text.trim();
            final password = newCtrl.text.trim();
            final confirm = confirmCtrl.text.trim();
            if (password.length < kMinAdminPasswordLength) {
              setSheetState(() {
                errorText =
                    'Use at least $kMinAdminPasswordLength characters.';
              });
              return;
            }
            if (password != confirm) {
              setSheetState(() {
                errorText = 'New passwords do not match.';
              });
              return;
            }
            setSheetState(() => saving = true);
            try {
              await service.changePassword(
                currentPassword: current,
                newPassword: password,
              );
            } catch (e) {
              if (!ctx.mounted) return;
              setSheetState(() {
                saving = false;
                errorText = e.toString().replaceFirst('Exception: ', '');
              });
              return;
            }
            if (!ctx.mounted) return;
            Navigator.pop(ctx, true);
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Change admin password',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.cancel_outlined,
                          color: AppTheme.textSecondary),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: currentCtrl,
                  obscureText: true,
                  autofocus: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Current admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: newCtrl,
                  obscureText: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'New admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmCtrl,
                  obscureText: true,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Confirm new admin password',
                    prefixIcon: const Icon(Icons.lock_outline),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    errorText: errorText.isEmpty ? null : errorText,
                  ),
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: saving
                        ? null
                        : () async {
                            // Close this sheet first: the forgot flow
                            // runs its own dialogs on the outer context.
                            Navigator.pop(ctx, false);
                            await _runForgotFlow(context, service, authService);
                          },
                    child: const Text('Forgot password?'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryTeal,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: saving ? null : save,
                    child: const Text('Change password',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    return result == true;
  }

  /// Forgot flow: fresh Google sign-in must prove the OWNER account
  /// before the stored hash is cleared. The Firebase session is never
  /// touched by the check itself; a wrong account is refused with the
  /// session left exactly as it was.
  static Future<void> _runForgotFlow(
    BuildContext context,
    AdminPasswordService service,
    AuthService authService,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Reset admin password?'),
        content: const Text(
          'You will sign in with Google again to prove you are the owner. '
          'If that succeeds, the forgotten password is cleared and you '
          'set a new one. Your shop data is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Verify with Google'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      final ok = await authService.verifyOwnerGoogleIdentity();
      if (!ok || !context.mounted) return;
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Owner verification failed: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }
    await service.clearPassword();
    if (!context.mounted) return;
    final saved = await showAdminPasswordSetupSheet(context);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(saved
            ? 'New admin password saved.'
            : 'Admin password cleared. Set a new one from Settings when needed.'),
        backgroundColor:
            saved ? AppTheme.successGreen : AppTheme.warningOrange,
      ),
    );
  }
}
