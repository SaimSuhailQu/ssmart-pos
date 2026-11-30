import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Cloud backup: a versioned snapshot of the whole shop dataset in
/// the owner's Google Drive (hidden app-only folder, shared with the
/// laptop's daily backup). Live sync already saves every entry to
/// Firebase the moment it is entered; this snapshot is what survives
/// a bad sync or a bad cloud write.
///
/// One tap, on purpose: the Drive permission needs a Google sign-in
/// prompt, which must never appear uninvited. In test mode the screen
/// explains backup is off and the button stays disabled, so demo data
/// can never land in the owner's Drive.
class DriveBackupScreen extends StatefulWidget {
  const DriveBackupScreen({super.key});

  @override
  State<DriveBackupScreen> createState() => _DriveBackupScreenState();
}

class _DriveBackupScreenState extends State<DriveBackupScreen> {
  DriveBackupStatus _status = const DriveBackupStatus();
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final status = await DriveBackupStatus.load();
    if (!mounted) return;
    setState(() => _status = status);
  }

  Future<void> _backUpNow() async {
    if (_backingUp) return;
    setState(() => _backingUp = true);
    try {
      final result = await DriveBackupService.backupNow(
        context.read<FirebaseService>(),
      );
      if (!mounted) return;
      await _loadStatus();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Backed up to Google Drive — ${result.fileName} '
            '(${result.recordCount} records).',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on DriveBackupException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: AppTheme.errorRed,
          duration: const Duration(seconds: 6),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Backup failed: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inDemo = DemoMode.isDemo;
    final last = _status.lastSuccess;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cloud Backup (Google Drive)'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Every entry you make already saves to the cloud straight '
              'away. This is the extra safety copy: one snapshot of all '
              'your shop data — sales, products, customers, khata, '
              'expenses, vendors and purchase orders — saved in a '
              'hidden folder in your Google Drive that only this app '
              'can see. The laptop saves its own snapshot to the same '
              'folder every day. The newest 30 snapshots are kept.',
              style: AppTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            Text(
              last == null
                  ? 'Last phone backup: never'
                  : 'Last phone backup: ${_formatDateTime(last)}'
                      '${_status.lastFileName == null ? '' : '\n${_status.lastFileName}'}',
              style: AppTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            if (inDemo)
              Text(
                'Test mode is on. Drive backup is off while test mode '
                'is on, so demo data never lands in your Drive. Exit '
                'test mode to back up your real data.',
                style: AppTheme.bodyMedium,
              ),
            if (inDemo) const SizedBox(height: 20),
            ElevatedButton(
              onPressed: (_backingUp || inDemo) ? null : _backUpNow,
              child: _backingUp
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 10),
                        Text('Backing up…'),
                      ],
                    )
                  : const Text('Back up now'),
            ),
            const SizedBox(height: 20),
            Text(
              'The first backup asks you to sign in with Google and '
              'allow Drive access for this app only — it cannot see any '
              'other file in your Drive. If it says the Drive API is not '
              'enabled, switch it on once in Google Cloud Console '
              '(APIs & Services > Library > Google Drive API), the same '
              'step as the laptop backup.',
              style: AppTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}
