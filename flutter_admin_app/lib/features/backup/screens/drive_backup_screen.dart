import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:ssmart_pos_admin/core/backup_history.dart';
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
  List<BackupHistoryEntry> _history = const [];
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final status = await DriveBackupStatus.load();
    final history = await BackupHistoryStore.load();
    if (!mounted) return;
    setState(() {
      _status = status;
      _history = history.entries;
    });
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
            const SizedBox(height: 20),
            Text(
              'Automatic backups run after each sale and once a day '
              'when the app is opened, once you have backed up manually '
              'at least once. Change that in Settings.',
              style: AppTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            Text(
              'Backup history',
              style: AppTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_history.isEmpty)
              Text(
                'No backups yet.',
                style: AppTheme.bodySmall,
              ),
            for (final entry in _history) ...[
              _historyRow(entry),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _historyRow(BackupHistoryEntry entry) {
    final triggerLabel = switch (entry.trigger) {
      'sale' => 'After sale',
      'nightly' => 'Daily',
      _ => 'Manual',
    };
    final detail = entry.isFirst
        ? 'First backup — ${entry.recordCount} records'
        : _changeSummary(entry);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$triggerLabel • ${_formatDateTime(entry.occurredAt)}',
          style: AppTheme.bodyMedium,
        ),
        Text(
          detail,
          style: AppTheme.bodySmall,
        ),
        Text(
          entry.fileName,
          style: AppTheme.bodySmall,
        ),
      ],
    );
  }

  String _changeSummary(BackupHistoryEntry entry) {
    if (entry.changes.isEmpty) {
      return 'No changes — ${entry.recordCount} records';
    }
    final parts = <String>[];
    for (final change in entry.changes) {
      final bits = <String>[];
      if (change.added > 0) bits.add('+${change.added}');
      if (change.changed > 0) bits.add('~${change.changed}');
      if (change.removed > 0) bits.add('−${change.removed}');
      parts.add('${_nodeLabel(change.node)} ${bits.join(' ')}');
    }
    return parts.join(' · ');
  }

  String _nodeLabel(String node) => node.replaceAll('_', ' ');

  String _formatDateTime(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day/$month/${local.year} $hour:$minute';
  }
}
